#!/usr/bin/env python3
import socket, subprocess, sys, time, os
sys.path.insert(0, "/home/hatch/workspace/kramer-os")
from typer import send, type_text, shot, MON, SHOTDIR
from PIL import Image

ISO = "/home/hatch/workspace/kramer-os/kramer-os-1.0.fixed2.iso"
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
shot("h0-desktop")
send(["sendkey ctrl-alt-t"]); time.sleep(12)
type_text("clear")
time.sleep(2)
# 1. Application Finder search: does the menu database know Antigravity + ChatGPT?
type_text("xfce4-appfinder &")
time.sleep(8)
type_text("antigravity")
time.sleep(5); shot("h1-appfinder-antigravity")
send(["sendkey ctrl-a"]); time.sleep(1)
type_text("chatgpt")
time.sleep(5); shot("h2-appfinder-chatgpt")
send(["sendkey alt-F4"]); time.sleep(2)
# refocus terminal
send(["sendkey alt-tab"]); time.sleep(2)
# 2. Launch Antigravity via gio (gtk-launch is not installed in the image)
type_text("gio launch /usr/share/applications/antigravity.desktop")
time.sleep(40); shot("h3-antigravity")
type_text("pkill -f antigravity; sleep 2; gio launch /usr/share/applications/chatgpt.desktop")
time.sleep(40); shot("h4-chatgpt")
# 3. The installer icon's exact path: pkexec calamares (must open with NO auth prompt now)
type_text("pkill -f -i chatgpt; sleep 2; pkexec calamares")
time.sleep(50); shot("h5-calamares")
subprocess.run(["pkill", "-f", "qemu-system"], capture_output=True)
print("VERIFY-FIXED3 DONE", flush=True)
