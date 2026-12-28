#!/usr/bin/env bash
set -euo pipefail

dtb=${1:?usage: dp-lanes.sh <dtb>}
die() { echo "dp-lanes: $*" >&2; exit 1; }

dp=/soc@0/display-subsystem@ae00000/displayport-controller@ae90000/ports/port@1/endpoint
phy=/soc@0/phy@88e8000
usb=/soc@0/usb@a6f8800

[[ $(fdtget "$dtb" "$dp" data-lanes) == "0 1 2 3" ]] || die "the DP output does not have four data-lanes"
for n in "$phy" "$usb"; do
  [[ $'\n'$(fdtget -p "$dtb" "$n")$'\n' == *$'\nmode-switch\n'* ]] || die "$n has no mode-switch"
done
[[ $(fdtget "$dtb" "$phy/ports/port@1/endpoint@1" remote-endpoint) == "$(fdtget "$dtb" "$usb/port/endpoint" phandle)" ]] ||
  die "the USB-C PHY is not linked to the USB controller glue"
[[ $(fdtget "$dtb" "$usb/port/endpoint" remote-endpoint) == "$(fdtget "$dtb" "$phy/ports/port@1/endpoint@1" phandle)" ]] ||
  die "the USB controller glue is not linked back to the USB-C PHY"
