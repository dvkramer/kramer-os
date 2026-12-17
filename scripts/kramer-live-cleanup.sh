#!/bin/sh
# Kramer OS: strip live-session state from the installed system.
# Runs chrooted into the target via Calamares shellprocess.
set -e
rm -f /etc/polkit-1/rules.d/49-live-installer.rules
sed -i '/^autologin-user=/d; /^autologin-session=/d' /etc/lightdm/lightdm.conf
rm -f /etc/skel/Desktop/install-kramer-os.desktop
rm -f /home/*/Desktop/install-kramer-os.desktop
rm -rf /etc/calamares
