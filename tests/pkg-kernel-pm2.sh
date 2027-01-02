#!/usr/bin/env bash
set -euo pipefail

out=${1:?usage: pkg-kernel-pm2.sh <rpmdir>}
here=$(cd "$(dirname "$0")" && pwd)
rpm=$(find "$out" -name 'microos-kernel-[0-9]*.aarch64.rpm' | head -1)
[[ -n $rpm ]] || { echo "pkg-kernel-pm2: no microos-kernel rpm in $out" >&2; exit 1; }

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
rpm2cpio "$rpm" > "$root/kernel.cpio"
(cd "$root" && cpio -idm --quiet < kernel.cpio)
rm "$root/kernel.cpio"

mods=("$root"/usr/lib/modules/*)
[[ ${#mods[@]} -eq 1 && -d ${mods[0]} ]] || { echo "pkg-kernel-pm2: expected one modules dir" >&2; exit 1; }
kdir=${mods[0]}
[[ $(basename "$kdir") == *-microos ]] || { echo "pkg-kernel-pm2: modules dir $(basename "$kdir")" >&2; exit 1; }
[[ $(head -c 64 "$kdir/vmlinuz" | tail -c 8 | od -An -c | tr -d ' ') == ARMd* ]] || { echo "pkg-kernel-pm2: vmlinuz is not a raw arm64 Image" >&2; exit 1; }
dtbs=$(find "$kdir/dtb" -name '*.dtb')
[[ $dtbs == "$kdir/dtb/qcom/sm8250-ayaneo-pocket-micro2.dtb" ]] || { echo "pkg-kernel-pm2: unexpected dtb set: $dtbs" >&2; exit 1; }

builtin=(
  PINCTRL_SM8250 SM_DISPCC_8250 INTERCONNECT_QCOM_SM8250 QCOM_LLCC
  DRM DRM_KMS_HELPER DRM_DISPLAY_HELPER DRM_SCHED DRM_GPUVM DRM_EXEC DRM_MIPI_DSI
  DRM_MSM DRM_MSM_MDSS DRM_MSM_DPU DRM_MSM_DSI DRM_MSM_DSI_7NM_PHY DRM_MSM_DP
  DRM_PANEL_AYANEO_AR18 REGULATOR_QCOM_LCDB REGULATOR_QCOM_REFGEN
  BACKLIGHT_CLASS_DEVICE BACKLIGHT_QCOM_WLED FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER
  LEDS_CLASS_MULTICOLOR QCOM_PBS LEDS_QCOM_LPG SENSORS_PWM_FAN
  PHY_QCOM_QMP_COMBO DRM_AUX_BRIDGE DRM_AUX_HPD_BRIDGE
  TYPEC TYPEC_TCPM TYPEC_QCOM_PMIC USB_DWC3_QCOM TYPEC_MUX_GPIO_SBU REGULATOR_QCOM_USB_VBUS
  FTRACE TRACING EVENT_TRACING TRACEPOINTS PM_DEBUG PM_SLEEP_DEBUG HIDRAW NTSYNC LRU_GEN_ENABLED
  SECURITY_YAMA HOTPLUG_PCI_PCIE UCLAMP_TASK UCLAMP_TASK_GROUP CGROUP_BPF BPF_SYSCALL
  ANDROID_BINDER_IPC ANDROID_BINDERFS NETFILTER_NETLINK IP_ADVANCED_ROUTER IP_MULTIPLE_TABLES IPV6_MULTIPLE_TABLES FIB_RULES
)
for s in "${builtin[@]}"; do
  grep -qx "CONFIG_$s=y" "$kdir/config" || { echo "pkg-kernel-pm2: CONFIG_$s is not built in" >&2; exit 1; }
done

grep -qE '^CONFIG_LSM="([^"]*,)?yama(,[^"]*)?"$' "$kdir/config" || { echo "pkg-kernel-pm2: CONFIG_LSM lacks yama: $(grep '^CONFIG_LSM=' "$kdir/config")" >&2; exit 1; }
grep -qx 'CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"' "$kdir/config" || { echo "pkg-kernel-pm2: CONFIG_ANDROID_BINDER_DEVICES is not the Kconfig default: $(grep '^CONFIG_ANDROID_BINDER_DEVICES=' "$kdir/config")" >&2; exit 1; }

off=(
  NFT_REDIR NFT_REJECT NFT_REJECT_INET NFT_COMPAT NFT_LIMIT NFT_LOG
  NETFILTER_XT_TARGET_MASQUERADE NETFILTER_XT_MATCH_COMMENT NETFILTER_XT_MATCH_MARK NETFILTER_XT_TARGET_MARK
  NETFILTER_XT_MATCH_MULTIPORT XFRM_USER NET_KEY
)
for s in "${off[@]}"; do
  ! grep -qE "^CONFIG_$s=[ym]$" "$kdir/config" || { echo "pkg-kernel-pm2: CONFIG_$s is set" >&2; exit 1; }
done

for m in snd-seq joydev hid-playstation hid-sony hid-nintendo hid-microsoft xpad zram exfat ntfs3 nfnetlink_log \
  nf_nat nf_tables nft_ct nft_masq nft_nat nft_chain_nat; do
  find "$kdir" -name "$m.ko*" | grep -q . || { echo "pkg-kernel-pm2: module $m missing" >&2; exit 1; }
done

for s in gpu_levels gpu_levels_applied gpu_levels_fallback GPU_LEVELS_FALLBACK GPU_LEVELS_APPLIED; do
  grep -qaF "$s" "$kdir/vmlinuz" || { echo "pkg-kernel-pm2: $s missing from vmlinuz" >&2; exit 1; }
done

"$here/pkg-kernel-pm2/dts-drivers.sh" "$dtbs" "$kdir/config"
"$here/pkg-kernel-pm2/gpu-opp.sh" "$dtbs" >/dev/null
"$here/pkg-kernel-pm2/fan-trips.sh" "$dtbs"
"$here/pkg-kernel-pm2/crash-log.sh" "$dtbs" "$kdir/config"
"$here/pkg-kernel-pm2/pad-power.sh" "$dtbs" "$kdir"
"$here/pkg-kernel-pm2/dp-mode-valid.sh" "$out/src"
"$here/pkg-kernel-pm2/dp-dither.sh" "$out/src"
"$here/pkg-kernel-pm2/dp-lanes.sh" "$dtbs"
"$here/pkg-kernel-pm2/iommu-map.sh" "$out/src" "$dtbs"
"$here/pkg-kernel-pm2/smb5-pd.sh" "$out/src" "$dtbs"
echo "pkg-kernel-pm2: $(basename "$rpm") ok"
