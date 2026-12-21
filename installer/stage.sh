#!/bin/bash
# Apply the repository's current installer files to an existing live root.
set -euo pipefail
root=$(realpath -e "${1:?pass the unpacked live root}")
cd "$(dirname "$0")/.."
[[ ! "$root" -ef / && -f "$root/etc/passwd" ]] || {
    echo "Expected an unpacked live filesystem, not the host" >&2
    exit 1
}
for file in calamares/settings.conf calamares/modules/*.conf calamares/branding/kramer/*; do
    install -D -m 0644 "$file" "$root/etc/$file"
done
install -D -m 0644 config/49-live-installer.rules "$root/etc/polkit-1/rules.d/49-live-installer.rules"
install -D -m 0644 config/sddm.conf "$root/etc/sddm.conf"
install -D -m 0755 desktop/install-kramer-os.desktop "$root/etc/skel/Desktop/install-kramer-os.desktop"
install -D -m 0755 scripts/kramer-live-installer "$root/usr/local/bin/kramer-live-installer"
install -D -m 0644 desktop/kramer-live-installer.desktop "$root/etc/xdg/autostart/kramer-live-installer.desktop"
install -D -m 0644 assets/kramer-intelligence.png "$root/usr/share/pixmaps/kramer-intel.png"
