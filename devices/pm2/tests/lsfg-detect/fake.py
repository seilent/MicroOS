import os
import runpy
import signal
import subprocess
import sys
import time

sys.dont_write_bytecode = True
opts = {}
args = sys.argv[1:]
while args[0].startswith("--"):
    key, _, value = args.pop(0)[2:].partition("=")
    opts[key] = value
clock = [float(opts.get("clock", "1000"))]
gettime = time.clock_gettime
time.monotonic = lambda: clock[0]
time.clock_gettime = lambda c: clock[0] if c == time.CLOCK_MONOTONIC else gettime(c)
real_open = os.open
real_fsync = os.fsync
syncs = [0]


def fake_open(path, *a, **k):
    name = os.fsdecode(path)
    if name == opts.get("deny"):
        raise PermissionError(13, "Permission denied", name)
    if "jump" in opts and name.endswith(opts["jump"]):
        clock[0] += 60
    if "client-at" in opts and name.endswith(opts["client-at"]):
        del opts["client-at"]
        client = subprocess.Popen([opts["client"], "600"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                  stderr=subprocess.DEVNULL)
        with open(opts["client"] + ".pid", "w") as f:
            f.write(str(client.pid))
    return real_open(path, *a, **k)


def fake_fsync(fd):
    syncs[0] += 1
    if syncs[0] == int(opts.get("fail-fsync", "0")):
        raise OSError(28, "No space left on device")
    if syncs[0] == int(opts.get("kill-fsync", "0")):
        os.kill(os.getpid(), signal.SIGKILL)
    return real_fsync(fd)


def guarded(name):
    real = getattr(os, name)

    def call(src, dst, *a, **k):
        if os.fsdecode(dst).endswith(".acf"):
            if opts.get("kill") == name:
                os.kill(os.getpid(), signal.SIGKILL)
            if opts.get("fail") == name:
                raise OSError(28, "No space left on device", dst)
        return real(src, dst, *a, **k)

    return call


os.open = fake_open
os.fsync = fake_fsync
os.link = guarded("link")
os.rename = guarded("rename")
sys.argv = args
runpy.run_path(args[0], run_name="__main__")
