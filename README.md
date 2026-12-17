# Kramer OS 1.0

A rebranded Ubuntu 26.10 ("Stonking Stingray") live/installer ISO with an XFCE desktop, built for Daniel Kramer.

## What's in it

- **Base:** Ubuntu 26.10, kernel 7.3.0-15 (Canonical-signed), casper live system, live user `kramer` with LightDM autologin
- **Desktop:** XFCE 4, custom Plymouth splash, wallpaper and logo (see `assets/`, `plymouth/`)
- **Installer:** Calamares 3.3.14 with hand-written config and Kramer branding (see `calamares/`). On install it removes the live user, the live-session polkit rule and the autologin, and the Install icon (Calamares `removeuser` + `shellprocess` steps)
- **Browser:** Microsoft Edge 159 (chosen over Firefox)
- **Apps:** Google Antigravity 2.41.2, the official ChatGPT desktop app (OpenAI Linux preview, 26.1212.42035), Kramer Intelligence (Edge app-mode launcher for kramerintel.vercel.app), GNOME Software + PackageKit, XFCE core apps, htop, Python 3.14
- **VM support:** open-vm-tools + open-vm-tools-desktop (VMware guest auto-resize)
- **Secure Boot:** signed chain — shim-signed + grub-efi-amd64-signed, ESP layout replicated from the official Ubuntu 26.10 ISO
- **Updates:** unattended-upgrades; signed repos for Ubuntu, Microsoft Edge and OpenAI ChatGPT. No in-place release upgrades — 26.10 reaches end of life around July 2027, rebuild on a newer base

## Repository layout

- `build-fixed.sh` — the ISO mastering recipe (mksquashfs + xorriso, El Torito flags copied from the official Ubuntu 26.10 desktop ISO)
- `build.sh`, `fix-splash.sh` — earlier build steps
- `calamares/` — installer settings, module configs and branding (goes to `/etc/calamares`)
- `config/` — `lightdm.conf` (live autologin), `49-live-installer.rules` (polkit rule letting the live user run the installer without a password prompt), `os-release`
- `plymouth/kramer/` — boot splash theme
- `desktop/` — skeleton desktop files: the Install icon and Kramer Intelligence
- `initramfs/casper` — casper script with a modprobe-overlay retry patch
- `verify/` — the QEMU verification harness used to test the booted ISO
- `BUILD-LOG.md` — the full build and fix log for the 1.0 fixed build

## The ISO

`kramer-os-1.0.iso`, 2,592,858,112 bytes — too large for a single GitHub file (2 GiB cap), so it is mirrored in two Git LFS parts in the `dvkramer/my-man-jules` repo (`kramer-os-1.0.iso.00` + `kramer-os-1.0.iso.01`, with reassembly instructions there).

## Verification status (2026-12-17)

- BIOS boot of the fixed ISO: verified end to end — Application Finder finds Antigravity and ChatGPT, both launch as the live user, `pkexec calamares` opens the installer with no password prompt, vmtoolsd present. Antigravity's language server crashes under QEMU's emulated CPU (SIGILL); the app itself starts and renders.
- UEFI Secure Boot boot test: not yet passing in the test rig — the virtual machine never initialized its display under OVMF Secure Boot. Unresolved.
- Full install test (Calamares onto a virtual disk, then booting the installed system): not yet run.

Version stays 1.0: increments happen only between shipped versions, and the first build never shipped.
