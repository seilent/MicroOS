#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
script=$tree/usr/libexec/microos/microos-usb-console
tmp=$(mktemp -d)
pid=
trap 'stop_run; rm -rf "${tmp:?}"' EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

export FAKE_STATE=$tmp/fake PATH=$here/usb-console/bin:$PATH
cfg=$tmp/config
class=$tmp/class
g=$cfg/usb_gadget/microos
role=$class/usb_role/a600000.usb-role-switch/role
flag=$tmp/var/lib/microos/usb-console
charger=$class/power_supply/charger
a=$(printf 'a%.0s' {1..64}).0
b=$(printf 'b%.0s' {1..64}).0

reset() {
  stop_run
  rm -rf "${cfg:?}" "${class:?}" "${FAKE_STATE:?}" "${tmp:?}/var"
  mkdir -p "$cfg/usb_gadget" "$class/udc/a600000.usb" "${role%/*}" "$charger" "$class/typec/port0" "$FAKE_STATE"
  echo host > "$role"
  echo USB > "$charger/type"
  charger 0 "[Unknown] SDP DCP CDP C"
  echo "root=PARTLABEL=microos rootwait androidboot.serialno=TESTSERIAL0 microos.deploy=$a" > "$tmp/cmdline"
  echo "100.00 50.00" > "$tmp/uptime"
  printf 'gadget=%s\n%s' "${1:-always}" "${2:-}" > "$tmp/conf"
  mkfifo "$FAKE_STATE/events"
}
charger() { echo "$1" > "$charger/online"; echo "$2" > "$charger/usb_type"; }
run() {
  env MICROOS_CONFIGFS="$cfg" MICROOS_SYSCLASS="$class" MICROOS_CMDLINE="$tmp/cmdline" MICROOS_USB_CONF="$tmp/conf" \
    MICROOS_USB_FLAG="$flag" MICROOS_UPTIME="$tmp/uptime" MICROOS_MODPROBE="$here/usb-console/bin/modprobe" \
    MICROOS_USB_POLLS="${POLLS:-4}" MICROOS_USB_TTY="$tmp/tty" MICROOS_USB_IDLE="${IDLE:-300}" "$script" "$@" 2> "$tmp/err"
}
start_run() {
  run run &
  pid=$!
  exec {events}> "$FAKE_STATE/events"
  sleep 1
}
stop_run() {
  [[ -n $pid ]] || return 0
  pkill -P "$pid" 2> /dev/null || true
  kill "$pid" 2> /dev/null || true
  { wait "$pid"; } 2> /dev/null || true
  exec {events}>&-
  pid=
}
event() { echo "KERNEL[1] change" >&"$events"; }
at() {
  echo "$1.00 50.00" > "$tmp/uptime"
  shift
  (( $# == 0 )) || charger "$@"
  event
}
udc_is() {
  local i
  for (( i = 0; i < 40; i++ )); do
    [[ $(cat "$g/UDC" 2> /dev/null) != "$1" ]] || return 0
    sleep 0.1
  done
  fail "$2: UDC [$(cat "$g/UDC" 2> /dev/null)], expected [$1]: $(cat "$tmp/err")"
}
stays() {
  sleep 1.5
  [[ $(cat "$g/UDC" 2> /dev/null) == "$1" ]] || fail "$2: UDC [$(cat "$g/UDC" 2> /dev/null)], expected [$1]: $(cat "$tmp/err")"
}
check_gadget() {
  [[ $(< "$g/idVendor") == 0x1d6b && $(< "$g/idProduct") == 0x0104 ]] || fail "$2: ids $(cat "$g/idVendor" "$g/idProduct" | tr '\n' ' ')"
  [[ $(< "$g/strings/0x409/serialnumber") == "$1" ]] || fail "$2: serial $(cat "$g/strings/0x409/serialnumber")"
  [[ $(ls "$g/strings/0x409") == serialnumber ]] || fail "$2: strings $(ls "$g/strings/0x409" | tr '\n' ' ')"
  [[ $(ls "$g/configs") == c.1 && $(ls "$g/configs/c.1" | tr '\n' ' ') == "acm.usb0 " ]] \
    || fail "$2: config $(ls -R "$g/configs" | tr '\n' ' ')"
  [[ $(ls "$g/functions") == acm.usb0 ]] || fail "$2: functions $(ls "$g/functions" | tr '\n' ' ')"
  [[ $(readlink "$g/configs/c.1/acm.usb0") == "$g/functions/acm.usb0" ]] || fail "$2: acm.usb0 not linked"
  [[ $(< "$g/UDC") == a600000.usb ]] || fail "$2: UDC $(cat "$g/UDC")"
}

reset
run start || fail "start: exit $?: $(cat "$tmp/err")"
check_gadget TESTSERIAL0-microos start
[[ $(< "$FAKE_STATE/modprobe.log") == "modprobe -a libcomposite" ]] \
  || fail "modprobe: $(cat "$FAKE_STATE/modprobe.log")"
[[ $(< "$role") == host ]] || fail "role written with a UDC present"

run start || fail "rerun: exit $?: $(cat "$tmp/err")"
check_gadget TESTSERIAL0-microos rerun
[[ $(wc -l < "$FAKE_STATE/modprobe.log") == 1 && $(< "$tmp/err") == *"already bound to a600000.usb"* ]] \
  || fail "rerun on a bound gadget did work: $(cat "$tmp/err")"

: > "$g/UDC"
run start || fail "rerun unbound: exit $?: $(cat "$tmp/err")"
check_gadget TESTSERIAL0-microos "rerun unbound"

run stop || fail "stop: exit $?: $(cat "$tmp/err")"
[[ ! -e $g ]] || fail "stop left $(find "$g" | tr '\n' ' ')"
run stop || fail "stop without a gadget: exit $?"
run start || fail "start after stop: exit $?: $(cat "$tmp/err")"
check_gadget TESTSERIAL0-microos "start after stop"
run stop || fail "second stop: exit $?: $(cat "$tmp/err")"
[[ ! -e $g ]] || fail "second stop left the gadget"

reset
MICROOS_USB_FUNCS=acm.usb0 run start || fail "acm only: exit $?: $(cat "$tmp/err")"
[[ $(ls "$g/configs/c.1" | tr '\n' ' ') == "acm.usb0 " && ! -e $g/functions/ncm.usb0 && $(< "$g/UDC") == a600000.usb ]] \
  || fail "acm only: $(ls -R "$g" | tr '\n' ' ')"
MICROOS_USB_FUNCS=acm.usb0 run stop || fail "acm only stop: exit $?: $(cat "$tmp/err")"
[[ ! -e $g ]] || fail "acm only stop left $(find "$g" | tr '\n' ' ')"
run start || fail "root start after the initrd: exit $?: $(cat "$tmp/err")"
check_gadget TESTSERIAL0-microos "root start after the initrd"

reset
rm -rf "${class:?}/udc/a600000.usb"
if POLLS=2 run start; then
  fail "start passed on a host port"
fi
[[ $(< "$role") == host && ! -e $g && $(< "$tmp/err") == *"no UDC, the port is a USB host"* ]] ||
  fail "start on a host port: role $(cat "$role"), $(cat "$tmp/err")"
mkdir -p "$class/udc/a600000.usb"
run start || fail "start once the port has a UDC: exit $?: $(cat "$tmp/err")"
check_gadget TESTSERIAL0-microos "UDC after a host"

reset
rm -rf "${class:?}/udc/a600000.usb"
echo none > "$role"
if POLLS=2 run start; then
  fail "start passed without a UDC on an idle port"
fi
[[ $(< "$role") == none && ! -e $g ]] || fail "start without a UDC on an idle port: role $(cat "$role")"
(
  sleep 0.7
  mkdir -p "$class/udc/a600000.usb"
) &
run start || fail "start with a late UDC: exit $?: $(cat "$tmp/err")"
wait
check_gadget TESTSERIAL0-microos "late UDC"

reset
echo "root=PARTLABEL=microos rootwait microos.test=1" > "$tmp/cmdline"
run start || fail "no serial: exit $?: $(cat "$tmp/err")"
check_gadget microos "no serial"

reset
rm -f "$tmp/cmdline"
run start || fail "no cmdline: exit $?: $(cat "$tmp/err")"
check_gadget microos "no cmdline"

reset
rm -rf "${class:?}/udc" "${class:?}/usb_role"
if POLLS=2 run start; then
  fail "start passed without a UDC"
fi
[[ $(< "$tmp/err") == *"no UDC"* ]] || fail "missing UDC not reported: $(cat "$tmp/err")"
[[ ! -e $g ]] || fail "gadget built without a UDC"

for args in bogus "enable now" "disable now" "enable --staged now" "" --staged; do
  r=0
  run $args || r=$?
  (( r == 2 )) || fail "usage exit $r for [$args]"
done

for when in always enabled; do
  reset "$when"
  start_run
  udc_is "" "$when, cable out"
  at 200 1 "[Unknown] SDP DCP CDP C"
  stays "" "$when, cable in without a type"
  at 201 1 "Unknown SDP DCP [CDP] C"
  stays "" "$when, type just settled"
  at 203
  udc_is a600000.usb "$when, type settled"
  check_gadget TESTSERIAL0-microos "$when, run"
  at 210 1 "[Unknown] SDP DCP CDP C"
  stays a600000.usb "$when, type lost while bound"
  at 211 0 "[Unknown] SDP DCP CDP C"
  stays a600000.usb "$when, one read without a cable"
  at 213 1 "Unknown SDP DCP [CDP] C"
  stays a600000.usb "$when, cable read again"
  at 214 0 "[Unknown] SDP DCP CDP C"
  sleep 1
  at 218
  stays a600000.usb "$when, 4 s without a cable"
  at 219
  udc_is "" "$when, unplug"
  at 300 1 "Unknown [SDP] DCP CDP C"
  stays "" "$when, second plug"
  at 302
  udc_is a600000.usb "$when, second plug settled"
done

reset
charger 1 "[Unknown] SDP DCP CDP C"
start_run
stays "" "no type, inside the limit"
at 114
stays "" "no type, a second before the limit"
at 115
udc_is a600000.usb "no type, limit reached"
grep -q "after 15 s without a port type" "$tmp/err" || fail "the limit is not logged: $(cat "$tmp/err")"

reset
mkdir -p "$class/typec/port0-partner"
start_run
stays "" "partner, charger offline, inside the limit"
at 115
udc_is a600000.usb "partner, charger offline, limit reached"

reset
rm -rf "${class:?}/power_supply" "${class:?}/typec"
start_run
stays "" "no charger driver, inside the limit"
at 115
udc_is a600000.usb "no charger driver, limit reached"

reset
rm -rf "${class:?}/udc/a600000.usb"
charger 1 "Unknown [SDP] DCP CDP C"
start_run
stays "" "no UDC"
at 200
mkdir -p "$class/udc/a600000.usb"
event
stays "" "UDC just added"
at 202
udc_is a600000.usb "UDC added"

reset
mkdir -p "$cfg/usb_gadget/other"
echo a600000.usb > "$cfg/usb_gadget/other/UDC"
charger 1 "Unknown [SDP] DCP CDP C"
start_run
at 200
stays "" "UDC used by another gadget"
grep -q "used by another gadget" "$tmp/err" || fail "the other gadget is not logged: $(cat "$tmp/err")"
echo > "$cfg/usb_gadget/other/UDC"
at 201
udc_is a600000.usb "other gadget gone"

on() { run allowed || fail "$1: not allowed: $(cat "$tmp/err")"; }
off() { ! run allowed || fail "$1: allowed"; }
boot() { sed -i "s/microos\.deploy=[^ ]*/microos.deploy=$1/" "$tmp/cmdline"; }

reset enabled
off "no file"
! run wanted || fail "gadget wanted without a file"
[[ $(run status) == "off for the running image $a" ]] || fail "status off: $(run status)"
run enable > "$tmp/out" || fail "enable: $(cat "$tmp/err")"
[[ $(< "$tmp/out") == "on for the running image $a" && $(< "$flag") == "$a on" && $(stat -c %a "$flag") == 644 ]] || fail "enable: $(cat "$tmp/out" "$flag")"
[[ $(< "$FAKE_STATE/systemctl.log") == "systemctl restart microos-usb-console.service" ]] || fail "enable: $(cat "$FAKE_STATE/systemctl.log")"
on "enabled"
run wanted || fail "gadget not wanted once enabled"
boot "$b"
off "after an update"
! run wanted || fail "gadget wanted after an update"
[[ ! -e $flag && $(run status) == "off for the running image $b" ]] || fail "after an update: $(run status)"
boot "$a"
off "after an update and a rollback"
! run wanted || fail "gadget wanted after an update and a rollback"
run enable > /dev/null || fail "enable after a rollback: $(cat "$tmp/err")"
: > "$FAKE_STATE/systemctl.log"
run disable > "$tmp/out" || fail "disable: $(cat "$tmp/err")"
[[ $(< "$tmp/out") == "off for the running image $a" && ! -e $flag ]] || fail "disable: $(cat "$tmp/out")"
[[ $(< "$FAKE_STATE/systemctl.log") == "systemctl restart microos-usb-console.service" ]] || fail "disable: $(cat "$FAKE_STATE/systemctl.log")"
off "disabled"
run disable > /dev/null || fail "second disable: $(cat "$tmp/err")"

! run enable --staged > /dev/null || fail "enable --staged without a staged image"
[[ ! -e $flag && $(< "$tmp/err") == *"no staged image"* ]] || fail "no staged image: $(cat "$tmp/err")"
echo "${b%.*} 0" > "$FAKE_STATE/staged"
run enable --staged > "$tmp/out" || fail "enable --staged: $(cat "$tmp/err")"
[[ $(< "$tmp/out") == "off for the running image $a"$'\n'"on for the next image $b" ]] || fail "enable --staged: $(cat "$tmp/out")"
off "only the staged image enabled"
! run wanted || fail "gadget wanted with only the staged image enabled"
off "only the staged image enabled, second look"
run enable > /dev/null
run enable --staged > "$tmp/out"
[[ $(< "$tmp/out") == "on for the running image $a"$'\n'"on for the next image $b" ]] || fail "both: $(cat "$tmp/out")"
on "running and staged"
run wanted || fail "gadget not wanted with the running and the staged image"
on "running and staged, second look"
boot "$b"
on "the staged image before the console has started"
run wanted || fail "gadget not wanted on the staged image"
on "the staged image after its start"
[[ $(< "$flag") == "$b on" ]] || fail "the staged image after its start: $(cat "$flag")"
boot "$a"
! run wanted || fail "gadget wanted after a rollback from the staged image"
off "after a rollback from the staged image"

for id in "" x on "$a" "$b on" "$a off" "${a%.*} on" "${a}0 on" "x$a on" "$a on " " $a on" "$a on $b" ".* on" "[a-f0-9.]* on"; do
  mkdir -p "${flag%/*}"
  printf '%s\n' "$id" > "$flag"
  boot "$a"
  off "wrong id [$id]"
done
echo "$a on" > "$flag"
on "the right id"
boot "x"
off "running image without a proper id"
! run enable > /dev/null || fail "enable without a proper id"
echo "root=PARTLABEL=microos" > "$tmp/cmdline"
off "no id on the command line"
! run wanted || fail "gadget wanted without an id"

reset
logout_is() {
  printf '%s\n' "${@:2}" > "$FAKE_STATE/sessions"
  : > "$FAKE_STATE/systemctl.log"
  run logout || fail "logout of [${*:2}]: $(cat "$tmp/err")"
  [[ $(< "$FAKE_STATE/systemctl.log") == "$1" ]] || fail "logout of [${*:2}]: $(cat "$FAKE_STATE/systemctl.log")"
}
logout_is $'systemctl stop session-7.scope\nsystemctl stop user@0.service' "3 1000 micro tty1 user" "4 0 root - manager-early" "7 0 root tty user"
logout_is "systemctl stop session-7.scope" "5 0 root pts/0 user" "7 0 root tty user"
logout_is "systemctl stop user@0.service" "gone 0 root tty user"
SERVICE_RESULT=exec-condition logout_is "" "4 0 root - manager-early" "7 0 root tty user"
SERVICE_RESULT=success logout_is $'systemctl stop session-7.scope\nsystemctl stop user@0.service' "7 0 root tty user"
logout_is "systemctl stop user@0.service" "3 1000 micro tty1 user" "4 0 root - manager-early"

reset
: > "$tmp/tty"
run start || fail "start before a held tty: $(cat "$tmp/err")"
setsid sh -c 'exec 3< "$1"; trap "" HUP TERM; while :; do sleep 0.1; done' - "$tmp/tty" &
hold=$!
sleep 0.3
run stop || fail "stop with a held tty: exit $?: $(cat "$tmp/err")"
[[ ! -e $g ]] || fail "stop with a held tty left the gadget"
! kill -0 "$hold" 2> /dev/null || fail "the process on the tty is still there"
run start || fail "start before a stuck tty: $(cat "$tmp/err")"
mkdir -p "$tmp/proc/1/fd"
ln -s "$tmp/tty" "$tmp/proc/1/fd/0"
mkdir -p "$tmp/proc/9/fd"
(cd "$tmp/proc/9/fd" && printf '%s\0' {1..6000} | xargs -0 -n 1000 sh -c 'for n; do ln -s /dev/null "$n"; done' -)
was=$SECONDS
MICROOS_PROC=$tmp/proc run stop || fail "stop with the tty open in PID 1 only: $(cat "$tmp/err")"
(( SECONDS - was <= 2 )) || fail "stop without a holder took $(( SECONDS - was )) s"
run start || fail "start again: $(cat "$tmp/err")"
mkdir -p "$tmp/proc/999999999/fd"
ln -s "$tmp/tty" "$tmp/proc/999999999/fd/0"
r=0
MICROOS_PROC=$tmp/proc run stop || r=$?
(( r == 1 )) || fail "stop with a stuck tty: exit $r"
[[ -d $g/functions/acm.usb0 && -z $(cat "$g/UDC") && $(< "$tmp/err") == *"still open in 999999999"* ]] || fail "stop with a stuck tty: $(cat "$tmp/err")"
run stop || fail "stop after the tty is free: $(cat "$tmp/err")"
[[ ! -e $g ]] || fail "stop after the tty is free left the gadget"

reset
charger 1 "Unknown [SDP] DCP CDP C"
start_run
at 200
at 202
udc_is a600000.usb "before a role switch"
rm -rf "${class:?}/udc/a600000.usb"
event
udc_is "" "host role"
IDLE=1
reset
start_run
sleep 3
echo "200.00 50.00" > "$tmp/uptime"
charger 1 "Unknown [SDP] DCP CDP C"
sleep 2.5
echo "203.00 50.00" > "$tmp/uptime"
udc_is a600000.usb "plug with a lost event"
unset IDLE

reset always "test=microos.test"$'\n'
run wanted || fail "always: gadget not wanted"
off "always: login without a file"
for w in microos.test microos.test=1 microos.test=once; do
  echo "root=PARTLABEL=microos microos.deploy=$a $w" > "$tmp/cmdline"
  on "$w"
  r=0
  run disable > /dev/null || r=$?
  (( r == 1 )) && [[ $(< "$tmp/err") == *"microos.test keeps the login on"* ]] || fail "disable with $w: exit $r, $(cat "$tmp/err")"
done
echo "root=PARTLABEL=microos microos.deploy=$a microos.tests=1 xmicroos.test" > "$tmp/cmdline"
off "other arguments"
reset enabled
echo "root=PARTLABEL=microos microos.deploy=$a microos.test=1" > "$tmp/cmdline"
off "microos.test on a device without test="
stop_run

unit=$tree/usr/lib/systemd/system/microos-usb-console.service
login="$tree/usr/lib/systemd/system/serial-getty@ttyGS0.service.d/10-microos.conf"
grep -qx "ExecCondition=/usr/libexec/microos/microos-usb-console wanted" "$unit" || fail "the console starts without its condition"
grep -qx "ExecCondition=/usr/libexec/microos/microos-usb-console allowed" "$login" || fail "the login starts without its condition"
grep -qx "StartLimitIntervalSec=0" "$unit" || fail "the console stops trying after some failures"
grep -qx "ExecStopPost=-/usr/libexec/microos/microos-usb-console logout" "$login" || fail "processes of the login stay after its end"
grep -qx "StartLimitIntervalSec=0" "$login" || fail "the login stops trying after some failures"
grep -qx "PartOf=microos-usb-console.service" "$login" || fail "the login does not stop with the console"
for l in StandardInput=null StandardOutput=journal TTYPath= TTYReset=no TTYVHangup=no; do
  grep -qx "$l" "$login" || fail "the login has no $l: systemd writes to ttyGS0 before it runs the condition, and hangs without a PC"
done
[[ $(grep '^ExecStart=.' "$login") == *" ttyGS0 dumb" ]] || fail "agetty does not open ttyGS0 itself"
grep -q '^ExecStart=.* --wait-cr ' "$login" || fail "the login writes before the PC has sent Enter"
grep -qF -- " --login-program /usr/libexec/microos/microos-usb-console --login-options 'login -f -- \\\\u' " "$login" \
  || fail "the login starts for a PC that sends back what it receives"
printf '#!/bin/sh\necho "LOGIN $*"\n' > "$tmp/login"
chmod +x "$tmp/login"
echo_is() {
  local got
  got=$(python3 "$here/usb-console/echo.py" "$script" "$tmp/login" "$1") || fail "$1 PC: $got"
  [[ $got == "$2" ]] || fail "$1 PC: $got, want $2"
}
: > "$FAKE_STATE/logger.log"
echo_is raw "0 login"
[[ ! -s $FAKE_STATE/logger.log ]] || fail "raw PC: $(cat "$FAKE_STATE/logger.log")"
echo_is echoing "1 no login"
grep -q "no login: the PC sent something other than Enter" "$FAKE_STATE/logger.log" || fail "echoing PC: no log line"
echo_is closed "1 no login"
echo_is typing "1 no login"

if [[ -d $tree/usr/lib/dracut/modules.d/93microos-y700-usbcon ]]; then
  mod=$tree/usr/lib/dracut/modules.d/93microos-y700-usbcon
  unit=$mod/microos-initrd-usbcon.service
  [[ $(tail -n 1 "$mod/microos-initrd-usbcon") == "exec journalctl "* ]] || fail "initrd console: journalctl is not the main process"
  grep -qx 'ExecStart=-/usr/libexec/microos/microos-initrd-usbcon' "$unit" || fail "initrd console: ExecStart without the - prefix"
  grep -qx 'KillSignal=SIGKILL' "$unit" || fail "initrd console: no KillSignal=SIGKILL, a journalctl blocked on ttyGS0 holds SIGTERM until the stop times out"
  LIMIT=
  initrd() {
    reset
    : > "$FAKE_STATE/asked"
    echo "root=PARTLABEL=microos $1" > "$tmp/cmdline"
    printf '#!/bin/sh\necho bound > "%s/bound"\nexit 1\n' "$FAKE_STATE" > "$tmp/console"
    chmod 755 "$tmp/console"
    env MICROOS_CMDLINE="$tmp/cmdline" MICROOS_USB_CONSOLE="$tmp/console" MICROOS_USB_TTY="$tmp/none" MICROOS_INITRD_USB_DELAY=2 \
      MICROOS_INITRD_USB_LIMIT="${LIMIT:-420}" MICROOS_UPTIME="$tmp/uptime" FAKE_LABELING="$tmp/labeling" \
      setsid sh "$mod/microos-initrd-usbcon" &
    pid=$!
  }
  clock() {
    local t
    for t in "$@"; do
      echo "$t.00 50.00" > "$tmp/uptime.new"
      mv "$tmp/uptime.new" "$tmp/uptime"
      [[ $t == "${!#}" ]] || passes
    done
  }
  passes() {
    local i n
    n=$(( $(wc -l < "$FAKE_STATE/asked") + 2 ))
    for (( i = 0; i < 300; i++ )); do
      (( $(wc -l < "$FAKE_STATE/asked") < n )) || return 0
      [[ ! -e $FAKE_STATE/bound ]] || return 0
      sleep 0.1
    done
    fail "initrd console: no pass in 30 s"
  }
  up() {
    local i
    for (( i = 0; i < 300; i++ )); do
      [[ ! -e $FAKE_STATE/bound ]] || return 0
      sleep 0.1
    done
    return 1
  }
  for w in microos.test microos.test=1 microos.test=once; do
    initrd "$w"
    up || fail "initrd console: not up at once with $w"
  done
  for w in "" microos.testing=1 xmicroos.test; do
    initrd "$w"
    passes
    [[ ! -e $FAKE_STATE/bound ]] || fail "initrd console: up at once on a normal start [$w]"
    kill -KILL -- "-$pid"
    clock 200
    sleep 1.5
    [[ ! -e $FAKE_STATE/bound ]] || fail "initrd console: up after the switch to the real system [$w]"
  done
  initrd ""
  passes
  clock 102
  up || fail "initrd console: not up in a slow initrd"
  for w in activating deactivating; do
    echo "$w" > "$tmp/labeling"
    initrd ""
    passes
    clock 101 102 103
    passes
    [[ ! -e $FAKE_STATE/bound ]] || fail "initrd console: up while /var is labeled [$w]"
    rm -f "$tmp/labeling"
    passes
    clock 104
    passes
    [[ ! -e $FAKE_STATE/bound ]] || fail "initrd console: the delay does not count from the end of the labeling [$w]"
    clock 105
    up || fail "initrd console: not up after the labeling [$w]"
  done
  echo activating > "$tmp/labeling"
  LIMIT=4
  initrd ""
  passes
  clock 101 102 103
  passes
  [[ ! -e $FAKE_STATE/bound ]] || fail "initrd console: up before the limit when the labeling hangs"
  clock 104
  up || fail "initrd console: never up when the labeling hangs"
  rm -f "$tmp/labeling"
  LIMIT=
  grep -q 'MICROOS_INITRD_USB_LIMIT:-420' "$mod/microos-initrd-usbcon" || fail "initrd console: limit is not 420 s, the labeling of /etc ends after 120 s and that of /var after 270 s"
  for w in systemctl timeout; do
    grep -qE "inst_multiple .* $w( |$)" "$mod/module-setup.sh" || fail "initrd console: $w is not in the initrd"
  done
  grep -qx 'Conflicts=initrd-switch-root.target shutdown.target' "$unit" || fail "initrd console: goes on after the switch to the real system"
  grep -q 'MICROOS_INITRD_USB_DELAY:-30' "$mod/microos-initrd-usbcon" || fail "initrd console: delay is not 30 s"
  sh -n "$mod/microos-initrd-usbcon" || fail "microos-initrd-usbcon syntax"
fi

if command -v systemd-analyze > /dev/null && [[ -d /usr/lib/systemd/system ]]; then
  root=$tmp/root
  mkdir -p "$root/usr/lib/systemd" "$root/usr/libexec/microos" "$root/usr/sbin"
  cp -a /usr/lib/systemd/system "$root/usr/lib/systemd/"
  [[ ! -d /usr/lib/dracut ]] || cp -a /usr/lib/dracut "$root/usr/lib/"
  cp -a "$tree/usr/lib/systemd/system/microos-usb-console.service" "$tree/usr/lib/systemd/system/serial-getty@ttyGS0.service.d" \
    "$root/usr/lib/systemd/system/"
  cp -a "$script" "$root/usr/libexec/microos/"
  units=(microos-usb-console.service serial-getty@ttyGS0.service)
  if [[ -d $tree/usr/lib/dracut/modules.d/93microos-y700-usbcon ]]; then
    cp -a "$tree/usr/lib/dracut/modules.d/93microos-y700-usbcon/microos-initrd-usbcon" "$root/usr/libexec/microos/"
    cp -a "$tree/usr/lib/dracut/modules.d/93microos-y700-usbcon/microos-initrd-usbcon.service" "$root/usr/lib/systemd/system/"
    units+=(microos-initrd-usbcon.service)
  fi
  cp -a /usr/sbin/agetty "$root/usr/sbin/"
  systemd-analyze verify --man=no --root="$root" "${units[@]}" \
    > "$tmp/verify" 2>&1 || fail "systemd-analyze verify: $(cat "$tmp/verify")"
  [[ ! -s $tmp/verify ]] || fail "systemd-analyze verify: $(cat "$tmp/verify")"
else
  echo "usb-console: systemd-analyze not available, units not verified"
fi
if [[ -x /usr/bin/udevadm ]] && /usr/bin/udevadm verify --help > /dev/null 2>&1; then
  /usr/bin/udevadm verify --no-style "$tree/usr/lib/udev/rules.d/90-microos-usb-console.rules" > "$tmp/udev" 2>&1 \
    || fail "udevadm verify: $(cat "$tmp/udev")"
fi

if (( rc == 0 )); then
  echo "usb-console: ok"
fi
exit "$rc"
