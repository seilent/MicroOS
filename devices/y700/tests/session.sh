#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
root=${MICROOS_SESSION_ROOT:-/}
share=$root/usr/share/gamescope-session-plus
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

[[ -f $share/gamescope-session-plus && -f $share/device-quirks && -f $share/sessions.d/steam ]] ||
  { echo "FAIL: no gamescope-session-plus under $root" >&2; exit 1; }
[[ -f $tree/etc/gamescope-session-plus/sessions.d/steam ]] || fail "no MicroOS sessions.d/steam under $tree/etc"
[[ ! -e $tree/etc/first-boot/bootstraplinux_ubuntu12_32.tar.xz ]] || fail "the x86 bootstrap archive is present"
[[ $(< "$tree/usr/lib/systemd/user/gamescope-session-plus@steam.service.d/10-microos.conf") == \
  $'[Unit]\nRequires=microos-steam-seed.service\nAfter=microos-steam-seed.service\n\n[Service]\nExecStartPre=-/usr/bin/chronyc waitsync 6 0.5 0 5' ]] \
  || fail "gamescope-session-plus@steam 10-microos.conf"
[[ $(ls "$tree/usr/lib/microos/sessions.d") == $'android.conf\ndesktop.conf\nsteam.conf' ]] || fail "sessions.d: $(ls "$tree/usr/lib/microos/sessions.d" | tr '\n' ' ')"
[[ ! -e $tree/usr/libexec/microos/microos-pad-lib ]] || fail "microos-pad-lib in the Y700 tree"
[[ $(readlink "$tree/etc/sddm.conf.d/zzz-microos-autologin.conf") == /run/microos/sddm-autologin.conf ]] ||
  fail "zzz-microos-autologin.conf is not the link to /run/microos/sddm-autologin.conf"
[[ $(< "$tree/usr/lib/tmpfiles.d/microos-session.conf") == $'d /run/microos/lock 0700 root root -\nd /run/microos/user 0755 micro micro -\nd /var/lib/microos/session 0755 root root -' ]] ||
  fail "tmpfiles.d/microos-session.conf"
[[ $(< "$tree/usr/lib/systemd/user/gamescope-session-plus@.service.d/10-microos-track.conf") == $'[Unit]\nWants=microos-session-alive@%i.timer\n\n[Service]\nExecStopPost=/usr/libexec/microos/microos-session-track stop %i' ]] ||
  fail "gamescope-session-plus@ 10-microos-track.conf"
[[ $(< "$tree/usr/lib/systemd/user/microos-desktop.service.d/10-microos-track.conf") == $'[Unit]\nWants=microos-session-alive-desktop.timer\n\n[Service]\nExecStopPost=/usr/libexec/microos/microos-session-track stop desktop' ]] ||
  fail "microos-desktop 10-microos-track.conf"
d=$tree/usr/lib/systemd/user/microos-desktop.service
for l in Type=notify NotifyAccess=all \
  'ExecStart=/usr/bin/start-hyprland --path /usr/libexec/microos/microos-hyprland --no-nixgl -- --config /usr/share/microos/hypr/hyprland.lua' \
  TimeoutStopSec=15 TimeoutStopFailureMode=kill; do
  grep -qxF -- "$l" "$d" || fail "microos-desktop.service lacks $l"
done
[[ $(grep -c '^ExecStart=' "$d") == 1 ]] || fail "microos-desktop.service ExecStart: $(grep '^ExecStart=' "$d" | tr '\n' ' ')"
[[ $(< "$tree/usr/lib/systemd/user/microos-desktop.service.d/30-hypr-config.conf") == $'[Service]\nExecStart=\nExecStart=/usr/bin/start-hyprland --path /usr/libexec/microos/microos-hyprland --no-nixgl -- --config %h/.config/hypr/hyprland.lua' ]] ||
  fail "microos-desktop 30-hypr-config.conf"
[[ $(< "$tree/usr/lib/systemd/user/microos-session-alive-desktop.timer") == $'[Unit]\nDescription=The desktop session up for 60 s\nDefaultDependencies=no\nBindsTo=microos-desktop.service\nAfter=microos-desktop.service\n\n[Timer]\nOnActiveSec=60\nAccuracySec=1s\nUnit=microos-session-alive@desktop.service' ]] ||
  fail "microos-session-alive-desktop.timer"
[[ $(< "$tree/usr/lib/systemd/user/microos-ydotoold.service") == $'[Unit]\nDescription=ydotoold for the desktop shell\nPartOf=microos-desktop.service\n\n[Service]\nExecStart=/usr/bin/ydotoold' ]] ||
  fail "microos-ydotoold.service"
[[ $(< "$tree/usr/lib/systemd/user/microos-desktop.service.d/50-microos-ydotoold.conf") == $'[Unit]\nWants=microos-ydotoold.service' ]] ||
  fail "microos-desktop 50-microos-ydotoold.conf"
bl='sys-subsystem-backlight-devices-ktz8866\x2dbacklight.device'
d=$tree/usr/lib/systemd/system/microsetd.service.d/50-microos-y700.conf
for l in "Wants=$bl" "After=$bl" Environment=MICROSET_BACKLIGHT=/sys/class/backlight/ktz8866-backlight Environment=MICROSET_ALSA_CARD= \
  Environment=MICROSET_RGB_DEVICE= Environment=MICROSET_SCHEMA_DIR=/usr/share/microset/schema-y700.d \
  ReadWritePaths=-/sys/class/backlight/ktz8866-backlight/ SupplementaryGroups=video DeviceAllow=; do
  grep -qxF -- "$l" "$d" || fail "microsetd 50-microos-y700.conf lacks $l"
done
grep -qxF 'SUBSYSTEM=="backlight", KERNEL=="ktz8866-backlight", ENV{SYSTEMD_ALIAS}+="/sys/subsystem/backlight/devices/ktz8866-backlight"' \
  "$tree/usr/lib/udev/rules.d/60-microos-backlight.rules" || fail "60-microos-backlight.rules has no ktz8866 device alias"
[[ $(grep '^DeviceAllow' "$d") == DeviceAllow= ]] || fail "microsetd 50-microos-y700.conf allows devices: $(grep '^DeviceAllow' "$d")"
[[ $(< "$tree/usr/lib/systemd/system/microos-vpad.service.d/50-microos-microset.conf") == $'[Service]\nEnvironment=MICROOS_VPAD_MICROSET=1' ]] ||
  fail "microos-vpad 50-microos-microset.conf"
[[ $(< "$tree/usr/lib/systemd/user/microos-powerkey.service.d/50-microos-microset.conf") == $'[Service]\nEnvironment=MICROOS_POWERKEY_OVERLAY=1' ]] ||
  fail "microos-powerkey 50-microos-microset.conf"

mkdir -p "$tmp/bin" "$tmp/t" "$tmp/noetc"
sed -e "s|^DMI_PATH=.*|DMI_PATH=$tmp/none|" -e "s|^DT_PATH=.*|DT_PATH=$tmp/model|" \
  "$share/device-quirks" > "$tmp/device-quirks"
grep -qx "DT_PATH=$tmp/model" "$tmp/device-quirks" || fail "DT_PATH not found in device-quirks"
grep -qx "DMI_PATH=$tmp/none" "$tmp/device-quirks" || fail "DMI_PATH not found in device-quirks"

launcher() {
  sed -e "s|/tmp/|$tmp/t/|g" \
    -e "s|/usr/share/gamescope-session-plus/device-quirks|$tmp/device-quirks|g" \
    -e "s|^declare -r CLIENT_CONFIG_DIR_USR=.*|declare -r CLIENT_CONFIG_DIR_USR=$share/sessions.d|" \
    -e "s|^declare -r CLIENT_CONFIG_DIR_ETC=.*|declare -r CLIENT_CONFIG_DIR_ETC=$1|" \
    "$share/gamescope-session-plus" > "$2"
  grep -qF ". $tmp/device-quirks" "$2" || fail "device-quirks source line not found in the launcher"
  grep -qx "declare -r CLIENT_CONFIG_DIR_ETC=$1" "$2" || fail "CLIENT_CONFIG_DIR_ETC not found in the launcher"
  grep -q "^short_session_tracker_file=\"$tmp/t/" "$2" || fail "short session tracker not found in the launcher"
}
launcher "$tree/etc/gamescope-session-plus/sessions.d" "$tmp/gsp"
launcher "$tmp/noetc" "$tmp/gsp-noetc"

cat > "$tmp/bin/gamescope" <<'EOF'
#!/usr/bin/env bash
if [[ ${1:-} == --help ]]; then
  cat >&2 <<'HELP'
usage: gamescope [options...] -- [command...]
  --prefer-output                list of connectors in order of preference
  --force-orientation            rotate the internal display (left, right, normal, upsidedown)
  --force-panel-type             force gamescope to treat the display as either internal or external
  --custom-refresh-rates         set custom refresh rates for the output
  --fake-output-mm               set the physical size of the output in millimeters (WxH)
  --touch-gestures               enable touch gestures
HELP
  exit 0
fi
printf '%s\n' "$@" > "$STUB_DIR/gamescope.argv"
while (( $# )); do
  [[ $1 == -R ]] && sock=$2
  shift
done
sleep "${STUB_DELAY:-0}"
echo ":9 gamescope-9" > "$sock"
exec sleep 30
EOF
cat > "$tmp/bin/steam" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$STUB_DIR/steam.argv"
echo "${GAMESCOPE_WAYLAND_DISPLAY-unset}" > "$STUB_DIR/steam.wayland"
echo "${STEAM_DISPLAY_REFRESH_LIMITS:-}" > "$STUB_DIR/steam.limits"
EOF
for t in tar steamosctl; do
  printf '#!/usr/bin/env bash\necho "%s $*" >> "$STUB_DIR/%s.log"\n' "$t" "$t" > "$tmp/bin/$t"
done
printf '#!/usr/bin/env bash\nexec sleep 1\n' > "$tmp/bin/mangoapp"
chmod +x "$tmp/bin/"*

session() {
  local gsp=$1 model=$2
  rm -rf "$tmp/out" "$tmp/home" "$tmp/run"
  mkdir -p "$tmp/out" "$tmp/home" "$tmp/run"
  chmod 700 "$tmp/run"
  printf '%s\0' "$model" > "$tmp/model"
  r=0
  env -i PATH="$tmp/bin:/usr/bin:/bin" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" GAMESCOPE_BIN="$tmp/bin/gamescope" \
    STUB_DIR="$tmp/out" STUB_DELAY="${delay:-0}" timeout 60 bash "$gsp" steam > "$tmp/log" 2>&1 || r=$?
}
args() { echo " $(paste -sd' ' "$tmp/out/gamescope.argv" 2> /dev/null) "; }

y700="Lenovo Legion Y700 (2025) / TB321FU"
session "$tmp/gsp" "$y700"
a=$(args)
for want in "--prefer-output *,DSI-1" "--force-orientation right"; do
  [[ $a == *" $want "* ]] || fail "gamescope argv lacks '$want': $a"
done
for no in --fake-output-mm --custom-refresh-rates --force-panel-type; do
  [[ $a != *" $no "* ]] || fail "gamescope argv has $no: $a"
done
[[ $(cat "$tmp/out/steam.argv" 2> /dev/null) == "-gamepadui -steamos3 -steampal -steamdeck" ]] ||
  fail "steam argv: $(cat "$tmp/out/steam.argv" 2> /dev/null)"
[[ -e $tmp/out/steam.limits && -z $(cat "$tmp/out/steam.limits") ]] || fail "STEAM_DISPLAY_REFRESH_LIMITS set for steam"
[[ ! -e $tmp/out/tar.log ]] || fail "tar ran: $(cat "$tmp/out/tar.log")"
[[ $(cat "$tmp/out/steam.wayland" 2> /dev/null) == gamescope-9 ]] ||
  fail "the client saw GAMESCOPE_WAYLAND_DISPLAY '$(cat "$tmp/out/steam.wayland" 2> /dev/null)'"
rm -f "$tmp/t/chimeraos-short-session-tracker"

session "$tmp/gsp" "Some Other Board"
a=$(args)
[[ $a == *" --prefer-output *,eDP-1 "* ]] || fail "default connector on another model: $a"
[[ $a != *"--force-orientation"* ]] || fail "Y700 values on another model: $a"

delay=7 session "$tmp/gsp" "$y700"
[[ -e $tmp/out/steam.argv ]] || fail "Y700 session gave up on a gamescope that is ready after 7 s: $(tail -n 3 "$tmp/log")"
delay=7 session "$tmp/gsp" "Some Other Board"
[[ ! -e $tmp/out/steam.argv ]] || fail "the 5 s default did not apply on another model, the case proves nothing"

printf 'steam failed\n%.0s' 1 2 3 4 5 > "$tmp/t/chimeraos-short-session-tracker"
session "$tmp/gsp" "$y700"
(( r == 1 )) || fail "short session exit $r"
grep -qx "microos: short Steam session, recovery is off" "$tmp/log" || fail "no recovery off line: $(tail -n 5 "$tmp/log")"
[[ ! -e $tmp/out/steamosctl.log ]] || fail "steamosctl ran with the override: $(cat "$tmp/out/steamosctl.log")"
[[ ! -e $tmp/out/tar.log ]] || fail "tar ran in the recovery: $(cat "$tmp/out/tar.log")"
[[ ! -e $tmp/out/gamescope.argv ]] || fail "gamescope started after the short session limit"
[[ ! -e $tmp/t/chimeraos-short-session-tracker ]] || fail "tracker not rearmed"

printf 'steam failed\n%.0s' 1 2 3 4 5 > "$tmp/t/chimeraos-short-session-tracker"
session "$tmp/gsp-noetc" "$y700"
grep -q "steamosctl switch-to-desktop-mode" "$tmp/out/steamosctl.log" 2> /dev/null ||
  fail "upstream recovery did not run without the override, the case proves nothing"

hl=$root/usr/bin/start-hyprland
[[ -x $hl ]] || fail "no start-hyprland under $root"
sed "s|/usr/bin/Hyprland|$tmp/bin/Hyprland|" "$tree/usr/libexec/microos/microos-hyprland" > "$tmp/microos-hyprland"
grep -qxF "exec $tmp/bin/Hyprland \"\$@\"" "$tmp/microos-hyprland" || fail "Hyprland exec line not found in microos-hyprland"
cat > "$tmp/bin/Hyprland" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/hyprland.argv"
safe=0
while (( $# )); do
  [[ $1 == --watchdog-fd ]] && fd=$2
  [[ $1 == --safe-mode ]] && safe=1
  shift
done
echo vax >&"$fd"
sleep 0.2
if (( safe )); then
  echo end >&"$fd"
  exit 0
fi
kill -KILL $$
EOF
chmod +x "$tmp/microos-hyprland" "$tmp/bin/Hyprland"
hypr() {
  rm -rf "${tmp:?}/out"
  mkdir -p "$tmp/out"
  r=0
  env -i PATH="$tmp/bin:/usr/bin:/bin" STUB_DIR="$tmp/out" timeout 20 "$hl" --path "$1" --no-nixgl -- --config /c > "$tmp/log" 2>&1 || r=$?
}
hypr "$tmp/microos-hyprland"
(( r == 0 )) || fail "start-hyprland exit $r after a crash: $(tail -n 3 "$tmp/log")"
[[ $(cat "$tmp/out/hyprland.argv" 2> /dev/null) =~ ^--watchdog-fd\ [0-9]+\ --config\ /c$ ]] ||
  fail "Hyprland ran again after a crash: $(paste -sd'|' "$tmp/out/hyprland.argv" 2> /dev/null)"
grep -qx "microos-hyprland: Hyprland crashed, the desktop session ends" "$tmp/log" || fail "no crash line: $(tail -n 5 "$tmp/log")"
hypr "$tmp/bin/Hyprland"
[[ $(sed -n 2p "$tmp/out/hyprland.argv" 2> /dev/null) == *" --safe-mode "* ]] ||
  fail "start-hyprland did not restart a crash in safe mode, the case proves nothing"

mroot=$tmp/mroot
mkdir -p "$mroot/usr/lib/microos" "$mroot/var/lib/microos/unixnu-start" "$tmp/mrun"
cp -r "$tree/usr/lib/microos/menu.d" "$mroot/usr/lib/microos/"
echo "steam gamescope-session-plus@steam.service 1 1" > "$tmp/mrun/session-current"
menu() { MICROOS_SYSFS=$tmp/msys MICROOS_ROOT=$mroot MICROOS_RUNDIR=$tmp/mrun "$tree/usr/bin/microos-session" menu steam; }
[[ -z $(menu) ]] || fail "menu without a macOS start image: $(menu)"
echo "0 test" > "$mroot/var/lib/microos/unixnu-start/start.id"
[[ $(menu) == $'macos\tReboot to macOS\tavailable\tno' ]] || fail "menu with a macOS start image: $(menu)"
mkdir -p "$tmp/msys/class/power_supply/battery" "$tmp/msys/class/power_supply/pen"
echo Battery | tee "$tmp/msys/class/power_supply/battery/type" > "$tmp/msys/class/power_supply/pen/type"
echo Device > "$tmp/msys/class/power_supply/pen/scope"
echo 5 > "$tmp/msys/class/power_supply/pen/capacity"
[[ $(menu) == $'macos\tReboot to macOS\tavailable\tno' ]] || fail "menu with no battery level: $(menu)"
echo 64 > "$tmp/msys/class/power_supply/battery/capacity"
[[ $(menu) == $'macos\tReboot to macOS • Battery 64%\tavailable\tno' ]] || fail "menu with a battery level: $(menu)"

u=$tree/usr/lib/systemd/system/microos-session-switch@macos.service
for l in DefaultDependencies=no Slice=system.slice Type=oneshot TimeoutStartSec=60 CapabilityBoundingSet= ProtectSystem=strict; do
  grep -qxF -- "$l" "$u" || fail "${u##*/} lacks $l"
done
! grep -qE '^(PrivateTmp|RequiresMountsFor|Requires|BindsTo)=' "$u" || fail "${u##*/} would stop with a mount or a unit at shutdown"
cmd=$(sed -n "s|^ExecStart=/usr/bin/sh -c '\(.*\)'\$|\1|p" "$u" | sed 's/[$][$]/$/g')
[[ -n $cmd ]] || fail "${u##*/} ExecStart"
cat > "$tmp/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/systemctl.log"
case $1 in
  start) exit "$STUB_START" ;;
  is-system-running)
    echo "$STUB_STATE"
    [[ $STUB_STATE == running ]]
    ;;
esac
EOF
chmod +x "$tmp/bin/systemctl"
for c in "0 running 0" "1 stopping 0" "1 running 1" "1 degraded 1"; do
  read -r start state want <<< "$c"
  rm -rf "${tmp:?}/out"
  mkdir -p "$tmp/out"
  r=0
  env -i PATH="$tmp/bin:/usr/bin:/bin" STUB_DIR="$tmp/out" STUB_START="$start" STUB_STATE="$state" sh -c "$cmd" || r=$?
  [[ $r == "$want" ]] || fail "${u##*/} with the start at $start and the system $state: exit $r"
  [[ $(sed -n 1p "$tmp/out/systemctl.log") == "start microos-unixnu-start.service" ]] || fail "${u##*/} ran $(cat "$tmp/out/systemctl.log")"
done

if (( rc == 0 )); then
  echo "session: ok"
fi
exit "$rc"
