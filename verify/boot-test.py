#!/usr/bin/env python3
import socket, subprocess, time, os, sys

MON = "/tmp/qemu-mon"
SHOTDIR = "/home/hatch/workspace/kramer-os/shots"
os.makedirs(SHOTDIR, exist_ok=True)

def screendump(name):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(10)
        s.connect(MON)
        s.recv(4096)
        s.sendall(f"screendump {SHOTDIR}/{name}.ppm\n".encode())
        time.sleep(1.5)
        s.close()
        subprocess.run(["python3", "-c", f"""
from PIL import Image
im = Image.open('{SHOTDIR}/{name}.ppm')
im.save('{SHOTDIR}/{name}.png')
print('{name}', im.size)
"""], capture_output=True)
    except Exception as e:
        print("screendump failed", name, e, flush=True)

schedule = [(20, "01-grub"), (55, "02-early"), (90, "03-splash"), (130, "04-splash2"),
            (180, "05-boot"), (240, "06-boot2"), (320, "07-desktop"), (420, "08-desktop2"),
            (540, "09-desktop3")]
start = time.time()
for at, name in schedule:
    wait = start + at - time.time()
    if wait > 0:
        time.sleep(wait)
    screendump(name)
    print("took", name, flush=True)
print("BOOT TEST SHOTS DONE", flush=True)
