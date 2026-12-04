#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
agent=$tree/usr/libexec/microos/microos-bt-agent
unit=$tree/usr/lib/systemd/user/microos-bt-agent.service
dropin=$tree/usr/lib/systemd/user/microos-desktop.service.d/60-microos-bt-agent.conf
tmp=$(mktemp -d)
pids=()
cleanup() {
  for p in "${pids[@]}"; do kill "$p" 2> /dev/null || true; done
  rm -rf "${tmp:?}"
}
trap cleanup EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

for t in dbus-daemon gdbus python3 setpriv timeout; do
  command -v "$t" > /dev/null || { echo "FAIL: $t missing" >&2; exit 1; }
done
(( $(id -u) == 0 )) || { echo "FAIL: needs root for the cases of another uid" >&2; exit 1; }
python3 -c 'import gi; gi.require_version("Gio", "2.0"); from gi.repository import Gio' || { echo "FAIL: python3 gi missing" >&2; exit 1; }
export PYTHONDONTWRITEBYTECODE=1
pydir=$tree/usr/share/microos/python
[[ $tree == / ]] || pydir=$here/../../../packages/microos-android/data/usr/share/microos/python
[[ $tree == / ]] || export PYTHONPATH=$pydir

[[ $(< "$unit") == $'[Unit]\nDescription=Bluetooth pairing agent for the desktop shell\nBindsTo=microos-desktop.service\nAfter=microos-desktop.service\n\n[Service]\nExecStart=/usr/libexec/microos/microos-bt-agent' ]] \
  || fail "microos-bt-agent.service: $(< "$unit")"
[[ $(< "$dropin") == $'[Unit]\nWants=microos-bt-agent.service' ]] || fail "60-microos-bt-agent.conf: $(< "$dropin")"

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

chmod 755 "$tmp"
mkdir -m 1777 "$tmp/run"
mkdir -m 755 "$tmp/ro"
mkdir "$tmp/state"
: > "$tmp/state/bluez"
: > "$tmp/shell.log"
: > "$tmp/agent.err"
mkfifo -m 666 "$tmp/feed" "$tmp/feed2"
sock=$tmp/run/microos-bt-agent.sock
path=/net/seilent/MicroOS/BtAgent
hs=/org/bluez/hci0/dev_AA_BB_CC_DD_EE_01
kb=/org/bluez/hci0/dev_AA_BB_CC_DD_EE_02
other=/org/bluez/hci1/dev_AA_BB_CC_DD_EE_03
uuid=0000110b-0000-1000-8000-00805f9b34fb
rejected=GDBus.Error:org.bluez.Error.Rejected

sh_seen=0
bz_seen=0
ag_seen=0
mark() {
  sh_seen=$(wc -l < "$tmp/shell.log")
  bz_seen=$(wc -l < "$tmp/state/bluez")
  ag_seen=$(wc -l < "$tmp/agent.err")
}
since_shell() { tail -n +"$((sh_seen + 1))" "$tmp/shell.log"; }
since_bluez() { tail -n +"$((bz_seen + 1))" "$tmp/state/bluez"; }
since_agent() { tail -n +"$((ag_seen + 1))" "$tmp/agent.err" | sed 's/^microos-bt-agent: //'; }
within() {
  local what=$1
  shift
  for _ in {1..50}; do "$what" | grep -xF -- "$1" > /dev/null && return 0; sleep 0.1; done
  return 1
}
got() { within since_shell "$1 got $2"; }
saw() { within since_shell "$1"; }
heard() { within since_agent "$1"; }
replied() { within since_bluez "reply $1"; }
recorded() { within since_bluez "$1"; }
count() { grep -cxF -- "$2" "$1" || true; }
replies() { since_bluez | sed -n 's/^reply //p' | LC_ALL=C sort | paste -sd '|'; }
sorted() { printf '%s\n' "$@" | LC_ALL=C sort | paste -sd '|'; }
settled() {
  for _ in {1..50}; do [[ $(replies) == "$1" ]] && return 0; sleep 0.1; done
  return 1
}
received() { since_shell | sed -n "s/^$1 got //p"; }
lines() {
  for _ in {1..50}; do (( $(received "$1" | wc -l) >= $2 )) && return 0; sleep 0.1; done
  return 1
}
tell() {
  local feed=$1
  shift
  printf '%s\n' "$@" > "$feed"
}
shell() { tell "$tmp/feed" "$@"; }
shell2() { tell "$tmp/feed2" "$@"; }
stub() {
  gdbus call --system -d org.bluez -o /org/bluez -m "test.Stub.$1" "${@:2}" > /dev/null \
    || fail "test.Stub.$1 did not reach the fake BlueZ"
}
ask() {
  local batch=()
  while (($#)); do
    batch+=("('$1', $2)")
    shift 2
  done
  stub Call "[$(IFS=,; echo "${batch[*]}")]"
}
answer() { shell "send $1 {\"answer\": $2, \"accept\": $3${4+, \"value\": \"$4\"}}"; }
newest() {
  local on=${4:-a}
  id=
  for _ in {1..50}; do
    id=$(since_shell | sed -n "s|^$on got {\"prompt\": \([0-9]*\), \"kind\": \"$1\", \"device\": \"$2\".*|\1|p" | tail -n 1)
    [[ -n $id ]] && return 0
    sleep 0.1
  done
  fail "$3: no $1 prompt for $2 on $on: $(since_shell)"
  id=0
}
confirm() {
  echo "{\"prompt\": $1, \"kind\": \"confirm\", \"device\": \"$kb\", \"name\": \"Keyboard\", \"passkey\": \"123456\"}"
}
device() { stub Set "$1" org.bluez.Device1 "$2" "<$3>"; }
reset() { for p in Paired Trusted Connected; do device "$kb" "$p" false; done; }
trusted() { gdbus call --system -d org.bluez -o "$1" -m org.freedesktop.DBus.Properties.Get org.bluez.Device1 Trusted; }
dead() { python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$1"; }
probe() {
  python3 - "$1" <<'PY'
import errno
import socket
import sys

try:
    socket.socket(socket.AF_UNIX).connect(sys.argv[1])
except OSError as err:
    print(errno.errorcode.get(err.errno, err.errno))
else:
    print("accepted")
PY
}
foreign() {
  setpriv --reuid=65534 --regid=65534 --clear-groups python3 - "$sock" <<'PY'
import socket
import sys

conn = socket.socket(socket.AF_UNIX)
conn.settimeout(5)
conn.connect(sys.argv[1])
print(len(conn.recv(1)))
PY
}

bz=
sh=
sh2=
ag=
pk=
stop() { [[ -n $1 ]] && { kill "$1" 2> /dev/null || true; wait "$1" 2> /dev/null || true; }; return 0; }
start_bluez() {
  local n
  n=$(count "$tmp/state/bluez" ready)
  python3 "$here/bt-agent/bluez" "$tmp/state" 2>> "$tmp/fakes.err" & bz=$!
  pids+=("$bz")
  for _ in {1..50}; do (( $(count "$tmp/state/bluez" ready) > n )) && return 0; sleep 0.1; done
  fail "the fake BlueZ did not start: $(cat "$tmp/fakes.err")"
}
start_shell() {
  local n
  n=$(count "$tmp/shell.log" ready)
  python3 "$here/bt-agent/shell" "$sock" "$2" "$tmp/shell.log" 2>> "$tmp/fakes.err" &
  printf -v "$1" %s "$!"
  pids+=("$!")
  for _ in {1..50}; do (( $(count "$tmp/shell.log" ready) > n )) && return 0; sleep 0.1; done
  fail "the fake shell did not start: $(cat "$tmp/fakes.err")"
}
start_powerkey() {
  stop "$pk"
  : > "$tmp/state/powerkey"
  python3 "$here/bt-agent/powerkey" "$tmp/state" "$1" 2>> "$tmp/fakes.err" & pk=$!
  pids+=("$pk")
  for _ in {1..50}; do grep -qx ready "$tmp/state/powerkey" && break; sleep 0.1; done
  grep -qx ready "$tmp/state/powerkey" || fail "the fake PowerKey did not start: $(cat "$tmp/fakes.err")"
}
screen() {
  gdbus call --session -d net.seilent.MicroOS.PowerKey -o /net/seilent/MicroOS/PowerKey -m test.Stub.Screen "$1" \
    > /dev/null || fail "test.Stub.Screen did not reach the fake PowerKey"
}
start_agent() {
  MICROOS_BT_AGENT_SOCKET=$sock MICROOS_BT_AGENT_PROMPT_S=$1 python3 "$agent" 2>> "$tmp/agent.err" & ag=$!
  pids+=("$ag")
}
started() {
  heard "listening on $sock" || fail "$1: no listening line: $(since_agent)"
  recorded "register $path KeyboardDisplay" || fail "$1: no KeyboardDisplay registration: $(since_bluez)"
  recorded "default $path" || fail "$1: no default agent request: $(since_bluez)"
  heard "registered $path KeyboardDisplay" || fail "$1: no register line: $(since_agent)"
  heard "default agent $path" || fail "$1: no default line: $(since_agent)"
  [[ $(since_agent | head -n 2) == "$sock: removed, no process listened there
listening on $sock" ]] || fail "$1: the file left at the path was not removed before the listen: $(since_agent)"
}
stop_agent() {
  local code=0
  kill -TERM "$ag"
  wait "$ag" || code=$?
  [[ $code == 0 ]] || fail "$1: the agent exited $code on SIGTERM: $(since_agent)"
  recorded "unregister $path" || fail "$1: no unregister at the stop: $(since_bluez)"
  [[ -S $sock ]] || fail "$1: the agent removed its path at its exit"
  [[ $(probe "$sock") == ECONNREFUSED ]] || fail "$1: a connect to the stopped agent's path: $(probe "$sock")"
}
fronted() {
  mark
  start_agent 15
  started "$1"
  shell "open a" "hello a"
  heard "front end ready: connection 1 pid $sh" || fail "$1: no front end: $(since_agent)"
}
barrier() {
  local n
  n=$(count "$tmp/state/bluez" "reply Release ()")
  ask Release "@av []"
  for _ in {1..50}; do (( $(count "$tmp/state/bluez" "reply Release ()") > n )) && return 0; sleep 0.1; done
  fail "$1: the agent did not answer Release: $(since_bluez)"
}
bluez_back() {
  stop "$bz"
  heard "org.bluez left the bus" || fail "$1: no BlueZ left line: $(since_agent)"
  start_bluez
  recorded "default $path" || fail "$1: no default request after BlueZ came back: $(since_bluez)"
}
kept() {
  ! grep -qx "set Trusted false dev_AA_BB_CC_DD_EE_02" <<< "$(since_bluez)" || fail "$1 set Trusted back: $(since_bluez)"
  [[ $(trusted "$kb") == '(<true>,)' ]] || fail "$1 left the device untrusted: $(trusted "$kb")"
}

unfronted() {
  mark
  ask RequestPinCode "[<objectpath '$kb'>]"
  ask RequestPasskey "[<objectpath '$kb'>]"
  ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
  ask RequestAuthorization "[<objectpath '$kb'>]"
  ask AuthorizeService "[<objectpath '$kb'>, <'$uuid'>]"
  ask DisplayPinCode "[<objectpath '$kb'>, <'1234'>]"
  ask DisplayPasskey "[<objectpath '$kb'>, <uint32 12345>, <uint16 0>]"
  local want
  want=$(sorted "RequestPinCode $rejected: no front end" "RequestPasskey $rejected: no front end" \
    "RequestConfirmation $rejected: no front end" "RequestAuthorization $rejected: no front end" \
    "AuthorizeService $rejected: no front end" "DisplayPinCode $rejected: no front end" "DisplayPasskey ()")
  settled "$want" || fail "$1: the agent calls: $(replies)"
  [[ $(since_agent) == "RequestPinCode rejected: no front end
RequestPasskey rejected: no front end
RequestConfirmation rejected: no front end
RequestAuthorization rejected: no front end
AuthorizeService rejected: no front end
DisplayPinCode rejected: no front end
DisplayPasskey $kb dropped: no front end" ]] || fail "$1: the agent log: $(since_agent)"
  ! grep -q ' got ' <<< "$(since_shell)" || fail "$1: the shell got a line: $(since_shell)"
}

start_bluez
start_powerkey off

: > "$sock"
mark
start_agent 2
started "a plain file at the path"
heard "screen off" || fail "the GetScreen read at the start was not logged: $(since_agent)"
unfronted "no client"
mark
stop_agent "the first agent"

busy=$tmp/run/busy.sock
python3 -c '
import socket
import sys
import time

server = socket.socket(socket.AF_UNIX)
server.bind(sys.argv[1])
server.listen(8)
open(sys.argv[2], "w").close()
time.sleep(600)' "$busy" "$tmp/busy.up" 2>> "$tmp/fakes.err" & bl=$!
pids+=("$bl")
for _ in {1..50}; do [[ -e $tmp/busy.up ]] && break; sleep 0.1; done
mark
code=0
MICROOS_BT_AGENT_SOCKET=$busy timeout 10 python3 "$agent" 2>> "$tmp/agent.err" || code=$?
[[ $code == 1 ]] || fail "a path another process listens on: exit $code, want 1: $(since_agent)"
[[ $(since_agent) == "$busy: another process listens there" ]] || fail "a path another process listens on: $(since_agent)"
[[ $(probe "$busy") == accepted ]] || fail "the other listener no longer accepts after the agent's start: $(probe "$busy")"
stop "$bl"

denied=$tmp/run/denied.sock
dead "$denied"
chmod 600 "$denied"
stale=$tmp/ro/stale.sock
dead "$stale"
chmod 666 "$stale"
for entry in "$denied connect: Permission denied" "$stale remove: Permission denied" \
  "$tmp/ro/bind.sock bind: Permission denied"; do
  at=${entry%% *}
  mark
  code=0
  MICROOS_BT_AGENT_SOCKET=$at setpriv --reuid=65534 --regid=65534 --clear-groups timeout 10 python3 "$agent" \
    2>> "$tmp/agent.err" || code=$?
  [[ $code == 1 ]] || fail "$at as another uid: exit $code, want 1: $(since_agent)"
  [[ $(since_agent) == "$at: ${entry#* }" ]] || fail "$at as another uid: $(since_agent)"
done
[[ -S $denied && -S $stale && ! -e $tmp/ro/bind.sock ]] || fail "a failed start changed a path: $(ls -l "$tmp/run" "$tmp/ro")"

rm -f "$sock"
start_shell sh "$tmp/feed"
mark
shell "open a"
saw "a failed: No such file or directory" || fail "the shell's try with no file at the path: $(since_shell)"
dead "$sock"
sleep 2.5
[[ $(since_shell) == "a failed: No such file or directory" ]] \
  || fail "the shell's tries at no file and at a stale file: $(since_shell)"
mark
start_agent 2
started "the agent after the shell"
saw "a connected" || fail "the shell did not connect to the agent that started after it: $(since_shell)"
heard "screen off" || fail "the GetScreen read at the start was not logged: $(since_agent)"
unfronted "before the hello"
mark
shell "hello a"
heard "front end ready: connection 1 pid $sh" || fail "the hello: $(since_agent)"
lines a 2 || fail "the hello got no answer: $(since_shell)"
[[ $(received a) == '{"front": true}
{"screen": false}' ]] || fail "the hello did not get the front end and the screen state read at start: $(since_shell)"

mark
screen true
got a '{"screen": true}' || fail "a lit screen did not reach the shell: $(since_shell)"
heard "screen on" || fail "no screen on line: $(since_agent)"
mark
screen false
got a '{"screen": false}' || fail "a dark screen did not reach the shell: $(since_shell)"
heard "screen off" || fail "no screen off line: $(since_agent)"
mark
screen true
got a '{"screen": true}' || fail "the screen lit again did not reach the shell: $(since_shell)"

mark
gdbus emit --session --object-path /net/seilent/MicroOS/PowerKey \
  --signal net.seilent.MicroOS.PowerKey1.ScreenChanged false > /dev/null || fail "gdbus emit failed"
sleep 0.5
! grep -qx 'a got {"screen": false}' <<< "$(since_shell)" \
  || fail "a ScreenChanged from a connection that does not own the name reached the shell: $(since_shell)"
! grep -qx "screen off" <<< "$(since_agent)" || fail "a ScreenChanged from a non-owner was taken: $(since_agent)"

mark
gdbus call --session -d net.seilent.MicroOS.PowerKey -o /net/seilent/MicroOS/PowerKey -m test.Stub.Bad > /dev/null \
  || fail "test.Stub.Bad did not reach the fake PowerKey"
heard "ScreenChanged with a (s) body dropped" || fail "a malformed ScreenChanged: $(since_agent)"
! grep -q '^a got {"screen"' <<< "$(since_shell)" || fail "a malformed ScreenChanged reached the shell: $(since_shell)"

mark
stop "$pk"
heard "net.seilent.MicroOS.PowerKey is not on the session bus, prompts stay disarmed" \
  || fail "a PowerKey gone was not logged: $(since_agent)"
got a '{"screen": false}' || fail "a PowerKey gone did not disarm the shell: $(since_shell)"
start_powerkey on
got a '{"screen": true}' || fail "a PowerKey back did not arm the shell: $(since_shell)"

mark
start_powerkey novpad
heard "GetScreen: net.seilent.MicroOS.PowerKey.Error.NoVpad, prompts stay disarmed" \
  || fail "a GetScreen error was not logged: $(since_agent)"
got a '{"screen": false}' || fail "a GetScreen error did not disarm the shell: $(since_shell)"
mark
screen true
got a '{"screen": true}' || fail "the state signalled after NoVpad did not arm the shell: $(since_shell)"

mark
ask RequestPasskey "[<objectpath '$kb'>]"
newest passkey "$kb" RequestPasskey
got a "{\"prompt\": $id, \"kind\": \"passkey\", \"device\": \"$kb\", \"name\": \"Keyboard\"}" \
  || fail "RequestPasskey prompt: $(since_shell)"
answer a "$id" true 1234567
heard "answer $id dropped: bad value" || fail "a passkey over 999999: $(since_agent)"
answer a "$id" true 012345
replied "RequestPasskey (12345,)" || fail "RequestPasskey reply: $(since_bluez)"
got a "{\"closed\": $id, \"reason\": \"answered\"}" || fail "RequestPasskey closed: $(since_shell)"
heard "prompt $id accepted" || fail "RequestPasskey answer line: $(since_agent)"

mark
ask RequestPinCode "[<objectpath '$kb'>]"
newest pin "$kb" RequestPinCode
got a "{\"prompt\": $id, \"kind\": \"pin\", \"device\": \"$kb\", \"name\": \"Keyboard\"}" \
  || fail "RequestPinCode prompt: $(since_shell)"
answer a "$id" true ''
answer a "$id" true 12345678901234567
for _ in {1..50}; do [[ $(since_agent | grep -cxF "answer $id dropped: bad value") == 2 ]] && break; sleep 0.1; done
[[ $(since_agent | grep -cxF "answer $id dropped: bad value") == 2 ]] || fail "an empty and a 17 byte PIN: $(since_agent)"
answer a "$id" true 0000
replied "RequestPinCode ('0000',)" || fail "RequestPinCode reply: $(since_bluez)"
got a "{\"closed\": $id, \"reason\": \"answered\"}" || fail "RequestPinCode closed: $(since_shell)"

mark
ask DisplayPasskey "[<objectpath '$kb'>, <uint32 1012345>, <uint16 0>]"
newest show-passkey "$kb" DisplayPasskey
shown="{\"prompt\": $id, \"kind\": \"show-passkey\", \"device\": \"$kb\", \"name\": \"Keyboard\", \"passkey\": \"012345\""
got a "$shown, \"entered\": 0}" || fail "DisplayPasskey prompt: $(since_shell)"
ask DisplayPasskey "[<objectpath '$kb'>, <uint32 12345>, <uint16 1>]"
got a "$shown, \"entered\": 1}" || fail "a second DisplayPasskey did not update the prompt: $(since_shell)"
settled "DisplayPasskey ()|DisplayPasskey ()" || fail "DisplayPasskey replies: $(replies)"
device "$kb" Paired true
got a "{\"closed\": $id, \"reason\": \"paired\"}" || fail "a show prompt did not close when the device turned Paired: $(since_shell)"
device "$kb" Paired false

mark
ask DisplayPinCode "[<objectpath '$kb'>, <'1234'>]"
newest show-pin "$kb" DisplayPinCode
got a "{\"prompt\": $id, \"kind\": \"show-pin\", \"device\": \"$kb\", \"name\": \"Keyboard\", \"pin\": \"1234\"}" \
  || fail "DisplayPinCode prompt: $(since_shell)"
replied "DisplayPinCode ()" || fail "DisplayPinCode reply: $(since_bluez)"
got a "{\"closed\": $id, \"reason\": \"timeout\"}" || fail "a show prompt did not close at its timeout: $(since_shell)"

mark
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 1123456>]"
newest confirm "$kb" "a RequestConfirmation over 999999"
got a "$(confirm "$id")" || fail "a RequestConfirmation over 999999: $(since_shell)"
answer a "$id" false
replied "RequestConfirmation $rejected: rejected" || fail "a RequestConfirmation over 999999 reply: $(since_bluez)"

for end in no timeout; do
  mark
  ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
  newest confirm "$kb" "RequestConfirmation, $end"
  confirm=$id
  got a "{\"prompt\": $id, \"kind\": \"confirm\", \"device\": \"$kb\", \"name\": \"Keyboard\", \"passkey\": \"123456\"}" \
    || fail "RequestConfirmation prompt: $(since_shell)"
  ask RequestAuthorization "[<objectpath '$hs'>]"
  newest authorize "$hs" "RequestAuthorization, $end"
  authorize=$id
  got a "{\"prompt\": $id, \"kind\": \"authorize\", \"device\": \"$hs\", \"name\": \"Headset\"}" \
    || fail "RequestAuthorization prompt: $(since_shell)"
  ask AuthorizeService "[<objectpath '$hs'>, <'$uuid'>]"
  newest service "$hs" "AuthorizeService, $end"
  service=$id
  got a "{\"prompt\": $id, \"kind\": \"service\", \"device\": \"$hs\", \"name\": \"Headset\", \"uuid\": \"$uuid\"}" \
    || fail "AuthorizeService prompt: $(since_shell)"
  if [[ $end == no ]]; then
    for n in "$confirm" "$authorize" "$service"; do answer a "$n" false; done
    reason=answered
    error=rejected
  else
    reason=timeout
    error="no answer"
  fi
  settled "$(sorted "AuthorizeService $rejected: $error" "RequestAuthorization $rejected: $error" \
    "RequestConfirmation $rejected: $error")" || fail "unasked prompts, $end: $(replies)"
  for n in "$confirm" "$authorize" "$service"; do
    got a "{\"closed\": $n, \"reason\": \"$reason\"}" || fail "prompt $n, $end: not closed $reason: $(since_shell)"
  done
done

mark
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
newest confirm "$kb" "RequestConfirmation before a Cancel"
confirm=$id
ask RequestAuthorization "[<objectpath '$hs'>]"
newest authorize "$hs" "RequestAuthorization before a Cancel"
authorize=$id
ask Cancel "@av []"
ask Release "@av []"
settled "$(sorted "Cancel ()" "Release ()" "RequestAuthorization $rejected: closed" \
  "RequestConfirmation $rejected: closed")" || fail "Cancel with two prompts open: $(replies)"
got a "{\"closed\": $confirm, \"reason\": \"cancel\"}" || fail "Cancel did not close the confirmation: $(since_shell)"
got a "{\"closed\": $authorize, \"reason\": \"cancel\"}" || fail "Cancel did not close the authorization: $(since_shell)"

mark
echo RequestConfirmation > "$tmp/state/pair"
shell "send a {\"pair\": \"$kb\"}"
got a "{\"pairing\": \"$kb\"}" || fail "no pairing line: $(since_shell)"
newest confirm "$kb" "a pair's RequestConfirmation"
got a "{\"prompt\": $id, \"kind\": \"confirm\", \"device\": \"$kb\", \"name\": \"Keyboard\", \"passkey\": \"123456\"}" \
  || fail "a pair's RequestConfirmation prompt: $(since_shell)"
answer a "$id" true
got a "{\"paired\": \"$kb\", \"ok\": true, \"error\": \"\"}" || fail "a pair with a confirmation: $(since_shell)"
[[ $(since_bluez | grep -v '^reply ') == "set Trusted true dev_AA_BB_CC_DD_EE_02
pair dev_AA_BB_CC_DD_EE_02 RequestConfirmation
paired dev_AA_BB_CC_DD_EE_02
connect dev_AA_BB_CC_DD_EE_02" ]] || fail "a pair is not Trusted, Pair, Connect: $(since_bluez)"
[[ $(since_agent) == "pair $kb
$kb: Trusted
$kb: Pair
prompt $id confirm $kb
prompt $id accepted
$kb: Connect
pair $kb: ok" ]] || fail "a pair logged: $(since_agent)"
reset

for how in RequestAuthorization AuthorizeService fail; do
  mark
  echo "$how" > "$tmp/state/pair"
  shell "send a {\"pair\": \"$kb\"}"
  case $how in
    RequestAuthorization)
      newest authorize "$kb" "a pair's RequestAuthorization"
      got a "{\"prompt\": $id, \"kind\": \"authorize\", \"device\": \"$kb\", \"name\": \"Keyboard\"}" \
        || fail "a pair's RequestAuthorization prompt: $(since_shell)"
      answer a "$id" false
      error=org.bluez.Error.AuthenticationRejected
      ;;
    AuthorizeService)
      newest service "$kb" "a pair's AuthorizeService"
      got a "{\"closed\": $id, \"reason\": \"timeout\"}" || fail "a pair's AuthorizeService did not time out: $(since_shell)"
      error=org.bluez.Error.AuthenticationRejected
      ;;
    fail) error=org.bluez.Error.AuthenticationFailed ;;
  esac
  got a "{\"paired\": \"$kb\", \"ok\": false, \"error\": \"${error##*.}\", \"step\": \"Pair\"}" || fail "a pair, $how: $(since_shell)"
  [[ $(since_bluez | grep -Ev '^(reply|paired) ') == "set Trusted true dev_AA_BB_CC_DD_EE_02
pair dev_AA_BB_CC_DD_EE_02 $how
set Trusted false dev_AA_BB_CC_DD_EE_02" ]] || fail "a failed pair, $how, did not set Trusted back: $(since_bluez)"
  heard "pair $kb: Pair failed: $error" || fail "a failed pair, $how, logged: $(since_agent)"
done
reset

mark
echo show > "$tmp/state/pair"
shell "send a {\"pair\": \"$kb\"}"
newest show-passkey "$kb" "a pair's DisplayPasskey"
shown="{\"prompt\": $id, \"kind\": \"show-passkey\", \"device\": \"$kb\", \"name\": \"Keyboard\", \"passkey\": \"012345\""
got a "$shown, \"entered\": 0}" || fail "a pair's DisplayPasskey: $(since_shell)"
got a "$shown, \"entered\": 1}" || fail "a pair's DisplayPasskey update: $(since_shell)"
shell "send a {\"pair\": \"$hs\"}"
got a "{\"paired\": \"$hs\", \"ok\": false, \"error\": \"busy\"}" || fail "a second pair: $(since_shell)"
stub Finish
got a "{\"closed\": $id, \"reason\": \"pair\"}" || fail "a show prompt did not close when its Pair returned: $(since_shell)"
got a "{\"paired\": \"$kb\", \"ok\": true, \"error\": \"\"}" || fail "a pair with a passkey display: $(since_shell)"
reset

mark
echo hold > "$tmp/state/pair"
shell "send a {\"cancel\": \"$kb\"}"
heard "cancel $kb: no pair running" || fail "a cancel with no pair: $(since_agent)"
shell "send a {\"pair\": \"$kb\"}"
recorded "pair dev_AA_BB_CC_DD_EE_02 hold" || fail "a held pair: $(since_bluez)"
shell "send a {\"cancel\": \"$kb\"}"
recorded "cancel-pairing dev_AA_BB_CC_DD_EE_02" || fail "a cancel did not cancel the pairing: $(since_bluez)"
got a "{\"paired\": \"$kb\", \"ok\": false, \"error\": \"AuthenticationCanceled\", \"step\": \"Pair\"}" \
  || fail "a canceled pair: $(since_shell)"
recorded "set Trusted false dev_AA_BB_CC_DD_EE_02" || fail "a canceled pair did not set Trusted back: $(since_bluez)"
reset

mark
echo ok > "$tmp/state/pair"
echo fail > "$tmp/state/connect"
shell "send a {\"pair\": \"$kb\"}"
got a "{\"paired\": \"$kb\", \"ok\": false, \"error\": \"br-connection-page-timeout\", \"step\": \"Connect\"}" \
  || fail "a pair whose Connect failed: $(since_shell)"
heard "pair $kb: Connect failed: org.bluez.Error.Failed" || fail "a failed Connect logged: $(since_agent)"
! grep -qx "set Trusted false dev_AA_BB_CC_DD_EE_02" <<< "$(since_bluez)" || fail "a failed Connect set Trusted back: $(since_bluez)"
reset

mark
echo empty > "$tmp/state/connect"
shell "send a {\"pair\": \"$kb\"}"
got a "{\"paired\": \"$kb\", \"ok\": false, \"error\": \"Failed\", \"step\": \"Connect\"}" \
  || fail "a Connect failure with no message: $(since_shell)"
rm -f "$tmp/state/connect"
reset

mark
shell "long a" "split a" "send a not json" "send a [1]" \
  "send a {\"pair\": \"/org/bluez/hci0/dev_FF_FF_FF_FF_FF_FF\"}" "send a {\"pair\": \"$other\"}" \
  "send a {\"cancel\": \"no path\"}" 'send a {"pair": NaN}' 'send a {"answer": 99, "accept": true}' \
  'send a {"answer": "1", "accept": true}' 'send a {"nope": 1}'
for _ in {1..50}; do (( $(since_agent | wc -l) >= 11 )) && break; sleep 0.1; done
[[ $(since_agent) == "a line over 4096 bytes dropped
a line over 4096 bytes dropped
a line that is not JSON dropped
a line that is not a JSON object dropped
pair dropped: '/org/bluez/hci0/dev_FF_FF_FF_FF_FF_FF' is no device of /org/bluez/hci0
pair dropped: '$other' is no device of /org/bluez/hci0
cancel dropped: 'no path' is no device of /org/bluez/hci0
pair dropped: nan is no device of /org/bluez/hci0
answer 99 dropped: unknown
an answer with a bad id or accept dropped
a line with keys nope dropped" ]] || fail "malformed lines: $(since_agent)"
for p in /org/bluez/hci0/dev_FF_FF_FF_FF_FF_FF "$other" "no path"; do
  got a "{\"paired\": \"$p\", \"ok\": false, \"error\": \"unknown device\"}" || fail "a pair or cancel of $p: $(since_shell)"
done
got a '{"paired": null, "ok": false, "error": "unknown device"}' || fail "a pair of NaN: $(since_shell)"
ask RequestAuthorization "[<objectpath '$hs'>]"
newest authorize "$hs" "a prompt after malformed lines"
answer a "$id" true
replied "RequestAuthorization ()" || fail "a prompt after malformed lines: $(since_bluez)"
! grep -qx 'a closed' <<< "$(since_shell)" || fail "malformed lines dropped the connection: $(since_shell)"

mark
mode=$(stat -c %a "$sock")
chmod 666 "$sock"
for n in 1 2; do
  [[ $(foreign) == 0 ]] || fail "a client of another uid was not closed, try $n: $(since_agent)"
done
chmod "$mode" "$sock"
heard "$sock: a client of uid 65534 refused" || fail "a client of another uid: $(since_agent)"
[[ $(since_agent) == "$sock: a client of uid 65534 refused" ]] \
  || fail "a client of another uid was logged more than once: $(since_agent)"
! grep -q ' got ' <<< "$(since_shell)" || fail "a client of another uid reached the front end: $(since_shell)"

mark
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
newest confirm "$kb" "a prompt before the agent restarts"
stop_agent "the agent restart"
saw "a closed" || fail "the shell's connection did not close with the agent: $(since_shell)"
shell "open a"
saw "a failed: Connection refused" || fail "the shell's try at the stopped agent's path: $(since_shell)"
mark
start_agent 15
started "the restarted agent"
for _ in {1..25}; do grep -qx 'a connected' <<< "$(since_shell)" && break; sleep 0.1; done
grep -qx 'a connected' <<< "$(since_shell)" || fail "the shell did not connect within 2 s of the restarted agent: $(since_shell)"
heard "screen on" || fail "the restarted agent did not read the screen: $(since_agent)"
mark
shell "hello a"
heard "front end ready: connection 1 pid $sh" || fail "the hello to the restarted agent: $(since_agent)"
lines a 2 || fail "the hello to the restarted agent got no answer: $(since_shell)"
sleep 0.5
[[ $(received a) == '{"front": true}
{"screen": true}' ]] || fail "the restarted agent sent a prompt from before: $(since_shell)"

mark
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
newest confirm "$kb" "a prompt before a second hello"
first=$id
echo hold > "$tmp/state/pair"
shell "send a {\"pair\": \"$kb\"}"
got a "{\"pairing\": \"$kb\"}" || fail "no pairing line before a second hello: $(since_shell)"
recorded "pair dev_AA_BB_CC_DD_EE_02 hold" || fail "a held pair before a second hello: $(since_bluez)"
lit="{\"front\": true}
{\"screen\": true}
$(confirm "$first")
{\"pairing\": \"$kb\"}"
dark="{\"front\": true}
{\"screen\": false}
$(confirm "$first")
{\"pairing\": \"$kb\"}"
mark
shell "open b"
saw "b connected" || fail "a second connection: $(since_shell)"
shell "hello b"
heard "front end ready: connection 2 pid $sh" || fail "a newer hello did not take the front end: $(since_agent)"
lines b 4 || fail "a newer hello got no answer: $(since_shell)"
[[ $(received b) == "$lit" ]] \
  || fail "a newer hello did not get the front end, the screen, the open prompt and the running pair: $(since_shell)"
got a '{"front": false}' || fail "the replaced front end did not get front false: $(since_shell)"
[[ $(received a) == '{"front": false}' ]] || fail "the replaced front end got more than front false: $(since_shell)"

mark
shell "send a {\"cancel\": \"$kb\"}" "hello a" "hello b"
for _ in {1..50}; do (( $(since_agent | wc -l) >= 3 )) && break; sleep 0.1; done
[[ $(since_agent | LC_ALL=C sort) == "a line from standby connection 1 dropped
a line from standby connection 1 dropped
a second hello on connection 2 dropped" ]] || fail "a standby's lines and a second hello: $(since_agent)"
sleep 0.3
! grep -q '^cancel-pairing' <<< "$(since_bluez)" || fail "a cancel from a standby reached BlueZ: $(since_bluez)"
[[ $(since_shell) == "" ]] || fail "a standby's lines or a second hello got an answer or a close: $(since_shell)"

mark
shell "open c"
saw "c connected" || fail "a third connection: $(since_shell)"
shell "hello c"
heard "front end ready: connection 3 pid $sh" || fail "the newest hello did not take the front end: $(since_agent)"
lines c 4 || fail "the newest hello got no answer: $(since_shell)"
[[ $(received c) == "$lit" ]] || fail "the newest hello did not get what a hello gets: $(since_shell)"
got b '{"front": false}' || fail "the second front end did not get front false: $(since_shell)"
[[ $(received a) == "" ]] || fail "a standby got a line when another connection took the front end: $(since_shell)"

mark
screen false
got c '{"screen": false}' || fail "the front end did not get the screen off: $(since_shell)"
heard "screen off" || fail "no screen off line: $(since_agent)"
sleep 0.3
[[ $(since_shell) == 'c got {"screen": false}' ]] || fail "a standby got the screen state: $(since_shell)"

mark
shell "close c"
heard "front end ready: connection 2 pid $sh" \
  || fail "the front end closing did not promote the newest hello'd connection at once: $(since_agent)"
lines b 4 || fail "the promoted connection got no answer: $(since_shell)"
[[ $(received b) == "$dark" ]] \
  || fail "a promotion while the screen is off did not get what a hello gets: $(since_shell)"
[[ $(since_agent) == "front end ready: connection 2 pid $sh" ]] || fail "a promotion logged more: $(since_agent)"
[[ $(received a) == "" ]] || fail "an older standby got a line at a promotion: $(since_shell)"

mark
shell "open d"
saw "d connected" || fail "a connection with no hello: $(since_shell)"
shell "close b"
heard "front end ready: connection 1 pid $sh" \
  || fail "the front end closing did not promote the hello'd connection over one with no hello: $(since_agent)"
lines a 4 || fail "the promoted first connection got no answer: $(since_shell)"
[[ $(received a) == "$dark" ]] || fail "the promoted first connection did not get what a hello gets: $(since_shell)"
[[ $(received d) == "" ]] || fail "a connection with no hello got a line at a promotion: $(since_shell)"
mark
shell "close d"
sleep 0.3
[[ $(since_agent) == "" ]] || fail "a connection with no hello closing changed something: $(since_agent)"

mark
shell "close a"
heard "front end gone: connection 1 pid $sh" || fail "the last front end closing: $(since_agent)"
ask RequestAuthorization "[<objectpath '$hs'>]"
replied "RequestAuthorization $rejected: no front end" || fail "a request with no front end: $(since_bluez)"
heard "RequestAuthorization rejected: no front end" || fail "a request with no front end: $(since_agent)"
sleep 0.5
! grep -q '^reply RequestConfirmation' <<< "$(since_bluez)" \
  || fail "the open prompt did not stay open with no front end: $(since_bluez)"
mark
shell "open b"
saw "b connected" || fail "a connection after the front end went: $(since_shell)"
shell "hello b"
heard "front end ready: connection 5 pid $sh" || fail "the hello after the front end went: $(since_agent)"
lines b 4 || fail "the hello after the front end went got no answer: $(since_shell)"
[[ $(received b) == "$dark" ]] || fail "the next hello did not get the held prompt and the running pair: $(since_shell)"
for _ in {1..120}; do grep -qxF "b got {\"closed\": $first, \"reason\": \"timeout\"}" <<< "$(since_shell)" && break; sleep 0.1; done
got b "{\"closed\": $first, \"reason\": \"timeout\"}" || fail "the held prompt did not close at its timeout: $(since_shell)"
replied "RequestConfirmation $rejected: no answer" || fail "the held prompt was not rejected at its timeout: $(since_bluez)"
mark
shell "send b {\"cancel\": \"$kb\"}"
recorded "cancel-pairing dev_AA_BB_CC_DD_EE_02" || fail "a cancel on the new front end: $(since_bluez)"
got b "{\"paired\": \"$kb\", \"ok\": false, \"error\": \"AuthenticationCanceled\", \"step\": \"Pair\"}" \
  || fail "a canceled pair on the new front end: $(since_shell)"
recorded "set Trusted false dev_AA_BB_CC_DD_EE_02" || fail "a canceled pair did not set Trusted back: $(since_bluez)"
reset

mark
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
newest confirm "$kb" "a prompt before a reload" b
held=$id
shell "open a" "hello a"
heard "front end ready: connection 6 pid $sh" || fail "a reload's new connection did not take the front end: $(since_agent)"
lines a 3 || fail "a reload's new connection got no answer: $(since_shell)"
[[ $(received a) == "{\"front\": true}
{\"screen\": false}
$(confirm "$held")" ]] || fail "a reload's new connection did not get the open prompt: $(since_shell)"
got b '{"front": false}' || fail "a reload's old connection did not get front false: $(since_shell)"
mark
answer b "$held" true
heard "a line from standby connection 5 dropped" || fail "an answer on a reload's old connection: $(since_agent)"
shell "close b"
sleep 0.3
! grep -q '^front end' <<< "$(since_agent)" || fail "a reload's old connection closing changed the front end: $(since_agent)"
! grep -q '^reply RequestConfirmation' <<< "$(since_bluez)" \
  || fail "an answer on a reload's old connection reached BlueZ: $(since_bluez)"
answer a "$held" true
replied "RequestConfirmation ()" || fail "an answer on a reload's new connection: $(since_bluez)"
got a "{\"closed\": $held, \"reason\": \"answered\"}" || fail "an answer on a reload's new connection: $(since_shell)"

mark
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
newest confirm "$kb" "a prompt before a reload whose old connection closes first"
held=$id
shell "open b"
saw "b connected" || fail "a reload's new connection: $(since_shell)"
shell "close a"
heard "front end gone: connection 6 pid $sh" || fail "a reload's old connection closing first: $(since_agent)"
ask RequestAuthorization "[<objectpath '$hs'>]"
replied "RequestAuthorization $rejected: no front end" || fail "a request between a reload's connections: $(since_bluez)"
shell "hello b"
heard "front end ready: connection 7 pid $sh" || fail "a reload's late hello: $(since_agent)"
lines b 3 || fail "a reload's late hello got no answer: $(since_shell)"
[[ $(received b) == "{\"front\": true}
{\"screen\": false}
$(confirm "$held")" ]] || fail "a reload's late hello did not get the held prompt: $(since_shell)"
answer b "$held" true
replied "RequestConfirmation ()" || fail "an answer after a reload's late hello: $(since_bluez)"

mark
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
newest confirm "$kb" "a prompt before an ii restart" b
held=$id
start_shell sh2 "$tmp/feed2"
shell2 "open c" "hello c"
heard "front end ready: connection 8 pid $sh2" || fail "a restarted shell's hello: $(since_agent)"
lines c 3 || fail "a restarted shell's hello got no answer: $(since_shell)"
[[ $(received c) == "{\"front\": true}
{\"screen\": false}
$(confirm "$held")" ]] || fail "a restarted shell's hello did not get the open prompt: $(since_shell)"
got b '{"front": false}' || fail "the old shell did not get front false: $(since_shell)"
mark
answer b "$held" true
heard "a line from standby connection 7 dropped" || fail "an answer from the old shell: $(since_agent)"
stop "$sh"
sleep 0.3
! grep -q '^front end' <<< "$(since_agent)" || fail "the old shell's end after the new hello changed the front end: $(since_agent)"
! grep -q '^reply RequestConfirmation' <<< "$(since_bluez)" || fail "an answer from the old shell reached BlueZ: $(since_bluez)"
shell2 "send c {\"answer\": $held, \"accept\": true}"
replied "RequestConfirmation ()" || fail "an answer from the restarted shell: $(since_bluez)"

mark
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
newest confirm "$kb" "a prompt before an ii restart whose old shell ends first" c
held=$id
start_shell sh "$tmp/feed"
shell "open a"
saw "a connected" || fail "a restarted shell's connection: $(since_shell)"
stop "$sh2"
heard "front end gone: connection 8 pid $sh2" || fail "the old shell ending before the new hello: $(since_agent)"
ask RequestAuthorization "[<objectpath '$hs'>]"
replied "RequestAuthorization $rejected: no front end" || fail "a request between the two shells: $(since_bluez)"
shell "hello a"
heard "front end ready: connection 9 pid $sh" || fail "a restarted shell's late hello: $(since_agent)"
lines a 3 || fail "a restarted shell's late hello got no answer: $(since_shell)"
[[ $(received a) == "{\"front\": true}
{\"screen\": false}
$(confirm "$held")" ]] || fail "a restarted shell's late hello did not get the held prompt: $(since_shell)"
answer a "$held" true
replied "RequestConfirmation ()" || fail "an answer after a restarted shell's late hello: $(since_bluez)"

mark
echo hold > "$tmp/state/pair"
shell "send a {\"pair\": \"$kb\"}"
recorded "pair dev_AA_BB_CC_DD_EE_02 hold" || fail "a pair before BlueZ leaves: $(since_bluez)"
registers=$(count "$tmp/state/bluez" "register $path KeyboardDisplay")
stop "$bz"
got a "{\"paired\": \"$kb\", \"ok\": false, \"error\": \"no bluez\"}" || fail "a pair when BlueZ leaves: $(since_shell)"
heard "org.bluez left the bus" || fail "no BlueZ left line: $(since_agent)"
mark
shell "send a {\"pair\": \"$kb\"}"
got a "{\"paired\": \"$kb\", \"ok\": false, \"error\": \"no bluez\"}" || fail "a pair with no BlueZ: $(since_shell)"
rm -f "$tmp/state/pair"
start_bluez
recorded "register $path KeyboardDisplay" || fail "no registration after BlueZ came back: $(since_bluez)"
recorded "default $path" || fail "no default request after BlueZ came back: $(since_bluez)"
(( $(count "$tmp/state/bluez" "register $path KeyboardDisplay") == registers + 1 )) || fail "registrations: $(cat "$tmp/state/bluez")"
recorded "set Trusted false dev_AA_BB_CC_DD_EE_02" \
  || fail "a pair BlueZ dropped did not set Trusted back when BlueZ came back: $(since_bluez)"
heard "$kb: Trusted back" || fail "a pair BlueZ dropped, Trusted back not logged: $(since_agent)"
[[ $(trusted "$kb") == '(<false>,)' ]] || fail "a pair BlueZ dropped left the device Trusted: $(trusted "$kb")"

reset
mark
echo hold > "$tmp/state/pair"
shell "send a {\"pair\": \"$kb\"}"
recorded "pair dev_AA_BB_CC_DD_EE_02 hold" || fail "a pair before a SIGTERM: $(since_bluez)"
stop_agent "the third agent"
saw "a closed" || fail "the shell's connection did not close with the third agent: $(since_shell)"
[[ $(since_bluez | grep -v '^reply ') == "set Trusted true dev_AA_BB_CC_DD_EE_02
pair dev_AA_BB_CC_DD_EE_02 hold
set Trusted false dev_AA_BB_CC_DD_EE_02
unregister $path" ]] || fail "a SIGTERM mid-pair did not set Trusted back before the unregister: $(since_bluez)"
[[ $(trusted "$kb") == '(<false>,)' ]] || fail "a SIGTERM mid-pair left the device Trusted: $(trusted "$kb")"

fronted "the agent for a pair of a device Trusted before"
reset
device "$kb" Trusted true
mark
barrier "a device Trusted before the pair"
shell "send a {\"pair\": \"$kb\"}"
recorded "pair dev_AA_BB_CC_DD_EE_02 hold" || fail "a pair of a device Trusted before: $(since_bluez)"
stop_agent "a SIGTERM mid-Pair of a device Trusted before"
saw "a closed" || fail "the shell's connection did not close at a SIGTERM mid-Pair: $(since_shell)"
kept "a SIGTERM mid-Pair of a device Trusted before"

fronted "the agent for a SIGTERM mid-Connect after a Pair reply that came before its Paired signal"
reset
mark
barrier "a device untrusted before a SIGTERM mid-Connect after a Pair reply that came before its Paired signal"
echo reply-before-paired > "$tmp/state/pair"
echo hold > "$tmp/state/connect"
shell "send a {\"pair\": \"$kb\"}"
recorded "connect dev_AA_BB_CC_DD_EE_02" \
  || fail "a pair before a SIGTERM mid-Connect after a Pair reply that came before its Paired signal: $(since_bluez)"
stop_agent "a SIGTERM mid-Connect after a Pair reply that came before its Paired signal"
saw "a closed" || fail "the shell's connection did not close at a SIGTERM mid-Connect: $(since_shell)"
kept "a SIGTERM mid-Connect after a Pair reply that came before its Paired signal"

fronted "the agent for a BlueZ drop mid-Connect after a Pair reply that came before its Paired signal"
reset
mark
barrier "a device untrusted before a BlueZ drop mid-Connect after a Pair reply that came before its Paired signal"
shell "send a {\"pair\": \"$kb\"}"
recorded "connect dev_AA_BB_CC_DD_EE_02" \
  || fail "a pair before a BlueZ drop mid-Connect after a Pair reply that came before its Paired signal: $(since_bluez)"
bluez_back "a BlueZ drop mid-Connect after a Pair reply that came before its Paired signal"
got a "{\"paired\": \"$kb\", \"ok\": false, \"error\": \"no bluez\"}" || fail "a BlueZ drop mid-Connect: $(since_shell)"
kept "a BlueZ drop mid-Connect after a Pair reply that came before its Paired signal"
rm -f "$tmp/state/connect"

echo hold > "$tmp/state/pair"
reset
device "$kb" Trusted true
mark
barrier "a device Trusted before a BlueZ drop mid-Pair"
shell "send a {\"pair\": \"$kb\"}"
recorded "pair dev_AA_BB_CC_DD_EE_02 hold" || fail "a pair before a BlueZ drop mid-Pair of a device Trusted before: $(since_bluez)"
bluez_back "a BlueZ drop mid-Pair of a device Trusted before"
kept "a BlueZ drop mid-Pair of a device Trusted before"

reset
mark
barrier "a device untrusted before a BlueZ drop mid-Pair"
shell "send a {\"pair\": \"$kb\"}"
recorded "pair dev_AA_BB_CC_DD_EE_02 hold" || fail "a pair before a BlueZ drop mid-Pair: $(since_bluez)"
device "$kb" Paired true
bluez_back "a BlueZ drop mid-Pair of a device Paired meanwhile"
kept "a BlueZ drop mid-Pair of a device Paired meanwhile"

reset
mark
barrier "a device untrusted before a SIGTERM mid-Pair"
shell "send a {\"pair\": \"$kb\"}"
recorded "pair dev_AA_BB_CC_DD_EE_02 hold" || fail "a pair before a SIGTERM mid-Pair: $(since_bluez)"
device "$kb" Paired true
barrier "a device Paired before a SIGTERM mid-Pair"
stop_agent "a SIGTERM mid-Pair of a device Paired meanwhile"
saw "a closed" || fail "the shell's connection did not close at a SIGTERM mid-Pair: $(since_shell)"
kept "a SIGTERM mid-Pair of a device Paired meanwhile"
rm -f "$tmp/state/pair"

mark
stop "$pk"
start_agent 2
started "the agent with no PowerKey"
heard "net.seilent.MicroOS.PowerKey is not on the session bus, prompts stay disarmed" \
  || fail "no PowerKey at the agent's start: $(since_agent)"
shell "open a"
saw "a connected" || fail "a connection to the agent with no PowerKey: $(since_shell)"
shell "hello a"
heard "front end ready: connection 1 pid $sh" || fail "the hello to the agent with no PowerKey: $(since_agent)"
lines a 2 || fail "the hello to the agent with no PowerKey got no answer: $(since_shell)"
[[ $(received a) == '{"front": true}
{"screen": false}' ]] || fail "no PowerKey at the agent's start: the hello did not get the screen off: $(since_shell)"
mark
start_powerkey on
got a '{"screen": true}' || fail "a PowerKey appearing after the agent did not arm the shell: $(since_shell)"
mark
stop_agent "the agent with no PowerKey"
saw "a closed" || fail "the shell's connection did not close with the agent with no PowerKey: $(since_shell)"

mkdir -p "$tmp/root/usr/libexec/microos" "$tmp/root/usr/share/microos/python"
cp "$agent" "$tmp/root/usr/libexec/microos/microos-bt-agent"
cp "$here/bt-agent/raising" "$tmp/root/usr/share/microos/python/microos_bluez.py"
mark
MICROOS_BT_AGENT_REAL=$pydir/microos_bluez.py MICROOS_BT_AGENT_SOCKET=$sock timeout 30 \
  python3 "$tmp/root/usr/libexec/microos/microos-bt-agent" 2> "$tmp/raise.err" & ra=$!
pids+=("$ra")
recorded "default $path" || fail "the agent with a raising answer did not register: $(cat "$tmp/raise.err")"
shell "open a" "hello a"
got a '{"front": true}' || fail "the agent with a raising answer took no front end: $(since_shell) $(cat "$tmp/raise.err")"
ask RequestConfirmation "[<objectpath '$kb'>, <uint32 123456>]"
newest confirm "$kb" "a prompt before an answer that raises"
answer a "$id" true
code=0
wait "$ra" || code=$?
[[ $code == 1 ]] || fail "an answer that raised: exit $code, want 1: $(cat "$tmp/raise.err")"
sed -n '/^microos-bt-agent: stopped by /,$p' "$tmp/raise.err" > "$tmp/raise.tail"
[[ $(head -n 2 "$tmp/raise.tail") == "microos-bt-agent: stopped by RuntimeError: an answer that raises
Traceback (most recent call last):" ]] || fail "an answer that raised was not logged with its type and message: $(cat "$tmp/raise.err")"
[[ $(tail -n 1 "$tmp/raise.tail") == "RuntimeError: an answer that raises" ]] \
  || fail "an answer that raised was not logged with its traceback: $(cat "$tmp/raise.err")"
recorded "unregister $path" || fail "the agent that raised did not unregister: $(since_bluez)"
saw "a closed" || fail "the shell's connection did not close with the agent that raised: $(since_shell)"

mark
code=0
DBUS_SESSION_BUS_ADDRESS=unix:path=$tmp/nobus MICROOS_BT_AGENT_SOCKET=$sock timeout 10 python3 "$agent" \
  2>> "$tmp/agent.err" || code=$?
[[ $code == 1 ]] || fail "an unreachable session bus: exit $code, want 1: $(since_agent)"
grep -q '^no session bus: ' <<< "$(since_agent)" || fail "an unreachable session bus was not logged: $(since_agent)"
! grep -q Traceback "$tmp/agent.err" || fail "a traceback: $(cat "$tmp/agent.err")"

if (( rc == 0 )); then
  echo "bt-agent: ok"
fi
exit "$rc"
