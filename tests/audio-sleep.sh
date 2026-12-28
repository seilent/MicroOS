#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
hook=$tree/usr/lib/systemd/system-sleep/microos-sdw-sleep
audio=$tree/usr/libexec/microos/microos-audio-sleep
tmp=$(mktemp -d)
pids=()
cleanup() {
  for p in "${pids[@]}"; do kill "$p" 2> /dev/null || true; done
  rm -rf "${tmp:?}"
}
trap cleanup EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

for f in "$hook" "$audio"; do
  [[ -x $f ]] || fail "${f#"$tree"} is not executable"
done

sdw=$tmp/sdw
run_dir=$tmp/run
state=$run_dir/sdw-sleep
for dev in sdw:2:0:0217:010d:00:4 sdw:3:0:0217:010d:00:3 sdw:1:0:0217:2010:00:1; do
  mkdir -p "$sdw/$dev/power"
  echo on > "$sdw/$dev/power/control"
  echo suspended > "$sdw/$dev/power/runtime_status"
done
echo auto > "$sdw/sdw:1:0:0217:2010:00:1/power/control"
drivers=$tmp/drivers
delays=$run_dir/lpass-delays
for dev in wsa_macro/3240000.codec qcom-soundwire/3250000.soundwire rx_macro/3200000.rxmacro \
  wcd939x_codec/audio-codec qcom-sm8650-lpass-lpi-pinctrl/6e80000.pinctrl; do
  mkdir -p "$drivers/$dev/power"
  echo suspended > "$drivers/$dev/power/runtime_status"
done
echo 3000 > "$drivers/wsa_macro/3240000.codec/power/autosuspend_delay_ms"
echo 3000 > "$drivers/qcom-soundwire/3250000.soundwire/power/autosuspend_delay_ms"
echo 100 > "$drivers/rx_macro/3200000.rxmacro/power/autosuspend_delay_ms"
echo 1000 > "$drivers/wcd939x_codec/audio-codec/power/autosuspend_delay_ms"
echo 100 > "$drivers/qcom-sm8650-lpass-lpi-pinctrl/6e80000.pinctrl/power/autosuspend_delay_ms"
mkdir -p "$drivers/qcom-soundwire/bind"
run_hook() {
  MICROOS_SDW_ROOT=$sdw MICROOS_DRIVERS_ROOT=$drivers MICROOS_RUN_DIR=$run_dir bash "$hook" "$@" 2> "$tmp/hook.log"
}
control() { cat "$sdw/$1/power/control"; }

run_hook pre suspend
[[ $(control sdw:2:0:0217:010d:00:4) == auto && $(control sdw:3:0:0217:010d:00:3) == auto ]] ||
  fail "pre suspend did not release the WCD slaves"
[[ $(control sdw:1:0:0217:2010:00:1) == auto ]] || fail "pre suspend touched the WSA slave"
[[ $(wc -l < "$state" 2> /dev/null) == 2 ]] || fail "state does not hold the two WCD slaves"
run_hook post suspend
[[ $(control sdw:2:0:0217:010d:00:4) == on && $(control sdw:3:0:0217:010d:00:3) == on ]] ||
  fail "post suspend did not pin the WCD slaves"
[[ $(control sdw:1:0:0217:2010:00:1) == auto ]] || fail "post suspend touched the WSA slave"
[[ ! -e $state ]] || fail "state left after post"

echo auto > "$sdw/sdw:3:0:0217:010d:00:3/power/control"
run_hook pre suspend
[[ $(cat "$state" 2> /dev/null) == "$sdw/sdw:2:0:0217:010d:00:4" ]] || fail "an auto slave was recorded"
run_hook post suspend
[[ $(control sdw:2:0:0217:010d:00:4) == on ]] || fail "the on slave was not restored"
[[ $(control sdw:3:0:0217:010d:00:3) == auto ]] || fail "the auto slave was pinned"
echo on > "$sdw/sdw:3:0:0217:010d:00:3/power/control"

run_hook pre hibernate
[[ ! -e $state && $(control sdw:2:0:0217:010d:00:4) == on ]] || fail "pre hibernate acted"
for verb in suspend-then-hibernate hybrid-sleep; do
  run_hook pre "$verb"
  [[ $(control sdw:2:0:0217:010d:00:4) == auto ]] || fail "pre $verb did not release"
  run_hook post "$verb"
  [[ $(control sdw:2:0:0217:010d:00:4) == on ]] || fail "post $verb did not pin"
done
run_hook post suspend
[[ $(control sdw:2:0:0217:010d:00:4) == on ]] || fail "post without pre changed a slave"

echo active > "$sdw/sdw:2:0:0217:010d:00:4/power/runtime_status"
start=$(date +%s%N)
run_hook pre suspend
elapsed=$((($(date +%s%N) - start) / 1000000))
((elapsed >= 900 && elapsed < 3000)) || fail "wait for a busy slave took $elapsed ms"
run_hook post suspend
echo suspended > "$sdw/sdw:2:0:0217:010d:00:4/power/runtime_status"

delay() { cat "$drivers/$1/power/autosuspend_delay_ms"; }
run_hook pre suspend
[[ $(delay wsa_macro/3240000.codec) == 0 && $(delay qcom-soundwire/3250000.soundwire) == 0 &&
  $(delay rx_macro/3200000.rxmacro) == 0 && $(delay qcom-sm8650-lpass-lpi-pinctrl/6e80000.pinctrl) == 0 &&
  $(delay wcd939x_codec/audio-codec) == 0 ]] || fail "pre suspend did not shorten the LPASS autosuspend delays"
[[ $(wc -l < "$delays" 2> /dev/null) == 5 ]] || fail "delays do not hold the five LPASS devices"
run_hook post suspend
[[ $(delay wsa_macro/3240000.codec) == 3000 && $(delay qcom-soundwire/3250000.soundwire) == 3000 &&
  $(delay rx_macro/3200000.rxmacro) == 100 && $(delay qcom-sm8650-lpass-lpi-pinctrl/6e80000.pinctrl) == 100 &&
  $(delay wcd939x_codec/audio-codec) == 1000 ]] || fail "post suspend did not restore the LPASS autosuspend delays"
[[ ! -e $delays ]] || fail "delays left after post"

echo active > "$drivers/wsa_macro/3240000.codec/power/runtime_status"
start=$(date +%s%N)
run_hook pre suspend
elapsed=$((($(date +%s%N) - start) / 1000000))
((elapsed >= 7900 && elapsed < 11000)) || fail "wait for a busy LPASS device took $elapsed ms"
grep -q "3240000.codec still active" "$tmp/hook.log" || fail "a busy LPASS device was not logged"
run_hook post suspend
[[ $(delay wsa_macro/3240000.codec) == 3000 ]] || fail "post after a busy wait did not restore the delay"
echo suspended > "$drivers/wsa_macro/3240000.codec/power/runtime_status"

for t in dbus-daemon python3; do
  command -v "$t" > /dev/null || { echo "FAIL: $t missing" >&2; exit 1; }
done
cat > "$tmp/bus.conf" << EOF
<busconfig>
  <type>system</type>
  <listen>unix:path=$tmp/bus</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow user="*"/>
    <allow own="*"/>
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
  </policy>
</busconfig>
EOF
dbus-daemon --config-file="$tmp/bus.conf" --nofork & pids+=($!)
export DBUS_SYSTEM_BUS_ADDRESS=unix:path=$tmp/bus
for _ in {1..50}; do [[ -S $tmp/bus ]] && break; sleep 0.1; done

export STUB_DIR=$tmp/stub
mkdir -p "$STUB_DIR"
log=$STUB_DIR/logind.log
for f in "$here"/{hotkeyd,powerkey}/logind-stub; do
  [[ ! -f $f ]] || stub=$f
done
python3 "$stub" "$log" & pids+=($!)
waitfor() {
  for _ in {1..50}; do grep -qx "$1" "$log" 2> /dev/null && return 0; sleep 0.1; done
  return 1
}
waitfor ready || fail "logind stub did not start"

sleep_signal() {
  python3 - "$1" << 'EOF'
import sys
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib
Gio.bus_get_sync(Gio.BusType.SYSTEM, None).call_sync(
    "org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager",
    "EmitPrepareForSleep", GLib.Variant("(b)", (sys.argv[1] == "true",)), None, Gio.DBusCallFlags.NONE, -1, None)
EOF
}
after() { awk -v a="$1" -v b="$2" '$0 == a && !x { x = NR } $0 == b && x && NR > x { y = 1 } END { exit !y }' "$log"; }
profile() { cat "$STUB_DIR/profile"; }

headset='HiFi (Headphones, Headset, Speaker)'
export XDG_RUNTIME_DIR=$tmp/user
saved=$XDG_RUNTIME_DIR/microos-audio-sleep
mkdir -p "$XDG_RUNTIME_DIR"
start_service() {
  : > "$log"
  PATH=$here/audio-sleep:$PATH python3 "$audio" 2>> "$tmp/audio.err" & as=$!
  pids+=("$as")
  waitfor "inhibit sleep delay" || fail "no sleep delay inhibitor: $(cat "$log")"
}
echo off > "$STUB_DIR/profile"
start_service
sleep 1
[[ $(profile) == off ]] || fail "the start turned on a card the user had turned off"

echo "$headset" > "$STUB_DIR/profile"
: > "$log"
sleep_signal true
waitfor "release sleep delay" || fail "sleep delay inhibitor kept across sleep"
[[ $(profile) == off ]] || fail "card $(profile) before sleep"
[[ $(cat "$saved" 2> /dev/null) == "$headset" ]] || fail "the profile was not recorded before sleep"
after "profile off" "release sleep delay" || fail "inhibitor released before the card was off: $(cat "$log")"
! grep -qx saved "$log" || fail "off was saved: $(cat "$log")"

restored() {
  for _ in {1..50}; do [[ $(profile) == "$headset" ]] && break; sleep 0.1; done
  [[ $(profile) == "$headset" ]] || fail "$1: card $(profile) after wake: $(cat "$tmp/audio.err")"
  for _ in {1..50}; do [[ ! -e $saved ]] && break; sleep 0.1; done
  [[ ! -e $saved ]] || fail "$1: the recorded profile was left"
}
: > "$log"
sleep_signal false
restored "a wake"
after "inhibit sleep delay" "profile $headset" || fail "profile restored before the inhibitor was taken: $(cat "$log")"
! grep -q saved "$log" || fail "a profile was saved: $(cat "$log")"

sleep_signal true
waitfor "release sleep delay" || fail "a sleep before a restart kept the inhibitor"
kill "$as"
wait "$as" 2> /dev/null || true
start_service
restored "a restart with the card off for sleep"

said() {
  for _ in {1..50}; do grep -qF "microos-audio-sleep: $1" "$tmp/audio.err" && return 0; sleep 0.1; done
  return 1
}
: > "$STUB_DIR/refuse"
: > "$log"
sleep_signal true
waitfor "release sleep delay" || fail "a refused profile kept the inhibitor"
said "turning alsa_card.platform-sound off failed: " || fail "a refused profile was not logged: $(cat "$tmp/audio.err")"
rm -f "$STUB_DIR/refuse"
sleep_signal false
restored "a wake after a refused profile"

: > "$log"
sleep_signal true
waitfor "release sleep delay" || fail "a second sleep kept the inhibitor"
: > "$STUB_DIR/refuse"
sleep_signal false
said "restoring alsa_card.platform-sound failed: " || fail "a refused restore was not logged: $(cat "$tmp/audio.err")"
[[ $(profile) == off ]] || fail "a refused restore ends $(profile)"
rm -f "$STUB_DIR/refuse"
restored "a refused restore"

: > "$log"
sleep_signal true
waitfor "release sleep delay" || fail "a third sleep kept the inhibitor"
: > "$STUB_DIR/refuse"
: > "$tmp/audio.err"
sleep_signal false
said "restoring alsa_card.platform-sound failed: " || fail "a second refused restore was not logged"
: > "$log"
sleep_signal true
waitfor "release sleep delay" || fail "a sleep after a refused restore kept the inhibitor"
rm -f "$STUB_DIR/refuse"
sleep 3
[[ $(profile) == off ]] || fail "a restore ran while asleep"
sleep_signal false
restored "the wake after a refused restore"

echo 0.7 > "$STUB_DIR/late"
: > "$log"
: > "$tmp/audio.err"
sleep_signal true
waitfor "release sleep delay" || fail "a late profile change kept the inhibitor"
[[ $(profile) == off ]] || fail "released with the card at $(profile) on a late profile change"
rm -f "$STUB_DIR/late"
sleep_signal false
restored "a wake after a late profile change"
[[ ! -s $tmp/audio.err ]] || fail "a late profile change was logged as a failure: $(cat "$tmp/audio.err")"

echo 4 > "$STUB_DIR/late"
: > "$log"
sleep_signal true
waitfor "release sleep delay" || fail "a profile change past the budget kept the inhibitor"
[[ $(profile) == "$headset" ]] || fail "the profile change was not late: $(profile)"
sleep_signal false
waitfor "profile off" || fail "the late profile change never came"
rm -f "$STUB_DIR/late"
waitfor "profile $headset" || fail "off after the wake was kept: $(cat "$log")"
restored "a wake before a late profile change"

: > "$log"
: > "$tmp/audio.err"
sleep_signal true
waitfor "release sleep delay" || fail "a sleep before a card with no active profile kept the inhibitor"
echo > "$STUB_DIR/profile"
sleep_signal false
said "restoring alsa_card.platform-sound failed: " || fail "a card with no active profile was not logged"
echo off > "$STUB_DIR/profile"
restored "a wake that first read no active profile"

: > "$log"
sleep_signal true
waitfor "release sleep delay" || fail "a sleep before the card went away kept the inhibitor"
: > "$STUB_DIR/absent"
sleep_signal false
for _ in {1..50}; do [[ ! -e $saved ]] && break; sleep 0.1; done
[[ ! -e $saved ]] || fail "a card absent at the wake left the recorded profile"
rm -f "$STUB_DIR/absent"

echo off > "$STUB_DIR/profile"
: > "$log"
sleep_signal true
waitfor "release sleep delay" || fail "a card the user turned off kept the inhibitor"
: > "$log"
sleep_signal false
waitfor "inhibit sleep delay" || fail "no inhibitor after a wake with the card off"
sleep 1
[[ $(profile) == off ]] || fail "a wake turned on a card the user had turned off"
echo "$headset" > "$STUB_DIR/profile"

hung() {
  : > "$log"
  rm -f "$STUB_DIR/hang.pid"
  touch "${@:2}"
  start=$(date +%s%N)
  sleep_signal true
  waitfor "release sleep delay" || fail "$1: the inhibitor was kept"
  elapsed=$((($(date +%s%N) - start) / 1000000))
  ((elapsed >= 2900 && elapsed < 4500)) || fail "$1: released after $elapsed ms"
  hang=$(cat "$STUB_DIR/hang.pid" 2> /dev/null || true)
  [[ -n $hang ]] && ! kill -0 "$hang" 2> /dev/null || fail "$1: the hanging tool was not killed"
  rm -f "${@:2}"
  sleep_signal false
  restored "$1"
}
hung "a hanging pw-cli" "$STUB_DIR/hang-cli"
hung "a slow pw-dump and a hanging pw-cli" "$STUB_DIR/slow-dump" "$STUB_DIR/hang-cli"
hung "a hanging pw-dump" "$STUB_DIR/hang-dump"
kill -0 "$as" 2> /dev/null || fail "audio sleep died: $(cat "$tmp/audio.err")"

if (( rc == 0 )); then
  echo "audio-sleep: ok"
fi
exit $rc
