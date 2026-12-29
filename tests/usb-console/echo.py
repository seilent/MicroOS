import os
import pty
import select
import subprocess
import sys
import termios
import time
import tty

script, login, pc = sys.argv[1:]
dev_wire, dev = pty.openpty()
pc_wire, pc_tty = pty.openpty()
if pc in ("raw", "typing"):
    tty.setraw(pc_tty)
before = termios.tcgetattr(dev)
os.write(dev_wire, b"typed before the login\r")
env = dict(os.environ, MICROOS_LOGIN=login)
run = subprocess.Popen([script, "login", "-f", "--", "root"], stdin=dev, stdout=dev, stderr=dev, env=env)
out = b""
start = time.monotonic()
end = start + 20
asked = False
while time.monotonic() < end:
    if pc == "closed" and time.monotonic() < start + 3:
        time.sleep(0.1)
        continue
    ready = select.select([dev_wire, pc_wire, pc_tty], [], [], 0.05)[0]
    if dev_wire in ready:
        data = os.read(dev_wire, 4096)
        out += data
        os.write(pc_wire, data)
    if pc in ("raw", "typing") and not asked and b"Press Enter to log in" in out:
        os.write(dev_wire, b"id\r" if pc == "typing" else b"\x03\r")
        asked = True
    if pc_wire in ready:
        os.write(dev_wire, os.read(pc_wire, 4096)[:16])
    if pc_tty in ready:
        os.read(pc_tty, 4096)
    if not ready and run.poll() is not None:
        break
run.kill()
code = run.wait()
started = b"LOGIN -f -- root" in out
print(code, "login" if started else "no login")
if started and termios.tcgetattr(dev) != before:
    print("terminal settings changed")
