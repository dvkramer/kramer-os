#!/bin/bash
# Kramer OS 1.0 — repack-only fast path.
#
# Re-masters kramer-os-1.0.iso from an EXISTING ./rootfs, ./iso tree and
# ./esp-fat12.img (all produced by ./build.sh) after you have tweaked the
# rootfs by hand. It refreshes the squashfs, the package manifest and the
# filesystem size, then runs the same two-pass xorriso mastering as
# build.sh stage (f). All paths are relative to this script's directory.
#
# For a from-scratch build use ./build.sh instead.
#
# Usage:  sudo ./build-fixed.sh
set -euo pipefail

cd "$(dirname "$0")"
BUILD_DIR="$PWD"
ROOTFS="$BUILD_DIR/rootfs"
ISO_DIR="$BUILD_DIR/iso"
ESP_IMG="$BUILD_DIR/esp-fat12.img"
OUT_ISO="$BUILD_DIR/kramer-os-1.0.iso"
PASS1_ISO="$BUILD_DIR/.pass1.iso"
ESP_GUID="28732ac11ff8d211ba4b00a0c93ec93b"

[ "$(id -u)" -eq 0 ] || { echo "ERROR: build-fixed.sh must run as root (sudo ./build-fixed.sh)" >&2; exit 1; }
for tool in mksquashfs xorriso; do
  command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: missing host tool '$tool'" >&2; exit 1; }
done
[ -d "$ROOTFS" ] || { echo "ERROR: no ./rootfs — run ./build.sh first" >&2; exit 1; }
[ -f "$ESP_IMG" ] || { echo "ERROR: no ./esp-fat12.img — run ./build.sh first" >&2; exit 1; }
[ -f "$ISO_DIR/casper/vmlinuz" ] && [ -f "$ISO_DIR/boot/grub/i386-pc/eltorito.img" ] \
  || { echo "ERROR: ./iso tree is incomplete — run ./build.sh first" >&2; exit 1; }

echo "[$(date)] manifest + size refresh"
chroot "$ROOTFS" dpkg-query -W --showformat='${Package} ${Version}\n' > "$ISO_DIR/casper/filesystem.manifest"
cp "$ISO_DIR/casper/filesystem.manifest" "$ISO_DIR/casper/filesystem.manifest-desktop"
du -sx --block-size=1 "$ROOTFS" | cut -f1 > "$ISO_DIR/casper/filesystem.size"
cp "$ESP_IMG" "$ISO_DIR/boot/grub/efi.img"

echo "[$(date)] mksquashfs start"
mksquashfs "$ROOTFS" "$ISO_DIR/casper/filesystem.squashfs" -comp xz -noappend -wildcards \
  -e ".extracted" ".packages-done" "root/chroot-setup.sh"
echo "[$(date)] mksquashfs done"
ls -l "$ISO_DIR/casper/filesystem.squashfs"

# Two-pass mastering, identical to build.sh stage (f): pass 1 lays out the
# ISO9660 part with GRUB's boot_hybrid.img as MBR image; pass 2 uses pass 1
# as the MBR donor, appends the ESP as GPT partition 2, and points the
# UEFI El Torito entry at the appended partition.
ESP_BLOCKS=$(( $(stat -c%s "$ESP_IMG") / 512 ))
echo "[$(date)] xorriso pass 1"
xorriso -as mkisofs \
  -V 'KRAMER_OS' \
  --grub2-mbr "$ROOTFS/usr/lib/grub/i386-pc/boot_hybrid.img" \
  --protective-msdos-label \
  -partition_cyl_align off \
  -partition_offset 16 \
  --mbr-force-bootable \
  -iso_mbr_part_type a2a0d0ebe5b9334487c068b6b72699c7 \
  -c '/boot.catalog' \
  -b '/boot/grub/i386-pc/eltorito.img' \
  -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
  -o "$PASS1_ISO" "$ISO_DIR"
APPEND_START=$(( $(stat -c%s "$PASS1_ISO") / 2048 ))
echo "[$(date)] xorriso pass 2 (ESP starts at sector $APPEND_START)"
xorriso -as mkisofs \
  -V 'KRAMER_OS' \
  --grub2-mbr --interval:local_fs:0s-15s:zero_mbrpt,zero_gpt:"$PASS1_ISO" \
  --protective-msdos-label \
  -partition_cyl_align off \
  -partition_offset 16 \
  --mbr-force-bootable \
  -append_partition 2 "$ESP_GUID" "$ESP_IMG" \
  -appended_part_as_gpt \
  -iso_mbr_part_type a2a0d0ebe5b9334487c068b6b72699c7 \
  -c '/boot.catalog' \
  -b '/boot/grub/i386-pc/eltorito.img' \
  -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
  -eltorito-alt-boot \
  -e "--interval:appended_partition_2_start_${APPEND_START}s_size_${ESP_BLOCKS}d:all::" \
  -no-emul-boot -boot-load-size 16384 \
  -o "$OUT_ISO" "$ISO_DIR"
rm -f "$PASS1_ISO"
echo "[$(date)] xorriso done"
ls -l "$OUT_ISO"
sha256sum "$OUT_ISO"
xorriso -indev "$OUT_ISO" -report_el_torito as_mkisofs 2>/dev/null || true
echo "BUILD-FIXED DONE"
