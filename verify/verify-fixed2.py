#!/usr/bin/env python3
import socket, subprocess, sys, time, os
sys.path.insert(0, "/home/hatch/workspace/kramer-os")
from typer import send, type_text, shot, MON, SHOTDIR
from PIL import Image

ISO = "/home/hatch/workspace/kramer-os/kramer-os-1.0.fixed.iso"
subprocess.run(["pkill", "-f", "qemu-system"], capture_output=True)
time.sleep(2)
try: os.remove("/tmp/qemu-mon")
except OSError: pass
subprocess.run(["qemu-system-x86_64", "-m", "2048", "-smp", "2", "-machine", "accel=tcg",
                "-cdrom", ISO, "-boot", "d", "-vga", "std", "-display", "vnc=:5",
                "-monitor", "unix:/tmp/qemu-mon,server,nowait", "-daemonize"], check=True)
print("qemu up", flush=True)

def raw_shot(name):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.settimeout(10)
    s.connect(MON); s.recv(4096)
    s.sendall(f"screendump {SHOTDIR}/{name}.ppm\n".encode()); time.sleep(1.5); s.close()
    return Image.open(f"{SHOTDIR}/{name}.ppm").convert("RGB")

def top_brightness(im):
    w, h = im.size
    strip = im.crop((0, 0, w, 28)).resize((64, 4))
    px = list(strip.getdata())
    return sum(r + g + b for r, g, b in px) / (len(px) * 3)

hits = 0
for i in range(50):
    time.sleep(15)
    try:
        b = top_brightness(raw_shot("fpoll"))
    except Exception as e:
        print("poll err", e, flush=True); continue
    print(f"poll {i} brightness {b:.0f}", flush=True)
    hits = hits + 1 if b > 90 else 0
    if hits >= 2: break
shot("g0-desktop")
send(["sendkey ctrl-alt-t"]); time.sleep(12)
type_text("clear")  # sacrificial: absorbs focus-race clipping
time.sleep(2)
type_text("ls -l /usr/bin/pkexec /usr/bin/vmtoolsd")
time.sleep(4); shot("g1-checks")
type_text("gtk-launch antigravity")
time.sleep(35); shot("g2-antigravity")
type_text("pkill -f antigravity; sleep 2; gtk-launch chatgpt")
time.sleep(40); shot("g3-chatgpt")
type_text("pkill -f -i chatgpt; sleep 2; pkexec calamares")
time.sleep(45); shot("g4-calamares")
subprocess.run(["pkill", "-f", "qemu-system"], capture_output=True)
print("VERIFY-FIXED2 DONE", flush=True)
