#!/bin/bash
# Fix the Plymouth splash with a proper script theme, then rebuild squashfs + ISO
set -e
W=~/workspace/kramer-os
ROOTFS=$W/rootfs
ISO_DIR=$W/iso
ASSETS=$W/assets
THEME=$ROOTFS/usr/share/plymouth/themes/kramer

rm -rf "$ROOTFS/usr/share/plymouth/themes/kramer-text" "$THEME"
mkdir -p "$THEME"
cp "$ASSETS/logo.png" "$THEME/logo.png"
cat > "$THEME/kramer.plymouth" <<'EOF'
[Plymouth Theme]
Name=Kramer
Description=Kramer OS boot splash
ModuleName=script

[script]
ImageDir=/usr/share/plymouth/themes/kramer
ScriptFile=/usr/share/plymouth/themes/kramer/kramer.script
EOF
cat > "$THEME/kramer.script" <<'EOF'
Window.SetBackgroundTopColor(0.10, 0.12, 0.18);
Window.SetBackgroundBottomColor(0.04, 0.05, 0.09);

logo.image = Image("logo.png");
logo.sprite = Sprite(logo.image);
logo.opacity_angle = 0;

fun refresh_callback ()
  {
    logo.opacity_angle += ((2 * 3.14) / 50) * 0.5;
    min_opacity = 0.55;
    opacity = (Math.Cos(logo.opacity_angle) + 1) / 2;
    opacity *= 1 - min_opacity;
    opacity += min_opacity;
    logo.sprite.SetX (Window.GetX() + Window.GetWidth()  / 2 - logo.image.GetWidth()  / 2);
    logo.sprite.SetY (Window.GetY() + Window.GetHeight() / 2 - logo.image.GetHeight() / 2);
    logo.sprite.SetOpacity (opacity);
  }

Plymouth.SetRefreshFunction (refresh_callback);
EOF

mount --bind /dev "$ROOTFS/dev" 2>/dev/null || true
mount --bind /dev/pts "$ROOTFS/dev/pts" 2>/dev/null || true
mount -t proc proc "$ROOTFS/proc" 2>/dev/null || true
mount -t sysfs sys "$ROOTFS/sys" 2>/dev/null || true
chroot "$ROOTFS" fakeroot update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth /usr/share/plymouth/themes/kramer/kramer.plymouth 200
chroot "$ROOTFS" fakeroot update-alternatives --set default.plymouth /usr/share/plymouth/themes/kramer/kramer.plymouth
chroot "$ROOTFS" fakeroot update-initramfs -u
umount "$ROOTFS/sys" "$ROOTFS/proc" "$ROOTFS/dev/pts" "$ROOTFS/dev" 2>/dev/null || true

echo "=== rebuilding squashfs ==="
rm -f "$ISO_DIR/casper/filesystem.squashfs"
mksquashfs "$ROOTFS" "$ISO_DIR/casper/filesystem.squashfs" -comp xz -noappend -wildcards -e ".extracted" "root/chroot-setup.sh"
echo "=== rebuilding ISO ==="
grub-mkrescue -o "$W/kramer-os-1.0.iso" "$ISO_DIR" -- -volid KRAMER_OS
ls -lh "$W/kramer-os-1.0.iso"
echo "SPLASH FIX COMPLETE"
