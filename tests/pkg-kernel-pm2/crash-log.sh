#!/usr/bin/env bash
set -euo pipefail

dtb=${1:?usage: crash-log.sh <dtb> <config>}
config=${2:?usage: crash-log.sh <dtb> <config>}
die() { echo "crash-log: $*" >&2; exit 1; }

ram=/reserved-memory/ramoops@b0000000
[[ $(fdtget "$dtb" "$ram" compatible) == ramoops ]] || die "$ram is no ramoops region"
[[ $(fdtget -t x "$dtb" "$ram" reg) == "0 b0000000 0 400000" ]] || die "$ram reg"
[[ $(fdtget -t x "$dtb" "$ram" record-size) == 40000 && $(fdtget -t x "$dtb" "$ram" console-size) == 100000 ]] ||
  die "$ram record or console size"
[[ $(fdtget "$dtb" "$ram" mem-type) == 1 ]] || die "$ram is not mapped as device memory"
[[ $'\n'$(fdtget -p "$dtb" "$ram")$'\n' == *$'\nno-map\n'* ]] || die "$ram has no no-map"

pmic=/soc@0/spmi@c440000/pmic@0
[[ $(fdtget "$dtb" "$pmic/rtc@6000" nvmem-cell-names) == offset &&
  $(fdtget "$dtb" "$pmic/rtc@6000" nvmem-cells) == "$(fdtget "$dtb" "$pmic/nvram@b100/rtc-offset@bc" phandle)" &&
  $(fdtget -t x "$dtb" "$pmic/nvram@b100/rtc-offset@bc" reg) == "bc 4" ]] || die "RTC offset cell"

for l in CONFIG_PSTORE_RAM=y CONFIG_PSTORE_CONSOLE=y CONFIG_PANIC_TIMEOUT=3 CONFIG_PANIC_ON_OOPS=y \
  CONFIG_SOFTLOCKUP_DETECTOR=y CONFIG_DETECT_HUNG_TASK=y CONFIG_QCOM_WDT=y CONFIG_WATCHDOG_SYSFS=y \
  CONFIG_WATCHDOG_PRETIMEOUT_DEFAULT_GOV_PANIC=y CONFIG_SPMI_MSM_PMIC_ARB=y CONFIG_NVMEM_SPMI_SDAM=y \
  CONFIG_RTC_DRV_PM8XXX=y CONFIG_RTC_HCTOSYS=y CONFIG_RTC_SYSTOHC=y; do
  grep -qx "$l" "$config" || die "$l is not set"
done
