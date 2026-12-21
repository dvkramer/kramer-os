#!/usr/bin/env python3
"""Check Calamares settings and exercise the staging step without root or an ISO."""
import argparse
import os
import subprocess
import tempfile
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "calamares"
MODULES = CONFIG / "modules"


def read(path):
    return yaml.safe_load(path.read_text())


def check(condition, message):
    if not condition:
        raise SystemExit(message)


def check_schemas(source, configs):
    from jsonschema import Draft7Validator

    count = 0
    for name, config in configs.items():
        if name == "initramfs":  # This job has no schema in 3.3.14.
            continue
        schema = source / "src/modules" / name / f"{name}.schema.yaml"
        Draft7Validator(read(schema)).validate(config)
        count += 1
    print(f"Passed {count} upstream module schemas.")


def check_config(configs):
    settings = read(CONFIG / "settings.conf")
    sequence = next(step["exec"] for step in settings["sequence"] if "exec" in step)
    expected = ["mount", "unpackfs", "machineid", "removeuser", "shellprocess",
                "users", "displaymanager", "initramfs", "grubcfg", "bootloader", "umount"]
    check([s for s in sequence if s in expected] == expected, "Unsafe install order")
    mounts = {e["mountPoint"]: e for e in configs["mount"]["extraMounts"]}
    for path in ["/dev", "/run/udev"]:
        check(mounts[path]["device"] == path and "bind" in mounts[path]["options"],
              f"Missing bind mount for {path}")
    for path, fs in [("/proc", "proc"), ("/sys", "sysfs"), ("/run", "tmpfs"),
                     ("/sys/firmware/efi/efivars", "efivarfs")]:
        check(mounts[path]["fs"] == fs, f"Wrong filesystem for {path}")
    check(mounts["/sys/firmware/efi/efivars"]["efi"] is True, "efivarfs must be UEFI-only")
    check(configs["machineid"]["entropy-files"] == ["/var/lib/systemd/random-seed"],
          "Only seed files may be entropy destinations")
    user = configs["users"]
    live = configs["removeuser"]["username"]
    check(live == "kramer" and live in user["user"]["forbidden_names"], "Reserve the live login")
    groups = {g["name"]: g for g in user["defaultGroups"]}
    check(not groups["lpadmin"]["must_exist"], "Allow creation of lpadmin")
    check(user["sudoersGroup"] in groups, "New account needs the sudo group")
    cleanup = configs["shellprocess"]
    check(not settings["dont-chroot"] and not cleanup["dontChroot"], "Cleanup must run in target")
    commands = [s["command"] for s in cleanup["script"]]
    for cmd in commands:
        if os.name != "nt":
            subprocess.run(["sh", "-n", "-c", cmd], check=True)
        check("/home/" not in cmd, "Cleanup must not touch existing homes")
    excludes = configs["unpackfs"]["unpack"][0]["exclude"]
    for path in ["/etc/polkit-1/rules.d/49-live-installer.rules",
                 "/etc/skel/Desktop/install-kramer-os.desktop", "/etc/calamares/",
                 "/etc/xdg/autostart/kramer-live-installer.desktop", "/usr/local/bin/kramer-live-installer"]:
        check(path in excludes, f"Live-only file would be copied: {path}")
    part = configs["partition"]
    check(part.get("requiredStorage", 0) > 0, "partition.conf must set requiredStorage")
    layout = part.get("partitionLayout") or []
    check(any(entry.get("mountPoint") == "/" and entry.get("size") == "100%" for entry in layout),
          "partition.conf must define an explicit / partitionLayout entry")
    check(configs["displaymanager"].get("displaymanagers") == ["sddm"],
          "displaymanager.conf must configure sddm")
    return commands


def check_staging(commands):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "test root"
        (root / "etc").mkdir(parents=True)
        (root / "etc/passwd").touch()
        for _ in range(2):
            subprocess.run(["bash", ROOT / "installer/stage.sh", root], check=True)
        for source in CONFIG.rglob("*"):
            if source.is_file():
                dest = root / "etc/calamares" / source.relative_to(CONFIG)
                check(source.read_bytes() == dest.read_bytes(), f"Stale {dest}")
        rule = root / "etc/polkit-1/rules.d/49-live-installer.rules"
        launcher = root / "etc/skel/Desktop/install-kramer-os.desktop"
        check(rule.read_bytes() == (ROOT / "config" / rule.name).read_bytes(), "Wrong live rule")
        check(launcher.stat().st_mode & 0o111, "Installer launcher is not executable")
        autostart = root / "etc/xdg/autostart/kramer-live-installer.desktop"
        autostart_script = root / "usr/local/bin/kramer-live-installer"
        check(autostart.read_bytes() == (ROOT / "desktop" / autostart.name).read_bytes(), "Wrong live installer autostart entry")
        check(autostart_script.stat().st_mode & 0o111, "Live installer autostart script is not executable")
        check(autostart_script.read_bytes() == (ROOT / "scripts" / autostart_script.name).read_bytes(), "Wrong live installer script")
        for cmdline, expected in [("quiet boot=casper username=kramer", 0), ("boot=casper", 0), ("root=UUID=disk quiet", 1), ("other=boot=casper", 1), ("boot=casper2", 1)]:
            result = subprocess.run([str(autostart_script), "--check", cmdline])
            check(result.returncode == expected, f"Incorrect live-boot check: {cmdline}")
        icon = root / "usr/share/pixmaps/kramer-intel.png"
        check(icon.read_bytes() == (ROOT / "assets/kramer-intelligence.png").read_bytes(), "Wrong Kramer Intelligence icon")
        sddm = root / "etc/sddm.conf"
        check("User=kramer" in sddm.read_text().splitlines(), "Live login missing")
        # Run just the sed expression on the fixture. Never execute arbitrary cleanup as root.
        sed = next(s for s in commands if s.startswith("sed -i '"))
        subprocess.run(["sed", "-i", sed.split("'")[1], sddm], check=True)
        lines = sddm.read_text().splitlines()
        check(not any(line.startswith(("User=", "Session=")) for line in lines),
              "Autologin survived cleanup")
        check("[Theme]" in lines, "SDDM configuration damaged")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--upstream", type=Path, help="Path to Calamares v3.3.14 source")
    args = parser.parse_args()
    configs = {p.stem: read(p) for p in MODULES.glob("*.conf")}
    if args.upstream:
        check_schemas(args.upstream, configs)
    commands = check_config(configs)
    if os.name != "nt":
        check_staging(commands)
    else:
        print("Skipping POSIX sh/bash staging test on Windows.")
    print("Installer order, mounts, live cleanup and staging checks passed.")
