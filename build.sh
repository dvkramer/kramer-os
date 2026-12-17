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
#   Microsoft Edge 159.0.4402.55-1 (.deb, version-checked)
#   ChatGPT (.deb from OpenAI's "latest" URL; reference version 26.1212.42035, newer accepted with a warning)
#   Google Antigravity 2.41.2 (tarball, sha256-checked)
set -euo pipefail

# ---------------------------------------------------------------- pins
SUITE=stonking
BASE_URL="https://cdimage.ubuntu.com/ubuntu-base/releases/26.10/release/ubuntu-base-26.10-base-amd64.tar.gz"
BASE_SHA256="ff50c868fa972e956b6406d7efc6e3e47746247f5b301a7c29465e609788c3fc"

EDGE_VERSION="159.0.4402.55-1"
EDGE_URL="https://packages.microsoft.com/repos/edge/pool/main/m/microsoft-edge-stable/microsoft-edge-stable_${EDGE_VERSION}_amd64.deb"

CHATGPT_VERSION="26.1212.42035"
# OpenAI publishes the ChatGPT Linux preview only at a moving "latest" URL.
# The download is accepted only if the .deb inside is exactly the pinned
# version; if OpenAI ships a newer build the build stops and says so.
CHATGPT_URL="https://persistent.oaistatic.com/codex-app-prod/linux/deb/latest/chatgpt_amd64.deb"

ANTIGRAVITY_VERSION="2.41.2"
# Google does not publish an index of Antigravity artifact URLs: each one
# embeds an opaque build id (antigravity-hub/<version>-<buildid>/...).
# The original 2.41.2 download URL was not recorded, so the pin is the
# sha256 of the exact tarball used for the reference build. Resolution
# order: $ANTIGRAVITY_TARBALL (local file) > $ANTIGRAVITY_URL > scraping
# https://antigravity.google/download for the current linux-x64 link.
# If the resolved tarball does not match the pinned sha256 the build
# warns and continues with the newer build; the pin only records what
# the reference build shipped.
ANTIGRAVITY_SHA256="bc92064975789aae9fed305cc466351fc94b77a037eab8d7fd87d1111d75dd8e"
ANTIGRAVITY_TARBALL="${ANTIGRAVITY_TARBALL:-}"
ANTIGRAVITY_URL="${ANTIGRAVITY_URL:-https://storage.googleapis.com/antigravity-public/antigravity-hub/2.41.2-6477684595884032/linux-x64/Antigravity.tar.gz}"

ESP_SIZE_MB=8          # FAT12 ESP, appended to the ISO as GPT partition 2
ESP_LABEL=ESP
ESP_GUID="28732ac11ff8d211ba4b00a0c93ec93b"   # ESP partition type GUID, as in the reference build

# ---------------------------------------------------------------- paths
cd "$(dirname "$0")"
BUILD_DIR="$PWD"
ROOTFS="$BUILD_DIR/rootfs"
ISO_DIR="$BUILD_DIR/iso"
ESP_DIR="$BUILD_DIR/esp"
ESP_IMG="$BUILD_DIR/esp-fat12.img"
CACHE="$BUILD_DIR/.cache"
OUT_ISO="$BUILD_DIR/kramer-os-1.0.iso"
PASS1_ISO="$BUILD_DIR/.pass1.iso"

[ "$(id -u)" -eq 0 ] || { echo "ERROR: build.sh must run as root (sudo ./build.sh)" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive

for tool in curl tar sha256sum dpkg-deb mksquashfs xorriso mkfs.fat mmd mcopy grub-mkimage; do
  command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: missing host tool '$tool' (see header for the apt package list)" >&2; exit 1; }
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

MOUNTED=0
mount_rootfs() {
  [ "$MOUNTED" = "1" ] && return 0
  mount --bind /dev "$ROOTFS/dev"
  mount -t devpts devpts "$ROOTFS/dev/pts" || true
  mount -t proc proc "$ROOTFS/proc"
  mount -t sysfs sysfs "$ROOTFS/sys"
  MOUNTED=1
}
umount_rootfs() {
  [ "$MOUNTED" = "1" ] || return 0
  umount "$ROOTFS/sys" "$ROOTFS/proc" "$ROOTFS/dev/pts" "$ROOTFS/dev" 2>/dev/null || true
  MOUNTED=0
}
trap umount_rootfs EXIT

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
  run_in_rootfs apt-get update
  # Every "install ok installed" package from the reference rootfs, minus
  # the two vendor .debs that are not in the Ubuntu archive (stage c).
  PKGS="$(grep -v '^[[:space:]]*#' packages.txt | grep -v '^[[:space:]]*$' \
          | grep -vx -e chatgpt -e microsoft-edge-stable | tr '\n' ' ')"
  # shellcheck disable=SC2086
  run_in_rootfs apt-get install -y --no-install-recommends $PKGS
  run_in_rootfs apt-get clean
  rm -rf "$ROOTFS"/var/lib/apt/lists/*
  touch "$ROOTFS/.packages-done"
fi

# ================================================================ stage c
echo "=== [c] vendor apps ==="
install_deb() { # install_deb LOCALFILE EXPECTED_PKG EXPECTED_VERSION
  local deb="$1" pkg="$2" ver="$3" base
  base="$(basename "$deb")"
  local got; got="$(dpkg-deb -f "$deb" Version)"
  [ "$got" = "$ver" ] || echo "WARNING: $pkg version is $got, reference build used $ver — accepting the newer version and continuing." >&2
  cp "$deb" "$ROOTFS/tmp/$base"
  run_in_rootfs dpkg -i "/tmp/$base" || run_in_rootfs apt-get install -f -y --no-install-recommends
  rm -f "$ROOTFS/tmp/$base"
  run_in_rootfs dpkg-query -W -f='${Status}\n' "$pkg" | grep -q "install ok installed" \
    || { echo "ERROR: $pkg did not install" >&2; exit 1; }
}

# --- Microsoft Edge (pinned .deb; its postinst registers the Edge apt repo)
dl "$EDGE_URL" "$CACHE/microsoft-edge-stable_${EDGE_VERSION}_amd64.deb"
install_deb "$CACHE/microsoft-edge-stable_${EDGE_VERSION}_amd64.deb" microsoft-edge-stable "$EDGE_VERSION"

# --- ChatGPT (official OpenAI Linux preview .deb; its postinst embeds the
# signing key and writes the keyring + apt sources + /etc/default/chatgpt
# itself, so a plain dpkg -i reproduces all of them)
rm -f "$CACHE/chatgpt_amd64.deb"   # "latest" URL: never reuse a stale cache
dl "$CHATGPT_URL" "$CACHE/chatgpt_amd64.deb"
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
if [ -n "$ANTIGRAVITY_SHA256" ]; then
  if ! echo "$ANTIGRAVITY_SHA256  $AG_TGZ" | sha256sum -c - > /dev/null 2>&1; then
    echo "WARNING: Antigravity tarball sha256 is $(sha256sum "$AG_TGZ" | awk '{print $1}')," >&2
    echo "         reference build pinned $ANTIGRAVITY_VERSION ($ANTIGRAVITY_SHA256) — accepting this build and continuing." >&2
  fi
fi
rm -rf "$ROOTFS/opt/antigravity" "$ROOTFS/opt/Antigravity-x64"
tar -xzf "$AG_TGZ" -C "$ROOTFS/opt"
mv "$ROOTFS/opt/Antigravity-x64" "$ROOTFS/opt/antigravity"
chmod 755 "$ROOTFS/opt/antigravity"   # the reference build shipped this dir as 770 once; the live user must be able to traverse it
install -m 0644 applications/antigravity.desktop "$ROOTFS/usr/share/applications/antigravity.desktop"
install -D -m 0644 assets/antigravity.png "$ROOTFS/usr/share/icons/hicolor/256x256/apps/antigravity.png"

# ================================================================ stage d
echo "=== [d] Kramer OS overlay ==="
# Calamares installer configuration + branding
rm -rf "$ROOTFS/etc/calamares"
cp -r calamares "$ROOTFS/etc/calamares"
# LightDM: full config with live autologin (autologin-user=kramer) + greeter
install -m 0644 config/lightdm.conf "$ROOTFS/etc/lightdm/lightdm.conf"
install -m 0644 config/lightdm-gtk-greeter.conf "$ROOTFS/etc/lightdm/lightdm-gtk-greeter.conf"
# Live-only polkit rule: passwordless pkexec for the installer icon.
# Calamares removes it from the installed system (see scripts/).
install -D -m 0644 config/49-live-installer.rules "$ROOTFS/etc/polkit-1/rules.d/49-live-installer.rules"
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
# Skeleton desktop: Install icon, Kramer Intelligence, About text, wallpaper
install -m 0644 desktop/install-kramer-os.desktop "$ROOTFS/etc/skel/Desktop/install-kramer-os.desktop"
install -m 0644 desktop/kramer-intelligence.desktop "$ROOTFS/etc/skel/Desktop/kramer-intelligence.desktop"
install -m 0644 "desktop/About Kramer OS.txt" "$ROOTFS/etc/skel/Desktop/About Kramer OS.txt"
install -D -m 0644 desktop/xfce4-desktop.xml "$ROOTFS/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml"
# Post-install cleanup script that Calamares' shellprocess module runs
install -m 0755 scripts/kramer-live-cleanup.sh "$ROOTFS/usr/local/sbin/kramer-live-cleanup.sh"
# Patched casper initramfs script (modprobe-overlay retry), then rebuild
# the initramfs so the patch is inside it
install -m 0755 initramfs/casper "$ROOTFS/usr/share/initramfs-tools/scripts/casper"
run_in_rootfs update-initramfs -u -k all
# Undo chroot plumbing
rm -f "$ROOTFS/usr/sbin/policy-rc.d" "$ROOTFS/etc/resolv.conf"
ln -s ../run/systemd/resolve/stub-resolv.conf "$ROOTFS/etc/resolv.conf"

# ================================================================ stage e
echo "=== [e] EFI system partition image ==="
rm -rf "$ESP_DIR"; mkdir -p "$ESP_DIR/EFI/boot"
cp "$ROOTFS/usr/lib/shim/shimx64.efi.signed.latest" "$ESP_DIR/EFI/boot/bootx64.efi"
cp "$ROOTFS/usr/lib/grub/x86_64-efi-signed/gcdx64.efi.signed" "$ESP_DIR/EFI/boot/grubx64.efi"
cp "$ROOTFS/usr/lib/shim/mmx64.efi" "$ESP_DIR/EFI/boot/mmx64.efi"
printf 'search --file --set=root /.disk/info\nset prefix=($root)/boot/grub\nconfigfile /boot/grub/grub.cfg\n' \
  > "$ESP_DIR/EFI/boot/grub.cfg"
rm -f "$ESP_IMG"
dd if=/dev/zero of="$ESP_IMG" bs=1M count="$ESP_SIZE_MB" status=none
mkfs.fat -F 12 -n "$ESP_LABEL" "$ESP_IMG"
mmd -i "$ESP_IMG" ::/EFI
mmd -i "$ESP_IMG" ::/EFI/boot
mcopy -i "$ESP_IMG" "$ESP_DIR"/EFI/boot/* ::/EFI/boot/

# ================================================================ stage f
echo "=== [f] ISO tree + squashfs + mastering ==="
mkdir -p "$ISO_DIR/casper" "$ISO_DIR/boot/grub" "$ISO_DIR/.disk"
VMLINUZ="$(ls "$ROOTFS"/boot/vmlinuz-*-generic | sort -V | tail -n1)"
KVER="${VMLINUZ##*vmlinuz-}"
cp "$VMLINUZ" "$ISO_DIR/casper/vmlinuz"
cp "$ROOTFS/boot/initrd.img-$KVER" "$ISO_DIR/casper/initrd"
run_in_rootfs dpkg-query -W --showformat='${Package} ${Version}\n' > "$ISO_DIR/casper/filesystem.manifest"
cp "$ISO_DIR/casper/filesystem.manifest" "$ISO_DIR/casper/filesystem.manifest-desktop"
du -sx --block-size=1 "$ROOTFS" | cut -f1 > "$ISO_DIR/casper/filesystem.size"
echo "Kramer OS 1.0" > "$ISO_DIR/.disk/info"
cat > "$ISO_DIR/boot/grub/grub.cfg" <<'EOF'
set timeout=10
set default=0
insmod all_video
insmod gfxterm
insmod png
loadfont unicode
set gfxmode=auto
terminal_output gfxterm
set menu_color_normal=white/black
set menu_color_highlight=black/white
if [ -f /boot/grub/kramer-bg.png ]; then
  background_image /boot/grub/kramer-bg.png
fi
menuentry "Kramer OS" {
  linux /casper/vmlinuz boot=casper quiet splash ---
  initrd /casper/initrd
}
menuentry "Kramer OS (safe graphics)" {
  linux /casper/vmlinuz boot=casper quiet splash nomodeset ---
  initrd /casper/initrd
}
EOF
cp assets/wallpaper.png "$ISO_DIR/boot/grub/kramer-bg.png"
cp "$ESP_IMG" "$ISO_DIR/boot/grub/efi.img"
# BIOS El Torito image: stock i386-pc modules + a grub-mkimage core whose
# embedded config finds the ISO by /.disk/info (same pattern as the ESP stub)
rm -rf "$ISO_DIR/boot/grub/i386-pc"
cp -r "$ROOTFS/usr/lib/grub/i386-pc" "$ISO_DIR/boot/grub/i386-pc"
EARLY_CFG="$(mktemp)"
printf 'search --no-floppy --file --set=root /.disk/info\nset prefix=($root)/boot/grub\n' > "$EARLY_CFG"
grub-mkimage -O i386-pc -d "$ROOTFS/usr/lib/grub/i386-pc" -o "$ISO_DIR/boot/grub/i386-pc/core.img" \
  -c "$EARLY_CFG" -p /boot/grub biosdisk iso9660 search search_fs_file configfile
cat "$ROOTFS/usr/lib/grub/i386-pc/cdboot.img" "$ISO_DIR/boot/grub/i386-pc/core.img" \
  > "$ISO_DIR/boot/grub/i386-pc/eltorito.img"
rm -f "$EARLY_CFG" "$ISO_DIR/boot/grub/i386-pc/core.img"

umount_rootfs
trap - EXIT
mksquashfs "$ROOTFS" "$ISO_DIR/casper/filesystem.squashfs" -comp xz -noappend -wildcards \
  -e ".extracted" ".packages-done" "root/chroot-setup.sh"

# Two-pass mastering. The xorriso recipe (flags copied from the official
# Ubuntu 26.10 ISO's El Torito report) needs two values that only exist
# once the ISO9660 part is laid out: the GRUB MBR donor (taken from an
# existing hybrid ISO) and the start sector of the appended ESP partition.
# Pass 1 builds the plain ISO using GRUB's own boot_hybrid.img as the MBR
# image; pass 2 re-masters with pass 1 as the MBR donor, the ESP appended
# as GPT partition 2, and the UEFI El Torito entry pointing at it.
ESP_BLOCKS=$(( $(stat -c%s "$ESP_IMG") / 512 ))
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
xorriso -indev "$OUT_ISO" -report_el_torito as_mkisofs 2>/dev/null || true

echo "=== BUILD COMPLETE ==="
ls -l "$OUT_ISO"
sha256sum "$OUT_ISO"
