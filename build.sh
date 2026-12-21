#!/bin/bash
# Kramer OS 1.0 — self-contained, redistributable, from-scratch build.
#
# Starts from downloadable open-source inputs only (Ubuntu base tarball + the
# Ubuntu package archive) and produces kramer-os-1.0.iso in this directory.
# Proprietary companion apps (Microsoft Edge, ChatGPT, Google Antigravity)
# are NOT bundled in the ISO; they are installed on-demand on the installed
# system via kramer-setup-apps from the official vendor sources.
#
# Requirements (normal Linux host, root, e.g. a GitHub Actions ubuntu runner):
#   apt packages: curl ca-certificates squashfs-tools xorriso grub-common
#                 mtools dosfstools dpkg-dev
#   ~15 GB free disk, network access to cdimage.ubuntu.com and archive.ubuntu.com.
#
# Usage:  sudo ./build.sh
# Stages are marked with a marker file (rootfs/.extracted) and cached
# downloads (.cache/), so re-running resumes instead of starting over.
# Set CLEAN=1 to wipe rootfs/, iso/, esp/ and the cache first.
#
# Pinned inputs:
#   Ubuntu base 26.04.1 LTS (resolute) tarball, sha256-checked below
set -euo pipefail

# ---------------------------------------------------------------- pins
SUITE=resolute
BASE_URL="https://cdimage.ubuntu.com/ubuntu-base/releases/26.04/release/ubuntu-base-26.04.1-base-amd64.tar.gz"
BASE_SHA256="a496a960472ce474a59590b8987d3a1135d3cbef1991f3b1abe8cacfea8bf85a"

ELECTRON_VERSION="v45.8.2"
ELECTRON_URL="https://github.com/electron/electron/releases/download/${ELECTRON_VERSION}/electron-${ELECTRON_VERSION}-linux-x64.zip"
ELECTRON_SHA256="fac4e412c83c71d4fe78c098aba46486db84e76e7511bce28dfe914ee2c737a3"

ESP_SIZE_MB=8          # FAT12 ESP, appended to the ISO as GPT partition 2
ESP_LABEL=ESP

# ---------------------------------------------------------------- paths
cd "$(dirname "$0")"
BUILD_DIR="$PWD"
ROOTFS="$BUILD_DIR/rootfs"
ISO_DIR="$BUILD_DIR/iso"
ESP_DIR="$BUILD_DIR/esp"
ESP_IMG="$BUILD_DIR/esp-fat12.img"
CACHE="$BUILD_DIR/.cache"
OUT_ISO="$BUILD_DIR/kramer-os-1.0.iso"

[ "$(id -u)" -eq 0 ] || { echo "ERROR: build.sh must run as root (sudo ./build.sh)" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive

for tool in curl tar unzip sha256sum dpkg-deb mksquashfs xorriso mkfs.fat mmd mcopy unshare findmnt; do
  command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: missing host tool '$tool' (see header for the apt package list)" >&2; exit 1; }
done

# Keep chroot mounts private and never delete a tree with active mounts.
if [[ ${1:-} != --private-mounts ]]; then
  exec unshare --mount --propagation private bash ./build.sh --private-mounts
fi
for dir in "$ROOTFS" "$ISO_DIR" "$ESP_DIR" "$CACHE"; do
  [[ ! -L $dir ]] || { echo "Refusing symlink $dir" >&2; exit 1; }
  mounts=$(findmnt --list --noheadings --output TARGET)
  while IFS= read -r path; do
    [[ $path != "$dir" && $path != "$dir/"* ]] || { echo "Unmount $path first" >&2; exit 1; }
  done <<< "$mounts"
done
if [ "${CLEAN:-0}" = "1" ]; then
  echo "=== CLEAN=1: wiping rootfs/ iso/ esp/ .cache/ ==="
  rm -rf "$ROOTFS" "$ISO_DIR" "$ESP_DIR" "$CACHE" "$ESP_IMG"
fi
mkdir -p "$CACHE" "$ROOTFS" "$ISO_DIR" "$ESP_DIR"

dl() { # dl URL DEST — cached download
  local url="$1" dest="$2"
  if [ ! -s "$dest" ]; then
    echo "  downloading $url"
    curl -fL --retry 3 -o "$dest.part" "$url"
    mv "$dest.part" "$dest"
  fi
}

run_in_rootfs() { chroot "$ROOTFS" "$@"; }

mount_rootfs() {
  mkdir -p "$CACHE/apt" "$ROOTFS/var/cache/apt/archives"
  mount --rbind /dev "$ROOTFS/dev"
  mount -t proc proc "$ROOTFS/proc"
  mount -t sysfs -o ro sysfs "$ROOTFS/sys"
  mount -t tmpfs tmpfs "$ROOTFS/run"
  mount --bind "$CACHE/apt" "$ROOTFS/var/cache/apt/archives"
}
umount_rootfs() {
  umount "$ROOTFS/var/cache/apt/archives" 2>/dev/null || true
  umount "$ROOTFS/run" "$ROOTFS/sys" "$ROOTFS/proc"
  umount -R "$ROOTFS/dev"
}

# ================================================================ stage a
echo "=== [a] Ubuntu base $SUITE tarball ==="
BASE_TARBALL="$CACHE/ubuntu-base-$SUITE.tar.gz"
dl "$BASE_URL" "$BASE_TARBALL"
echo "$BASE_SHA256  $BASE_TARBALL" | sha256sum -c -
if [ ! -f "$ROOTFS/.extracted" ]; then
  rm -rf "$ROOTFS"; mkdir -p "$ROOTFS"
  tar -xzf "$BASE_TARBALL" -C "$ROOTFS"
  touch "$ROOTFS/.extracted"
fi

# chroot plumbing shared by stages b–c: DNS + no service starts
rm -f "$ROOTFS/etc/resolv.conf"; cat /etc/resolv.conf > "$ROOTFS/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' > "$ROOTFS/usr/sbin/policy-rc.d"; chmod +x "$ROOTFS/usr/sbin/policy-rc.d"
mount_rootfs

# ================================================================ stage b
echo "=== [b] package manifest (packages.txt) ==="
if [ ! -f "$ROOTFS/.packages-done" ]; then
  if [ -f "$ROOTFS/etc/apt/sources.list.d/ubuntu.sources" ]; then
    sed -i 's/^Components:.*/Components: main restricted universe multiverse/' "$ROOTFS/etc/apt/sources.list.d/ubuntu.sources"
  fi
  run_in_rootfs apt-get update
  mapfile -t packages < <(grep -Ev '^(#.*|chatgpt|microsoft-edge-stable|[[:space:]]*)$' packages.txt)
  run_in_rootfs apt-get install -y --no-install-recommends -o APT::Keep-Downloaded-Packages=true "${packages[@]}"
  touch "$ROOTFS/.packages-done"
fi
DAK_MIN_VERSION="$(cat config/dak/min-version)"
DAK_INSTALLED="$(run_in_rootfs dpkg-query -W -f='${Version}' dak-desktop 2>/dev/null || true)"
if [ ! -f "$ROOTFS/.dak-done" ] || ! dpkg --compare-versions "$DAK_INSTALLED" ge "$DAK_MIN_VERSION"; then
  echo "=== [b2] DAK desktop + CLI (pinned signed APT archive) ==="
  DAK_FPR="D91EE13AB0F36C3C56484EAE9AF3359948F9CA5C"
  install -m 0644 config/dak/archive-public.asc "$ROOTFS/tmp/dak-archive-public.asc"
  mkdir -m 0700 -p "$ROOTFS/tmp/dak-gnupg"
  actual_fpr="$(run_in_rootfs gpg --homedir /tmp/dak-gnupg --batch --no-options --with-colons --show-keys /tmp/dak-archive-public.asc \
    | awk -F: '$1=="pub"{n++} $1=="fpr"&&!seen{print $10;seen=1} END{if(n!=1)exit 1}')"
  if [ "$actual_fpr" != "$DAK_FPR" ]; then
    rm -rf "$ROOTFS/tmp/dak-gnupg" "$ROOTFS/tmp/dak-archive-public.asc"
    echo "ERROR: DAK archive key fingerprint mismatch: $actual_fpr" >&2
    exit 1
  fi
  mkdir -p "$ROOTFS/usr/share/keyrings" "$ROOTFS/etc/apt/sources.list.d" "$ROOTFS/etc/apt/preferences.d"
  run_in_rootfs sh -c 'gpg --homedir /tmp/dak-gnupg --batch --no-options --dearmor < /tmp/dak-archive-public.asc > /usr/share/keyrings/dak-archive-keyring.gpg'
  chmod 644 "$ROOTFS/usr/share/keyrings/dak-archive-keyring.gpg"
  rm -rf "$ROOTFS/tmp/dak-gnupg" "$ROOTFS/tmp/dak-archive-public.asc"
  cat > "$ROOTFS/etc/apt/sources.list.d/dak-bootstrap.sources" <<'EOF'
Types: deb
URIs: https://dvkramer.github.io/DAK/apt
Suites: ./
Architectures: amd64
Signed-By: /usr/share/keyrings/dak-archive-keyring.gpg
EOF
  cat > "$ROOTFS/etc/apt/preferences.d/dak-bootstrap" <<'EOF'
Package: dak-desktop
Pin: origin "dvkramer.github.io"
Pin-Priority: 700

Package: *
Pin: origin "dvkramer.github.io"
Pin-Priority: -1
EOF
  run_in_rootfs apt-get update
  run_in_rootfs apt-get install -y --no-install-recommends -o APT::Keep-Downloaded-Packages=true dak-desktop
  rm -f "$ROOTFS/etc/apt/sources.list.d/dak-bootstrap.sources" "$ROOTFS/etc/apt/preferences.d/dak-bootstrap"
  DAK_INSTALLED="$(run_in_rootfs dpkg-query -W -f='${Version}' dak-desktop)"
  if ! dpkg --compare-versions "$DAK_INSTALLED" ge "$DAK_MIN_VERSION"; then
    echo "ERROR: DAK $DAK_INSTALLED is older than required $DAK_MIN_VERSION. Wait for signed archive publication." >&2
    exit 1
  fi
  touch "$ROOTFS/.dak-done"
fi

# ================================================================ stage c
echo "=== [c] Kramer OS overlay ==="
bash installer/stage.sh "$ROOTFS"
mkdir -p "$ROOTFS/usr/share/sddm/themes/breeze"
printf '[General]\nbackground=/usr/share/backgrounds/kramer-os.png\ntype=image\n' \
  > "$ROOTFS/usr/share/sddm/themes/breeze/theme.conf.user"
# Identity (/etc/os-release is a symlink to /usr/lib/os-release)
install -m 0644 config/os-release "$ROOTFS/usr/lib/os-release"
cat > "$ROOTFS/etc/lsb-release" <<'EOF'
DISTRIB_ID=KramerOS
DISTRIB_RELEASE=1.0
DISTRIB_CODENAME=kramer
DISTRIB_DESCRIPTION="Kramer OS 1.0"
EOF
echo "kramer-os" > "$ROOTFS/etc/hostname"
printf 'Kramer OS 1.0 \\n \\l\n' > "$ROOTFS/etc/issue"
cat > "$ROOTFS/etc/motd" <<'EOF'

  Kramer OS 1.0 — built on Ubuntu 26.04 LTS

EOF
# casper live user (created at boot; there is deliberately no kramer
# account baked into /etc/passwd)
cat > "$ROOTFS/etc/casper.conf" <<'EOF'
export USERNAME="kramer"
export USERFULLNAME="Kramer OS Live"
export HOST="kramer-os"
export BUILD_SYSTEM="KramerOS"
export FLAVOUR="Kramer OS"
EOF
# Artwork
install -D -m 0644 assets/wallpapers/kramer-os.png "$ROOTFS/usr/share/backgrounds/kramer-os.png"
install -D -m 0644 assets/wallpapers/kramer-midnight.png "$ROOTFS/usr/share/backgrounds/kramer-midnight.png"
install -D -m 0644 assets/wallpapers/kramer-obsidian.png "$ROOTFS/usr/share/backgrounds/kramer-obsidian.png"
install -D -m 0644 assets/wallpapers/kramer-horizon.png "$ROOTFS/usr/share/backgrounds/kramer-horizon.png"
install -D -m 0644 assets/logo.png "$ROOTFS/usr/share/pixmaps/kramer-logo.png"
install -D -m 0644 assets/logo-alpha.png "$ROOTFS/usr/share/pixmaps/kramer-logo-alpha.png"
install -D -m 0644 assets/kramer-start.png "$ROOTFS/usr/share/pixmaps/kramer-start.png"
install -D -m 0644 config/kcm-about-distrorc "$ROOTFS/etc/xdg/kcm-about-distrorc"
install -D -m 0644 config/fastfetch/config.jsonc "$ROOTFS/etc/xdg/fastfetch/config.jsonc"
install -D -m 0644 config/fastfetch/kramer-ascii.txt "$ROOTFS/usr/share/fastfetch/kramer-ascii.txt"
install -D -m 0644 assets/wallpapers/kramer-os.png "$ROOTFS/usr/share/pixmaps/kramer-boot.png"
rm -f "$ROOTFS"/usr/share/backgrounds/*.jpg || true
# Plymouth splash theme (standard Ubuntu two-step spinner + Kramer watermark)
rm -rf "$ROOTFS/usr/share/plymouth/themes/kramer"
cp -a "$ROOTFS/usr/share/plymouth/themes/spinner" "$ROOTFS/usr/share/plymouth/themes/kramer"
rm -f "$ROOTFS/usr/share/plymouth/themes/kramer/spinner.plymouth"
install -D -m 0644 plymouth/kramer/kramer.plymouth "$ROOTFS/usr/share/plymouth/themes/kramer/kramer.plymouth"
install -D -m 0644 plymouth/kramer/watermark.png "$ROOTFS/usr/share/plymouth/themes/kramer/watermark.png"
rm -f "$ROOTFS/usr/share/plymouth/themes/kramer"/animation-*.png "$ROOTFS/usr/share/plymouth/themes/kramer"/throbber-*.png
install -m 0644 plymouth/kramer/throbber-*.png "$ROOTFS/usr/share/plymouth/themes/kramer/"
for f in plymouth/kramer/throbber-*.png; do
    base="$(basename "$f")"
    install -m 0644 "$f" "$ROOTFS/usr/share/plymouth/themes/kramer/animation-${base#throbber-}"
done
run_in_rootfs update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth /usr/share/plymouth/themes/kramer/kramer.plymouth 200
run_in_rootfs update-alternatives --set default.plymouth /usr/share/plymouth/themes/kramer/kramer.plymouth
# GRUB theme (shared by Live ISO and installed disk)
rm -rf "$ROOTFS/boot/grub/themes/kramer"
mkdir -p "$ROOTFS/boot/grub/themes"
cp -r grub/kramer "$ROOTFS/boot/grub/themes/kramer"
run_in_rootfs grub-mkfont -s 18 -o /boot/grub/themes/kramer/font.pf2 /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf
run_in_rootfs grub-mkfont -s 14 -o /boot/grub/themes/kramer/font-sm.pf2 /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf
# KDE Plasma login splash theme (KSplash)
rm -rf "$ROOTFS/usr/share/plasma/look-and-feel/org.krameros.splash"
mkdir -p "$ROOTFS/usr/share/plasma/look-and-feel"
cp -r ksplash/org.krameros.splash "$ROOTFS/usr/share/plasma/look-and-feel/org.krameros.splash"
# Kramer Intelligence (MIT-licensed Electron runtime + app)
ELECTRON_ZIP="$CACHE/electron-${ELECTRON_VERSION}-linux-x64.zip"
dl "$ELECTRON_URL" "$ELECTRON_ZIP"
echo "$ELECTRON_SHA256  $ELECTRON_ZIP" | sha256sum -c -
rm -rf "$ROOTFS/opt/kramer-intelligence"
mkdir -p "$ROOTFS/opt/kramer-intelligence"
unzip -q -o "$ELECTRON_ZIP" -d "$ROOTFS/opt/kramer-intelligence"
chmod 755 "$ROOTFS/opt/kramer-intelligence"
[ ! -f "$ROOTFS/opt/kramer-intelligence/chrome-sandbox" ] || chmod 4755 "$ROOTFS/opt/kramer-intelligence/chrome-sandbox"
rm -f "$ROOTFS/opt/kramer-intelligence/resources/default_app.asar"
mkdir -p "$ROOTFS/opt/kramer-intelligence/resources/app"
install -m 0644 apps/kramer-intelligence/package.json apps/kramer-intelligence/main.js apps/kramer-intelligence/offline.html \
  "$ROOTFS/opt/kramer-intelligence/resources/app/"
install -D -m 0755 scripts/kramer-intelligence "$ROOTFS/usr/local/bin/kramer-intelligence"
install -D -m 0755 desktop/kramer-intelligence.desktop "$ROOTFS/etc/skel/Desktop/kramer-intelligence.desktop"
install -D -m 0644 desktop/kramer-intelligence.desktop "$ROOTFS/usr/share/applications/kramer-intelligence.desktop"
install -D -m 0755 scripts/kramer-setup-apps "$ROOTFS/usr/local/bin/kramer-setup-apps"
install -D -m 0755 scripts/kramer-setup-apps-worker "$ROOTFS/usr/local/bin/kramer-setup-apps-worker"
install -D -m 0755 scripts/kramer-apps-firstboot "$ROOTFS/usr/local/bin/kramer-apps-firstboot"
install -D -m 0644 config/com.krameros.setup.policy "$ROOTFS/usr/share/polkit-1/actions/com.krameros.setup.policy"
install -D -m 0755 desktop/kramer-setup-apps.desktop "$ROOTFS/etc/skel/Desktop/kramer-setup-apps.desktop"
install -D -m 0644 desktop/kramer-setup-apps.desktop "$ROOTFS/usr/share/applications/kramer-setup-apps.desktop"
install -D -m 0644 desktop/kramer-apps-firstboot.desktop "$ROOTFS/etc/xdg/autostart/kramer-apps-firstboot.desktop"
install -D -m 0644 applications/antigravity.desktop "$ROOTFS/usr/local/share/kramer/antigravity.desktop"
mkdir -p "$ROOTFS/etc/skel/.config" "$ROOTFS/etc/skel/.config/gtk-3.0"
printf '[KDE]\nLookAndFeelPackage=org.kde.breezedark.desktop\n' > "$ROOTFS/etc/skel/.config/kdeglobals"
cat > "$ROOTFS/etc/skel/.config/gtk-3.0/settings.ini" <<'EOF'
[Settings]
gtk-theme-name=Breeze-Dark
gtk-icon-theme-name=breeze-dark
gtk-application-prefer-dark-theme=true
EOF
cat > "$ROOTFS/etc/skel/.config/ksplashrc" <<'EOF'
[KSplash]
Engine=KSplashQML
Theme=org.krameros.splash
EOF
install -D -m 0644 config/kglobalshortcutsrc "$ROOTFS/etc/skel/.config/kglobalshortcutsrc"
install -D -m 0644 desktop/kramer-wallpaper.desktop "$ROOTFS/etc/xdg/autostart/kramer-wallpaper.desktop"
install -D -m 0755 scripts/kramer-desktop "$ROOTFS/usr/local/bin/kramer-desktop"
echo 'en_US.UTF-8 UTF-8' > "$ROOTFS/etc/locale.gen"
echo 'LANG=en_US.UTF-8' > "$ROOTFS/etc/default/locale"
run_in_rootfs locale-gen
run_in_rootfs getent group lpadmin || run_in_rootfs groupadd --system lpadmin
mkdir -p "$ROOTFS/etc/netplan" "$ROOTFS/etc/NetworkManager/conf.d"
printf '[main]\nplugins=keyfile\n' > "$ROOTFS/etc/NetworkManager/conf.d/90-kramer.conf"
printf 'network:\n  version: 2\n  renderer: NetworkManager\n' > "$ROOTFS/etc/netplan/01-network-manager-all.yaml"
chmod 600 "$ROOTFS/etc/netplan/01-network-manager-all.yaml"
mkdir -p "$ROOTFS/etc/apt/apt.conf.d"
cat > "$ROOTFS/etc/apt/apt.conf.d/52kramer-unattended-upgrades" <<EOF
// Ensure unattended-upgrades matches Ubuntu $SUITE even with Kramer OS branding in os-release.
Unattended-Upgrade::Allowed-Origins:: "Ubuntu:${SUITE}";
Unattended-Upgrade::Allowed-Origins:: "Ubuntu:${SUITE}-security";
Unattended-Upgrade::Allowed-Origins:: "Ubuntu:${SUITE}-updates";
Unattended-Upgrade::Allowed-Origins:: "UbuntuESMApps:${SUITE}-apps-security";
Unattended-Upgrade::Allowed-Origins:: "UbuntuESM:${SUITE}-infra-security";
EOF
run_in_rootfs systemctl enable NetworkManager.service sddm.service systemd-resolved.service unattended-upgrades.service
ln -sfn /lib/systemd/system/graphical.target "$ROOTFS/etc/systemd/system/default.target"
umount "$ROOTFS/var/cache/apt/archives" 2>/dev/null || true
run_in_rootfs apt-get clean
rm -rf "$ROOTFS"/var/lib/apt/lists/*
truncate -s0 "$ROOTFS/etc/machine-id"
ln -sfn /etc/machine-id "$ROOTFS/var/lib/dbus/machine-id"
rm -f "$ROOTFS/var/lib/systemd/random-seed"
# Undo chroot plumbing
rm -f "$ROOTFS/usr/sbin/policy-rc.d" "$ROOTFS/etc/resolv.conf"
ln -s ../run/systemd/resolve/stub-resolv.conf "$ROOTFS/etc/resolv.conf"

# ================================================================ stage e
echo "=== [e] EFI system partition image ==="
rm -rf "$ESP_DIR"; mkdir -p "$ESP_DIR/EFI/boot"
cp "$ROOTFS/usr/lib/shim/shimx64.efi.signed.latest" "$ESP_DIR/EFI/boot/bootx64.efi"
cp "$ROOTFS/usr/lib/grub/x86_64-efi-signed/gcdx64.efi.signed" "$ESP_DIR/EFI/boot/grubx64.efi"
cp "$ROOTFS/usr/lib/shim/mmx64.efi" "$ESP_DIR/EFI/boot/mmx64.efi"
cp config/find-media.cfg "$ESP_DIR/EFI/boot/grub.cfg"
rm -f "$ESP_IMG"
dd if=/dev/zero of="$ESP_IMG" bs=1M count="$ESP_SIZE_MB" status=none
mkfs.fat -F 12 -n "$ESP_LABEL" "$ESP_IMG"
mmd -i "$ESP_IMG" ::/EFI
mmd -i "$ESP_IMG" ::/EFI/boot
mcopy -i "$ESP_IMG" "$ESP_DIR"/EFI/boot/* ::/EFI/boot/

# ================================================================ stage f
echo "=== [f] ISO tree + squashfs + mastering ==="
mkdir -p "$ISO_DIR/casper" "$ISO_DIR/boot/grub/fonts" "$ISO_DIR/.disk" "$ISO_DIR/EFI/BOOT"
cp "$ESP_DIR"/EFI/boot/* "$ISO_DIR/EFI/BOOT/"
echo "Kramer OS 1.0 - amd64" > "$ISO_DIR/.disk/info"
touch "$ISO_DIR/.disk/kramer-os-1.0"
cp config/grub.cfg "$ISO_DIR/boot/grub/grub.cfg"
rm -rf "$ISO_DIR/boot/grub/themes/kramer"
mkdir -p "$ISO_DIR/boot/grub/themes"
cp -r "$ROOTFS/boot/grub/themes/kramer" "$ISO_DIR/boot/grub/themes/kramer"
cp "$ROOTFS/usr/share/grub/unicode.pf2" "$ISO_DIR/boot/grub/fonts/"
cp "$ROOTFS/usr/share/grub/unicode.pf2" "$ISO_DIR/boot/grub/"
rm -rf "$ISO_DIR/boot/grub/i386-pc"
cp -r "$ROOTFS/usr/lib/grub/i386-pc" "$ISO_DIR/boot/grub/i386-pc"
cp config/find-media.cfg "$ROOTFS/tmp/kramer-load.cfg"
run_in_rootfs grub-mkimage -O i386-pc -o /tmp/kramer-core.img -p /boot/grub -c /tmp/kramer-load.cfg \
  biosdisk iso9660 part_gpt part_msdos search search_fs_file normal configfile linux gzio all_video gfxterm png
cat "$ROOTFS/usr/lib/grub/i386-pc/cdboot.img" "$ROOTFS/tmp/kramer-core.img" > "$ISO_DIR/boot/grub/i386-pc/eltorito.img"
rm -f "$ROOTFS/tmp/kramer-load.cfg" "$ROOTFS/tmp/kramer-core.img"
umount_rootfs
OUTPUT="$OUT_ISO" bash ./build-fixed.sh --offline
