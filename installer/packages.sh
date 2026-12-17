#!/bin/bash
# Run through bash inside the build chroot, before creating filesystem.squashfs.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C DEBIAN_FRONTEND=noninteractive

packages=(
    calamares pkexec polkitd rsync squashfs-tools locales
    dosfstools gdisk parted util-linux mount fdisk e2fsprogs btrfs-progs
    xfsprogs f2fs-tools ntfs-3g cryptsetup-bin cryptsetup-initramfs
    passwd sudo systemd initramfs-tools sddm plasma-session-wayland
    grub2-common grub-pc-bin grub-efi-amd64-bin grub-efi-amd64-signed
    shim-signed efibootmgr mokutil
)

case ${1:-} in
    --install)
        apt-get update
        apt-get install -y --no-install-recommends --no-remove "${packages[@]}"
        apt-get clean
        ;;
    --offline) ;;
    *) echo "Expected --install or --offline inside the build chroot" >&2; exit 2 ;;
esac

# A hand-written dpkg status entry does not establish that a program works.
apt-get check
audit=$(dpkg --audit)
if [[ -n $audit ]]; then
    printf '%s\n' "$audit" >&2
    exit 1
fi
failed=0
for package in "${packages[@]}"; do
    if [[ $(dpkg-query -W -f='${db:Status-Status}' "$package") != installed ]]; then
        echo "Missing or unconfigured package: $package" >&2
        failed=1
    fi
done

tools=(
    calamares pkexec rsync unsquashfs mount umount findmnt lsblk blkid
    mkfs.vfat mkfs.ext4 mkfs.btrfs mkfs.xfs mkfs.f2fs mkfs.ntfs
    sgdisk sfdisk parted partprobe cryptsetup mkswap swapon chattr
    locale-gen localedef systemd-machine-id-setup getent groupadd useradd
    usermod userdel chown chmod passwd sudo sddm startplasma-wayland update-initramfs
    grub-install grub-mkconfig grub-probe efibootmgr mokutil
)
for tool in "${tools[@]}"; do
    if ! command -v "$tool" >/dev/null; then
        echo "Missing installer command: $tool" >&2
        failed=1
    fi
done
for group in adm sudo; do
    if ! getent group "$group" >/dev/null; then
        echo "Missing required group: $group" >&2
        failed=1
    fi
done
# lpadmin is optional. Calamares creates it as a system group when absent.
for file in /usr/lib/grub/{i386-pc,x86_64-efi}/modinfo.sh; do
    if [[ ! -s $file ]]; then
        echo "Missing GRUB platform file: $file" >&2
        failed=1
    fi
done
if [[ ! -u /usr/bin/pkexec ]]; then
    echo "pkexec must have its setuid bit" >&2
    failed=1
fi
(( failed == 0 ))

# Exercise the loaders and runtime dependencies without touching a disk.
rsync --version >/dev/null
mkfs.vfat --help >/dev/null
sgdisk --version
cryptsetup --version
locale-gen --keep-existing
grub-install --version
grub-mkconfig --version
echo "Installer package and command checks passed."
