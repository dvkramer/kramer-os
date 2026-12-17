#!/bin/bash
# Rebuild kramer-os-1.0.fixed.iso from rootfs (xorriso recipe recovered from the
# 03:19 EST build's own El Torito as_mkisofs report; see STATUS-1.0-fixed.md).
set -e
cd /home/hatch/workspace/kramer-os
echo "[$(date)] mksquashfs start"
mksquashfs rootfs iso/casper/filesystem.squashfs -comp xz -noappend -wildcards -e ".extracted" "root/chroot-setup.sh"
echo "[$(date)] mksquashfs done"
ls -l iso/casper/filesystem.squashfs
echo "[$(date)] xorriso start"
xorriso -as mkisofs \
  -V 'KRAMER_OS' \
  --grub2-mbr --interval:local_fs:0s-15s:zero_mbrpt,zero_gpt:'kramer-os-1.0.fixed.iso' \
  --protective-msdos-label \
  -partition_cyl_align off \
  -partition_offset 16 \
  --mbr-force-bootable \
  -append_partition 2 28732ac11ff8d211ba4b00a0c93ec93b /home/hatch/workspace/kramer-os/esp-fat12.img \
  -appended_part_as_gpt \
  -iso_mbr_part_type a2a0d0ebe5b9334487c068b6b72699c7 \
  -c '/boot.catalog' \
  -b '/boot/grub/i386-pc/eltorito.img' \
  -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
  -eltorito-alt-boot \
  -e '--interval:appended_partition_2_start_APPEND_STARTs_size_16384d:all::' \
  -no-emul-boot -boot-load-size 16384 \
  -o kramer-os-1.0.fixed2.iso iso
echo "[$(date)] xorriso done"
ls -l kramer-os-1.0.fixed2.iso
xorriso -indev kramer-os-1.0.fixed2.iso -report_el_torito as_mkisofs 2>/dev/null || true
echo "BUILD-FIXED DONE"
