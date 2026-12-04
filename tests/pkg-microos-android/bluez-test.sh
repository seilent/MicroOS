#!/usr/bin/bash
set -eu

pydir=${1:?usage: bluez-test.sh <microos_bluez dir>}

T=$(mktemp -d)
pids=()
cleanup() {
    for p in "${pids[@]}"; do kill "${p}" 2>/dev/null || true; done
    rm -rf "${T:?}"
}
trap cleanup EXIT

for t in dbus-daemon python3 timeout; do
    command -v "$t" > /dev/null || { echo "FAIL: $t missing" >&2; exit 1; }
done

cat > "${T}/system.conf" <<EOF
<busconfig>
  <type>system</type>
  <listen>unix:path=${T}/system</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow user="*"/>
    <allow own="*"/>
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
  </policy>
</busconfig>
EOF
dbus-daemon --config-file="${T}/system.conf" --nofork &
pids+=($!)
for _ in {1..50}; do [[ -S "${T}/system" ]] && break; sleep 0.1; done
export DBUS_SYSTEM_BUS_ADDRESS="unix:path=${T}/system"
export PYTHONDONTWRITEBYTECODE=1

cat > "${T}/policy" <<'FAKE'
import sys

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

sys.path.insert(0, sys.argv[1])
from microos_bluez import Agent, Cache

DEVICE = "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_01"
SERVICE = "0000110b-0000-1000-8000-00805f9b34fb"
XML = """
<node>
  <interface name="org.freedesktop.DBus.ObjectManager">
    <method name="GetManagedObjects"><arg type="a{oa{sa{sv}}}" direction="out"/></method>
  </interface>
</node>
"""
METHODS = (("RequestConfirmation", GLib.Variant("(ou)", (DEVICE, 123456))),
           ("RequestAuthorization", GLib.Variant("(o)", (DEVICE,))),
           ("AuthorizeService", GLib.Variant("(os)", (DEVICE, SERVICE))),
           ("RequestPasskey", GLib.Variant("(o)", (DEVICE,))),
           ("RequestPinCode", GLib.Variant("(o)", (DEVICE,))),
           ("DisplayPasskey", GLib.Variant("(ouq)", (DEVICE, 12345, 0))),
           ("DisplayPinCode", GLib.Variant("(os)", (DEVICE, "0000"))))
PASSED = {("show", "DisplayPasskey"), ("show", "DisplayPinCode"), ("accept", "AuthorizeService"),
          ("accept", "DisplayPasskey"), ("accept", "DisplayPinCode")}
CASES = [(choice, method, args) for choice in ("show", "accept", "bogus", "") for method, args in METHODS]
failures = []
logs = []
prompts = []
choice = [None]
loop = GLib.MainLoop()


class Sink:
    def prompt(self, _ident, kind, _path, _name, _value, _entered, _started):
        prompts.append(kind)

    def closed(self, _ident, _path, _reason):
        pass


def manager(_conn, _sender, _path, _iface, _name, _params, invocation):
    invocation.return_value(GLib.Variant("(a{oa{sa{sv}}})", ({},)))


address = Gio.dbus_address_get_for_bus_sync(Gio.BusType.SYSTEM, None)
flags = Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION
bluez = Gio.DBusConnection.new_for_address_sync(address, flags, None, None)
bus = Gio.DBusConnection.new_for_address_sync(address, flags, None, None)
bluez.register_object("/", Gio.DBusNodeInfo.new_for_xml(XML).interfaces[0], manager, None, None)
cache = Cache(bus, "org.bluez", "/", lambda: None, logs.append)
agent = Agent(cache, "/test/Agent", "KeyboardDisplay", lambda _method, _path: choice[0], Sink(), 5, logs.append)
agent.start()


def run(index):
    if index == len(CASES):
        loop.quit()
        return
    choice[0], method, args = CASES[index]
    seen = len(logs)

    def replied(conn, result):
        try:
            conn.call_finish(result)
            got = "()"
        except GLib.Error as error:
            got = error.message
        passed = (choice[0], method) in PASSED
        want = "()" if passed else f"GDBus.Error:org.bluez.Error.Rejected: policy answered {choice[0]!r}"
        if got != want:
            failures.append(f"{method} with the policy {choice[0]!r}: {got}, want {want}")
        lines = logs[seen:]
        if lines != ([] if passed else [f"{method} rejected: policy answered {choice[0]!r}"]):
            failures.append(f"{method} with the policy {choice[0]!r} logged: {lines}")
        run(index + 1)

    bluez.call(bus.get_unique_name(), "/test/Agent", "org.bluez.Agent1", method, args, None,
               Gio.DBusCallFlags.NONE, 5000, None, replied)


def ready():
    if not cache.ready():
        return True
    run(0)
    return False


def owned(*_args):
    cache.start()
    GLib.timeout_add(50, ready)


Gio.bus_own_name_on_connection(bluez, "org.bluez", Gio.BusNameOwnerFlags.NONE, owned, None)
loop.run()
if prompts != ["show-passkey", "show-pin"]:
    failures.append(f"prompts: {prompts}, want the two show prompts")
for line in failures:
    print(f"FAIL {line}", file=sys.stderr)
sys.exit(1 if failures else 0)
FAKE

timeout 20 python3 "${T}/policy" "${pydir}" || { echo "FAIL the module policy cases" >&2; exit 1; }
echo "bluez-test: ok"
