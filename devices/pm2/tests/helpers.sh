#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
helpers=$tree/usr/bin/steamos-polkit-helpers
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

mkdir -p "$tmp/bin"
cat > "$tmp/bin/logger" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$LOGGER_LOG"
EOF
chmod +x "$tmp/bin/logger"
cat > "$tmp/bin/busctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$BUSCTL_LOG"
sleep "${BUSCTL_SLEEP:-0}"
echo >> "$BUSCTL_LOG.done"
[[ -z ${BUSCTL_FAIL:-} ]] || { echo "$BUSCTL_FAIL" >&2; exit 1; }
EOF
chmod +x "$tmp/bin/busctl"
mkdir -p "$tmp/run"
wanted=$tmp/run/steamos-priv-write.wanted

node=/sys/class/backlight/backlight/brightness
dev=devices/platform/soc@0/c440000.spmi/spmi-0/0-05/c440000.spmi:pmic@5:leds@d800/backlight/backlight
sys=$tmp/sys
mkdir -p "$sys/$dev" "$sys/class/backlight/other"
ln -s "../../$dev" "$sys/class/backlight/backlight"
echo 4095 > "$sys/$dev/max_brightness"
echo 4095 > "$sys/class/backlight/other/max_brightness"

run() {
  : > "$tmp/log"
  : > "$tmp/busctl"
  : > "$tmp/busctl.done"
  r=0
  env -i PATH="$tmp/bin:/usr/bin:/bin" LOGGER_LOG="$tmp/log" BUSCTL_LOG="$tmp/busctl" XDG_RUNTIME_DIR="$tmp/run" \
    MICROOS_SYSFS="$sys" "$@" > "$tmp/out" 2>&1 || r=$?
}
logs() { wc -l < "$tmp/log"; }
sent() {
  local _
  for _ in $(seq 200); do
    grep -qszx '.*/steamos-priv-writ[e]' /proc/[0-9]*/cmdline || return 0
    sleep 0.05
  done
  fail "priv-write: a sender still runs after 10 s"
}
set_call() {
  echo "--timeout=2 call net.seilent.MicroSet /net/seilent/MicroSet net.seilent.MicroSet1 Set sv display.brightness u $1"
}

for v in 1:2 123:300 3071:7499 4095:10000; do
  echo 1000 > "$sys/$dev/brightness"
  run "$helpers/steamos-priv-write" "$node" "${v%:*}"
  (( r == 0 )) || fail "priv-write ${v%:*}: exit $r: $(cat "$tmp/out")"
  sent
  [[ $(< "$tmp/busctl") == "$(set_call "${v#*:}")" ]] || fail "priv-write ${v%:*}: busctl $(cat "$tmp/busctl")"
  [[ $(< "$sys/$dev/brightness") == 1000 ]] || fail "priv-write ${v%:*}: wrote the node"
  [[ $(< "$wanted") =~ ^[0-9]+\ [0-9]+\ ${v#*:}$ ]] || fail "priv-write ${v%:*}: wanted holds $(cat "$wanted")"
  (( $(logs) == 0 )) || fail "priv-write ${v%:*}: logged $(cat "$tmp/log")"
done

echo "999999999999 1 77" > "$wanted"
run "$helpers/steamos-priv-write" "$node" 500
(( r == 0 && $(logs) == 0 )) || fail "priv-write after a later helper: exit $r, $(logs) logger calls"
sleep 0.3
[[ ! -s $tmp/busctl ]] || fail "priv-write after a later helper: busctl $(cat "$tmp/busctl")"
[[ $(< "$wanted") == "999999999999 1 77" ]] || fail "priv-write after a later helper: wanted holds $(cat "$wanted")"
for old in "1 1 77" "junk" ""; do
  echo "$old" > "$wanted"
  run "$helpers/steamos-priv-write" "$node" 500
  sent
  [[ $r == 0 && $(< "$tmp/busctl") == "$(set_call 1221)" ]] ||
    fail "priv-write after '$old': exit $r, busctl $(cat "$tmp/busctl")"
done

run BUSCTL_SLEEP=1 "$helpers/steamos-priv-write" "$node" 500
[[ ! -s $tmp/busctl.done ]] || fail "priv-write waited for the brightness to be set"
sent
: > "$tmp/busctl.done"
out=$(env -i PATH="$tmp/bin:/usr/bin:/bin" LOGGER_LOG="$tmp/log" BUSCTL_LOG="$tmp/busctl" XDG_RUNTIME_DIR="$tmp/run" \
  MICROOS_SYSFS="$sys" BUSCTL_SLEEP=1 "$helpers/steamos-priv-write" "$node" 500 2>&1)
[[ -z $out && ! -s $tmp/busctl.done ]] || fail "priv-write kept its caller's pipe open: $out"
sent

run BUSCTL_SLEEP=0.3 bash -c 'for v in 1000 900 800 700 600 500 400 300 200 4095; do "$1" "$2" $v; done' _ "$helpers/steamos-priv-write" "$node"
sent
[[ $r == 0 && $(tail -n 1 "$tmp/busctl") == "$(set_call 10000)" ]] ||
  fail "priv-write, ten in a row: exit $r, last busctl $(tail -n 1 "$tmp/busctl")"
(( $(wc -l < "$tmp/busctl") < 10 )) || fail "priv-write, ten in a row: each value was sent"

for _ in 1 2 3; do
  run BUSCTL_SLEEP=0.05 bash -c 'for v in $(seq 100 139); do "$1" "$2" $v & done; wait' _ "$helpers/steamos-priv-write" "$node"
  sent
  [[ $r == 0 && $(logs) == 0 && $(tail -n 1 "$tmp/busctl") == "$(set_call "$(cut -d" " -f3 "$wanted")")" ]] ||
    fail "priv-write, forty at once: exit $r, last busctl $(tail -n 1 "$tmp/busctl"), wanted $(cat "$wanted")"
done

run BUSCTL_FAIL="Call failed: Access denied" "$helpers/steamos-priv-write" "$node" 500
sent
(( r == 0 )) || fail "priv-write with busctl failing: exit $r, want 0"
[[ $(< "$tmp/log") == "-t steamos-priv-write set failed, Call failed: Access denied: 1221" ]] ||
  fail "priv-write with busctl failing: logged $(cat "$tmp/log")"

run BUSCTL_FAIL="Call failed: Timeout" BUSCTL_SLEEP=0.5 bash -c '
  "$1" "$2" 500
  for _ in $(seq 100); do [[ -s $BUSCTL_LOG ]] && break; sleep 0.05; done
  "$1" "$2" 500
  true' _ "$helpers/steamos-priv-write" "$node"
sent
(( $(grep -cxF -- "$(set_call 1221)" "$tmp/busctl") >= 2 )) || fail "priv-write: a repeat of a failed value was dropped: $(cat "$tmp/busctl")"

cat > "$tmp/bin/flock" <<'EOF'
#!/usr/bin/env bash
if [[ $1 == -n && -d $STEP ]] && mkdir "$STEP/back" 2> /dev/null; then echo "1 2 2442" > "$WANTED"; fi
/usr/bin/flock "$@"
r=$?
if [[ $1 == -u ]] && mkdir "$STEP" 2> /dev/null; then echo "1 1 4884" > "$WANTED"; fi
exit "$r"
EOF
chmod +x "$tmp/bin/flock"
run STEP="$tmp/step" WANTED="$wanted" "$helpers/steamos-priv-write" "$node" 1000
sent
[[ $r == 0 && -d $tmp/step/back && $(grep -cxF -- "$(set_call 2442)" "$tmp/busctl") == 2 ]] ||
  fail "priv-write, a value back to the one before between two locks: exit $r, busctl $(cat "$tmp/busctl")"
rm "$tmp/bin/flock"

refused() {
  echo 1000 > "$sys/$dev/brightness"
  echo 1000 > "$sys/class/backlight/other/brightness"
  run "$helpers/steamos-priv-write" "$@"
  (( r == 1 )) || fail "priv-write $*: exit $r, want 1"
  [[ $(< "$sys/$dev/brightness") == 1000 && $(< "$sys/class/backlight/other/brightness") == 1000 ]] ||
    fail "priv-write $*: a brightness node changed"
  [[ ! -s $tmp/busctl ]] || fail "priv-write $*: busctl $(cat "$tmp/busctl")"
  (( $(logs) == 1 )) || fail "priv-write $*: $(logs) logger calls, want 1"
  grep -q '^-t steamos-priv-write ' "$tmp/log" || fail "priv-write $*: logger tag: $(cat "$tmp/log")"
}
refused "$node" 0
refused "$node" 00
refused "$node" 4096
refused "$node" -1
refused "$node" 12a
refused "$node" ""
refused "$node" 0x10
refused "$node" " 5"
refused "$node" 99999999999999999999
refused /sys/class/backlight/other/brightness 500
refused "/sys/$dev/brightness" 500
refused /sys/class/backlight/backlight/../backlight/brightness 500
refused /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq 500
refused "$node"
refused "$node" 500 extra
refused

echo 30000 > "$sys/$dev/max_brightness"
run "$helpers/steamos-priv-write" "$node" 1
sent
[[ $r == 0 && $(< "$tmp/busctl") == "$(set_call 1)" ]] || fail "priv-write 1 of 30000: exit $r, busctl $(cat "$tmp/busctl")"
echo nope > "$sys/$dev/max_brightness"
refused "$node" 500
echo 4095 > "$sys/$dev/max_brightness"

run "$helpers/steamos-devkit-mode" --disable
(( r == 0 && $(logs) == 0 )) || fail "devkit-mode --disable: exit $r, $(logs) logger calls"
for args in --enable "" "--disable --enable"; do
  read -ra a <<< "$args"
  run "$helpers/steamos-devkit-mode" "${a[@]}"
  (( r == 1 )) || fail "devkit-mode '$args': exit $r, want 1"
  [[ $(cat "$tmp/log") == "-t steamos-devkit-mode devkit mode refused" ]] || fail "devkit-mode '$args': logged $(cat "$tmp/log")"
done

run "$tree/usr/bin/steamos-mandatory-update" check
(( r == 7 )) || fail "steamos-mandatory-update check: exit $r, want 7"
run "$tree/usr/bin/steamos-mandatory-update" check --supports-duplicate-detection
(( r == 0 )) || fail "steamos-mandatory-update --supports-duplicate-detection: exit $r, want 0"
run "$tree/usr/bin/jupiter-initial-firmware-update" check
(( r == 0 )) || fail "jupiter-initial-firmware-update check: exit $r, want 0"

hw=$tmp/hw
mkdir -p "$hw" "$tmp/sbin" "$tmp/ssys/block" "$tmp/class"
cat > "$tmp/storage" <<'EOF'
#!/usr/bin/env bash
if [[ $1 == classify ]]; then
  cat "$CLASS_DIR/$2" 2>/dev/null
  exit 0
fi
printf '%q ' "$@" >> "$STORAGE_LOG"
echo >> "$STORAGE_LOG"
exit "$STORAGE_RC"
EOF
cat > "$tmp/sbin/pkexec" <<'EOF'
#!/usr/bin/env bash
printf '%q ' "$@" >> "$PKEXEC_LOG"
echo >> "$PKEXEC_LOG"
exit "$STORAGE_RC"
EOF
cat > "$tmp/sbin/id" <<'EOF'
#!/usr/bin/env bash
case $1 in
  -u) echo "$ID_U" ;;
  -g) echo "$ID_G" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/storage" "$tmp/sbin/pkexec" "$tmp/sbin/id"
for f in format-device.sh format-sdcard.sh trim-devices.sh; do
  sed "s|/usr/libexec/microos/microos-storage|$tmp/storage|" "$tree/usr/lib/hwsupport/$f" > "$hw/$f"
done
for f in steamos-format-device steamos-format-sdcard steamos-trim-devices; do
  sed "s|/usr/lib/hwsupport/|$hw/|" "$helpers/$f" > "$hw/$f"
done
chmod +x "$hw"/*

srun() {
  local want=$1 uid=$2
  shift 2
  : > "$tmp/slog"
  : > "$tmp/plog"
  r=0
  env -i PATH="$tmp/sbin:/usr/bin:/bin" STORAGE_LOG="$tmp/slog" PKEXEC_LOG="$tmp/plog" STORAGE_RC="$want" \
    CLASS_DIR="$tmp/class" MICROOS_SYSFS="$tmp/ssys" ID_U="$uid" ID_G=1000 "$@" > "$tmp/out" 2>&1 || r=$?
  (( r == want )) || fail "$*: exit $r, want $want: $(cat "$tmp/out")"
}
slog() { [[ $(< "$tmp/slog") == "$1" ]] || fail "$2: microos-storage got '$(< "$tmp/slog")', want '$1'"; }
plog() { [[ $(< "$tmp/plog") == "$1" ]] || fail "$2: pkexec got '$(< "$tmp/plog")', want '$1'"; }

for want in 0 2 5 13 14 16 19 22 32 53 77; do
  srun "$want" 0 "$hw/format-device.sh" --label "" --skip-validation --device /dev/mmcblk0
  slog "format --label '' --skip-validation --device /dev/mmcblk0 " "format-device.sh exit $want"
done
srun 1 0 "$hw/trim-devices.sh"
slog "trim " "trim-devices.sh"
srun 0 0 "$hw/trim-devices.sh" extra
slog "trim " "trim-devices.sh extra"

for d in mmcblk0 mmcblk1 mmcblk2 sda mmcblk0p1; do
  mkdir -p "$tmp/ssys/block/$d"
done
echo system > "$tmp/class/mmcblk0"
echo data > "$tmp/class/mmcblk1"
echo data > "$tmp/class/mmcblk2"
echo data > "$tmp/class/sda"
echo data > "$tmp/class/mmcblk0p1"
for want in 0 13 53 77; do
  srun "$want" 0 "$hw/format-sdcard.sh" --label "" --device /dev/mmcblk0
  slog "format --label '' --device /dev/mmcblk0 --device /dev/mmcblk1 " "format-sdcard.sh exit $want"
done
echo os-image > "$tmp/class/mmcblk1"
echo bogus > "$tmp/class/mmcblk2"
srun 0 0 "$hw/format-sdcard.sh" --skip-validation
slog "format --skip-validation --device /dev/mmcblk1 " "format-sdcard.sh with an os-image card"
echo system > "$tmp/class/mmcblk1"
srun 19 0 "$hw/format-sdcard.sh"
slog "" "format-sdcard.sh with only system disks"
grep -qxF "format-sdcard: no card to format" "$tmp/out" || fail "format-sdcard.sh with only system disks: $(cat "$tmp/out")"
rm -rf "$tmp/ssys/block"/*
srun 19 0 "$hw/format-sdcard.sh"
slog "" "format-sdcard.sh with no card"

for want in 0 13 77 126; do
  srun "$want" 1000 "$hw/steamos-format-device" --label x --device /dev/mmcblk0
  plog "--disable-internal-agent /usr/bin/steamos-polkit-helpers/steamos-format-device --owner 1000:1000 --label x --device /dev/mmcblk0 " "steamos-format-device as micro"
  slog "" "steamos-format-device as micro"
  srun "$want" 1000 "$hw/steamos-format-sdcard" --skip-validation
  plog "--disable-internal-agent /usr/bin/steamos-polkit-helpers/steamos-format-sdcard --owner 1000:1000 --skip-validation " "steamos-format-sdcard as micro"
  srun "$want" 1000 "$hw/steamos-trim-devices"
  plog "--disable-internal-agent /usr/bin/steamos-polkit-helpers/steamos-trim-devices " "steamos-trim-devices as micro"
done

srun 53 0 "$hw/steamos-format-device" --owner 1000:1000 --label "" --device /dev/mmcblk0
plog "" "steamos-format-device as root"
slog "format --owner 1000:1000 --label '' --device /dev/mmcblk0 " "steamos-format-device as root"
srun 0 0 "$hw/steamos-trim-devices"
plog "" "steamos-trim-devices as root"
slog "trim " "steamos-trim-devices as root"
mkdir -p "$tmp/ssys/block/mmcblk0"
echo data > "$tmp/class/mmcblk0"
srun 14 0 "$hw/steamos-format-sdcard" --owner 1000:1000
plog "" "steamos-format-sdcard as root"
slog "format --owner 1000:1000 --device /dev/mmcblk0 " "steamos-format-sdcard as root"
echo system > "$tmp/class/mmcblk0"
srun 19 0 "$hw/steamos-format-sdcard" --owner 1000:1000
slog "" "steamos-format-sdcard as root with only system disks"

cat > "$tmp/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
[[ -z ${SYSTEMCTL_FAIL:-} ]]
EOF
cat > "$tmp/bin/sessions" <<'EOF'
#!/usr/bin/env bash
[[ $1 == list ]] && printf '%b' "$SESSIONS"
EOF
chmod +x "$tmp/bin/systemctl" "$tmp/bin/sessions"
listed=$'desktop\tDesktop\tyes\nsteam\tSteam OS\tyes\n'
ssel() {
  rm -rf "$tmp/sproc"
  mkdir -p "$tmp/sproc/self"
  [[ -z $1 ]] || printf '0::%s\n' "$1" > "$tmp/sproc/self/cgroup"
  : > "$tmp/log"
  : > "$tmp/systemctl"
  r=0
  env -i PATH="$tmp/bin:/usr/bin:/bin" LOGGER_LOG="$tmp/log" SYSTEMCTL_LOG="$tmp/systemctl" MICROOS_PROC="$tmp/sproc" \
    MICROOS_SESSION_BIN="$tmp/bin/sessions" SESSIONS="${SESSIONS-$listed}" SYSTEMCTL_FAIL="${SYSTEMCTL_FAIL:-}" \
    "$tree/usr/bin/steamos-session-select" "$2" > "$tmp/out" 2>&1 || r=$?
}
app=/user.slice/user-1000.slice/user@1000.service/app.slice
for n in plasma plasma-persistent desktop; do
  ssel "$app/gamescope-session-plus@steam.service" "$n"
  (( r == 0 )) && [[ $(< "$tmp/systemctl") == "start --no-block microos-session-switch@desktop.service" ]] &&
    [[ $(< "$tmp/log") == "-t steamos-session-select session $n from steam, switching to desktop" ]] ||
    fail "session-select $n from steam: exit $r, systemctl $(cat "$tmp/systemctl"), log $(cat "$tmp/log")"
done
for u in microos-desktop.service microos-desktop.service/app microos-steam-desktop.service; do
  ssel "$app/$u" gamescope
  (( r == 0 )) && [[ $(< "$tmp/systemctl") == "start --no-block microos-session-switch@steam.service" ]] &&
    [[ $(< "$tmp/log") == "-t steamos-session-select session gamescope from the desktop, switching to steam" ]] ||
    fail "session-select gamescope from $u: exit $r, systemctl $(cat "$tmp/systemctl"), log $(cat "$tmp/log")"
done
for u in gamescope-session-plus@steam.service xmicroos-desktop.service other.scope; do
  ssel "$app/$u" gamescope
  (( r == 0 )) && [[ ! -s $tmp/systemctl && ! -s $tmp/log ]] ||
    fail "session-select gamescope from $u is not a no op: exit $r, systemctl $(cat "$tmp/systemctl"), log $(cat "$tmp/log")"
done
SESSIONS=$'steam\tSteam OS\tyes\ndesktop\tDesktop\tno\n' ssel "$app/gamescope-session-plus@steam.service" plasma
(( r == 1 )) && [[ ! -s $tmp/systemctl ]] &&
  [[ $(< "$tmp/log") == "-t steamos-session-select session plasma refused from $app/gamescope-session-plus@steam.service" ]] ||
  fail "session-select plasma without a listed desktop: exit $r, systemctl $(cat "$tmp/systemctl"), log $(cat "$tmp/log")"
SYSTEMCTL_FAIL=1 ssel "$app/gamescope-session-plus@steam.service" plasma
(( r == 1 )) && [[ $(< "$tmp/log") == "-t steamos-session-select session plasma from steam, the switch to desktop did not start" ]] ||
  fail "session-select plasma with a failing systemctl: exit $r, log $(cat "$tmp/log")"
ssel "$app/microos-desktop.service" plasma
(( r == 1 )) && [[ ! -s $tmp/systemctl ]] &&
  [[ $(< "$tmp/log") == "-t steamos-session-select session plasma refused from $app/microos-desktop.service" ]] ||
  fail "session-select plasma from the desktop: exit $r, systemctl $(cat "$tmp/systemctl"), log $(cat "$tmp/log")"
ssel "$app/xgamescope-session-plus@steam.service" plasma
(( r == 1 )) && [[ ! -s $tmp/systemctl ]] || fail "session-select plasma from a lookalike unit: exit $r, systemctl $(cat "$tmp/systemctl")"
ssel "$app/gamescope-session-plus@steam.service" 'x y'
(( r == 1 )) && [[ ! -s $tmp/systemctl ]] &&
  [[ $(< "$tmp/log") == "-t steamos-session-select session x\\ y refused from $app/gamescope-session-plus@steam.service" ]] ||
  fail "session-select 'x y': exit $r, log $(cat "$tmp/log")"
ssel "" plasma
(( r == 1 )) && [[ $(< "$tmp/log") == "-t steamos-session-select session plasma refused from an unknown cgroup" ]] ||
  fail "session-select without a cgroup file: exit $r, log $(cat "$tmp/log")"

if command -v udevadm > /dev/null; then
  udevadm verify --no-summary "$tree/usr/lib/udev/rules.d/60-microos-backlight.rules" || fail "backlight rules do not verify"
else
  fail "udevadm missing, backlight rules unchecked"
fi

if (( rc == 0 )); then
  echo "helpers: ok"
fi
exit "$rc"
