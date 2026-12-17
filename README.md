# Kramer OS 1.0

Kramer OS is an Ubuntu 26.10 amd64 live desktop with KDE Plasma, Calamares, Microsoft Edge, ChatGPT, Antigravity and VMware guest tools. The live account is `kramer`.

## Build from a clean checkout

Use a dedicated amd64 Ubuntu build VM with root, internet access, private mount namespaces and at least 20 GiB free. In the repository root run

```sh
sudo apt-get install curl ca-certificates squashfs-tools xorriso mtools dosfstools util-linux dpkg-dev
sudo ./build.sh
sha256sum kramer-os-1.0.iso
```

The script downloads Ubuntu Base, installs the packages in [packages.txt](packages.txt) and their dependencies, then installs the vendor applications. It applies the configuration in this checkout, builds BIOS and signed UEFI boot media, and writes `kramer-os-1.0.iso`. Use `sudo CLEAN=1 ./build.sh` to discard the generated root, ISO tree and download cache before rebuilding.

Ubuntu package versions can change. Vendor downloads warn and continue on version or SHA-256 drift (so newer Edge, ChatGPT or Antigravity builds do not break `build.sh`). A GitHub Actions workflow in [.github/workflows/build.yml](.github/workflows/build.yml) runs `verify/check-installer.py` on every push and builds/uploads `kramer-os-1.0.iso` on `main` pushes or manual dispatch.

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

The second command boots only the disk. Check GRUB, login, networking and sudo. Confirm the live installer rule and automatic login are gone. Test choosing `kramer` as the installed username too. On UEFI check `mokutil --sb-state`. Historical results in [BUILD-LOG.md](BUILD-LOG.md) apply to the specific images named there.
