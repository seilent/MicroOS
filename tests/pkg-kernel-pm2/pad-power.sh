#!/usr/bin/env bash
set -euo pipefail

dtb=${1:?usage: pad-power.sh <dtb> <modules dir>}
kdir=${2:?usage: pad-power.sh <dtb> <modules dir>}
die() { echo "pad-power: $*" >&2; exit 1; }

pad=/soc@0/usb@a8f8800/usb@a800000/gamepad@1
rail=/regulator-periph
[[ $(fdtget "$dtb" "$pad" compatible) == usb4001,428 && $(fdtget "$dtb" "$pad" reg) == 1 ]] || die "$pad is not the pad on port 1"
[[ $(fdtget "$dtb" "$pad" vdd-supply) == "$(fdtget "$dtb" "$rail" phandle)" ]] || die "$pad is not fed by $rail"
[[ $(fdtget -t x "$dtb" "$rail" gpio | cut -d' ' -f2) == 77 ]] || die "$rail is not TLMM 119"
props=$'\n'$(fdtget -p "$dtb" "$rail")$'\n'
[[ $props != *$'\nregulator-always-on\n'* ]] || die "$rail stays on in sleep"
[[ $props == *$'\nregulator-boot-on\n'* ]] || die "$rail drops at boot"

grep -qx CONFIG_USB_ONBOARD_DEV=y "$kdir/config" || die "onboard_usb_dev is not built in"
grep -qaF 'usb:v4001p0428' "$kdir/modules.builtin.modinfo" || die "onboard_usb_dev does not take the pad's USB id"
grep -qaF 'Cusb4001,428' "$kdir/modules.builtin.modinfo" || die "onboard_usb_dev does not match the pad's node"
