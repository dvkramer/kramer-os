#!/usr/bin/env python3
import socket, subprocess, sys, time

MON = "/tmp/qemu-mon"
SHOTDIR = "/home/hatch/workspace/kramer-os/shots"

KEYMAP = {
    ' ': 'spc', '-': 'minus', '=': 'equal', '/': 'slash', '.': 'dot',
    ',': 'comma', '_': 'shift-minus', '|': 'shift-backslash',
    '>': 'shift-dot', '<': 'shift-comma', ':': 'shift-semicolon',
    ';': 'semicolon', "'": 'apostrophe', '"': 'shift-apostrophe',
    '\\': 'backslash', '[': 'bracket_left', ']': 'bracket_right',
    '(': 'shift-9', ')': 'shift-0', '*': 'shift-8', '+': 'shift-equal',
    '?': 'shift-slash', '!': 'shift-1', '@': 'shift-2', '#': 'shift-3',
    '$': 'shift-4', '%': 'shift-5', '^': 'shift-6', '&': 'shift-7',
    '~': 'shift-grave_accent', '`': 'grave_accent',
}
for c in 'abcdefghijklmnopqrstuvwxyz0123456789':
    KEYMAP[c] = c
for c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ':
    KEYMAP[c] = 'shift-' + c.lower()

def send(cmd):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(10)
    s.connect(MON)
    s.recv(4096)
    for line in cmd:
        s.sendall((line + "\n").encode())
        time.sleep(0.15)
    time.sleep(0.5)
    s.close()

def type_text(text):
    keys = []
    for ch in text:
        keys.append("sendkey " + KEYMAP[ch])
    send(keys)
    send(["sendkey ret"])

def shot(name):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(10)
    s.connect(MON)
    s.recv(4096)
    s.sendall(f"screendump {SHOTDIR}/{name}.ppm\n".encode())
    time.sleep(1.5)
    s.close()
    subprocess.run(["python3", "-c", f"""
from PIL import Image
Image.open('{SHOTDIR}/{name}.ppm').save('{SHOTDIR}/{name}.png')
"""], capture_output=True)

if __name__ == "__main__":
    type_text(sys.argv[1])
    time.sleep(float(sys.argv[3]) if len(sys.argv) > 3 else 2)
    shot(sys.argv[2])
    print("done", sys.argv[2])
