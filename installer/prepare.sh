#!/bin/bash
# Invoked by build-fixed.sh in a private mount namespace. Mounts disappear
# when this process exits, including on a failed package installation.
set -euo pipefail
root=$(realpath -e "${1:?missing rootfs}")
[[ ! "$root" -ef / && -f "$root/var/lib/dpkg/status" ]] || exit 1
cd "$(dirname "$0")/.."

for dir in dev proc sys run; do
    [[ ! -L "$root/$dir" ]] || { echo "Refusing symlink $root/$dir" >&2; exit 1; }
    mkdir -p "$root/$dir"
done
# Only expose the special devices needed by package scripts, never host disks.
mount -t tmpfs tmpfs "$root/dev"
for device in null full zero random urandom tty; do
    touch "$root/dev/$device"
    mount --bind "/dev/$device" "$root/dev/$device"
done
mkdir -p "$root/dev/pts" "$root/dev/shm"
mount -t devpts -o newinstance,ptmxmode=0666,mode=0620,gid=5 devpts "$root/dev/pts"
ln -s pts/ptmx "$root/dev/ptmx"
ln -s /proc/self/fd "$root/dev/fd"
mount -t proc proc "$root/proc"
mount -t sysfs -o ro sysfs "$root/sys"
mount -t tmpfs tmpfs "$root/run"

# The target's resolver is often a symlink to a running systemd-resolved.
# Restore both original files even if APT fails.
backup=$(mktemp -d "$root/etc/.installer.XXXXXXXX")
restore() {
    for path in etc/resolv.conf usr/sbin/policy-rc.d; do
        name=${path##*/}
        if [[ -e "$backup/$name" || -L "$backup/$name" ]]; then
            mv -fT "$backup/$name" "$root/$path"
        elif [[ -e "$backup/$name.absent" ]]; then
            rm -f "$root/$path" "$backup/$name.absent"
        fi
    done
    rmdir "$backup"
}
trap restore EXIT
for path in etc/resolv.conf usr/sbin/policy-rc.d; do
    if [[ -e "$root/$path" || -L "$root/$path" ]]; then
        mv "$root/$path" "$backup/"
    else
        touch "$backup/${path##*/}.absent"
    fi
done
install -m 0644 /etc/resolv.conf "$root/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' > "$root/usr/sbin/policy-rc.d"
chmod 0755 "$root/usr/sbin/policy-rc.d"
chroot "$root" /bin/bash -c "$(cat installer/packages.sh)" installer --install
# Install DAK while the target still has DNS and package-script plumbing.
bash scripts/stage-dak.sh "$root"
