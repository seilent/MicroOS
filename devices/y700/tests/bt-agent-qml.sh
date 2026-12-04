#!/usr/bin/env bash
set -euo pipefail

[[ -v BT_AGENT_QML_NS ]] || exec env BT_AGENT_QML_NS=1 unshare --user --map-root-user --mount sh -c 'mount -t tmpfs tmpfs /tmp && exec "$@"' sh "$BASH" "$0" "$@"
echo "bt-agent-qml: qs offscreen loads the real services/BluetoothAgent.qml from a copy of ii with Idle's inhibitor PanelWindow cut, against the real microos-bt-agent with bt-agent.sh's fake BlueZ, PowerKey and shell on private buses; qs gets the fake system bus and no session bus; the script runs in its own user and mount namespace with a tmpfs /tmp, since Directories clears /tmp/quickshell paths; not checked: the failure clear when a device leaves BlueZ (Component.onDestruction; the fake BlueZ removes no devices), leaving the ii panel family (onWantedChanged and leave()), and the warning for a line that is not JSON; the sidebar's use of these states is the device round's"
here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
agent=$tree/usr/libexec/microos/microos-bt-agent
ii=$tree/usr/share/microos/quickshell/ii
tmp=$(mktemp -d)
pids=()
cleanup() {
  for p in "${pids[@]}"; do kill "$p" 2> /dev/null || true; done
  rm -rf "${tmp:?}"
}
trap cleanup EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

for t in dbus-daemon gdbus python3 qs; do
  command -v "$t" > /dev/null || { echo "FAIL: $t missing" >&2; exit 1; }
done
export PYTHONDONTWRITEBYTECODE=1
[[ $tree == / ]] || export PYTHONPATH=$here/../../../packages/microos-android/data/usr/share/microos/python

cat > "$tmp/system.conf" <<CONF
<busconfig>
  <type>system</type>
  <listen>unix:path=$tmp/system</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow user="*"/>
    <allow own="*"/>
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
  </policy>
</busconfig>
CONF
dbus-daemon --config-file="$tmp/system.conf" --nofork & pids+=($!)
export DBUS_SYSTEM_BUS_ADDRESS=unix:path=$tmp/system
for _ in {1..50}; do [[ -S $tmp/system ]] && break; sleep 0.1; done
sed -e 's|<type>system</type>|<type>session</type>|' -e "s|$tmp/system<|$tmp/session<|" "$tmp/system.conf" \
  > "$tmp/session.conf"
dbus-daemon --config-file="$tmp/session.conf" --nofork & pids+=($!)
export DBUS_SESSION_BUS_ADDRESS=unix:path=$tmp/session
for _ in {1..50}; do [[ -S $tmp/session ]] && break; sleep 0.1; done

mkdir -m 700 "$tmp/run"
mkdir -p "$tmp/state" "$tmp/home/.config/illogical-impulse"
echo '{}' > "$tmp/home/.config/illogical-impulse/config.json"
: > "$tmp/state/bluez"
: > "$tmp/state/powerkey"
: > "$tmp/shell.log"
: > "$tmp/agent.err"
mkfifo "$tmp/feed"
sock=$tmp/run/microos-bt-agent.sock
path=/net/seilent/MicroOS/BtAgent
hs=/org/bluez/hci0/dev_AA_BB_CC_DD_EE_01
kb=/org/bluez/hci0/dev_AA_BB_CC_DD_EE_02
other=/org/bluez/hci1/dev_AA_BB_CC_DD_EE_03
rejected=GDBus.Error:org.bluez.Error.Rejected

bz_seen=0
ag_seen=0
mark() {
  bz_seen=$(wc -l < "$tmp/state/bluez")
  ag_seen=$(wc -l < "$tmp/agent.err")
}
since_bluez() { tail -n +"$((bz_seen + 1))" "$tmp/state/bluez"; }
since_agent() { tail -n +"$((ag_seen + 1))" "$tmp/agent.err" | sed 's/^microos-bt-agent: //'; }
within() {
  local what=$1
  shift
  for _ in {1..50}; do "$what" | grep -xF -- "$1" > /dev/null && return 0; sleep 0.1; done
  return 1
}
heard() { within since_agent "$1"; }
recorded() { within since_bluez "$1"; }
ready() {
  for _ in {1..50}; do grep -qx ready "$1" && return 0; sleep 0.1; done
  echo "FAIL: $2 did not start: $(cat "$tmp/fakes.err")" >&2
  exit 1
}
stub() {
  gdbus call --system -d org.bluez -o /org/bluez -m "test.Stub.$1" "${@:2}" > /dev/null \
    || fail "test.Stub.$1 did not reach the fake BlueZ"
}
ask() { stub Call "[('$1', $2)]"; }
device() { stub Set "$1" org.bluez.Device1 "$2" "<$3>"; }
reset() { for p in Paired Trusted Connected; do device "$kb" "$p" false; done; }
screen() {
  gdbus call --session -d net.seilent.MicroOS.PowerKey -o /net/seilent/MicroOS/PowerKey -m test.Stub.Screen "$1" \
    > /dev/null || fail "test.Stub.Screen did not reach the fake PowerKey"
}
shell() { printf '%s\n' "$@" > "$tmp/feed"; }
start_agent() {
  mark
  MICROOS_BT_AGENT_SOCKET=$sock MICROOS_BT_AGENT_PROMPT_S=30 python3 "$agent" 2>> "$tmp/agent.err" & ag=$!
  pids+=("$ag")
  heard "default agent $path" || fail "$1: the agent did not register: $(since_agent)"
}
qsenv=(env -i HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" PATH=/usr/bin:/bin QT_QPA_PLATFORM=offscreen
  DBUS_SYSTEM_BUS_ADDRESS="$DBUS_SYSTEM_BUS_ADDRESS")
probe=$tmp/cfg/agent.qml
ipc() {
  local err
  err=$("${qsenv[@]}" qs ipc -p "$probe" call probe "$@" 2>&1 > /dev/null) || fail "qs ipc $*: $err"
}
snap() {
  printf '{"ready": %s, "screenOn": %s, "pairing": "%s", "cancelled": "%s", "failures": {%s}, "prompted": %s, ' "${@:1:6}"
  printf '"prompts": [%s]}' "$7"
}
confirm() {
  echo "{\"prompt\": $1, \"kind\": \"confirm\", \"device\": \"$2\", \"name\": \"$3\", \"passkey\": \"123456\"}"
}
display() {
  echo "{\"prompt\": $1, \"kind\": \"show-passkey\", \"device\": \"$kb\", \"name\": \"Keyboard\", \"passkey\": \"012345\", \
\"entered\": $2}"
}
passkey() { echo "{\"prompt\": $1, \"kind\": \"passkey\", \"device\": \"$kb\", \"name\": \"Keyboard\"}"; }
failed() { echo "\"$kb\": {\"error\": \"$1\", \"step\": \"$2\"}"; }
qs_seen=0
since_qs() { tail -n +"$((qs_seen + 1))" "$tmp/qs.log"; }
refused="microos-bt-agent: $sock: socket error 0, trying every 2 s"
outage() {
  qs_seen=$(wc -l < "$tmp/qs.log")
  kill -TERM "$ag"
  wait "$ag" || fail "$1: the agent exited $? on SIGTERM: $(since_agent)"
  state "$1" "$2"
  for _ in {1..100}; do
    (( $(since_qs | grep -c 'Socket error for.*ConnectionRefusedError') >= 2 )) && break
    sleep 0.1
  done
  (( $(since_qs | grep -c 'Socket error for.*ConnectionRefusedError') >= 2 )) \
    || fail "$1: qs did not try the agent twice: $(since_qs)"
  [[ $(since_qs | grep -cF -- "$refused") == 1 ]] || fail "$1: the refused connects were not logged once: $(since_qs)"
}
state() {
  local got
  got=$(python3 - "$tmp/qs.log" "$2" "${3:-50}" <<'PY'
import json
import sys
import time

log, want, tries = sys.argv[1], json.loads(sys.argv[2]), int(sys.argv[3])
for _ in range(tries):
    with open(log, errors="replace") as handle:
        seen = [line.split("probe: ", 1)[1].strip() for line in handle if "probe: " in line]
    if seen and json.loads(seen[-1]) == want:
        sys.exit(0)
    time.sleep(0.1)
print(f"read {seen[-1] if seen else 'no snapshot'}, want {json.dumps(want)}")
sys.exit(1)
PY
  ) || fail "$1: $got"
}

python3 "$here/bt-agent/bluez" "$tmp/state" 2>> "$tmp/fakes.err" & pids+=($!)
ready "$tmp/state/bluez" "the fake BlueZ"
python3 "$here/bt-agent/powerkey" "$tmp/state" on 2>> "$tmp/fakes.err" & pids+=($!)
ready "$tmp/state/powerkey" "the fake PowerKey"
python3 "$here/bt-agent/shell" "$sock" "$tmp/feed" "$tmp/shell.log" 2>> "$tmp/fakes.err" & pids+=($!)
ready "$tmp/shell.log" "the fake shell"
start_agent "the first agent"

cp -r "$ii" "$tmp/cfg"
idle=$tmp/cfg/services/Idle.qml
grep -qx '        window: PanelWindow {' "$idle" || fail "no inhibitor PanelWindow to cut in services/Idle.qml"
sed -i '/^        window: PanelWindow {$/,/^        }$/d' "$idle"
! grep -q PanelWindow "$idle" || fail "services/Idle.qml still has a PanelWindow after the cut"
cat > "$probe" <<'QML'
import qs.services
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
    id: probe

    property int prompted: 0

    Component.onCompleted: probe.report()

    function report() {
        console.info("probe: " + JSON.stringify({
            "ready": BluetoothAgent.ready,
            "screenOn": BluetoothAgent.screenOn,
            "pairing": BluetoothAgent.pairing,
            "cancelled": BluetoothAgent.cancelled,
            "failures": BluetoothAgent.failures,
            "prompted": probe.prompted,
            "prompts": [...BluetoothAgent.prompts]
        }));
    }

    Connections {
        target: BluetoothAgent

        function onReadyChanged() {
            Qt.callLater(probe.report);
        }

        function onScreenOnChanged() {
            Qt.callLater(probe.report);
        }

        function onPairingChanged() {
            Qt.callLater(probe.report);
        }

        function onCancelledChanged() {
            Qt.callLater(probe.report);
        }

        function onFailuresChanged() {
            Qt.callLater(probe.report);
        }

        function onPromptsChanged() {
            Qt.callLater(probe.report);
        }

        function onPrompted() {
            probe.prompted += 1;
            Qt.callLater(probe.report);
        }
    }

    IpcHandler {
        target: "probe"

        function pair(path: string): void {
            BluetoothAgent.pair(path);
        }

        function cancel(path: string): void {
            BluetoothAgent.cancel(path);
        }

        function answer(id: int, accept: bool): void {
            BluetoothAgent.answer(id, accept);
        }

        function enter(id: int, value: string): void {
            BluetoothAgent.answer(id, true, value);
        }
    }
}
QML
"${qsenv[@]}" qs -p "$probe" > "$tmp/qs.log" 2>&1 & pids+=($!)
for _ in {1..300}; do grep -q 'probe: ' "$tmp/qs.log" && break; sleep 0.1; done
grep -q 'probe: ' "$tmp/qs.log" || { echo "FAIL: qs did not load the probe: $(cat "$tmp/qs.log")" >&2; exit 1; }

state "the hello" "$(snap true true '' '' '' 0 '')"
screen false
state "a dark screen" "$(snap true false '' '' '' 0 '')"
screen true
state "a lit screen" "$(snap true true '' '' '' 0 '')"

ask DisplayPasskey "[<objectpath '$kb'>, <uint32 12345>, <uint16 0>]"
state "a passkey display" "$(snap true true '' '' '' 1 "$(display 1 0)")"
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
state "a confirmation over a passkey display" "$(snap true true '' '' '' 2 "$(display 1 0), $(confirm 2 "$kb" Keyboard)")"
ask DisplayPasskey "[<objectpath '$kb'>, <uint32 12345>, <uint16 1>]"
state "a passkey display update below a confirmation" \
  "$(snap true true '' '' '' 2 "$(display 1 1), $(confirm 2 "$kb" Keyboard)")"

shell "open b" "hello b"
state "a second front end" "$(snap false false '' '' '' 2 '')"
shell "close b"
state "the front end back" "$(snap true true '' '' '' 4 "$(display 1 1), $(confirm 2 "$kb" Keyboard)")"
mark
ipc answer 2 false
recorded "reply RequestConfirmation $rejected: rejected" || fail "a rejected confirmation: $(since_bluez)"
state "a rejected confirmation" "$(snap true true '' '' '' 4 "$(display 1 1)")"
device "$kb" Paired true
state "a passkey display closed by Paired" "$(snap true true '' '' '' 4 '')"
reset

mark
ipc cancel "$kb"
heard "cancel $kb: no pair running" || fail "a cancel with no pair running: $(since_agent)"
state "a cancel with no pair running" "$(snap true true '' "$kb" '' 4 '')"
echo fail > "$tmp/state/pair"
ipc pair "$kb"
state "a pair failing at Pair after a cancel with no pair running" \
  "$(snap true true '' '' "$(failed AuthenticationFailed Pair)" 4 '')"
shell "open b" "hello b"
state "a second front end over a failure" "$(snap false false '' '' '' 4 '')"
shell "close b"
state "the front end back without the failure" "$(snap true true '' '' '' 4 '')"
ipc pair "$kb"
state "a pair failing at Pair" "$(snap true true '' '' "$(failed AuthenticationFailed Pair)" 4 '')"
device "$kb" Paired true
state "a Pair failure cleared by Paired" "$(snap true true '' '' '' 4 '')"
reset
ipc pair "$kb"
state "a second pair failing at Pair" "$(snap true true '' '' "$(failed AuthenticationFailed Pair)" 4 '')"
mark
echo hold > "$tmp/state/pair"
ipc pair "$kb"
recorded "pair dev_AA_BB_CC_DD_EE_02 hold" || fail "a held pair: $(since_bluez)"
state "a held pair" "$(snap true true "$kb" '' '' 4 '')"
ipc pair "$hs"
ipc pair "$other"
heard "pair $hs: busy" || fail "a pair while busy: $(since_agent)"
heard "pair dropped: '$other' is no device of /org/bluez/hci0" || fail "a pair of an unknown device: $(since_agent)"
screen false
state "busy and unknown device answers dropped" "$(snap true false "$kb" '' '' 4 '')"
screen true
state "a lit screen during a held pair" "$(snap true true "$kb" '' '' 4 '')"
ipc cancel "$kb"
recorded "cancel-pairing dev_AA_BB_CC_DD_EE_02" || fail "a cancel: $(since_bluez)"
heard "pair $kb: Pair failed: org.bluez.Error.AuthenticationCanceled" || fail "a canceled pair: $(since_agent)"
state "a canceled pair" "$(snap true true '' '' '' 4 '')"

mark
echo RequestConfirmation > "$tmp/state/pair"
echo fail > "$tmp/state/connect"
ipc pair "$kb"
state "a pair's confirmation" "$(snap true true "$kb" '' '' 5 "$(confirm 3 "$kb" Keyboard)")"
ipc cancel "$kb"
recorded "cancel-pairing dev_AA_BB_CC_DD_EE_02" || fail "a cancel during a confirmation: $(since_bluez)"
state "a cancel during a confirmation" "$(snap true true "$kb" "$kb" '' 5 "$(confirm 3 "$kb" Keyboard)")"
shell "open b" "hello b"
state "a second front end during a pair" "$(snap false false '' '' '' 5 '')"
shell "close b"
state "the front end back during a pair" "$(snap true true "$kb" '' '' 6 "$(confirm 3 "$kb" Keyboard)")"
mark
ipc cancel "$kb"
recorded "cancel-pairing dev_AA_BB_CC_DD_EE_02" || fail "a cancel after the front end came back: $(since_bluez)"
state "a cancel after the front end came back" "$(snap true true "$kb" "$kb" '' 6 "$(confirm 3 "$kb" Keyboard)")"
ipc answer 3 true
recorded "connect dev_AA_BB_CC_DD_EE_02" || fail "no Connect after the confirmation: $(since_bluez)"
state "a pair failing at Connect after a cancel" \
  "$(snap true true '' '' "$(failed br-connection-page-timeout Connect)" 6 '')"
device "$kb" Connected true
state "a Connect failure cleared by Connected" "$(snap true true '' '' '' 6 '')"
rm -f "$tmp/state/connect"
reset

device "$kb" Connected true
echo fail > "$tmp/state/pair"
ipc pair "$kb"
state "a failure before the agent stops" "$(snap true true '' '' "$(failed AuthenticationFailed Pair)" 6 '')"
device "$kb" Connected false
ask RequestConfirmation "[<objectpath '$hs'>, <uint32 123456>]"
state "a failure kept when the device disconnects" \
  "$(snap true true '' '' "$(failed AuthenticationFailed Pair)" 7 "$(confirm 4 "$hs" Headset)")"
rm -f "$tmp/state/pair"
outage "the agent stopped" "$(snap false false '' '' '' 7 '')"
start_agent "the restarted agent"
state "the restarted agent" "$(snap true true '' '' '' 7 '')"
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
state "a prompt from the restarted agent" "$(snap true true '' '' '' 8 "$(confirm 1 "$kb" Keyboard)")"
mark
ask RequestPasskey "[<objectpath '$kb'>]"
state "a passkey request" "$(snap true true '' '' '' 9 "$(confirm 1 "$kb" Keyboard), $(passkey 2)")"
ipc enter 2 012345
recorded "reply RequestPasskey (12345,)" || fail "an entered passkey: $(since_bluez)"
state "an entered passkey" "$(snap true true '' '' '' 9 "$(confirm 1 "$kb" Keyboard)")"
outage "the agent stopped again" "$(snap false false '' '' '' 9 '')"

if (( rc == 0 )); then
  echo "bt-agent-qml: ok"
fi
exit "$rc"
