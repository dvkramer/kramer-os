#!/bin/bash
# Rebuild the BIOS + UEFI ISO from the existing Kramer OS staging tree.
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:---install}
if (( $# > 1 )) || [[ "$mode" != --install && "$mode" != --offline ]]; then
    echo "Usage: sudo ./build-fixed.sh [--install|--offline]" >&2
    exit 2
fi
root=$(realpath -e "${ROOTFS:-rootfs}")
iso=$(realpath -e "${ISO_DIR:-iso}")
esp=${ESP_IMAGE:-esp-fat12.img}
output=${OUTPUT:-kramer-os-1.0.fixed2.iso}
mbr=${GRUB_MBR:-$root/usr/lib/grub/i386-pc/boot_hybrid.img}

[[ $EUID == 0 ]] || { echo "Run on a privileged Linux build host" >&2; exit 1; }
for cmd in chroot mksquashfs xorriso findmnt unshare; do
    command -v "$cmd" >/dev/null || { echo "Missing build tool: $cmd" >&2; exit 1; }
done
[[ ! "$root" -ef / && ! "$iso" -ef / && "$iso/" != "$root/"* && "$root/" != "$iso/"* ]] || {
    echo "Use separate rootfs and ISO trees outside the host root" >&2
    exit 1
}
for file in "$root/var/lib/dpkg/status" "$iso/boot/grub/i386-pc/eltorito.img" \
            "$iso/boot/grub/grub.cfg" "$esp"; do
    [[ -s $file ]] || { echo "Missing build input: $file" >&2; exit 1; }
done
mounts=$(findmnt --list --noheadings --output TARGET)
while IFS= read -r target; do
    [[ $target != "$root/"* ]] || { echo "Unmount $target before building" >&2; exit 1; }
done <<< "$mounts"

if [[ $mode == --install ]]; then
    unshare --mount --propagation private bash installer/prepare.sh "$root"
else
    # Repacking an already prepared tree checks dependencies without downloading packages.
    unshare --mount --propagation private bash -eu -c '
        mount -t proc proc "$1/proc"
        mount --rbind /dev "$1/dev"
        chroot "$1" /bin/bash -c "$(cat installer/packages.sh)" installer --offline
    ' _ "$root"
fi
# Offline repacking must not silently strip the default DAK app or its update channel.
[[ -x "$root/usr/bin/dak" && -x "$root/usr/bin/dak-desktop" && \
   -s "$root/etc/apt/sources.list.d/dak.sources" && \
   -s "$root/usr/share/keyrings/dak-archive-keyring.asc" ]] || {
    echo "DAK is not installed in this staged filesystem. Run build-fixed.sh --install with the signed release channel available." >&2
    exit 1
}
bash installer/stage.sh "$root"
[[ -s "$mbr" ]] || { echo "Missing GRUB hybrid MBR: $mbr" >&2; exit 1; }

# Casper needs overlay loaded before it looks for a writable live filesystem.
# Recreate the boot pair after any package changes, even for an offline repack.
install -D -m 0755 initramfs/casper "$root/usr/share/initramfs-tools/scripts/casper"
modules=$root/etc/initramfs-tools/modules
grep -qxF overlay "$modules" || printf '\noverlay\n' >> "$modules"
kernel=$(find "$root/boot" -maxdepth 1 -type f -name 'vmlinuz-*-generic' -printf '%f\n' | sort -V | tail -1)
[[ -n $kernel ]] || { echo 'Missing generic Linux kernel' >&2; exit 1; }
version=${kernel#vmlinuz-}
unshare --mount --propagation private bash -eu -c '
    mount -t proc proc "$1/proc"
    mount --rbind /dev "$1/dev"
    mount -t tmpfs tmpfs "$1/run"
    chroot "$1" update-initramfs -c -t -k "$2"
' _ "$root" "$version"
install -D -m 0644 "$root/boot/$kernel" "$iso/casper/vmlinuz"
install -D -m 0644 "$root/boot/initrd.img-$version" "$iso/casper/initrd"

# Keep the live image metadata in sync with the packages actually installed.
chroot "$root" dpkg-query -W -f='${Package} ${Version}\n' > "$iso/casper/filesystem.manifest"
cp "$iso/casper/filesystem.manifest" "$iso/casper/filesystem.manifest-desktop"
du -sx --block-size=1 "$root" | cut -f1 > "$iso/casper/filesystem.size"
mksquashfs "$root" "$iso/casper/filesystem.squashfs" -comp zstd -Xcompression-level 10 -b 1M -noappend \
    -wildcards -e ".extracted" ".packages-done" "tmp/fake.db" ".bootstrapped" "root/chroot-setup.sh"

# Let xorriso resolve the new partition offset after the SquashFS size changes.
tmp=$(mktemp -d -- "$(dirname "$output")/.kramer-iso.XXXXXXXX")
trap 'rm -f "$tmp/image.iso"; rmdir "$tmp"' EXIT
xorriso -as mkisofs \
    -V KRAMER_OS --grub2-mbr "$mbr" \
    --protective-msdos-label -partition_cyl_align off -partition_offset 16 --mbr-force-bootable \
    -append_partition 2 28732ac11ff8d211ba4b00a0c93ec93b "$esp" -appended_part_as_gpt \
    -iso_mbr_part_type a2a0d0ebe5b9334487c068b6b72699c7 \
    -c /boot.catalog -b /boot/grub/i386-pc/eltorito.img \
    -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
    -eltorito-alt-boot -e --interval:appended_partition_2:all:: -no-emul-boot \
    -o "$tmp/image.iso" "$iso"
report=$(xorriso -indev "$tmp/image.iso" -report_el_torito plain)
printf '%s\n' "$report"
for platform in BIOS UEFI; do
    grep -Eq "El Torito boot img.*[[:space:]]$platform[[:space:]]+y" <<< "$report" || {
        echo "Missing bootable $platform catalog entry" >&2
        exit 1
    }
done
mv -fT "$tmp/image.iso" "$output"
sha256sum "$output"
