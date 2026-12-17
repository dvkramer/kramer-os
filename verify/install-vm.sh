#!/bin/bash
# With an ISO, start an interactive install on a new disk. Without it,
# boot that disk alone, keeping the exact same firmware and NVRAM.
set -euo pipefail
if (( $# < 2 || $# > 3 )) || [[ $1 != bios && $1 != uefi ]]; then
    echo "Usage: $0 bios|uefi VM_DIRECTORY [INSTALL.iso]" >&2
    exit 2
fi
mode=$1
vm=$2
command -v qemu-system-x86_64 >/dev/null
machine=q35
args=()
if [[ $mode == uefi ]]; then
    code=${OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.secboot.fd}
    vars=${OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.ms.fd}
    [[ -s $code ]] || { echo "Missing Secure Boot firmware: $code" >&2; exit 1; }
    code=$(realpath -e "$code")
    machine+=,smm=on
    args+=(-global ICH9-LPC.disable_s3=1 -global driver=cfi.pflash01,property=secure,value=on
           -drive "if=pflash,format=raw,unit=0,readonly=on,file=$code"
           -drive if=pflash,format=raw,unit=1,file=vars.fd)
fi
if (( $# == 3 )); then
    command -v qemu-img >/dev/null
    image=$(realpath -e "$3")
    [[ -f $image && -s $image ]] || { echo "Missing ISO: $image" >&2; exit 1; }
    mkdir -- "$vm"  # Never reuse an existing VM for an erase-disk install.
    if [[ $mode == uefi ]]; then install -m 0600 "$vars" "$vm/vars.fd"; fi
    qemu-img create -f qcow2 "$vm/$mode.qcow2" 40G
    args+=(-cdrom "$image" -boot order=d -no-reboot)
else
    [[ -s "$vm/$mode.qcow2" ]] || { echo "No installed disk for $mode in $vm" >&2; exit 1; }
    args+=(-boot order=c)
fi
accel=tcg
cpu=max
if [[ -r /dev/kvm && -w /dev/kvm ]]; then accel=kvm; cpu=host; fi
cd "$vm"
exec qemu-system-x86_64 -machine "$machine,accel=$accel" -cpu "$cpu" -m 4096 -smp 2 \
    -drive "file=$mode.qcow2,format=qcow2,if=virtio" -nic user,model=virtio-net-pci \
    -vga std "${args[@]}"
