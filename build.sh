#!/bin/bash
# Kramer OS 1.0 — self-contained, from-scratch build.
#
# Starts from downloadable inputs only (Ubuntu base tarball + the package
# archive + three vendor downloads) and produces kramer-os-1.0.iso in this
# directory. Nothing outside this repository is required: the package
# manifest (packages.txt), the Calamares configuration, branding, Plymouth
# theme, desktop files and the patched casper script all live in this repo
# and are copied into the image by the overlay stage below.
#
# Requirements (normal Linux host, root, e.g. a GitHub Actions ubuntu runner):
#   apt packages: curl ca-certificates squashfs-tools xorriso grub-common
#                 mtools dosfstools dpkg-dev
#   ~15 GB free disk, network access to cdimage.ubuntu.com,
#   archive.ubuntu.com, packages.microsoft.com, persistent.oaistatic.com
#   and storage.googleapis.com.
#
# Usage:  sudo ./build.sh
# Stages are marked with a marker file (rootfs/.extracted) and cached
# downloads (.cache/), so re-running resumes instead of starting over.
# Set CLEAN=1 to wipe rootfs/, iso/, esp/ and the cache first.
#
# Pinned inputs (versions reproduced from the reference build of
# 2026-12-17; see packages.txt header and BUILD-LOG.md):
#   Ubuntu base 26.10 (stonking) tarball, sha256-checked below
#   Microsoft Edge 159.0.4402.55-1 (.deb, version-checked; newer accepted with warning)
#   ChatGPT (.deb from OpenAI's "latest" URL; reference version 26.1212.42035, newer accepted with warning)
#   Google Antigravity 2.41.2 (tarball, sha256-checked; newer accepted with warning)
set -euo pipefail

# ---------------------------------------------------------------- pins
SUITE=stonking
BASE_URL="https://cdimage.ubuntu.com/ubuntu-base/releases/26.10/release/ubuntu-base-26.10-base-amd64.tar.gz"
BASE_SHA256="ff50c868fa972e956b6406d7efc6e3e47746247f5b301a7c29465e609788c3fc"

EDGE_VERSION="159.0.4402.55-1"
EDGE_SHA256="8795ce60b8125b5d9c8d8a9a2e87553f9fee923de8231ff2eacba2f423f214bb"
EDGE_URL="https://packages.microsoft.com/repos/edge/pool/main/m/microsoft-edge-stable/microsoft-edge-stable_${EDGE_VERSION}_amd64.deb"

CHATGPT_VERSION="26.1212.42035"
# OpenAI publishes the ChatGPT Linux preview only at a moving "latest" URL.
# If OpenAI ships a newer build, warn and continue with the downloaded .deb.
CHATGPT_SHA256="fd244a5d0ca4da1b451b78ef310871e44960d15e5c05b4ba12a6adfc081c964f"
CHATGPT_URL="https://persistent.oaistatic.com/codex-app-prod/linux/deb/latest/chatgpt_amd64.deb"

ANTIGRAVITY_VERSION="2.41.2"
ANTIGRAVITY_SHA256="bc92064975789aae9fed305cc466351fc94b77a037eab8d7fd87d1111d75dd8e"
ANTIGRAVITY_TARBALL="${ANTIGRAVITY_TARBALL:-}"
ANTIGRAVITY_URL="${ANTIGRAVITY_URL:-https://storage.googleapis.com/antigravity-public/antigravity-hub/2.41.2-6477684595884032/linux-x64/Antigravity.tar.gz}"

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

for tool in curl tar sha256sum dpkg-deb mksquashfs xorriso mkfs.fat mmd mcopy unshare findmnt; do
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
dl "$BASE_URL" "$CACHE/ubuntu-base.tar.gz"
echo "$BASE_SHA256  $CACHE/ubuntu-base.tar.gz" | sha256sum -c -
if [ ! -f "$ROOTFS/.extracted" ]; then
  rm -rf "$ROOTFS"; mkdir -p "$ROOTFS"
  tar -xzf "$CACHE/ubuntu-base.tar.gz" -C "$ROOTFS"
  touch "$ROOTFS/.extracted"
fi

# chroot plumbing shared by stages b–d: DNS + no service starts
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
  mapfile -t packages < <(grep -Ev '^(#.*|chatgpt|microsoft-edge-stable|)$' packages.txt)
  run_in_rootfs apt-get install -y --no-install-recommends -o APT::Keep-Downloaded-Packages=true "${packages[@]}"
  touch "$ROOTFS/.packages-done"
fi

# ================================================================ stage c
echo "=== [c] vendor apps ==="
install_deb() { # install_deb LOCALFILE EXPECTED_PKG EXPECTED_VERSION
  local deb="$1" pkg="$2" ver="$3" base
  base="$(basename "$deb")"
  local got; got="$(dpkg-deb -f "$deb" Version)"
  [ "$got" = "$ver" ] || echo "WARNING: $pkg version is $got, reference build used $ver — accepting and continuing." >&2
  cp "$deb" "$ROOTFS/tmp/$base"
  run_in_rootfs apt-get install -y --no-install-recommends --no-remove "/tmp/$base"
  rm -f "$ROOTFS/tmp/$base"
  run_in_rootfs dpkg-query -W -f='${Status}\n' "$pkg" | grep -q "install ok installed" \
    || { echo "ERROR: $pkg did not install" >&2; exit 1; }
}

warn_sha256() { # warn_sha256 EXPECTED_SHA256 FILE LABEL
  local expected="$1" file="$2" label="$3"
  [ -n "$expected" ] || return 0
  if ! echo "$expected  $file" | sha256sum -c - >/dev/null 2>&1; then
    echo "WARNING: $label sha256 is $(sha256sum "$file" | awk '{print $1}'), reference was $expected — continuing." >&2
  fi
}

# --- Microsoft Edge (pinned .deb; its postinst registers the Edge apt repo)
dl "$EDGE_URL" "$CACHE/microsoft-edge-stable_${EDGE_VERSION}_amd64.deb"
warn_sha256 "$EDGE_SHA256" "$CACHE/microsoft-edge-stable_${EDGE_VERSION}_amd64.deb" "Microsoft Edge"
install_deb "$CACHE/microsoft-edge-stable_${EDGE_VERSION}_amd64.deb" microsoft-edge-stable "$EDGE_VERSION"

# --- ChatGPT (official OpenAI Linux preview .deb; its postinst embeds the
# signing key and writes the keyring + apt sources + /etc/default/chatgpt
# itself, so a plain dpkg -i reproduces all of them)
rm -f "$CACHE/chatgpt_amd64.deb"   # "latest" URL: never reuse a stale cache
dl "$CHATGPT_URL" "$CACHE/chatgpt_amd64.deb"
warn_sha256 "$CHATGPT_SHA256" "$CACHE/chatgpt_amd64.deb" "ChatGPT"
install_deb "$CACHE/chatgpt_amd64.deb" chatgpt "$CHATGPT_VERSION"
for f in usr/share/keyrings/chatgpt-archive-keyring.gpg \
         etc/apt/sources.list.d/chatgpt.sources \
         var/lib/chatgpt/repository.sources; do
  [ -f "$ROOTFS/$f" ] || { echo "ERROR: ChatGPT postinst did not create $f" >&2; exit 1; }
done
grep -q 'repo_add_once="false"' "$ROOTFS/etc/default/chatgpt" \
  || { echo "ERROR: /etc/default/chatgpt does not hold repo_add_once=\"false\"" >&2; exit 1; }

# --- Google Antigravity (vendor tarball -> /opt/antigravity)
AG_TGZ=""
if [ -n "$ANTIGRAVITY_TARBALL" ]; then
  AG_TGZ="$ANTIGRAVITY_TARBALL"
else
  if [ -z "$ANTIGRAVITY_URL" ]; then
    echo "  resolving Antigravity tarball URL from https://antigravity.google/download"
    ANTIGRAVITY_URL="$(curl -fsSL --compressed --retry 3 "https://antigravity.google/download" \
      | grep -oE 'https://storage\.googleapis\.com/antigravity-public/antigravity-hub/[^"<> ]+/linux-x64/Antigravity\.tar\.gz' \
      | sort -u | head -n1 || true)"
    [ -n "$ANTIGRAVITY_URL" ] || { echo "ERROR: could not resolve an Antigravity tarball URL; set ANTIGRAVITY_URL or ANTIGRAVITY_TARBALL" >&2; exit 1; }
  fi
  AG_TGZ="$CACHE/antigravity.tar.gz"
  dl "$ANTIGRAVITY_URL" "$AG_TGZ"
fi
warn_sha256 "$ANTIGRAVITY_SHA256" "$AG_TGZ" "Antigravity"
rm -rf "$ROOTFS/opt/antigravity" "$ROOTFS/opt/Antigravity-x64"
tar --no-same-owner -xzf "$AG_TGZ" -C "$ROOTFS/opt"
mv "$ROOTFS/opt/Antigravity-x64" "$ROOTFS/opt/antigravity"
chmod 755 "$ROOTFS/opt/antigravity"
[ ! -f "$ROOTFS/opt/antigravity/chrome-sandbox" ] || chmod 4755 "$ROOTFS/opt/antigravity/chrome-sandbox"
ln -sfn /opt/antigravity/antigravity "$ROOTFS/usr/bin/antigravity"
install -m 0644 applications/antigravity.desktop "$ROOTFS/usr/share/applications/antigravity.desktop"
install -D -m 0644 assets/antigravity.png "$ROOTFS/usr/share/icons/hicolor/256x256/apps/antigravity.png"

# ================================================================ stage d
echo "=== [d] Kramer OS overlay ==="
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

  Kramer OS 1.0 — built on Ubuntu 26.10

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
install -D -m 0644 assets/wallpaper.png "$ROOTFS/usr/share/backgrounds/kramer-os.png"
install -D -m 0644 assets/logo.png "$ROOTFS/usr/share/pixmaps/kramer-logo.png"
install -D -m 0644 assets/wallpaper.png "$ROOTFS/usr/share/pixmaps/kramer-boot.png"
rm -f "$ROOTFS"/usr/share/backgrounds/*.jpg || true
# Plymouth splash theme (script theme: wallpaper background + pulsing logo)
rm -rf "$ROOTFS/usr/share/plymouth/themes/kramer"
cp -r plymouth/kramer "$ROOTFS/usr/share/plymouth/themes/kramer"
run_in_rootfs update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth /usr/share/plymouth/themes/kramer/kramer.plymouth 200
run_in_rootfs update-alternatives --set default.plymouth /usr/share/plymouth/themes/kramer/kramer.plymouth
install -D -m 0644 assets/logo.png "$ROOTFS/usr/share/pixmaps/kramer-intel.png"
install -D -m 0755 desktop/kramer-intelligence.desktop "$ROOTFS/etc/skel/Desktop/kramer-intelligence.desktop"
install -D -m 0644 desktop/kramer-intelligence.desktop "$ROOTFS/usr/share/applications/kramer-intelligence.desktop"
install -D -m 0755 "$ROOTFS/usr/share/applications/microsoft-edge.desktop" "$ROOTFS/etc/skel/Desktop/microsoft-edge.desktop"
install -D -m 0644 "desktop/About Kramer OS.txt" "$ROOTFS/etc/skel/Desktop/About Kramer OS.txt"
mkdir -p "$ROOTFS/etc/skel/.config"
printf '[KDE]\nLookAndFeelPackage=org.kde.breezedark.desktop\n' > "$ROOTFS/etc/skel/.config/kdeglobals"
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
run_in_rootfs systemctl enable NetworkManager.service sddm.service systemd-resolved.service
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
cp assets/wallpaper.png "$ISO_DIR/boot/grub/kramer-bg.png"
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
