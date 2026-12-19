# Kramer OS 1.0

Kramer OS is an Ubuntu 26.04 LTS (`resolute`) amd64 live desktop with KDE Plasma (Wayland), Calamares, automatic updates (`unattended-upgrades` + KDE Discover notifier), Bluetooth (`bluez`/`bluedevil`), and VMware guest tools. The live account is `kramer`.

To keep the ISO freely redistributable, proprietary companion apps (Microsoft Edge, ChatGPT, Google Antigravity IDE, and the `agy` CLI) are **not** bundled in the ISO. After installing Kramer OS to disk, `kramer-apps-firstboot` opens `kramer-setup-apps` once on first login (or launch **Install Kramer Apps** from the desktop/application menu anytime) to download and install them directly from Microsoft, OpenAI, and Google. Once all companion apps are installed, the setup tool removes itself.

## Build from a clean checkout

Use a dedicated amd64 Ubuntu build VM with root, internet access, private mount namespaces and at least 20 GiB free. In the repository root run

```sh
sudo apt-get install curl ca-certificates squashfs-tools xorriso mtools dosfstools util-linux dpkg-dev
sudo ./build.sh
sha256sum kramer-os-1.0.iso
```

The script downloads Ubuntu Base and installs the Ubuntu archive packages in [packages.txt](packages.txt) and their dependencies. It applies the configuration in this checkout, builds BIOS and signed UEFI boot media, and writes `kramer-os-1.0.iso`. Use `sudo CLEAN=1 ./build.sh` to discard the generated root, ISO tree and download cache before rebuilding.

On Windows with WSL2 Ubuntu, run `build-wsl.bat` from PowerShell or Explorer. A GitHub Actions workflow in [.github/workflows/build.yml](.github/workflows/build.yml) runs `verify/check-installer.py` and shell syntax checks on every push and builds/uploads `kramer-os-1.0.iso` on `main` pushes or manual dispatch.

## Repair an existing build

With the unpacked `rootfs/`, `iso/` and `esp-fat12.img` from this build, run `sudo ./build-fixed.sh`. It resolves the installer dependencies through APT, reapplies the installer files, regenerates the kernel's initramfs and writes `kramer-os-1.0.fixed2.iso`. Use `--offline` to check an already provisioned tree without fetching packages. Rebuild from scratch if bootloader files changed.

## Verify the installer

Install PyYAML and jsonschema. Run `python3 verify/check-installer.py --upstream /path/to/calamares-3.3.14` to check module schemas, execution order, staging and live-session cleanup. The build also checks package consistency, executable availability, GRUB platforms and the runtime dependencies of the unpack and formatting tools.

On a graphical test machine with QEMU, qemu-utils and OVMF, use a separate empty disk for each mode. Run each pair separately. Between commands, complete Calamares on the disposable disk and shut down the guest.

```sh
bash verify/install-vm.sh bios test-bios kramer-os-1.0.iso
bash verify/install-vm.sh bios test-bios

bash verify/install-vm.sh uefi test-uefi kramer-os-1.0.iso
bash verify/install-vm.sh uefi test-uefi
```

The second command boots only the disk. Check GRUB, login, networking and sudo. Confirm the live installer rule and automatic login are gone, and confirm choosing `kramer` as the installed username is rejected. On UEFI check `mokutil --sb-state`. Verify downloaded images with `sha256sum -c kramer-os-1.0.iso.sha256`. Historical results in [BUILD-LOG.md](BUILD-LOG.md) apply to the specific images named there.
