#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
hook=$tree/usr/lib/systemd/system-sleep/microos-bt-sleep
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

[[ -x $hook ]] || fail "microos-bt-sleep hook is not executable"
export STUB_LOG=$tmp/log STUB_BUSY=$tmp/busy ADAPTER_STATE=$tmp/adapter MICROOS_BT_TRIES=4
run_dir=$tmp/run
marker=$run_dir/bt-sleep
to="call org.bluez /org/bluez/hci0 org.freedesktop.DBus.Properties"
powered="--auto-start=no --timeout=2 $to Get ss org.bluez.Adapter1 Powered"
state="--auto-start=no --timeout=2 $to Get ss org.bluez.Adapter1 PowerState"
turn="$to Set ssv org.bluez.Adapter1 Powered b"
run() {
  : > "$STUB_LOG"
  MICROOS_RUN_DIR=${dir:-$run_dir} PATH="$here/bt-sleep:$PATH" bash "$hook" "$@" 2> "$tmp/err" || fail "$*: exit $?"
}
calls() { paste -sd'|' "$STUB_LOG"; }
adapter() { cat "$ADAPTER_STATE"; }

for verb in suspend suspend-then-hibernate hybrid-sleep; do
  echo on > "$ADAPTER_STATE"
  run pre "$verb"
  [[ $(calls) == "$state|$powered|--auto-start=no --timeout=5 $turn false" ]] || fail "pre $verb: $(calls)"
  [[ $(adapter) == off && -e $marker ]] || fail "pre $verb left Bluetooth on"
  run post "$verb"
  [[ $(calls) == "--auto-start=no --expect-reply=no $turn true" ]] || fail "post $verb: $(calls)"
  [[ $(adapter) == on && ! -e $marker ]] || fail "post $verb left Bluetooth off"
done

echo off > "$ADAPTER_STATE"
run pre suspend
[[ $(calls) == "$state|$powered" && ! -e $marker ]] || fail "pre with Bluetooth off: $(calls)"
run post suspend
[[ -z $(calls) && $(adapter) == off ]] || fail "post turned on Bluetooth that was off before the sleep"

rm -f "$ADAPTER_STATE"
run pre suspend
[[ $(calls) == "$state|$powered" && ! -e $marker ]] || fail "pre without an adapter: $(calls)"

echo off-enabling > "$ADAPTER_STATE"
echo 2 > "$STUB_BUSY"
STUB_STUCK=1 run pre suspend
[[ $(cat "$marker") == failed ]] || fail "pre with a power on that hangs: no marker of the failed power off"
run post suspend
[[ $(adapter) == on && ! -e $marker ]] || fail "post after a power on that hung: $(adapter)"
echo off-enabling > "$ADAPTER_STATE"
run pre suspend
[[ $(adapter) == off && -e $marker ]] || fail "pre during a power on left Bluetooth on: $(calls)"
run post suspend
[[ $(adapter) == on ]] || fail "post after a pre during a power on"

echo on > "$ADAPTER_STATE"
: > "$tmp/notadir"
dir=$tmp/notadir/run run pre suspend
[[ $(adapter) == on ]] || fail "unwritable marker: Bluetooth went off"
grep -q "writing $tmp/notadir/run/bt-sleep failed, Bluetooth left on" "$tmp/err" || fail "unwritable marker not logged: $(cat "$tmp/err")"

echo 3 > "$STUB_BUSY"
run pre suspend
grep -q 'turning Bluetooth off failed' "$tmp/err" || fail "failed power off not logged: $(cat "$tmp/err")"
echo off > "$ADAPTER_STATE"
run post suspend
[[ $(adapter) == on && ! -e $marker && ! -s $tmp/err ]] || fail "post after a late power off: $(adapter) $(cat "$tmp/err")"

echo 9 > "$STUB_BUSY"
echo on > "$ADAPTER_STATE"
run pre suspend
run post suspend
grep -q 'turning Bluetooth on failed' "$tmp/err" || fail "failed power on not logged: $(cat "$tmp/err")"
[[ ! -e $marker ]] || fail "post left the marker"
echo 0 > "$STUB_BUSY"

echo on > "$ADAPTER_STATE"
run pre hibernate
[[ -z $(calls) && ! -e $marker ]] || fail "pre hibernate acted: $(calls)"

if (( rc == 0 )); then
  echo "bt-sleep: ok"
fi
exit "$rc"
