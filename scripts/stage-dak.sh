#!/usr/bin/env bash
# Install DAK from its signed repository into a mounted Kramer OS rootfs.
set -euo pipefail
[[ $# == 1 && $(id -u) == 0 ]] || { echo "usage: sudo bash scripts/stage-dak.sh ROOTFS" >&2; exit 2; }
root=$(realpath "$1")
repo=$(cd "$(dirname "$0")/.." && pwd)
[[ ! "$root" -ef / && -d "$root/etc" && -x "$root/usr/bin/apt-get" ]] || { echo "Invalid Ubuntu rootfs: $root" >&2; exit 1; }
key="$repo/config/dak-archive-keyring.asc"
pin="$repo/config/dak-archive-fingerprint"
[[ -s "$key" && -s "$pin" ]] || {
  echo "DAK trust anchor not provisioned. Run scripts/bootstrap-dak-apt.sh once, then use the updated integration branch." >&2
  exit 1
}
expected=$(tr -d '[:space:]' < "$pin")
[[ $expected =~ ^[A-F0-9]{40}$ ]] || { echo "Invalid DAK signing fingerprint" >&2; exit 1; }

# Verify the committed public key inside the target (gpg is in packages.txt).
# Never bootstrap trust by downloading a key from the repository we will trust.
tmp=$(mktemp "$root/tmp/dak-key.XXXXXXXX.asc")
trap 'rm -f "$tmp"' EXIT
install -m644 "$key" "$tmp"
actual=$(chroot "$root" gpg --batch --no-options --with-colons --show-keys "${tmp#"$root"}" |
  awk -F: '$1=="pub"{n++} $1=="fpr"&&!seen{print $10;seen=1} END{if(n!=1)exit 1}')
[[ $actual == "$expected" ]] || { echo "DAK archive key fingerprint mismatch" >&2; exit 1; }

install -Dm644 "$key" "$root/usr/share/keyrings/dak-archive-keyring.asc"
install -Dm644 "$repo/config/dak.sources" "$root/etc/apt/sources.list.d/dak.sources"
install -Dm644 "$repo/config/dak.preferences" "$root/etc/apt/preferences.d/dak"
install -Dm644 "$repo/config/53kramer-dak-updates" "$root/etc/apt/apt.conf.d/53kramer-dak-updates"

# APT checks the signed Release index and each package's hash. Fail closed
# if the release channel is unavailable; do not produce an ISO without DAK.
chroot "$root" apt-get update -o APT::Update::Error-Mode=any
chroot "$root" apt-get install -y --no-install-recommends --no-remove dak-desktop mesa-vulkan-drivers
[[ -x "$root/usr/bin/dak" && -x "$root/usr/bin/dak-desktop" ]]
[[ -f "$root/usr/share/applications/ai.dak.desktop.desktop" ]]
chroot "$root" dpkg-query -W dak-desktop
chroot "$root" systemctl enable unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer
