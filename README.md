# Kramer OS 1.0

A rebranded Ubuntu 26.10 ("Stonking Stingray") live/installer ISO with an XFCE desktop, built for Daniel Kramer.

**This repository is self-contained.** `./build.sh` starts from downloadable inputs only — the Ubuntu base tarball, the Ubuntu package archive, and three vendor downloads — and produces `kramer-os-1.0.iso`. The package manifest, installer configuration, branding and every hand-written file in the image live in this repo. See [Building from scratch](#building-from-scratch).

## What's in it

- **Base:** Ubuntu 26.10, kernel 7.3.0-15 (Canonical-signed), casper live system, live user `kramer` with LightDM autologin
- **Desktop:** XFCE 4, custom Plymouth splash, wallpaper and logo (see `assets/`, `plymouth/`)
- **Installer:** Calamares 3.3.14 with hand-written config and Kramer branding (see `calamares/`). On install it removes the live user, the live-session polkit rule and the autologin, and the Install icon (Calamares `removeuser` + `shellprocess` running `scripts/kramer-live-cleanup.sh`)
- **Browser:** Microsoft Edge 159.0.4402.55 (chosen over Firefox)
- **Apps:** Google Antigravity 2.41.2, the official ChatGPT desktop app (OpenAI Linux preview, 26.1212.42035), Kramer Intelligence (Edge app-mode launcher for kramerintel.vercel.app), GNOME Software + PackageKit, XFCE core apps, htop, Python 3.14
- **VM support:** open-vm-tools + open-vm-tools-desktop (VMware guest auto-resize)
- **Secure Boot:** signed chain — shim-signed + grub-efi-amd64-signed; the ESP is a FAT12 image (signed shim as `bootx64.efi`, signed GRUB as `grubx64.efi`, MokManager) appended to the ISO as GPT partition 2, mirroring the official Ubuntu 26.10 ISO's construction
- **Updates:** unattended-upgrades; signed repos for Ubuntu, Microsoft Edge and OpenAI ChatGPT. No in-place release upgrades — 26.10 reaches end of life around July 2027, rebuild on a newer base

## Building from scratch

Prerequisites on a normal Linux host with root (a GitHub Actions `ubuntu-latest` runner works):

```
sudo apt-get install -y curl ca-certificates squashfs-tools xorriso \
  grub-common mtools dosfstools dpkg-dev
```

Then the one command:

```
sudo ./build.sh
```

That runs six stages: **(a)** download + sha256-check + extract the Ubuntu base 26.10 tarball into `./rootfs`; **(b)** install the full package manifest (`packages.txt` — all 853 packages from the reference image's dpkg database) from the stonking archive in a chroot; **(c)** download and install the three vendor apps at pinned versions — Edge 159.0.4402.55-1 (.deb), ChatGPT 26.1212.42035 (.deb; OpenAI only publishes a moving "latest" URL, so the build verifies the version inside and stops if it has moved), Antigravity 2.41.2 (tarball to `/opt/antigravity`, sha256-pinned); **(d)** copy this repo's overlay into the rootfs (Calamares config, LightDM autologin + greeter, polkit live rule, os-release, Plymouth theme, skeleton desktop, cleanup script, patched casper script, hostname `kramer-os`, casper live-user config) and rebuild the initramfs; **(e)** build the FAT12 ESP image from the rootfs's signed shim/GRUB/MokManager; **(f)** assemble the ISO tree, pack the squashfs, and master the ISO with a two-pass xorriso recipe (pass 1 lays out the ISO9660 part and serves as the GRUB MBR donor; pass 2 appends the ESP as GPT partition 2 and points the UEFI El Torito entry at it). The result is `./kramer-os-1.0.iso`, printed with its sha256.

Re-running resumes: downloads are cached in `.cache/` and finished stages are marked. `CLEAN=1 sudo ./build.sh` starts over.

If you already have a built `./rootfs` + `./iso` tree and only changed the rootfs, `sudo ./build-fixed.sh` repacks and re-masters without rebuilding anything else.

Two reproducibility caveats, stated plainly:

- **Antigravity's artifact URL is not stable.** Google serves each version from an unlisted GCS URL containing an opaque build id, and the original 2.41.2 download URL was not recorded. `build.sh` resolves the current link from `antigravity.google/download` (or takes `ANTIGRAVITY_URL=` / `ANTIGRAVITY_TARBALL=`) and enforces the pin by sha256 of the exact tarball used for the reference build; if Google's current build differs, the build stops rather than silently shipping a different version. Set `ANTIGRAVITY_SHA256=""` to accept a newer build deliberately.
- **The stonking archive is a moving target.** `packages.txt` is the exact 853-package snapshot of the reference build (2026-12-17); Ubuntu 26.10 is a short-lived release, so rebuilds after its end of life (~July 2027) need the archive to still be served (or old-releases.ubuntu.com).

## Repository layout

- `build.sh` — the from-scratch build (see above)
- `build-fixed.sh` — repack-only fast path: refresh squashfs/manifest and re-master from an existing `./rootfs` + `./iso` + `./esp-fat12.img`
- `packages.txt` — the full package manifest (853 packages) with the two vendor exceptions noted in its header
- `calamares/` — installer settings, module configs and branding (goes to `/etc/calamares`)
- `config/` — `lightdm.conf` (live autologin), `lightdm-gtk-greeter.conf`, `49-live-installer.rules` (polkit rule letting the live user run the installer without a password prompt), `os-release`
- `applications/antigravity.desktop` — the Antigravity menu entry (the vendor tarball's own entry is replaced with this one)
- `scripts/kramer-live-cleanup.sh` — post-install cleanup run by Calamares shellprocess in the target (goes to `/usr/local/sbin`)
- `plymouth/kramer/` — boot splash theme
- `desktop/` — skeleton desktop files: the Install icon, Kramer Intelligence, About text, and the XFCE wallpaper config for `/etc/skel`
- `assets/` — wallpaper, logo, and the Antigravity icon
- `initramfs/casper` — casper script with a modprobe-overlay retry patch
- `verify/` — the QEMU verification harness used to test the booted ISO
- `BUILD-LOG.md` — the full build and fix log for the 1.0 fixed build
- `fix-splash.sh` — historical one-off splash fix from the original build (superseded by `build.sh` stage d)

## The ISO

`kramer-os-1.0.iso` (~2.6 GB) — too large for a single GitHub file (2 GiB cap), so it is mirrored in two Git LFS parts in the `dvkramer/my-man-jules` repo (`kramer-os-1.0.iso.00` + `kramer-os-1.0.iso.01`, with reassembly instructions there).

## Verification status (2026-12-17)

- BIOS boot of the fixed ISO: verified end to end — Application Finder finds Antigravity and ChatGPT, both launch as the live user, `pkexec calamares` opens the installer with no password prompt, vmtoolsd present. Antigravity's language server crashes under QEMU's emulated CPU (SIGILL); the app itself starts and renders.
- UEFI Secure Boot: verified on the rebuilt-ESP ISO (2026-12-17 09:21 EST) — the signed shim → GRUB → kernel chain booted to the live desktop under OVMF Secure Boot (q35 + SMM rig, Microsoft keys enrolled). The earlier failure was two defects, both fixed: the test rig (i440fx cannot initialize the OVMF secboot display) and the ISO's original file-based ESP, replaced by the appended FAT12 ESP this repo's build now produces.
- Full install test: the pre-fix build FAILED at Calamares' unpack step (rsync missing from the image — found by Daniel in VMware, 2026-12-17 09:22 EST). rsync, dosfstools, gdisk, cryptsetup and locales have since been added, and the Calamares configuration was audited against upstream 3.3.14 (extraMounts restored, machineid entropy fixed, the `kramer` username collision with removeuser closed, shellprocess converted to a script). A full install re-test on the rebuilt image is still pending — the installer is not claimed working until it passes.

Version stays 1.0: increments happen only between shipped versions, and the first build never shipped.
