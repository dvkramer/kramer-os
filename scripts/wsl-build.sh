#!/bin/bash
# Sync repo to ~/kramerOS on WSL ext4, build kramer-os-1.0.iso, copy ISO back,
# and clean up disposable build trees while preserving .cache/.
set -euo pipefail

SRC="${1:?missing Windows repo path}"
SRC="${SRC%/}"
CLEAN_FLAG="${2:-0}"
WORK="$HOME/kramerOS"

echo "=== Syncing $SRC -> $WORK ==="
mkdir -p "$WORK"
tar -C "$SRC" \
  --exclude=.git \
  --exclude=rootfs \
  --exclude=iso \
  --exclude=esp \
  --exclude=.cache \
  --exclude='*.iso' \
  -cf - . | tar -C "$WORK" -xf -

cd "$WORK"
chmod +x build.sh build-fixed.sh scripts/kramer-desktop scripts/wsl-build.sh installer/*.sh initramfs/casper

missing=0
for tool in curl tar sha256sum dpkg-deb mksquashfs xorriso mkfs.fat mmd mcopy unshare findmnt; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    missing=1
    break
  fi
done
if [ "$missing" = "1" ]; then
  echo "=== Installing build prerequisites ==="
  sudo apt-get update
  sudo apt-get install -y curl ca-certificates squashfs-tools xorriso mtools dosfstools util-linux dpkg-dev
fi

echo "=== Building Kramer OS ISO (CLEAN=$CLEAN_FLAG) ==="
sudo CLEAN="$CLEAN_FLAG" ./build.sh

echo "=== Copying ISO back to $SRC ==="
cp -f "$WORK/kramer-os-1.0.iso" "$SRC/kramer-os-1.0.iso"
sha256sum "$SRC/kramer-os-1.0.iso" > "$SRC/kramer-os-1.0.iso.sha256"

echo "=== Cleaning intermediate build directories (keeping .cache) ==="
sudo rm -rf "$WORK/rootfs" "$WORK/iso" "$WORK/esp" "$WORK/esp-fat12.img"

echo "=== Done: $SRC/kramer-os-1.0.iso ==="
cat "$SRC/kramer-os-1.0.iso.sha256"
