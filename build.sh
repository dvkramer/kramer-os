#!/bin/bash
# Kramer OS 1.0 — live ISO build from Ubuntu 26.10 (stonking) base
set -e
export DEBIAN_FRONTEND=noninteractive
W=~/workspace/kramer-os
# rootfs must live outside ~/workspace: that filesystem refuses chown to
# system users (base-files postinst dies on chown /var/mail). /root allows it.
ROOTFS=/root/kramer-os-rootfs
ISO_DIR=/root/kramer-os-iso
ASSETS=$W/assets
SUITE=stonking
MIRROR=http://archive.ubuntu.com/ubuntu

echo "=== [1/6] debootstrap $SUITE ==="
if [ ! -f "$ROOTFS/.bootstrapped" ]; then
  rm -rf "$ROOTFS"
  fakechroot fakeroot debootstrap --variant=fakechroot --arch=amd64 "$SUITE" "$ROOTFS" "$MIRROR"
  touch "$ROOTFS/.bootstrapped"
fi

echo "=== [2/6] chroot package install ==="
# /dev cannot be bind-mounted whole and mknod is blocked; bind devices one by one
mkdir -p "$ROOTFS/dev/pts" "$ROOTFS/proc" "$ROOTFS/sys"
for d in null zero full random urandom tty; do
  touch "$ROOTFS/dev/$d"
  mount --bind "/dev/$d" "$ROOTFS/dev/$d" 2>/dev/null || true
done
ln -sf pts/ptmx "$ROOTFS/dev/ptmx" 2>/dev/null || true
mount -t devpts devpts "$ROOTFS/dev/pts" 2>/dev/null || true
mount -t proc proc "$ROOTFS/proc" 2>/dev/null || true
# stop package postinsts from trying to start services inside the chroot
printf '#!/bin/sh\nexit 101\n' > "$ROOTFS/usr/sbin/policy-rc.d"
chmod +x "$ROOTFS/usr/sbin/policy-rc.d"
cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf" || true

cat > "$ROOTFS/root/chroot-setup.sh" <<'EOF'
#!/bin/bash
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
  linux-image-generic casper dbus-x11 sudo bash-completion \
  xorg xfce4 xfce4-terminal thunar mousepad lightdm lightdm-gtk-greeter \
  network-manager htop curl ca-certificates software-properties-common \
  plymouth fonts-dejavu-core
apt-get install -y --no-install-recommends plymouth-theme-ubuntu-text plymouth-themes || true
apt-get clean
rm -rf /var/lib/apt/lists/*
EOF
chmod +x "$ROOTFS/root/chroot-setup.sh"
fakechroot fakeroot chroot "$ROOTFS" /root/chroot-setup.sh

echo "=== [3/6] branding ==="
# identity files
cat > "$ROOTFS/etc/os-release" <<'EOF'
PRETTY_NAME="Kramer OS 1.0"
NAME="Kramer OS"
VERSION_ID="1.0"
VERSION="1.0"
VERSION_CODENAME=kramer
ID=krameros
ID_LIKE="ubuntu debian"
HOME_URL="https://kramer.os/"
SUPPORT_URL="https://kramer.os/support"
BUG_REPORT_URL="https://kramer.os/bugs"
UBUNTU_CODENAME=stonking
EOF
cat > "$ROOTFS/etc/lsb-release" <<'EOF'
DISTRIB_ID=KramerOS
DISTRIB_RELEASE=1.0
DISTRIB_CODENAME=kramer
DISTRIB_DESCRIPTION="Kramer OS 1.0"
EOF
echo "kramer-os" > "$ROOTFS/etc/hostname"
printf 'Kramer OS 1.0 \\n \\l\n' > "$ROOTFS/etc/issue"
cat > "$ROOTFS/etc/motd" <<'EOF'

  Kramer OS 1.0 — built on Ubuntu 26.10

EOF
# casper live user
cat > "$ROOTFS/etc/casper.conf" <<'EOF'
export USERNAME="kramer"
export USERFULLNAME="Kramer OS Live"
export HOST="kramer-os"
export BUILD_SYSTEM="KramerOS"
export FLAVOUR="Kramer OS"
EOF
# artwork
mkdir -p "$ROOTFS/usr/share/backgrounds" "$ROOTFS/usr/share/pixmaps"
cp "$ASSETS/wallpaper.png" "$ROOTFS/usr/share/backgrounds/kramer-os.png"
cp "$ASSETS/logo.png" "$ROOTFS/usr/share/pixmaps/kramer-logo.png"
cp "$ASSETS/wallpaper.png" "$ROOTFS/usr/share/pixmaps/kramer-boot.png"
# lightdm greeter branding
cat > "$ROOTFS/etc/lightdm/lightdm-gtk-greeter.conf" <<'EOF'
[greeter]
background=/usr/share/backgrounds/kramer-os.png
theme-name=Greybird
icon-theme-name=elementary-xfce-dark
font-name=DejaVu Sans 11
EOF
sed -i 's/^#autologin-user=.*/autologin-user=kramer/; s/^#autologin-session=.*/autologin-session=xfce/' "$ROOTFS/etc/lightdm/lightdm.conf" 2>/dev/null || true
grep -q "autologin-user" "$ROOTFS/etc/lightdm/lightdm.conf" 2>/dev/null || printf '\n[Seat:*]\nautologin-user=kramer\nautologin-session=xfce\n' >> "$ROOTFS/etc/lightdm/lightdm.conf"
# xfce default wallpaper for the live user (via /etc/skel)
mkdir -p "$ROOTFS/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml" "$ROOTFS/etc/skel/Desktop"
cat > "$ROOTFS/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-desktop" version="1.0">
  <property name="backdrop" type="empty">
    <property name="screen0" type="empty">
      <property name="monitor0" type="empty">
        <property name="workspace0" type="empty">
          <property name="last-image" type="string" value="/usr/share/backgrounds/kramer-os.png"/>
          <property name="image-style" type="int" value="5"/>
        </property>
      </property>
      <property name="monitoreDP-1" type="empty">
        <property name="workspace0" type="empty">
          <property name="last-image" type="string" value="/usr/share/backgrounds/kramer-os.png"/>
          <property name="image-style" type="int" value="5"/>
        </property>
      </property>
      <property name="monitorVirtual-1" type="empty">
        <property name="workspace0" type="empty">
          <property name="last-image" type="string" value="/usr/share/backgrounds/kramer-os.png"/>
          <property name="image-style" type="int" value="5"/>
        </property>
      </property>
    </property>
  </property>
</channel>
EOF
cat > "$ROOTFS/etc/skel/Desktop/About Kramer OS.txt" <<'EOF'
Kramer OS 1.0
==============
A rebranded live Linux distribution built on Ubuntu 26.10.
Live user: kramer (no password, sudo enabled)
EOF
# plymouth: clone the text theme and retitle it
if [ -d "$ROOTFS/usr/share/plymouth/themes/ubuntu-text" ]; then
  cp -r "$ROOTFS/usr/share/plymouth/themes/ubuntu-text" "$ROOTFS/usr/share/plymouth/themes/kramer-text"
  sed -i 's/Ubuntu/Kramer OS/g' "$ROOTFS/usr/share/plymouth/themes/kramer-text/"*.plymouth "$ROOTFS/usr/share/plymouth/themes/kramer-text/"*.script 2>/dev/null || true
  sed -i 's/ubuntu-text/kramer-text/g' "$ROOTFS/usr/share/plymouth/themes/kramer-text/kramer-text.plymouth" 2>/dev/null || true
  mv "$ROOTFS/usr/share/plymouth/themes/kramer-text/ubuntu-text.plymouth" "$ROOTFS/usr/share/plymouth/themes/kramer-text/kramer-text.plymouth" 2>/dev/null || true
  fakechroot fakeroot chroot "$ROOTFS" update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth /usr/share/plymouth/themes/kramer-text/kramer-text.plymouth 100 2>/dev/null || true
  fakechroot fakeroot chroot "$ROOTFS" update-alternatives --set default.plymouth /usr/share/plymouth/themes/kramer-text/kramer-text.plymouth 2>/dev/null || true
fi
# strip ubuntu branding leftovers
rm -f "$ROOTFS/usr/share/backgrounds/"*.jpg 2>/dev/null || true
fakechroot fakeroot chroot "$ROOTFS" update-initramfs -u 2>/dev/null || true

echo "=== [4/6] ISO tree ==="
rm -f "$ROOTFS/usr/sbin/policy-rc.d"
umount "$ROOTFS/dev/pts" "$ROOTFS/proc" "$ROOTFS/dev/null" "$ROOTFS/dev/zero" "$ROOTFS/dev/full" "$ROOTFS/dev/random" "$ROOTFS/dev/urandom" "$ROOTFS/dev/tty" 2>/dev/null || true
rm -rf "$ISO_DIR"; mkdir -p "$ISO_DIR/casper" "$ISO_DIR/boot/grub"
cp "$ROOTFS"/boot/vmlinuz-* "$ISO_DIR/casper/vmlinuz"
cp "$ROOTFS"/boot/initrd.img-* "$ISO_DIR/casper/initrd"
# manifest
fakechroot fakeroot chroot "$ROOTFS" dpkg-query -W --showformat='${Package} ${Version}\n' > "$ISO_DIR/casper/filesystem.manifest" 2>/dev/null || true
cp "$ISO_DIR/casper/filesystem.manifest" "$ISO_DIR/casper/filesystem.manifest-desktop"
mkdir -p "$ISO_DIR/.disk"; echo "Kramer OS 1.0" > "$ISO_DIR/.disk/info"
du -sx --block-size=1 "$ROOTFS" | cut -f1 > "$ISO_DIR/casper/filesystem.size"

cat > "$ISO_DIR/boot/grub/grub.cfg" <<'EOF'
set timeout=10
set default=0
insmod all_video
insmod gfxterm
insmod png
loadfont unicode
set gfxmode=auto
terminal_output gfxterm
set menu_color_normal=white/black
set menu_color_highlight=black/white
if [ -f /boot/grub/kramer-bg.png ]; then
  background_image /boot/grub/kramer-bg.png
fi
menuentry "Kramer OS" {
  linux /casper/vmlinuz boot=casper quiet splash ---
  initrd /casper/initrd
}
menuentry "Kramer OS (safe graphics)" {
  linux /casper/vmlinuz boot=casper quiet splash nomodeset ---
  initrd /casper/initrd
}
EOF
cp "$ASSETS/wallpaper.png" "$ISO_DIR/boot/grub/kramer-bg.png"

echo "=== [5/6] squashfs ==="
mksquashfs "$ROOTFS" "$ISO_DIR/casper/filesystem.squashfs" -comp xz -noappend -wildcards -e ".bootstrapped" "root/chroot-setup.sh"

echo "=== [6/6] ISO ==="
grub-mkrescue -o "$W/kramer-os-1.0.iso" "$ISO_DIR" -- -volid KRAMER_OS
ls -lh "$W/kramer-os-1.0.iso"
echo "BUILD COMPLETE"
