#!/usr/bin/env python3
"""Boot an actual release ISO without input and verify the Calamares welcome UI."""
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time


def qmp(command, **arguments):
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(20)
        sock.connect(str(monitor))
        stream = sock.makefile("rwb")
        json.loads(stream.readline())

        def send(message):
            stream.write((json.dumps(message) + "\n").encode())
            stream.flush()
            while True:
                response = json.loads(stream.readline())
                if "error" in response:
                    raise RuntimeError(response["error"])
                if "return" in response:
                    return response["return"]

        send({"execute": "qmp_capabilities"})
        return send({"execute": command, "arguments": arguments})


iso = Path(sys.argv[1]).resolve(strict=True)
screens = Path(sys.argv[2]).resolve()
screens.mkdir(parents=True, exist_ok=True)
kvm = os.access("/dev/kvm", os.R_OK | os.W_OK)
print("Live boot using", "KVM" if kvm else "TCG", flush=True)
with tempfile.TemporaryDirectory(prefix="kramer-live-") as tmp:
    tmp = Path(tmp)
    monitor = tmp / "qmp.sock"
    disk = tmp / "test.qcow2"
    subprocess.run(["qemu-img", "create", "-f", "qcow2", str(disk), "40G"], check=True)
    # A disposable blank disk is provided only so Calamares can display all
    # its normal pages. The test never sends any input or installs anything.
    with (screens / "qemu.log").open("w") as log:
        vm = subprocess.Popen([
            "qemu-system-x86_64", "-machine", "q35,accel=" + ("kvm" if kvm else "tcg"),
            "-cpu", "host" if kvm else "max", "-m", "4096", "-smp", "2",
            "-drive", f"file={disk},format=qcow2,if=virtio", "-cdrom", str(iso),
            "-boot", "order=d", "-nic", "user,model=virtio-net-pci",
            "-vga", "std", "-display", "none", "-no-reboot",
            "-qmp", f"unix:{monitor},server=on,wait=off",
        ], stdout=log, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 15 * 60
            while time.monotonic() < deadline:
                time.sleep(20)
                if vm.poll() is not None:
                    raise RuntimeError(f"VM exited early: {vm.returncode}")
                if not monitor.exists():
                    continue
                shot = screens / "latest.ppm"
                try:
                    qmp("screendump", filename=str(shot))
                    ocr = subprocess.run(["tesseract", str(shot), "stdout", "--psm", "11"],
                                         capture_output=True, text=True, timeout=20, check=True).stdout
                except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
                    print("Screenshot unavailable:", exc, flush=True)
                    continue
                (screens / "latest.txt").write_text(ocr)
                words = set(re.findall(r"[a-z]+", ocr.lower()))
                # Distinguish the installer's wizard from its desktop shortcut.
                # Welcome + at least two other wizard steps + navigation.
                steps = words & {"location", "keyboard", "partition", "partitions", "users", "summary"}
                if "welcome" in words and len(steps) >= 2 and ("next" in words or "cancel" in words):
                    shot.rename(screens / "installer-welcome.ppm")
                    print("PASS: Calamares welcome appeared automatically; no input sent.", flush=True)
                    print(ocr, flush=True)
                    break
                print("Waiting for installer. Recognized:", " ".join(ocr.split())[:180], flush=True)
            else:
                raise RuntimeError("Calamares welcome did not appear within 15 minutes")
        finally:
            vm.terminate()
            try:
                vm.wait(15)
            except subprocess.TimeoutExpired:
                vm.kill()
                vm.wait()
