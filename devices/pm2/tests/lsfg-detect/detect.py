#!/usr/bin/env python3
import json
import os
import shutil
import signal
import stat
import struct
import subprocess
import sys
import tempfile
import time

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "steam-compat"))
sys.dont_write_bytecode = True
import fixture as fx

tree = os.environ.get("MICROOS_TREE", os.path.join(here, "..", "..", "system_files"))
PROGRAM = os.path.join(tree, "usr/libexec/microos/microos-lsfg")
FAKE = os.path.join(here, "fake.py")
APP = 993090
ACCOUNT = 424242
OTHER = 515151
PKG = 70001
MANIFEST = f"appmanifest_{APP}.acf"
TEMP = "microos-lsfg.tmp"
SEEDED = b"""\
"AppState"
{
\t"appid"\t\t"993090"
\t"Universe"\t\t"1"
\t"name"\t\t"Lossless Scaling"
\t"installdir"\t\t"Lossless Scaling"
\t"StateFlags"\t\t"1026"
\t"buildid"\t\t"0"
\t"SizeOnDisk"\t\t"0"
\t"UserConfig"
\t{
\t\t"BetaKey"\t\t"lsfg-vk"
\t}
}
"""
STEAM = """\
"AppState"
{
\t"appid"\t\t"993090"
\t"Universe"\t\t"1"
\t"LauncherPath"\t\t"C:\\\\Program Files\\\\\u00e9 \\"x\\""
\t"name"\t\t"Lossless Scaling"
\t"StateFlags"\t\t"4"
\t"installdir"\t\t"Lossless Scaling"
\t"LastUpdated"\t\t"1790000000"
\t"UpdateResult"\t\t"0"
\t"ScheduledAutoUpdate"\t\t"0"
\t"InstalledDepots"
\t{
\t\t"993091"
\t\t{
\t\t\t"manifest"\t\t"646829794097725911"
\t\t}
\t}
\t"UserConfig"
\t{
\t\t"language"\t\t"english"
\t}
\t"MountedConfig"
\t{
\t\t"language"\t\t"english"
\t}
}
"""
BETA = '\t\t"BetaKey"\t\t"{}"\n'
LANGUAGE = '\t\t"language"\t\t"english"\n'
OLD = {"version": 1, "owned": "yes", "install": "none", "library": None, "branch": None, "release": None, "usable": None,
       "default_internal": None, "user_layer": False,
       "send": {"auto_sends": 0, "last_boot": None, "last_mono": None, "result": "no-client", "auto_done": False,
                "log_mark": None}}
FLAGS = {"Pending": 0x04, "Expired": 0x08, "CancelledByUser": 0x10, "CancelledByAdmin": 0x20,
         "CancelledByFriendlyFraudLock": 0x400, "NotActivated": 0x800, "PendingRefund": 0x2000,
         "CancelledByPartner": 0x40000, "NonPermanent": 0x80000}
with open("/proc/sys/kernel/random/boot_id") as f:
    BOOT = f.read().strip()
failures = []
clients = []


def check(cond, what):
    if not cond:
        failures.append(what)
        print(f"FAIL: {what}", file=sys.stderr)


def sid(account):
    return str(76561197960265728 + account)


def lic(package=PKG, owner=ACCOUNT, **extra):
    return {"package_id": package, "license_type": 1, "owner_id": owner, **extra}


def until(cond, limit=10):
    end = time.monotonic() + limit
    while not cond():
        if time.monotonic() > end:
            return False
        time.sleep(0.01)
    return True


def holds(pid, path):
    path = os.path.realpath(path)
    try:
        fds = os.listdir(f"/proc/{pid}/fd")
    except OSError:
        return False
    for fd in fds:
        try:
            if os.readlink(f"/proc/{pid}/fd/{fd}") == path:
                return True
        except OSError:
            pass
    return False


def shot(top):
    out = {}
    for d, dirs, files in os.walk(top):
        for name in dirs + files:
            path = os.path.join(d, name)
            st = os.lstat(path)
            data = None
            if stat.S_ISREG(st.st_mode):
                with open(path, "rb") as f:
                    data = f.read()
            out[os.path.relpath(path, top)] = (st.st_ino, st.st_mode, data)
    return out


def program_with(working):
    base = tempfile.mkdtemp()
    for d in ("usr/libexec/microos", "usr/share/microos/lsfg"):
        os.makedirs(os.path.join(base, d))
    shutil.copy2(PROGRAM, os.path.join(base, "usr/libexec/microos"))
    shutil.copytree(os.path.join(tree, "usr/share/microos/python"), os.path.join(base, "usr/share/microos/python"))
    with open(os.path.join(base, "usr/share/microos/lsfg/branches.json"), "w") as f:
        json.dump({"version": 1, "working": working}, f)
    return base, os.path.join(base, "usr/libexec/microos/microos-lsfg")


class Home:
    def __init__(self, program=PROGRAM):
        self.dir = tempfile.mkdtemp()
        self.home = os.path.join(self.dir, "home")
        self.root = os.path.join(self.home, ".local/share/Steam")
        self.state = os.path.join(self.home, ".local/state/microos-lsfg")
        self.stub = os.path.join(self.dir, "stub")
        self.program = program
        self.client = None
        os.makedirs(self.root)
        fx.write(f"{self.stub}/systemctl", "#!/bin/sh\n"
                 f"echo \"$*\" >> '{self.stub}/systemctl.log'\n"
                 f"case \"$*\" in '--user start --no-block --job-mode=fail '*) ;; '--user start'*) "
                 f"echo \"$*\" >> '{self.stub}/bad-start' ;; esac\n"
                 "exit 0\n", 0o755)
        fx.write(f"{self.stub}/steam", f"#!/bin/sh\necho \"$*\" >> '{self.stub}/steam.log'\n", 0o755)

    def login(self, accounts=((ACCOUNT, "1"),)):
        fx.write(f"{self.root}/config/loginusers.vdf", fx.loginusers([(sid(a), most) for a, most in accounts]))

    def users(self, users):
        fx.write(f"{self.root}/config/loginusers.vdf", fx.kv_text({"users": {sid(a): u for a, u in users.items()}}))

    def licenses(self, lics, eresult=1, account=ACCOUNT, data=None):
        body = fx.license_list(lics, eresult)
        fx.write(f"{self.root}/userdata/{account}/config/licensecache",
                 data if data is not None else fx.licensecache(account, body))

    def packages(self, packages=None, magic=0x06565528):
        fx.write(f"{self.root}/appcache/packageinfo.vdf",
                 fx.packageinfo(packages or {PKG: [APP, 5], 70002: [6]}, magic))

    def owned(self, lics=None):
        self.login()
        self.licenses(lics or [lic()])
        self.packages()

    def libraries(self, *extra):
        fx.write(f"{self.root}/steamapps/libraryfolders.vdf", fx.libraryfolders([self.root, *extra]))

    def manifest(self, lib=None, state="4", beta=None, dll=None):
        lib = lib or self.root
        fx.write(f"{lib}/steamapps/appmanifest_{APP}.acf", fx.appmanifest(APP, beta=beta, state=state))
        if dll is not False:
            fx.write(f"{lib}/steamapps/common/Lossless Scaling/Lossless.dll", fx.lossless() if dll is None else dll)

    def ready(self, lics=None):
        self.owned(lics)
        os.makedirs(f"{self.root}/steamapps", exist_ok=True)

    def steam_manifest(self, lib=None, data=STEAM, dll=None, mode=0o755):
        lib = lib or self.root
        fx.write(f"{lib}/steamapps/{MANIFEST}", data.encode(), mode)
        fx.write(f"{lib}/steamapps/common/Lossless Scaling/Lossless.dll", fx.lossless_33() if dll is None else dll)

    def uninstall(self, lib=None):
        os.remove(f"{lib or self.root}/steamapps/{MANIFEST}")

    def acf(self, lib=None):
        try:
            with open(f"{lib or self.root}/steamapps/{MANIFEST}", "rb") as f:
                return f.read()
        except (FileNotFoundError, NotADirectoryError):
            return None

    def temp(self, lib=None):
        return os.path.lexists(f"{lib or self.root}/steamapps/{TEMP}")

    def record(self, account=ACCOUNT):
        try:
            with open(f"{self.state}/account-{account}", "rb") as f:
                return f.read().decode("utf-8", "replace")
        except (FileNotFoundError, IsADirectoryError):
            return None

    def put_record(self, data, account=ACCOUNT):
        fx.write(f"{self.state}/account-{account}", data, 0o600)

    def put_state(self, value):
        fx.write(f"{self.state}/state.json", value if isinstance(value, str) else json.dumps(value), 0o600)

    def program_file(self, exe):
        os.makedirs(os.path.dirname(exe), exist_ok=True)
        shutil.copy2(shutil.which("sleep"), exe)

    def start_late(self):
        exe = f"{self.root}/steamrtarm64/steam"
        self.program_file(exe)
        self.run("start", fake=[f"--client={exe}", f"--client-at={TEMP}"])
        try:
            with open(f"{exe}.pid") as f:
                pid = int(f.read())
        except FileNotFoundError:
            check(False, f"no client was started: {self.rc} {self.err}")
            return
        try:
            check(os.readlink(f"/proc/{pid}/exe") == os.path.realpath(exe), "the client is gone")
        finally:
            os.kill(pid, signal.SIGKILL)
        check(until(lambda: self.linked(pid) is None), f"client {pid} stays")

    def linked(self, pid):
        try:
            return os.readlink(f"/proc/{pid}/exe")
        except OSError:
            return None

    def process(self, exe):
        self.program_file(exe)
        self.client = subprocess.Popen([exe, "600"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                       stderr=subprocess.DEVNULL)
        clients.append(self.client)

    def stop_client(self):
        if self.client:
            self.client.kill()
            self.client.wait()
            self.client = None

    def hold_lock(self):
        os.makedirs(self.state, mode=0o700, exist_ok=True)
        lock, held = f"{self.state}/lock", os.path.join(self.dir, "held")
        fx.write(lock, "", 0o600)
        holder = subprocess.Popen([sys.executable, "-c", "import fcntl, os, sys\n"
                                   "fd = os.open(sys.argv[1], os.O_RDWR)\nfcntl.flock(fd, fcntl.LOCK_EX)\n"
                                   "open(sys.argv[2], 'w').close()\nsys.stdin.read()\n", lock, held],
                                  stdin=subprocess.PIPE)
        check(until(lambda: os.path.exists(held)), "lock holder did not take the lock")
        return holder

    def env(self, extra=None):
        e = {"HOME": self.home, "PATH": f"{self.stub}:/usr/bin:/bin"}
        e.update(extra or {})
        return e

    def spawn(self, *args, env=None, fake=None):
        cmd = [self.program, *args] if fake is None else [sys.executable, FAKE, *fake, self.program, *args]
        return subprocess.Popen(cmd, env=self.env(env), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    def collect(self, p):
        try:
            self.out, self.err = p.communicate(timeout=60)
        finally:
            if p.poll() is None:
                p.kill()
                p.communicate()
        self.rc = p.returncode
        return self.rc

    def run(self, *args, env=None, fake=None):
        return self.collect(self.spawn(*args, env=env, fake=fake))

    def has(self, text):
        return any(text in line for line in self.err.splitlines())

    def st(self):
        with open(f"{self.state}/state.json") as f:
            return json.load(f)

    def lines(self, name):
        try:
            with open(f"{self.stub}/{name}") as f:
                return f.read().splitlines()
        except FileNotFoundError:
            return []

    def clean(self):
        check(not self.lines("bad-start"), f"start without --job-mode=fail: {self.lines('bad-start')}")
        check(not self.lines("steam.log"), f"steam was run: {self.lines('steam.log')}")
        self.stop_client()
        shutil.rmtree(self.dir)


def owned_of(h):
    h.run("detect")
    check(h.rc == 0, f"detect rc {h.rc}: {h.err}")
    return h.st()["owned"]


def case_owned():
    h = Home()
    h.owned()
    check(owned_of(h) == "yes", f"own license: {h.st()} {h.err}")
    check(h.has(f"owned unknown -> yes (own license, package {PKG})"), f"own license line: {h.err}")
    mode = stat.S_IMODE(os.stat(f"{h.state}/state.json").st_mode)
    dmode = stat.S_IMODE(os.stat(h.state).st_mode)
    check(mode == 0o600 and dmode == 0o700, f"state file mode {mode:o}, dir {dmode:o}")
    check(sorted(os.listdir(h.state)) == ["lock", "state.json"], f"state dir {os.listdir(h.state)}")
    family = Home()
    family.owned([lic(owner=OTHER, flags=0x4000)])
    check(owned_of(family) == "yes" and family.has(f"owned unknown -> yes (family license, package {PKG})"),
          f"family license: {family.st()} {family.err}")
    family.clean()
    h.licenses([lic(flags=0x200 | 0x100000)])
    check(owned_of(h) == "yes", "harmless flags count as owned")
    for name, value in FLAGS.items():
        h.licenses([lic(flags=value | 0x200)])
        check(owned_of(h) == "no" and h.has(f"license flags {name}"), f"flag {name}: {h.st()['owned']} {h.err}")
        h.licenses([lic()])
        check(owned_of(h) == "yes", f"owned again after {name}")
    h.licenses([lic(flags=0x08), lic(flags=0x4000, owner=OTHER)])
    check(owned_of(h) == "yes", "a usable family license next to an expired own one")
    h.licenses([lic(package=70002)])
    owned_of(h)
    h.licenses([lic(owner=OTHER), lic()])
    check(owned_of(h) == "yes" and h.has("(own license"), f"an own license after a family one: {h.err}")
    h.licenses([lic(minute_limit=120, minutes_used=120)])
    check(owned_of(h) == "no" and h.has("minute limit used up"), f"minute limit used up: {h.err}")
    h.licenses([lic(minute_limit=120, minutes_used=30)])
    check(owned_of(h) == "yes", "minutes left count as owned")
    h.licenses([lic(minute_limit=-1, minutes_used=50)])
    check(owned_of(h) == "yes", "a negative minute limit is no limit")
    h.licenses([lic(package=70002)])
    check(owned_of(h) == "no" and h.has(f"no license for a package listing {APP}"), f"not owned: {h.err}")
    h.licenses([lic()], eresult=2)
    check(owned_of(h) == "unknown" and h.has("eresult 2"), f"eresult not OK: {h.err}")
    h.licenses([lic()], eresult=None)
    check(owned_of(h) == "unknown", "no eresult")
    h.clean()


def case_unknown():
    h = Home()
    h.owned()
    path = f"{h.root}/userdata/{ACCOUNT}/config/licensecache"
    body = fx.license_list([lic()])
    cases = {"crc": fx.licensecache(ACCOUNT, body, crc=7), "account": fx.licensecache(ACCOUNT + 1, body),
             "truncated": fx.licensecache(ACCOUNT, body[:-2])}
    sub = fx.varint(1 << 3) + fx.varint(PKG) + fx.varint(7 << 3 | 5) + struct.pack("<I", FLAGS["Expired"])
    wire = fx.varint(1 << 3) + fx.varint(1) + fx.varint(2 << 3 | 2) + fx.varint(len(sub)) + sub
    cases["flags wire type"] = fx.licensecache(ACCOUNT, wire)
    for name, data in cases.items():
        h.licenses([], data=data)
        check(owned_of(h) == "unknown", f"licensecache {name}: {h.st()['owned']}")
    h.licenses([lic()])
    check(owned_of(h) == "yes", "licensecache back")
    h.packages(magic=0x06565526)
    check(owned_of(h) == "unknown" and h.has("magic 0x06565526"), f"packageinfo bad magic: {h.err}")
    h.packages()
    check(owned_of(h) == "yes", "packageinfo back")
    for p in (path, f"{h.root}/appcache/packageinfo.vdf"):
        with open(p, "r+b") as f:
            f.truncate((16 << 20) + 1)
        check(owned_of(h) == "unknown" and h.has("over 16777216"), f"oversized {p}: {h.err}")
        h.owned()
        check(owned_of(h) == "yes", f"{p} back")
    os.remove(path)
    os.mkfifo(path)
    t0 = time.monotonic()
    check(owned_of(h) == "unknown" and time.monotonic() - t0 < 5, "licensecache FIFO")
    os.remove(path)
    h.licenses([lic()])
    check(owned_of(h) == "yes", "licensecache back after the FIFO")
    os.remove(f"{h.root}/appcache/packageinfo.vdf")
    check(owned_of(h) == "unknown" and h.has("appcache/packageinfo.vdf missing"), f"no packageinfo: {h.err}")
    h.clean()


def case_login_later():
    h = Home()
    h.packages()
    h.licenses([lic()])
    check(owned_of(h) == "unknown" and not any("account@" in c for c in h.lines("systemctl.log")),
          f"no loginusers.vdf: {h.st()} {h.lines('systemctl.log')}")
    h.login([(OTHER, "0"), (ACCOUNT, "1")])
    check(owned_of(h) == "yes", f"loginusers.vdf created: {h.st()} {h.err}")
    starts = [c for c in h.lines("systemctl.log")
              if c.startswith("--user start --no-block --job-mode=fail microos-lsfg-account@")]
    check(starts and all(f"microos-lsfg-account@{a}.path" in starts[-1].split() for a in (OTHER, ACCOUNT)),
          f"account path units: {starts}")
    h.login([(ACCOUNT, "0")])
    check(owned_of(h) == "yes", f"the only account, MostRecent 0: {h.st()} {h.err}")
    h.login([(OTHER, "0"), (ACCOUNT, "0")])
    check(owned_of(h) == "unknown" and h.has("no MostRecent account and no single newest Timestamp"),
          f"no MostRecent, same Timestamp: {h.err}")
    h.clean()
    h = Home()
    h.login()
    h.packages()
    check(owned_of(h) == "unknown", f"no licensecache: {h.st()}")
    check(any(f"microos-lsfg-account@{ACCOUNT}.path" in c for c in h.lines("systemctl.log")),
          "account path unit before the licensecache exists")
    h.licenses([lic()])
    check(owned_of(h) == "yes", "licensecache appearing later")
    h.clean()


def case_account():
    h = Home()
    h.packages()
    h.licenses([lic()])
    h.licenses([lic(package=70002, owner=OTHER)], account=OTHER)
    pm2 = {"AccountName": "a", "PersonaName": "p", "RememberPassword": "1", "WantsOfflineMode": "0",
           "SkipOfflineModeWarning": "0", "AutoLogin": "1", "timestamp": "1790000000"}
    for name, users, want in (
            ("one account without MostRecent", {ACCOUNT: pm2}, "yes"),
            ("one account without Timestamp", {ACCOUNT: {"AccountName": "a"}}, "yes"),
            ("this one newest", {OTHER: {"Timestamp": "1790000000"}, ACCOUNT: {"Timestamp": "1790000001"}}, "yes"),
            ("the other newest", {OTHER: {"Timestamp": "1790000002"}, ACCOUNT: {"Timestamp": "1790000001"}}, "no"),
            ("two accounts, one with a Timestamp", {OTHER: {"AccountName": "b"}, ACCOUNT: {"Timestamp": "1"}}, "yes"),
            ("MostRecent over Timestamp", {OTHER: {"MostRecent": "0", "Timestamp": "1790000009"},
                                           ACCOUNT: {"MostRecent": "1", "Timestamp": "1790000001"}}, "yes"),
            ("keys in other case", {OTHER: {"TIMESTAMP": "1790000009"}, ACCOUNT: {"mostrecent": "1", "timestamp": "1"}},
             "yes"),
            ("Timestamp in other case", {OTHER: {"TimeStamp": "5"}, ACCOUNT: {"TIMESTAMP": "6"}}, "yes")):
        h.users(users)
        check(owned_of(h) == want, f"{name}: {h.st()['owned']} {h.err}")
    for name, users, line in (
            ("no accounts", {}, "no account in config/loginusers.vdf"),
            ("same Timestamp", {OTHER: {"Timestamp": "7"}, ACCOUNT: {"Timestamp": "7"}}, "no single newest Timestamp"),
            ("no Timestamp", {OTHER: {"Timestamp": "x"}, ACCOUNT: {}}, "no single newest Timestamp")):
        h.users({ACCOUNT: pm2})
        check(owned_of(h) == "yes", f"before {name}: {h.st()['owned']} {h.err}")
        h.users(users)
        check(owned_of(h) == "unknown" and h.has(line), f"{name}: {h.st()['owned']} {h.err}")
    h.clean()


def case_install():
    h = Home()
    sd = os.path.join(h.dir, "run/media/micro/SD card")
    dotdot = os.path.join(h.dir, "x/../dd")
    lead = "/../.." + os.path.join(h.dir, "lead")
    h.libraries(sd, dotdot, lead)
    h.owned()
    h.run("detect")
    st = h.st()
    check(st["install"] == "none" and st["library"] is None and st["branch"] is None and st["usable"] is None
          and st["release"] is None,
          f"none: {st}")
    units = [c for c in h.lines("systemctl.log") if "microos-lsfg-library@" in c]
    check(len(units) == 1 and len([u for u in units[0].split() if u.startswith("microos-lsfg-library@")]) == 3
          and h.has(f"{dotdot}: a .. component, not watched"), f"library units with a .. path {units} {h.err}")
    escape = shutil.which("systemd-escape")
    if escape:
        names = [subprocess.run([escape, "--path", p], capture_output=True, text=True).stdout.strip()
                 for p in (h.root, sd, lead)]
        want = [f"microos-lsfg-library@{n}.path" for n in names]
        check(units and all(w in units[-1].split() for w in want), f"library path units {units} want {want}")
        refused = subprocess.run([escape, "--path", dotdot], capture_output=True, text=True).returncode
        check(refused != 0, f"systemd-escape --path {dotdot} exit {refused}")
    check(units and "\\x20" in units[-1] and "-.local-share-Steam.path" in units[-1], f"library unit names {units}")
    flat = os.path.join(h.dir, "lead").strip("/").replace("/", "-")
    check(units and f"microos-lsfg-library@{flat}.path" in units[-1].split(), f"leading .. dropped: {units}")
    h.manifest()
    h.run("detect")
    st = h.st()
    check(st["install"] == "installed" and st["library"] == h.root and st["branch"] == ""
          and st["usable"] is True and st["release"] == "3.2.2.0",
          f"installed internal: {st}")
    check(st["default_internal"] is None, f"default_internal {st['default_internal']}")
    os.remove(f"{h.root}/steamapps/appmanifest_{APP}.acf")
    h.manifest(sd, beta="lsfg-vk")
    h.run("detect")
    st = h.st()
    check(st["install"] == "installed" and st["library"] == sd and st["branch"] == "lsfg-vk"
          and st["usable"] is True, f"installed SD, lsfg-vk branch: {st}")
    for beta in ("public", "beta", "legacy_3.2"):
        for dll, ok, release in ((fx.lossless(), True, "3.2.2.0"), (fx.lossless_33(), False, "3.3.0.0")):
            h.manifest(sd, beta=beta, dll=dll)
            h.run("detect")
            st = h.st()
            check(st["branch"] == beta and st["usable"] is ok and st["release"] == release,
                  f"installed SD, {beta} branch, {release}: {st}")
    os.remove(f"{sd}/steamapps/common/Lossless Scaling/Lossless.dll")
    h.run("detect")
    check(h.st()["install"] == "installing", f"manifest without DLL: {h.st()}")
    h.manifest(sd, state="1026")
    h.run("detect")
    check(h.st()["install"] == "installing", f"not fully installed: {h.st()}")
    h.manifest(sd, state="4")
    os.remove(f"{sd}/steamapps/common/Lossless Scaling/Lossless.dll")
    os.mkfifo(f"{sd}/steamapps/common/Lossless Scaling/Lossless.dll")
    h.run("detect")
    check(h.st()["install"] == "installing", f"DLL a FIFO: {h.st()}")
    fx.write(f"{h.root}/steamapps/libraryfolders.vdf", '"libraryfolders"\n{\n')
    h.run("detect")
    check(h.st()["install"] == "none" and h.has("only the internal library is read"), f"bad libraryfolders.vdf: {h.err}")
    layer = f"{h.home}/.local/share/vulkan/implicit_layer.d/VkLayer_LSFGVK_frame_generation.json"
    check(h.st()["user_layer"] is False, "no home layer")
    fx.write(layer, "{}")
    h.run("detect")
    check(h.st()["user_layer"] is True and h.has("user_layer False -> True"), f"home layer: {h.st()} {h.err}")
    h.clean()


def case_start():
    h = Home()
    h.ready()
    h.libraries()
    h.run("detect")
    check(h.st()["start"] == {"want": "auto", "failed": None} and h.record() is None and h.acf() is None,
          f"detect before the install: {h.st()} {h.record()}")
    h.run("start")
    st = h.st()
    path = f"{h.root}/steamapps/{MANIFEST}"
    check(h.rc == 0 and h.acf() == SEEDED, f"manifest written: {h.rc} {h.acf()} {h.err}")
    check(stat.S_IMODE(os.stat(path).st_mode) == 0o755 and os.stat(path).st_nlink == 1, f"manifest stat {os.stat(path)}")
    check(h.record() == "seeded" and stat.S_IMODE(os.stat(f"{h.state}/account-{ACCOUNT}").st_mode) == 0o600,
          f"install record {h.record()}")
    check(sorted(os.listdir(f"{h.root}/steamapps")) == [MANIFEST, "libraryfolders.vdf"],
          f"steamapps after the install: {os.listdir(h.root + '/steamapps')}")
    check(st["install"] == "installing" and st["library"] == h.root and st["start"] == {"want": None, "failed": None},
          f"state after the install: {st}")
    check(h.out == "" and len(h.err.splitlines()) == 1 and h.has("manifest written for Steam to install branch lsfg-vk"),
          f"start output: {h.out} {h.err}")
    h.run("detect")
    check(h.st()["install"] == "installing" and h.record() == "seeded" and h.acf() == SEEDED and h.err == "",
          f"detect after the install: {h.st()} {h.record()} {h.err}")
    h.clean()
    h = Home()
    h.ready([lic(owner=OTHER), lic()])
    h.run("start")
    check(h.rc == 0 and h.acf() == SEEDED and h.record() == "seeded", f"first run, own after family: {h.rc} {h.err}")
    check(not h.lines("systemctl.log"), f"start runs systemctl: {h.lines('systemctl.log')}")
    h.clean()


def case_start_steps():
    h = Home()
    h.ready()
    h.run("start", fake=["--kill=link"])
    check(h.rc == -9 and h.record() == "seeded" and h.acf() is None and h.temp(),
          f"record and temp file before the manifest: {h.rc} {h.record()} {h.acf()}")
    h.run("start")
    check(h.rc == 0 and not h.temp() and h.acf() is None and h.record() == "seeded",
          f"leftover temp file, record kept: {h.rc} {h.temp()} {h.acf()} {h.err}")
    h.clean()
    h = Home()
    h.ready()
    fx.write(f"{h.root}/steamapps/{TEMP}", '"AppState"\n{\n')
    h.process(f"{h.root}/steamrtarm64/steam")
    h.run("start")
    check(h.temp() and h.acf() is None, f"leftover temp file with a client: {h.err}")
    h.stop_client()
    holder = h.hold_lock()
    try:
        h.run("start")
        check(h.rc == 1 and h.temp(), f"temp file removed without the lock: {h.rc} {h.err}")
    finally:
        holder.stdin.close()
        holder.wait()
    h.run("start")
    check(not h.temp() and h.acf() == SEEDED, f"install after a leftover temp file: {h.acf()} {h.err}")
    h.clean()
    for n in range(1, 20):
        h = Home()
        h.ready()
        h.run("start", fake=[f"--kill-fsync={n}"])
        rc, acf, record = h.rc, h.acf(), h.record()
        check(acf in (None, SEEDED) and (acf is None or record == "seeded"), f"killed at fsync {n}: {acf} {record}")
        h.clean()
        if rc == 0:
            break
        check(rc == -9, f"killed at fsync {n}: rc {rc}")
    check(rc == 0 and n > 4 and acf == SEEDED, f"start makes {n - 1} fsyncs, rc {rc}")


def put_list(h, data):
    fx.write(f"{h.root}/steamapps/libraryfolders.vdf", data)


def card_out(h):
    card = os.path.join(h.dir, "card")
    put_list(h, fx.kv_text({"libraryfolders": {"0": {"path": h.root, "apps": {"228980": "1"}},
                                               "1": {"path": card, "apps": {"5": "1", str(APP): "11517460"}}}}))


def other_library(h):
    sd = os.path.join(h.dir, "sd")
    h.libraries(sd)
    h.steam_manifest(sd)


def list_fifo(h):
    os.mkfifo(f"{h.root}/steamapps/libraryfolders.vdf")


def list_link(h):
    h.libraries()
    os.rename(f"{h.root}/steamapps/libraryfolders.vdf", f"{h.dir}/list")
    os.symlink(f"{h.dir}/list", f"{h.root}/steamapps/libraryfolders.vdf")


def steamapps_link(h):
    os.rename(f"{h.root}/steamapps", f"{h.dir}/apps")
    os.symlink(f"{h.dir}/apps", f"{h.root}/steamapps")


def record_link(h):
    os.makedirs(h.state, mode=0o700)
    os.symlink("nowhere", f"{h.state}/account-{ACCOUNT}")


def no_start(name, setup, program=PROGRAM, fake=None, want=(None,)):
    h = Home(program)
    h.ready()
    setup(h)
    before = shot(h.root), h.acf(), os.path.lexists(f"{h.state}/account-{ACCOUNT}")
    h.run("start", fake=fake)
    check(h.rc == 0 and shot(h.root) == before[0], f"start, {name}: rc {h.rc}, Steam folder changed, {h.err}")
    check(h.record() != "seeded" or before[2], f"start, {name}: a seeded record was made")
    h.run("detect")
    check(h.rc == 0 and shot(h.root) == before[0] and h.st()["start"]["want"] in want,
          f"detect, {name}: rc {h.rc} {h.st()} {h.err}")
    h.clean()


def case_start_blocked():
    cases = [
        ("family license", lambda h: h.licenses([lic(owner=OTHER)])),
        ("no login", lambda h: os.remove(f"{h.root}/config/loginusers.vdf")),
        ("no licensecache", lambda h: os.remove(f"{h.root}/userdata/{ACCOUNT}/config/licensecache")),
        ("no packageinfo", lambda h: os.remove(f"{h.root}/appcache/packageinfo.vdf")),
        ("not owned", lambda h: h.licenses([lic(package=70002)])),
        ("refund pending", lambda h: h.licenses([lic(flags=FLAGS["PendingRefund"])])),
        ("seeded record", lambda h: h.put_record("seeded")),
        ("seen record", lambda h: h.put_record("seen")),
        ("empty record", lambda h: h.put_record("")),
        ("damaged record", lambda h: h.put_record(b"\0\xff" * 9)),
        ("record a folder", lambda h: os.makedirs(f"{h.state}/account-{ACCOUNT}")),
        ("record a dangling link", record_link),
        ("manifest in the home library", lambda h: h.steam_manifest()),
        ("damaged manifest in the home library", lambda h: fx.write(f"{h.root}/steamapps/{MANIFEST}", "{")),
        ("empty manifest in the home library", lambda h: fx.write(f"{h.root}/steamapps/{MANIFEST}", "")),
        ("manifest in another library", other_library),
        ("card with the app out", card_out),
        ("libraryfolders.vdf cut", lambda h: put_list(h, '"libraryfolders"\n{\n')),
        ("libraryfolders.vdf empty", lambda h: put_list(h, "")),
        ("libraryfolders.vdf without its block", lambda h: put_list(h, '"libraryfolders"\t\t"x"\n')),
        ("libraryfolders.vdf apps no block",
         lambda h: put_list(h, fx.kv_text({"libraryfolders": {"0": {"path": h.root, "apps": "x"}}}))),
        ("libraryfolders.vdf a FIFO", list_fifo),
        ("libraryfolders.vdf a link", list_link),
        ("no steamapps", lambda h: os.rmdir(f"{h.root}/steamapps")),
        ("steamapps a link", steamapps_link),
        ("steamapps a file", lambda h: (os.rmdir(f"{h.root}/steamapps"), fx.write(f"{h.root}/steamapps", "")))]
    for name, setup in cases:
        no_start(name, setup)
    h = Home()
    h.ready()
    put_list(h, fx.kv_text({"libraryfolders": {"0": {"path": h.root, "apps": {str(APP): "11517460"}}}}))
    for mode in ("detect", "start"):
        h.run(mode)
        check(h.rc == 0 and h.acf() is None and h.record() is None and h.st()["start"]["want"] is None,
              f"left over entry of a library that is there, {mode}: {h.st()} {h.err}")
    h.run("send", "manual")
    h.run("start")
    check(h.rc == 0 and h.acf() == SEEDED and h.record() == "seeded",
          f"left over entry of a library that is there, request: {h.st()} {h.err}")
    h.clean()
    for working in ([], "lsfg-vk", ['a"b'], [7]):
        base, program = program_with(working)
        no_start(f"branches {working!r}", lambda h: None, program)
        shutil.rmtree(base)
    base, program = program_with([])
    os.remove(os.path.join(base, "usr/share/microos/lsfg/branches.json"))
    no_start("no branches.json", lambda h: None, program)
    shutil.rmtree(base)
    for path in ("steamapps/libraryfolders.vdf", "config/loginusers.vdf", f"userdata/{ACCOUNT}/config/licensecache",
                 "appcache/packageinfo.vdf"):
        no_start(f"budget spent at {path}", lambda h: (h.libraries(), h.put_record("seen")), fake=[f"--jump=/Steam/{path}"])
        h = Home()
        h.ready()
        h.libraries()
        before = shot(h.root)
        h.run("start", fake=[f"--jump=/Steam/{path}"])
        check(h.rc == 0 and shot(h.root) == before and os.listdir(h.state) == ["lock"] and h.has("time budget spent"),
              f"budget spent at {path}: {h.rc} {os.listdir(h.state)} {h.err}")
        h.run("start")
        check(h.acf() == SEEDED, f"start in budget after {path}: {h.err}")
        h.clean()


def case_start_busy():
    for name, exe, gone in (("client", "home/.local/share/Steam/steamrtarm64/steam", False),
                            ("replaced client", "home/.local/share/Steam/steamrtarm64/steam", True),
                            ("steamwebhelper", "bin/steamwebhelper", False)):
        h = Home()
        h.ready()
        h.process(os.path.join(h.dir, exe))
        if gone:
            os.remove(os.path.join(h.dir, exe))
            fx.write(os.path.join(h.dir, exe), "new", 0o755)
        before = shot(h.root)
        h.run("start")
        check(h.rc == 0 and shot(h.root) == before and not os.path.exists(h.state) and h.has("Steam still runs"),
              f"{name} running: {h.rc} {h.err}")
        h.stop_client()
        h.run("start")
        check(h.acf() == SEEDED, f"{name} gone: {h.err}")
        h.clean()
    h = Home()
    h.ready()
    holder = h.hold_lock()
    try:
        before = shot(h.root)
        t0 = time.monotonic()
        h.run("start")
        took = time.monotonic() - t0
        check(h.rc == 1 and shot(h.root) == before and os.listdir(h.state) == ["lock"] and h.has("lock held for 1 s")
              and 0.9 < took < 20, f"lock held: {h.rc} {took:.2f} s {os.listdir(h.state)} {h.err}")
    finally:
        holder.stdin.close()
        holder.wait()
    h.run("start")
    check(h.acf() == SEEDED, f"lock free again: {h.err}")
    h.clean()


def case_uninstalled():
    old = {**OLD, "install": "installed", "library": "/x", "branch": "", "usable": True}
    states = (("kept", lambda h: None), ("deleted", lambda h: os.remove(f"{h.state}/state.json")),
              ("damaged", lambda h: h.put_state("{not json")), ("no object", lambda h: h.put_state([])),
              ("empty", lambda h: h.put_state("")), ("want auto", lambda h: h.put_state({"start": {"want": "auto"}})),
              ("want request, damaged", lambda h: h.put_state({"send": [], "start": {"want": "request"}})),
              ("of the old version", lambda h: h.put_state(old)))
    for name, damage in states:
        for first in ("detect", "start"):
            h = Home()
            h.ready()
            h.run("start")
            check(h.acf() == SEEDED, f"install: {h.err}")
            h.manifest(beta="lsfg-vk")
            h.run("detect")
            check(h.st()["install"] == "installed" and h.record() == "seeded", f"installed: {h.st()} {h.record()}")
            h.uninstall()
            damage(h)
            for mode in (first, "start", "detect", "start"):
                h.run(mode)
                check(h.rc == 0 and h.acf() is None and h.record() == "seeded" and h.st()["start"]["want"] is None,
                      f"uninstalled, state.json {name}, {mode}: {h.acf()} {h.record()} {h.st()} {h.err}")
            h.clean()
    h = Home()
    h.ready()
    h.login([(OTHER, "0"), (ACCOUNT, "1")])
    h.manifest()
    h.run("start")
    check(h.record() == "seen" and h.record(OTHER) == "seen", f"records of an own install: {os.listdir(h.state)}")
    h.uninstall()
    os.remove(f"{h.state}/state.json")
    h.run("start")
    check(h.acf() is None and h.st()["install"] == "none", f"own install removed: {h.acf()} {h.err}")
    h.login([(OTHER, "1"), (ACCOUNT, "0")])
    h.licenses([lic(owner=OTHER)], account=OTHER)
    for mode in ("start", "detect", "start"):
        h.run(mode)
        check(h.acf() is None, f"removed, the other account logs in, {mode}: {h.st()} {h.err}")
    check(h.st()["owned"] == "yes" and h.st()["start"]["want"] is None, f"the other account: {h.st()}")
    h.clean()
    h = Home()
    h.ready()
    h.manifest(state="1026", dll=False)
    h.run("detect")
    h.uninstall()
    h.run("start")
    check(h.record() == "seen" and h.acf() is None, f"install cancelled by the owner: {h.record()} {h.acf()}")
    h.clean()


def case_earlier_install():
    gone = {"library": "/x", "branch": "", "usable": True}
    sends = OLD["send"]
    for name, old in (("installed", {**OLD, **gone, "install": "installed"}),
                      ("installing", {**OLD, **gone, "install": "installing"}),
                      ("auto_done", {**OLD, "send": {**sends, "auto_done": True}}),
                      ("damaged auto_done", {**OLD, "send": {**sends, "auto_done": "x"}})):
        for first in ("start", "detect"):
            h = Home()
            h.ready()
            h.put_state(old)
            for mode in (first, "start", "start"):
                h.run(mode)
                check(h.rc == 0 and h.record() == "seen" and h.acf() is None and h.st()["install"] == "none",
                      f"old state {name}, {mode}: {h.record()} {h.acf()} {h.st()} {h.err}")
            h.clean()
        h = Home()
        h.ready()
        h.put_state(old)
        os.remove(f"{h.root}/config/loginusers.vdf")
        for mode in ("start", "detect", "detect"):
            h.run(mode)
            check(h.rc == 0 and h.st() == old and h.acf() is None, f"old state {name}, no login, {mode}: {h.st()} {h.err}")
        h.login()
        h.run("start")
        check(h.record() == "seen" and h.acf() is None, f"old state {name}, login back: {h.record()} {h.acf()}")
        h.clean()


def case_damaged_state():
    whole = {**OLD, "start": {"want": None, "failed": None}}
    cases = ["", "{not json", "[]", "7", '"x"', "{}", {k: v for k, v in whole.items() if k != "install"},
             {k: v for k, v in whole.items() if k != "send"}, {**whole, "install": "gone"}, {**whole, "install": None},
             {**whole, "send": []}, {**whole, "send": None}, {**whole, "send": {"last_mono": "x"}},
             {**whole, "send": {"result": 5}}, {**whole, "owned": 1}, {**whole, "start": []},
             {**whole, "start": {"want": "now"}}, {**whole, "start": {"failed": 7}}]
    for value in cases:
        for first in ("start", "detect"):
            h = Home()
            h.ready()
            h.put_state(value)
            for mode in (first, "start", "start"):
                h.run(mode)
                check(h.rc == 0 and h.record() == "seen" and h.acf() is None and h.st()["start"]["want"] is None,
                      f"damaged state {value!r}, {mode}: {h.record()} {h.acf()} {h.err}")
            h.clean()
    for name, setup in (("a folder", lambda h: os.makedirs(f"{h.state}/state.json")),
                        ("a link", lambda h: (os.makedirs(h.state), os.symlink("x", f"{h.state}/state.json")))):
        h = Home()
        h.ready()
        setup(h)
        h.run("start")
        check(h.acf() is None and h.record() == "seen", f"state.json {name}: {h.rc} {h.record()} {h.err}")
        h.clean()


def case_records_first():
    licenses = f"userdata/{ACCOUNT}/config/licensecache"
    installed = {**OLD, "install": "installed", "library": "/x", "branch": "", "usable": True}
    for name, setup in (("installed", lambda h: h.manifest()), ("earlier install", lambda h: h.put_state(installed))):
        for how in ("unknown owner", "budget spent"):
            h = Home()
            h.ready()
            setup(h)
            if how == "unknown owner":
                os.remove(f"{h.root}/{licenses}")
            h.run("start", fake=None if how == "unknown owner" else [f"--jump=/Steam/{licenses}"])
            check(h.rc == 0 and h.record() == "seen", f"{name}, {how}: {h.rc} {h.record()} {h.err}")
            h.clean()
    h = Home()
    h.ready()
    h.manifest()
    h.run("detect")
    before = h.st()
    h.run("start", fake=[f"--jump=/Steam/{licenses}"])
    check(h.rc == 0 and h.err == "" and h.st() == before, f"start reads the licenses for nothing: {h.st()} {h.err}")
    h.clean()
    h = Home()
    h.ready()
    h.manifest()
    h.run("start", fake=["--fail-fsync=1"])
    check(h.rc == 1 and h.record() is not None, f"seen record, sync fails: {h.rc} {h.record()} {h.err}")
    h.uninstall()
    h.run("start")
    check(h.acf() is None, f"removed after a failed sync: {h.acf()}")
    h.clean()
    h = Home()
    h.ready()
    h.run("start", fake=["--fail-fsync=1"])
    check(h.rc == 0 and h.record() is None and h.acf() is None and h.st()["start"]["failed"] == "not-written",
          f"seeded record, sync fails: {h.rc} {h.record()} {h.st()} {h.err}")
    h.clean()
    for mode in ("start", "detect"):
        h = Home()
        h.ready()
        h.manifest()
        h.run(mode, fake=["--jump=/Lossless Scaling/Lossless.dll"])
        check(h.rc == 0 and h.record() == "seen" and h.has("time budget spent on the install state"),
              f"DLL past the budget, {mode}: {h.rc} {h.record()} {h.err}")
        h.uninstall()
        h.run("start")
        check(h.acf() is None and h.record() == "seen", f"removed after a slow DLL, {mode}: {h.acf()} {h.err}")
        h.clean()
    h = Home()
    h.ready()
    h.login([(OTHER, "0"), (ACCOUNT, "1")])
    h.manifest()
    h.run("start", fake=["--fail-fsync=1"])
    check(h.rc == 1 and h.record(OTHER) is not None and h.record() == "seen" and h.has("No space left"),
          f"first of two records fails: {h.rc} {os.listdir(h.state)} {h.err}")
    h.clean()


def case_owner_asked():
    for name, text in (("missing", None), ("damaged", "{not json")):
        for lics, owned in (([lic()], "yes"), ([lic(package=70002)], "no"), (None, None)):
            h = Home()
            h.ready(lics)
            h.manifest()
            h.put_record("seen")
            if text is not None:
                h.put_state(text)
            if owned is None:
                os.remove(f"{h.root}/userdata/{ACCOUNT}/config/licensecache")
            before = shot(h.state)
            h.run("start")
            if owned is None:
                after = shot(h.state)
                after.pop("lock", None)
                check(h.rc == 0 and after == before, f"state.json {name}, unknown owner: {h.rc} {after} {h.err}")
            else:
                check(h.rc == 0 and h.st()["owned"] == owned and h.st()["install"] == "installed",
                      f"state.json {name}, owned {owned}: {h.rc} {h.st()} {h.err}")
            h.clean()


def case_wish_uninstalled():
    for card in (False, True):
        for between in ((), ("detect",)):
            for leave in (("uninstall", "unlist") if card else ("uninstall",)):
                name = f"card {card}, {leave}, between {between}"
                h = Home()
                h.ready()
                lib = os.path.join(h.dir, "sd") if card else h.root
                h.libraries(*([lib] if card else []))
                h.steam_manifest(lib)
                h.run("send", "manual")
                check(h.st()["start"]["want"] == "request", f"{name}, pressed: {h.st()}")
                if leave == "uninstall":
                    h.uninstall(lib)
                else:
                    h.libraries()
                before = shot(h.dir + "/home/.local/share"), h.acf(lib)
                for mode in (*between, "start", "start"):
                    h.run(mode)
                    check(h.rc == 0 and (shot(h.dir + "/home/.local/share"), h.acf(lib)) == before
                          and h.st()["start"]["want"] is None and h.st()["send"]["result"] is None,
                          f"{name}, {mode}: {h.st()} {h.err}")
                h.clean()
    for between in ((), ("detect",)):
        h = Home()
        h.ready()
        card = os.path.join(h.dir, "card")
        card_out(h)
        h.steam_manifest(card)
        h.run("send", "manual")
        check(h.st()["start"] == {"want": "request", "failed": None}, f"pressed with the card in: {h.st()}")
        os.rename(card, f"{card}-out")
        before = shot(h.root)
        for mode in (*between, "start", "start"):
            h.run(mode)
            check(h.rc == 0 and shot(h.root) == before and h.st()["start"] == {"want": None, "failed": "other-library"},
                  f"card out after the press, {mode}: {h.st()} {h.err}")
        os.rename(f"{card}-out", card)
        h.run("detect")
        check(h.st()["install"] == "installed" and h.st()["start"] == {"want": None, "failed": None}
              and h.acf(card) == STEAM.encode(), f"card back: {h.st()} {h.err}")
        h.clean()
    h = Home()
    h.ready()
    h.steam_manifest()
    h.run("send", "manual")
    h.uninstall()
    h.run("send", "manual")
    check(h.st()["start"]["want"] == "request", f"pressed again after the uninstall: {h.st()}")
    h.run("start")
    check(h.acf() == SEEDED, f"start after the second press: {h.acf()} {h.err}")
    h.clean()


def case_client_appears():
    h = Home()
    h.ready()
    h.start_late()
    st = h.st()
    check(h.rc == 0 and h.acf() is None and not h.temp() and h.record() is None and h.has("Steam runs by now")
          and st["start"] == {"want": "auto", "failed": None}, f"install, client appears: {h.record()} {st} {h.err}")
    h.run("start")
    check(h.acf() == SEEDED and h.record() == "seeded", f"install at the next start: {h.acf()} {h.err}")
    h.clean()
    for record in (None, "seen"):
        h = Home()
        h.ready()
        if record:
            h.put_record(record)
        h.run("send", "manual")
        before = h.st()
        h.start_late()
        check(h.rc == 0 and h.acf() is None and not h.temp() and h.st() == before
              and h.record() == record,
              f"request, record {record}, client appears: {h.record()} {h.st()} {h.err}")
        h.run("start")
        check(h.acf() == SEEDED and h.st()["start"]["want"] is None, f"request at the next start: {h.acf()} {h.err}")
        h.clean()
    h = Home()
    h.ready()
    h.steam_manifest()
    h.run("send", "manual")
    before = h.st()
    h.start_late()
    check(h.rc == 0 and h.acf() == STEAM.encode() and not h.temp() and h.st() == before,
          f"branch change, client appears: {h.acf()} {h.st()} {h.err}")
    h.run("start")
    check(switched(STEAM, h.acf(), LANGUAGE, LANGUAGE + BETA.format("lsfg-vk")), f"branch at the next start: {h.acf()}")
    h.clean()


def case_request_none():
    for name, record, lics in (("no record", None, [lic()]), ("seeded record", "seeded", [lic()]),
                               ("seen record", "seen", [lic()]), ("damaged record", "\0", [lic()]),
                               ("family license", None, [lic(owner=OTHER)])):
        h = Home()
        h.ready(lics)
        if record is not None:
            h.put_record(record)
        h.run("send", "manual", fake=["--clock=5000"])
        st = h.st()
        check(h.rc == 0 and st["start"] == {"want": "request", "failed": None} and st["send"]["result"] == "at-start"
              and st["send"]["last_boot"] == BOOT and st["send"]["last_mono"] == 5000 and h.acf() is None,
              f"request, {name}: {h.rc} {st} {h.err}")
        h.run("detect")
        check(h.st() == st, f"detect keeps the request, {name}: {h.st()}")
        h.run("start")
        st = h.st()
        check(h.rc == 0 and h.acf() == SEEDED and h.record() == (record or "seeded") and st["install"] == "installing"
              and st["start"] == {"want": None, "failed": None} and st["send"]["result"] is None,
              f"start after a request, {name}: {h.acf()} {h.record()} {st} {h.err}")
        h.uninstall()
        h.run("detect")
        h.run("start")
        check(h.acf() is None, f"a request is done once, {name}: {h.acf()}")
        h.clean()
    for name, setup, reason in (("card with the app out", card_out, "other-library"),
                                ("libraryfolders.vdf cut", lambda h: put_list(h, '"libraryfolders"\n{\n'), "library-list"),
                                ("steamapps a link", steamapps_link, "no-steamapps")):
        h = Home()
        h.ready()
        setup(h)
        before = shot(h.root)
        h.run("send", "manual")
        h.run("start")
        check(h.rc == 0 and shot(h.root) == before and h.st()["start"] == {"want": None, "failed": reason}
              and h.record() is None, f"request, {name}: {h.st()} {h.err}")
        h.run("detect")
        check(h.st()["start"]["failed"] == reason, f"detect keeps the reason, {name}: {h.st()}")
        h.clean()
    h = Home()
    h.ready()
    h.put_record("seen")
    h.run("send", "manual")
    h.run("start", fake=["--kill=link"])
    check(h.rc == -9 and h.st()["start"]["want"] is None and h.record() == "seen" and h.acf() is None,
          f"request dropped before the manifest: {h.rc} {h.st()} {h.record()}")
    h.clean()


def due_of(data):
    line = next(x for x in data.decode().splitlines() if "ScheduledAutoUpdate" in x)
    return line.split('"')[3]


def switched(before, after, old, new):
    due = due_of(after)
    want = before.replace(f'"UserConfig"\n\t{{\n{old}', f'"UserConfig"\n\t{{\n{new}')
    want = want.replace(f'"ScheduledAutoUpdate"\t\t"{due_of(before.encode())}"', f'"ScheduledAutoUpdate"\t\t"{due}"')
    return after == want.encode() and 0 < int(due) < time.time()


def case_request_switch():
    public = STEAM.replace("UserConfig\"\n\t{\n" + LANGUAGE, "UserConfig\"\n\t{\n" + LANGUAGE + BETA.format("public"))
    first = STEAM.replace("UserConfig\"\n\t{\n" + LANGUAGE, "UserConfig\"\n\t{\n" + BETA.format("beta") + LANGUAGE)
    empty = STEAM.replace("UserConfig\"\n\t{\n" + LANGUAGE, "UserConfig\"\n\t{\n")
    later = STEAM.replace('Update"\t\t"0"', 'Update"\t\t"1999999999"')
    bare = STEAM.replace('\t"UpdateResult"\t\t"0"\n', "")
    line = BETA.format("lsfg-vk")
    for name, data, old, new in (("no BetaKey", STEAM, LANGUAGE, LANGUAGE + line),
                                 ("BetaKey public", public, LANGUAGE + BETA.format("public"), LANGUAGE + line),
                                 ("BetaKey first", first, BETA.format("beta"), line),
                                 ("empty UserConfig", empty, "", line),
                                 ("an update set for later", later, LANGUAGE, LANGUAGE + line),
                                 ("no UpdateResult", bare, LANGUAGE, LANGUAGE + line)):
        for card in (False, True):
            for mode in (0o755, 0o644):
                h = Home()
                h.ready()
                lib = os.path.join(h.dir, "sd") if card else h.root
                h.libraries(*([lib] if card else []))
                h.steam_manifest(lib, data, mode=mode)
                h.run("start")
                check(h.acf(lib) == data.encode() and h.record() == "seen", f"{name}, no press: {h.acf(lib)}")
                h.run("send", "manual")
                st = h.st()
                check(st["start"]["want"] == "request" and st["send"]["result"] == "at-start" and st["usable"] is False
                      and h.acf(lib) == data.encode(), f"{name}, pressed: {st}")
                h.run("start")
                st = h.st()
                check(h.rc == 0 and switched(data, h.acf(lib), old, new), f"{name}, card {card}: {h.acf(lib)} {h.err}")
                check(stat.S_IMODE(os.stat(f"{lib}/steamapps/{MANIFEST}").st_mode) == mode and not h.temp(lib),
                      f"{name}, card {card}, mode {mode:o} or temp file")
                check(st["start"] == {"want": None, "failed": None} and st["send"]["result"] is None
                      and st["install"] == "installing" and st["usable"] is False and st["release"] == "3.3.0.0"
                      and h.record() == "seen", f"{name}, done: {st} {h.record()}")
                after = h.acf(lib)
                h.run("start")
                check(h.acf(lib) == after, f"{name}, changed again at the next start")
                h.clean()


def steam_data(user=None, mounted=None, flags="4", result="0"):
    data = STEAM.replace('Flags"\t\t"4"', f'Flags"\t\t"{flags}"').replace('Result"\t\t"0"', f'Result"\t\t"{result}"')
    for block, beta in (("UserConfig", user), ("MountedConfig", mounted)):
        if beta is not None:
            head = f'"{block}"\n\t{{\n{LANGUAGE}'
            data = data.replace(head, head + BETA.format(beta))
    return data


def case_switch_state():
    def reads(what, install, branch, usable=None, release=None, failed=None, want=None):
        st = h.st()
        want = {"install": install, "library": h.root, "branch": branch, "usable": usable, "release": release,
                "start": {"want": want, "failed": failed}}
        check(h.rc == 0 and st == {**st, **want}, f"{what}: {st} {h.err}")

    def press(what, failed=None):
        before = shot(h.root)
        h.run("send", "manual")
        reads(f"{what}, pressed", "installing", "", False, "3.3.0.0", failed=failed)
        check(h.st()["send"]["result"] == "installed", f"{what}, pressed: {h.st()}")
        h.run("start")
        reads(f"{what}, start after the press", "installing", "", False, "3.3.0.0", failed=failed)
        check(shot(h.root) == before, f"{what}, pressed, Steam's files changed: {h.acf()}")

    h = Home()
    h.ready()
    h.steam_manifest()
    h.run("send", "manual")
    reads("asked", "installed", "", False, "3.3.0.0", want="request")
    h.run("start")
    reads("switched", "installing", "", False, "3.3.0.0")
    st = h.st()
    h.run("detect")
    check(h.st() == st and h.err == "", f"switched, detect: {h.st()} {h.err}")
    press("before Steam ran")
    for flags in ("6", "1026", "1030"):
        h.steam_manifest(data=steam_data("lsfg-vk", flags=flags))
        for mode in ("detect", "start"):
            h.run(mode)
            reads(f"update running, StateFlags {flags}, {mode}", "installing", "", False, "3.3.0.0")
    press("update running")
    h.steam_manifest(data=steam_data("lsfg-vk", flags="6", result="4"))
    h.run("detect")
    reads("update waits for a network", "installing", "", False, "3.3.0.0")
    h.steam_manifest(data=steam_data("lsfg-vk", flags="1026", result="8"))
    for mode in ("detect", "start"):
        h.run(mode)
        reads(f"update failed, StateFlags 1026, {mode}", "installing", "", False, "3.3.0.0", failed="update 8")
    press("update failed, StateFlags 1026", "update 8")
    h.steam_manifest(data=steam_data("lsfg-vk", flags="6", result="8"))
    for mode in ("detect", "start"):
        h.run(mode)
        reads(f"update failed, StateFlags 6, {mode}", "installed", "", False, "3.3.0.0", failed="update 8")
    for mode in (("send", "manual"), ("detect",)):
        h.run(*mode)
        reads(f"update failed, StateFlags 6, pressed, {mode}", "installed", "", False, "3.3.0.0", want="request")
    h.run("start")
    reads("switched again", "installing", "", False, "3.3.0.0")
    line = LANGUAGE + BETA.format("lsfg-vk")
    check(switched(steam_data("lsfg-vk", flags="6"), h.acf(), line, line), f"switched again: {h.acf()}")
    h.run("detect")
    reads("switched again, detect", "installing", "", False, "3.3.0.0")
    h.steam_manifest(data=steam_data("lsfg-vk", flags="1026"), dll=fx.lossless())
    h.run("detect")
    reads("the new version in place, update still running", "installing", "")
    h.steam_manifest(data=steam_data("lsfg-vk", "lsfg-vk"), dll=fx.lossless())
    h.run("detect")
    reads("done", "installed", "lsfg-vk", True, "3.2.2.0")
    h.steam_manifest(data=steam_data("lsfg-vk", "lsfg-vk"))
    h.run("detect")
    reads("done, the branch does not work", "installed", "lsfg-vk", False, "3.3.0.0")
    h.steam_manifest(data=steam_data("lsfg-vk"), dll=fx.lossless())
    h.run("detect")
    reads("another branch to come, the installed one works", "installed", "", True, "3.2.2.0")
    h.clean()
    h = Home()
    h.ready()
    h.steam_manifest()
    h.run("send", "manual")
    h.run("start")
    h.steam_manifest(data=steam_data("lsfg-vk", result="8"))
    h.run("detect")
    h.steam_manifest(data=steam_data("public", result="8"))
    for mode in ("detect", "start"):
        h.run(mode)
        reads(f"given up to public, {mode}", "installed", "", False, "3.3.0.0")
    h.run("send", "manual")
    reads("given up to public, pressed", "installed", "", False, "3.3.0.0", want="request")
    h.run("start")
    public, line = LANGUAGE + BETA.format("public"), LANGUAGE + BETA.format("lsfg-vk")
    check(switched(steam_data("public"), h.acf(), public, line), f"switched over UpdateResult 8: {h.acf()}")
    for mode in ("detect", "start"):
        h.run(mode)
        reads(f"switched over UpdateResult 8, {mode}", "installing", "", False, "3.3.0.0")
    h.steam_manifest(data=steam_data("lsfg-vk", result="8"))
    h.run("detect")
    reads("failed after the second switch", "installed", "", False, "3.3.0.0", failed="update 8")
    h.clean()


def case_wish_by_hand():
    for flags, result, failed in (("4", "0", None), ("6", "0", None), ("1026", "0", None), ("1026", "8", "update 8")):
        h = Home()
        h.ready()
        h.steam_manifest()
        h.run("send", "manual")
        check(h.st()["start"]["want"] == "request", f"StateFlags {flags}, pressed: {h.st()}")
        h.steam_manifest(data=steam_data("lsfg-vk", flags=flags, result=result))
        h.run("detect")
        st = h.st()
        check(st["install"] == "installing" and st["usable"] is False and st["release"] == "3.3.0.0"
              and st["start"] == {"want": None, "failed": failed} and st["send"]["result"] is None,
              f"StateFlags {flags}, beta picked by hand: {st} {h.err}")
        h.steam_manifest(data=steam_data("other"))
        before = shot(h.root)
        for mode in ("start", "detect", "start"):
            h.run(mode)
            st = h.st()
            check(h.rc == 0 and shot(h.root) == before and st["install"] == "installed" and st["usable"] is False
                  and st["start"] == {"want": None, "failed": None},
                  f"StateFlags {flags}, another beta picked, {mode}: {h.acf()} {st} {h.err}")
        h.clean()


def case_request_form():
    for name, data in (
            ("no UserConfig", STEAM.replace("UserConfig", "OtherConfig")),
            ("two UserConfig", STEAM.replace("MountedConfig", "UserConfig")),
            ("a block in UserConfig", STEAM.replace('UserConfig"\n\t{\n', 'UserConfig"\n\t{\n\t\t"a"\n\t\t{\n\t\t}\n')),
            ("two BetaKey", STEAM.replace('UserConfig"\n\t{\n', 'UserConfig"\n\t{\n' + BETA.format("a") * 2)),
            ("betakey", STEAM.replace('UserConfig"\n\t{\n', 'UserConfig"\n\t{\n\t\t"betakey"\t\t"a"\n')),
            ("no ScheduledAutoUpdate", STEAM.replace('\t"ScheduledAutoUpdate"\t\t"0"\n', "")),
            ("two UpdateResult", STEAM.replace('\t"UpdateResult"\t\t"0"\n', '\t"UpdateResult"\t\t"8"\n' * 2)),
            ("spaces", STEAM.replace("\t", "  ")),
            ("CRLF", STEAM.replace("\n", "\r\n")),
            ("another root", STEAM.replace("AppState", "OtherState").replace('"OtherState"', '"AppState"\n{\n'
                                           '\t"StateFlags"\t\t"4"\n}\n"OtherState"', 1))):
        h = Home()
        h.ready()
        h.steam_manifest(data=data)
        before = shot(h.root)
        h.run("send", "manual")
        check(h.st()["start"]["want"] == "request", f"{name}: {h.st()} {h.err}")
        h.run("start")
        check(h.rc == 0 and shot(h.root) == before and h.st()["start"] == {"want": None, "failed": "manifest-form"}
              and h.has("manifest left alone"), f"{name}: {h.rc} {h.st()} {h.err}")
        h.run("detect")
        check(h.st()["start"]["failed"] == "manifest-form", f"{name}, reason kept: {h.st()}")
        h.clean()


def case_request_refused():
    h = Home()
    h.ready([lic(package=70002)])
    h.run("send", "manual")
    st = h.st()
    check(st["send"]["result"] == "not-owned" and st["start"]["want"] is None, f"request, not owned: {st}")
    os.remove(f"{h.root}/userdata/{ACCOUNT}/config/licensecache")
    h.run("send", "manual")
    st = h.st()
    check(st["send"]["result"] == "ownership-unknown" and st["start"]["want"] is None, f"request, unknown owner: {st}")
    h.licenses([lic()])
    h.run("send", "manual")
    check(h.st()["start"]["want"] == "request", f"request, owned: {h.st()}")
    h.licenses([lic(package=70002)])
    h.run("start")
    check(h.acf() is None and h.st()["start"]["want"] is None and h.st()["send"]["result"] is None,
          f"request dropped, no longer owned: {h.st()}")
    h.licenses([lic()])
    h.put_record("seen")
    h.run("send", "manual")
    os.remove(f"{h.root}/userdata/{ACCOUNT}/config/licensecache")
    h.run("start")
    check(h.acf() is None and h.st()["start"]["want"] == "request", f"request kept, unknown owner: {h.st()}")
    h.licenses([lic()])
    for beta, dll in (("lsfg-vk", fx.lossless()), ("public", fx.lossless()), ("lsfg-vk", fx.lossless_33())):
        h.run("send", "manual")
        check(h.st()["start"]["want"] == "request", f"request before the install: {h.st()}")
        h.manifest(beta=beta, dll=dll)
        before = shot(h.root)
        h.run("start")
        check(shot(h.root) == before and h.st()["start"]["want"] is None, f"request dropped, {beta} installed: {h.st()}")
        h.run("send", "manual")
        st = h.st()
        check(st["send"]["result"] == "installed" and st["start"]["want"] is None, f"request, {beta} installed: {st}")
        h.uninstall()
        h.run("detect")
    h.manifest(state="1026", dll=False)
    h.run("send", "manual")
    check(h.st()["send"]["result"] == "installed" and h.st()["start"]["want"] is None, f"request, installing: {h.st()}")
    h.clean()


def case_manifest_kept():
    for name, data in (("untouched", None), ("another StateFlags", SEEDED.replace(b"1026", b"1030")),
                       ("damaged", SEEDED[:-4]), ("empty", b"")):
        h = Home()
        h.ready()
        h.run("start")
        if data is not None:
            fx.write(f"{h.root}/steamapps/{MANIFEST}", data, 0o755)
        check(h.acf() == (SEEDED if data is None else data) and h.record() == "seeded", f"before, {name}: {h.acf()}")
        record = f"account-{ACCOUNT}"
        before = shot(h.root), shot(h.state)[record]
        for n in range(1, 6):
            h.run("start")
            st = h.st()
            check(h.rc == 0 and (shot(h.root), shot(h.state)[record]) == before and st["install"] == "installing"
                  and st["usable"] is None and st["release"] is None and st["start"] == {"want": None, "failed": None},
                  f"manifest {name}, start {n}: {h.record()} {st} {h.err}")
            check(data is not None or h.err == "", f"manifest {name}, start {n}, output: {h.err}")
        h.steam_manifest(data=steam_data("lsfg-vk", flags="1026"), dll=fx.lossless()[:512])
        for mode in ("detect", "start"):
            h.run(mode)
            st = h.st()
            check(st["install"] == "installing" and st["usable"] is None and st["release"] is None,
                  f"manifest {name}, library half written, {mode}: {st} {h.err}")
        h.clean()


def case_update_result():
    h = Home()
    h.ready()
    h.run("start")
    path = f"{h.root}/steamapps/{MANIFEST}"
    for value, failed in (("0", None), ("5", "update 5"), ("x", None), ("2", None), ("1", "update 1"), ("3", None),
                          ("7", "update 7"), ("4", None), ("8", "update 8"), ("6", None), ("12", "update 12")):
        data = STEAM.replace('Flags"\t\t"4"', 'Flags"\t\t"1026"').replace('Result"\t\t"0"', f'Result"\t\t"{value}"')
        fx.write(path, data.encode())
        for mode in ("detect", "start"):
            h.run(mode)
            check(h.st()["install"] == "installing" and h.st()["start"]["failed"] == failed,
                  f"UpdateResult {value}, {mode}: {h.st()}")
    h.uninstall()
    for mode in ("detect", "start"):
        h.run(mode)
        check(h.acf() is None and h.st()["start"] == {"want": None, "failed": "update 12"}, f"failed, {mode}: {h.st()}")
    h.steam_manifest(data=STEAM.replace('Result"\t\t"0"', 'Result"\t\t"4"'))
    h.run("detect")
    check(h.st()["install"] == "installed" and h.st()["start"]["failed"] is None, f"installed, UpdateResult 4: {h.st()}")
    h.clean()


def case_write_fails():
    h = Home()
    h.ready()
    h.run("start", fake=["--fail=link"])
    st = h.st()
    check(h.rc == 0 and h.acf() is None and not h.temp() and h.record() is None
          and st["start"] == {"want": None, "failed": "not-written"} and st["install"] == "none"
          and h.has("manifest not written"), f"manifest write fails: {h.rc} {h.record()} {st} {h.err}")
    h.run("detect")
    check(h.st()["start"] == {"want": "auto", "failed": "not-written"},
          f"detect after a failed write: {h.st()} {h.err}")
    h.run("start")
    check(h.acf() == SEEDED and h.record() == "seeded" and h.st()["start"]["failed"] is None,
          f"start after a failed write: {h.acf()} {h.st()}")
    h.clean()
    h = Home()
    h.ready()
    h.put_record("seen")
    h.run("send", "manual")
    h.run("start", fake=["--fail=link"])
    check(h.acf() is None and h.record() == "seen" and h.st()["start"] == {"want": None, "failed": "not-written"},
          f"request, manifest write fails: {h.record()} {h.st()} {h.err}")
    h.run("start")
    check(h.acf() is None, f"a failed request is not retried: {h.acf()}")
    h.clean()
    for how in ("fail", "kill"):
        h = Home()
        h.ready()
        h.steam_manifest()
        h.run("send", "manual")
        h.run("start", fake=[f"--{how}=rename"])
        check(h.acf() == STEAM.encode() and h.st()["start"]["want"] is None, f"rename, {how}: {h.acf()} {h.st()} {h.err}")
        if how == "fail":
            check(h.rc == 0 and not h.temp() and h.st()["start"]["failed"] == "not-written", f"rename fails: {h.st()}")
        h.run("start")
        check(h.rc == 0 and h.acf() == STEAM.encode() and not h.temp(), f"start after rename, {how}: {h.err}")
        h.clean()


def case_shaders():
    h = Home()
    h.owned()
    good = fx.lossless()
    one_short = {n: fx.SPIRV_STUB for n in fx.SPIRV_IDS[:-1]}
    for name, dll, usable, release in (
            ("every shader", good, True, "3.2.2.0"),
            ("no version resource", fx.lossless(release=None), True, None),
            ("3.3, DXBC only", fx.lossless_33(), False, "3.3.0.0"),
            ("one shader missing", fx.lossless(one_short), False, "3.2.2.0"),
            ("one shader DXBC", fx.lossless({**one_short, 400: fx.DXBC_STUB}), False, "3.2.2.0"),
            ("one shader empty", fx.lossless({**one_short, 400: b""}), False, "3.2.2.0"),
            ("no shaders", fx.lossless({}), False, "3.2.2.0"),
            ("the last shader cut", good[:good.rindex(fx.SPIRV_STUB) + 8], False, None),
            ("a broken version resource", fx.lossless(release=None, broken_version=True), True, None),
            ("half a file", good[:len(good) // 2], False, None),
            ("a header only", good[:0x180], False, None),
            ("MZ only", b"MZ", False, None),
            ("empty", b"", False, None),
            ("text", b"x" * 4096, False, None)):
        h.manifest(dll=dll)
        check(h.run("detect") == 0, f"{name}: exit {h.rc} {h.err}")
        st = h.st()
        check(st["install"] == "installed" and st["usable"] is usable and st["release"] == release, f"{name}: {st} {h.err}")
    h.manifest(dll=good)
    h.run("detect")
    check(h.st()["usable"] is True, f"usable again: {h.st()}")
    h.clean()


def case_branches():
    with open(os.path.join(tree, "usr/share/microos/lsfg/branches.json")) as f:
        check(json.load(f) == {"version": 1, "working": ["lsfg-vk"]}, "image branches.json")
    h = Home()
    h.owned()
    for beta in (None, "public", "lsfg-vk"):
        h.manifest(beta=beta)
        h.run("detect")
        st = h.st()
        check(st["install"] == "installed" and st["usable"] is True, f"image branches, {beta} installed: {st}")
    h.clean()
    base, program = program_with(["legacy_3.2", "lsfg-vk"])
    data = os.path.join(base, "usr/share/microos/lsfg/branches.json")
    h = Home(program)
    h.ready()
    h.run("start")
    check(h.acf() == SEEDED.replace(b"lsfg-vk", b"legacy_3.2"), f"first working branch: {h.acf()} {h.err}")
    os.remove(data)
    h.run("start")
    check(h.acf() == SEEDED.replace(b"lsfg-vk", b"legacy_3.2") and h.record() == "seeded" and h.has("branches.json"),
          f"start without branches.json: {h.acf()} {h.record()} {h.err}")
    h.steam_manifest()
    h.run("send", "manual")
    h.run("start")
    check(h.acf() == STEAM.encode() and h.st()["start"] == {"want": None, "failed": "no-branch"},
          f"request without branches.json: {h.st()} {h.err}")
    h.manifest(beta="lsfg-vk")
    h.run("detect")
    check(h.st()["usable"] is True and h.has("branches.json"), f"no branches.json: {h.st()}")
    h.clean()
    shutil.rmtree(base)


def case_lock():
    h = Home()
    h.ready()
    h.put_record("seen")
    lock = f"{h.state}/lock"
    holder = h.hold_lock()
    procs = []
    try:
        procs = [h.spawn("detect"), h.spawn("send", "manual")]
        check(until(lambda: all(holds(p.pid, lock) for p in procs)), "the runs did not open the lock")
        time.sleep(0.3)
        check(all(p.poll() is None for p in procs) and not os.path.exists(f"{h.state}/state.json"),
              "a run went on while the lock was held")
    finally:
        holder.stdin.close()
        holder.wait()
    rcs = [h.collect(p) for p in procs]
    st = h.st()
    check(rcs == [0, 0] and st["start"]["want"] == "request" and st["send"]["result"] == "at-start",
          f"detect and manual at once: {rcs} {st}")
    check(sorted(os.listdir(h.state)) == [f"account-{ACCOUNT}", "lock", "state.json"],
          f"state dir after both: {os.listdir(h.state)}")
    h.clean()


def case_old_state():
    sends = OLD["send"]
    for name, old in (("never sent", OLD), ("sent", {**OLD, "send": {**sends, "auto_sends": 2, "last_boot": BOOT,
                                                                       "last_mono": 12.5, "result": "sent",
                                                                       "log_mark": [5, 7]}})):
        h = Home()
        h.ready()
        h.put_state(old)
        h.run("detect")
        st = h.st()
        check(h.rc == 0 and len(h.err.splitlines()) <= 1 and "state.json" not in h.err, f"old state, {name}: {h.err}")
        check(st["version"] == 1 and st["owned"] == "yes" and st["start"] == {"want": "auto", "failed": None}
              and st["send"] == {"last_boot": old["send"]["last_boot"], "last_mono": old["send"]["last_mono"],
                                 "result": None}, f"old state rewritten, {name}: {st}")
        h.run("start")
        check(h.acf() == SEEDED, f"old state, {name}, start: {h.err}")
        h.clean()
    h = Home()
    h.owned()
    h.manifest()
    h.put_state({**OLD, "install": "installed", "library": h.root, "branch": "", "release": "3.2.2.0", "usable": True})
    h.run("detect")
    check(h.rc == 0 and h.err == "" and h.record() == "seen" and h.st()["install"] == "installed",
          f"old state, installed: {h.err} {h.st()}")
    h.clean()


def case_bad_state():
    h = Home()
    h.owned()
    h.put_state("{not json")
    h.run("detect")
    check(h.rc == 0 and h.has("state.json unreadable") and h.st()["owned"] == "yes", f"corrupt state: {h.err}")
    clean = h.st()
    bad = {"owned": "maybe", "send": {"last_boot": "x", "last_mono": -1, "result": "odd"},
           "start": {"want": "now", "failed": "A reason\n"}}
    h.put_state(bad)
    h.run("detect")
    check(h.st() == clean, f"bad fields reset: {h.st()} {h.err}")
    for value in ([], "x", 7, {"send": []}, {"start": []}, {"start": {"want": "request"}}, {**clean, "extra": 1},
                  {**clean, "start": {"want": "request", "failed": None, "extra": 1}},
                  {**clean, "send": None, "start": {"want": "request", "failed": None}}):
        h.put_state(value)
        h.run("detect")
        check(h.rc == 0 and h.st() == clean, f"state {value!r}: {h.st()} {h.err}")
    for args in ((), ("send",), ("send", "auto"), ("send", "other"), ("other",), ("detect", "x"), ("start", "x")):
        h.run(*args)
        check(h.rc == 2 and h.has("usage"), f"usage {args}: rc {h.rc}")
    h.clean()


def case_save_fails():
    h = Home()
    h.ready()
    h.put_record("seen")
    h.run("send", "manual")
    before = h.st()
    tmp = f"{h.state}/state.json.tmp"
    os.makedirs(tmp)
    h.run("start")
    check(h.rc == 1 and h.acf() is None and h.record() == "seen" and h.st() == before and h.has("error: "),
          f"request, state not saved: {h.rc} {h.acf()} {h.record()} {h.err}")
    os.rmdir(tmp)
    h.run("start")
    check(h.rc == 0 and h.acf() == SEEDED, f"state saved again: {h.err}")
    h.clean()
    h = Home()
    h.ready()
    os.makedirs(f"{h.state}/state.json.tmp")
    h.run("start")
    check(h.rc == 1 and h.acf() == SEEDED and h.record() == "seeded", f"install, state not saved: {h.rc} {h.record()}")
    h.uninstall()
    h.run("start")
    check(h.acf() is None, f"removed after an unsaved state: {h.acf()}")
    h.clean()


def case_budget():
    h = Home()
    h.ready()
    h.libraries()
    h.put_record("seen")
    h.run("send", "manual")
    before = h.st()
    for path, part in (("steamapps/libraryfolders.vdf", "library list"), ("config/loginusers.vdf", "accounts"),
                       (f"userdata/{ACCOUNT}/config/licensecache", "ownership"),
                       ("appcache/packageinfo.vdf", "ownership")):
        for args in (("detect",), ("start",), ("send", "manual")):
            h.run(*args, fake=[f"--jump=/Steam/{path}"])
            check(h.rc == (args[0] == "send") and h.st() == before and h.acf() is None
                  and h.has(f"time budget spent on the {part}"),
                  f"{path} past the budget, {args}: {h.rc} {h.st()} {h.err}")
    check(h.has("no request: Steam files not read this run"), f"manual past the budget: {h.err}")
    h.clean()
    h = Home()
    h.ready()
    h.put_state("{not json")
    for args in (("detect",), ("start",), ("send", "manual")):
        h.run(*args, fake=["--jump=/Steam/config/loginusers.vdf"])
        check(h.rc == (args[0] == "send") and h.acf() is None and h.has("no account to record the earlier install for"),
              f"damaged state.json, accounts past the budget, {args}: {h.rc} {h.err}")
    os.remove(f"{h.root}/config/loginusers.vdf")
    for args in (("detect",), ("start",), ("send", "manual")):
        h.run(*args)
        check(h.rc == (args[0] == "send") and h.acf() is None and h.has("no account to record the earlier install for"),
              f"damaged state.json, no accounts, {args}: {h.rc} {h.err}")
    h.clean()


def case_boot_id():
    h = Home()
    h.owned()
    h.run("send", "manual", fake=["--deny=/proc/sys/kernel/random/boot_id", "--clock=5000"])
    st = h.st()["send"]
    check(st["result"] == "at-start" and st["last_boot"] is None and st["last_mono"] == 5000 and h.has("boot_id: "),
          f"request with an unreadable boot id: {st} {h.err}")
    h.clean()


CASES = [case_owned, case_unknown, case_login_later, case_account, case_install, case_start, case_start_steps,
         case_start_blocked, case_start_busy, case_uninstalled, case_earlier_install, case_damaged_state,
         case_records_first, case_owner_asked, case_wish_uninstalled, case_client_appears, case_request_none,
         case_request_switch, case_switch_state, case_wish_by_hand, case_request_form, case_request_refused,
         case_manifest_kept, case_update_result, case_write_fails, case_shaders, case_branches, case_lock,
         case_old_state, case_bad_state, case_save_fails, case_budget, case_boot_id]


def main():
    for case in CASES:
        try:
            case()
        except Exception as e:
            check(False, f"{case.__name__}: {type(e).__name__}: {e}")
        for c in clients:
            c.kill()
            c.wait()
        clients.clear()
    if failures:
        return 1
    print(f"lsfg detect: ok, {len(CASES)} cases")
    return 0


sys.exit(main())
