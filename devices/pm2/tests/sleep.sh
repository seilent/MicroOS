#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
wake=$tree/usr/lib/systemd/system-sleep/microos-wake-reason
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

[[ -x $wake ]] || fail "${wake#"$tree"} is not executable"

mkdir -p "$tmp/wake/sys/power" "$tmp/wake/proc"
echo 172 > "$tmp/wake/sys/power/pm_wakeup_irq"
cat > "$tmp/wake/proc/interrupts" << 'EOF'
           CPU0       CPU1
  17:        210          0     GICv3  27 Level     arch_timer
 172:          3          0  pmic_arb 13 Edge      pm8941_pwrkey
EOF
out=$(MICROOS_WAKE_ROOT=$tmp/wake "$wake" post suspend)
[[ $out == "microos-wake-reason: irq 172 pmic_arb 13 Edge pm8941_pwrkey" ]] || fail "wake reason: $out"
[[ -z $(MICROOS_WAKE_ROOT=$tmp/wake "$wake" pre suspend) ]] || fail "wake reason printed on pre"
rm "$tmp/wake/sys/power/pm_wakeup_irq"
[[ $(MICROOS_WAKE_ROOT=$tmp/wake "$wake" post suspend) == "microos-wake-reason: no wakeup irq" ]] ||
  fail "wake reason without pm_wakeup_irq"

if command -v udevadm > /dev/null; then
  udevadm verify --no-summary "$tree/usr/lib/udev/rules.d/60-microos-pad-wakeup.rules" || fail "pad wakeup rules do not verify"
else
  fail "udevadm missing, pad wakeup rules unchecked"
fi

if (( rc == 0 )); then
  echo "sleep: ok"
fi
exit $rc
