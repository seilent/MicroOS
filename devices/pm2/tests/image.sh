#!/usr/bin/env bash
set -euo pipefail

fail() { echo "image: $*" >&2; exit 1; }
usage="usage: MICROOS_IMAGE=<device image> MICROOS_DEVICE=<device> MICROOS_REPO=<checkout> image.sh"
image=${MICROOS_IMAGE:?$usage}
dev=${MICROOS_DEVICE:?$usage}
repo=${MICROOS_REPO:?$usage}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mods=(/usr/lib/modules/*)
[[ ${#mods[@]} -eq 1 && -d ${mods[0]} ]] || fail "expected one modules dir, found ${mods[*]}"
kver=${mods[0]##*/}
rpm -q microos-kernel >/dev/null || fail "microos-kernel not installed"
[[ -z $(rpm -qa 'kernel*') ]] || fail "Fedora kernel rpms left: $(rpm -qa 'kernel*' | tr '\n' ' ')"
[[ -z $(rpm -qa 'fedora-release*') ]] || fail "fedora-release rpms left"
rpm -q generic-release generic-logos >/dev/null || fail "generic-release or generic-logos missing"

for kv in ID=microos NAME=MicroOS ID_LIKE=fedora VERSION_ID=44 DEFAULT_HOSTNAME=microos; do
  grep -qx "$kv" /usr/lib/os-release || fail "os-release lacks $kv"
done
grep -qx "$(cat /usr/lib/microos/version)" /usr/lib/os-release || fail "version file and os-release differ"
[[ $(readlink /etc/os-release) == ../usr/lib/os-release ]] || fail "/etc/os-release is not the relative symlink"

for u in bootloader-update.service systemd-backlight@.service systemd-hibernate.service systemd-hybrid-sleep.service \
  systemd-suspend-then-hibernate.service bootc-fetch-apply-updates.timer; do
  [[ $(readlink "/etc/systemd/system/$u") == /dev/null ]] || fail "$u is not masked"
done
[[ $(readlink /etc/systemd/user/mpris-proxy.service) == /dev/null ]] || fail "user mpris-proxy.service is not masked"

for u in microos-boot-ok.service microos-update-applied.service microos-update.service microos-update-check.service \
  microos-update-check.timer; do
  [[ -f /usr/lib/systemd/system/$u ]] || fail "$u missing"
done
units=()
for u in /usr/lib/systemd/system/microos-*; do
  [[ -f $u ]] || continue
  units+=("$u")
  if grep -q '^\[Install\]' "$u"; then
    [[ $(systemctl is-enabled "${u##*/}") == enabled ]] || fail "${u##*/} is not enabled"
  fi
done
(( ${#units[@]} )) || fail "no MicroOS units"

rpm -q mesa-dri-drivers mesa-vulkan-drivers mesa-libgbm mesa-libEGL mesa-libGL vulkan-loader vulkan-tools pipewire \
  pipewire-alsa pipewire-pulseaudio pipewire-utils pulseaudio-utils wireplumber alsa-ucm alsa-ucm-utils alsa-utils >/dev/null || fail "base stack rpms missing"
[[ -f /usr/share/vulkan/icd.d/freedreno_icd.aarch64.json ]] || fail "Turnip ICD missing"
for p in libfreeaptx pipewire-codec-aptx; do
  [[ $(rpm -q --qf '%{VENDOR}' "$p") == MicroOS ]] || fail "$p is not the MicroOS build"
done
[[ -f /usr/lib64/spa-0.2/bluez5/libspa-codec-bluez5-aptx.so ]] || fail "aptX codec module missing"
! ldd /usr/lib64/spa-0.2/bluez5/libspa-codec-bluez5-aptx.so | grep -q 'not found' || fail "aptX codec module has unresolved libraries"
[[ $(rpm -q --qf '%{VENDOR}' microos-eq) == MicroOS ]] || fail "microos-eq is not the MicroOS build"
[[ -f /usr/lib64/ladspa/microos-eq.so ]] || fail "EQ plugin /usr/lib64/ladspa/microos-eq.so missing"
! ldd /usr/lib64/ladspa/microos-eq.so | grep -q 'not found' || fail "EQ plugin has unresolved libraries"
rpm -q bluez bluez-obexd >/dev/null || fail "bluez or bluez-obexd missing"
grep -qx 'SystemdService=dbus-org.bluez.obex.service' /usr/share/dbus-1/services/org.bluez.obex.service \
  || fail "obexd is not activated through dbus-org.bluez.obex.service"
[[ $(readlink /usr/lib/systemd/user/dbus-org.bluez.obex.service) == obex.service ]] || fail "dbus-org.bluez.obex.service is not obex.service"
obexd=$(systemctl --global cat obex.service | awk 'index($0, "ExecStart=") == 1 { v = substr($0, 11); if (v == "") n = 0; else l[++n] = v }
  END { for (i = 1; i <= n; i++) print l[i] }') || fail "systemctl --global cat obex.service"
[[ $obexd == "/usr/libexec/bluetooth/obexd -P opp,ftp,pcsuite,irmc,pbap,mas,filesystem" ]] || fail "effective obex.service ExecStart: $obexd"
pwevr=$(rpm -q --requires pipewire-codec-aptx | awk '$1 == "pipewire-libs(aarch-64)" && $2 == "=" { print $3 }')
[[ -n $pwevr ]] || fail "pipewire-codec-aptx has no exact pipewire-libs(aarch-64) Requires"
while read -r p evr; do
  [[ $p == pipewire-codec-aptx || $evr == "$pwevr" ]] || fail "$p is $evr, pipewire is pinned at $pwevr"
done < <(rpm -qa --qf '%{NAME} %{VERSION}-%{RELEASE}\n' 'pipewire*')
[[ $(rpm -q --qf '%{VERSION}-%{RELEASE}\n' wireplumber) == "$(rpm -q --qf '%{VERSION}-%{RELEASE}\n' wireplumber-libs)" ]] \
  || fail "wireplumber and wireplumber-libs differ"
grep -qx 'excludepkgs=pipewire\*,wireplumber\*' /etc/dnf/libdnf5.conf.d/20-microos-pipewire.conf \
  || fail "20-microos-pipewire.conf does not exclude pipewire and wireplumber"
! rpm -q openh264 >/dev/null 2>&1 || fail "Cisco's openh264 is installed in the image"
grep -qx 'excludepkgs=openh264' /etc/dnf/libdnf5.conf.d/20-microos-openh264.conf || fail "20-microos-openh264.conf does not exclude openh264"
excl=$(dnf5 --dump-main-config | sed -n 's/^excludepkgs = //p') || fail "dnf5 --dump-main-config failed"
[[ -n $excl ]] || fail "dnf5 --dump-main-config has no excludepkgs"
excl=" ${excl//,/ } "
for p in openh264 'pipewire*' 'wireplumber*' hyprland hyprutils hyprlang hyprgraphics hyprwire hyprcursor aquamarine \
  hyprgrass udis86 NetworkManager NetworkManager-{libnm,wifi,tui,cloud-setup}; do
  [[ $excl == *" $p "* ]] || fail "dnf5 --dump-main-config excludepkgs lacks $p"
done
[[ $(rpm -qf --qf '%{NAME}' /usr/lib64/libopenh264.so.8) == noopenh264 ]] || fail "libopenh264.so.8 is not the noopenh264 stub"
[[ $(rpm -q --qf '%{VENDOR}' inputplumber) == MicroOS ]] || fail "inputplumber is not the MicroOS build"
[[ -z $(rpm -qa '*-debuginfo' '*-debugsource') ]] || fail "debug rpms installed: $(rpm -qa '*-debuginfo' '*-debugsource' | tr '\n' ' ')"
[[ $(systemctl is-enabled inputplumber.service) == enabled ]] || fail "inputplumber.service is not enabled"
yama=/usr/lib/sysctl.d/60-microos-yama.conf
grep -qx 'kernel.yama.ptrace_scope = 1' "$yama" || fail "$yama does not set ptrace_scope 1"
last=$(/usr/lib/systemd/systemd-sysctl --cat-config | awk '/^# \/[^ ]*\.conf( -> |$)/ { f = $2 } /^-?kernel[.\/]yama[.\/]ptrace_scope[[:space:]]*=/ { l = f " " $0 } END { print l }')
[[ $last == "$yama kernel.yama.ptrace_scope = 1" ]] || fail "the last ptrace_scope setting is not $yama: $last"
mem=/usr/lib/sysctl.d/60-microos-memory.conf
for kv in 'vm.swappiness = 180' 'vm.page-cluster = 0' 'vm.watermark_boost_factor = 0' 'vm.watermark_scale_factor = 125'; do
  grep -qxF "$kv" "$mem" || fail "$mem does not set $kv"
  re=${kv%% =*}
  re=${re//./[./]}
  last=$(/usr/lib/systemd/systemd-sysctl --cat-config | awk -v re="^-?${re}[[:space:]]*=" '/^# \/[^ ]*\.conf( -> |$)/ { f = $2 } $0 ~ re { l = f " " $0 } END { print l }')
  [[ $last == "$mem $kv" ]] || fail "the last ${kv%% =*} setting is not $mem: $last"
done
hung=/usr/lib/sysctl.d/60-microos-hung-task.conf
[[ $(< "$hung") == $'kernel.hung_task_timeout_secs = 300\nkernel.hung_task_check_interval_secs = 30\nkernel.hung_task_panic = 1' ]] || fail "$hung"
last=$(/usr/lib/systemd/systemd-sysctl --cat-config | awk '/^# \/[^ ]*\.conf( -> |$)/ { f = $2 } /^-?kernel[.\/]hung_task_/ { print f }' | sort -u)
[[ $last == "$hung" ]] || fail "hung task settings outside $hung: $last"
zram=/usr/lib/systemd/zram-generator.conf
rpm -q zram-generator >/dev/null || fail "zram-generator is not installed"
[[ $(<"$zram") == $'[zram0]\nzram-size = ram\ncompression-algorithm = zstd\nswap-priority = 100' ]] || fail "$zram is not the zram0 zstd swap"
[[ ! -e /etc/systemd/zram-generator.conf ]] || fail "/etc/systemd/zram-generator.conf overrides $zram"
drirc=/usr/share/drirc.d/01-microos-turnip.conf
grep -q '<engine engine_name_match="vkd3d">' "$drirc" || fail "$drirc has no vkd3d engine entry"
grep -q '<option name="tu_dont_reserve_descriptor_set" value="true" />' "$drirc" || fail "$drirc does not keep every descriptor set"
grep -qx '  "audit=0",' /usr/lib/bootc/kargs.d/10-microos.toml || fail "10-microos.toml does not set audit=0"
grep -qx '  "reboot=cold,panic_warm",' /usr/lib/bootc/kargs.d/10-microos.toml || fail "10-microos.toml does not keep the crash log over a panic"
uhid=$(grep -rsnE 'KERNEL=="[^"]*uhid|/dev/uhid' /usr/lib/udev/rules.d /etc/udev/rules.d || true)
[[ -z $uhid ]] || fail "a udev rule names uhid, InputPlumber's uhid adoption needs /dev/uhid root only: $uhid"

for h in steamos-update steamos-select-branch jupiter-biosupdate jupiter-dock-updater steamos-set-timezone \
  steamos-priv-write steamos-devkit-mode; do
  [[ -x /usr/bin/steamos-polkit-helpers/$h ]] || fail "steamos-polkit-helpers/$h missing"
done
for h in steamos-mandatory-update jupiter-initial-firmware-update; do
  [[ -x /usr/bin/$h ]] || fail "/usr/bin/$h missing"
done
[[ -f /usr/share/polkit-1/rules.d/50-microos-timezone.rules ]] || fail "timezone polkit rule missing"
steamrules=/usr/share/polkit-1/rules.d/50-microos-steam.rules
[[ -f $steamrules ]] || fail "$steamrules missing"
for a in inhibit-handle-power-key inhibit-handle-suspend-key suspend reboot power-off; do
  grep -qF "\"org.freedesktop.login1.$a\"" "$steamrules" || fail "$steamrules lacks org.freedesktop.login1.$a"
done
for r in 'RUN+="/usr/bin/chgrp wheel /sys%p/bl_power"' 'RUN+="/usr/bin/chmod g+w /sys%p/bl_power"'; do
  grep -qF "$r" /usr/lib/udev/rules.d/60-microos-backlight.rules || fail "60-microos-backlight.rules lacks $r"
done
! grep -qF '/sys%p/brightness' /usr/lib/udev/rules.d/60-microos-backlight.rules \
  || fail "60-microos-backlight.rules still opens brightness"
grep -qxF 'z /sys/class/backlight/backlight/brightness 0664 root microset -' /usr/lib/tmpfiles.d/microos-backlight.conf \
  || fail "microos-backlight.conf does not give brightness to group microset"
dtb=/usr/lib/modules/$kver/dtb/$(sed -n 's/^MICROOS_DTB=//p' /usr/lib/microos/bootimg.conf)
[[ -f $dtb ]] || fail "MICROOS_DTB of bootimg.conf is not in the image: $dtb"
light=$(python3 - "$dtb" <<'PY'
import struct
import sys

data = open(sys.argv[1], "rb").read()
magic, _, off_struct, off_strings = struct.unpack(">IIII", data[:16])
assert magic == 0xD00DFEED, "not a DTB"


def cstr(at):
    end = data.index(b"\0", at)
    return data[at:end].decode(), end


pos, path, found = off_struct, [], None
while True:
    (token,) = struct.unpack(">I", data[pos:pos + 4])
    pos += 4
    if token == 1:
        name, end = cstr(pos)
        pos = (end + 4) & ~3
        path.append(name)
    elif token == 2:
        path.pop()
    elif token == 3:
        size, nameoff = struct.unpack(">II", data[pos:pos + 8])
        pos += 8
        value = data[pos:pos + size]
        pos = (pos + size + 3) & ~3
        if cstr(off_strings + nameoff)[0] == "compatible" and b"qcom,pm8150l-wled" in value.split(b"\0"):
            found = path[1:]
    elif token == 9:
        break
soc, spmi, pmic, leds = found
bus = spmi.split("@")[1] + "." + spmi.split("@")[0]
print(f"/sys/devices/platform/{soc}/{bus}/spmi-0/0-05/{bus}:{pmic}:{leds}/backlight/backlight/brightness")
PY
) || fail "no WLED backlight node in $dtb"
[[ $(< /usr/lib/systemd/system/microsetd.service.d/50-microos-backlight.conf) == $'[Service]\nReadWritePaths=-'"$light" ]] \
  || fail "50-microos-backlight.conf does not open $light"
grep -qE 'session\.dont-restore-off-profile"? *[=:] *true' /usr/share/wireplumber/wireplumber.conf.d/52-microos-pm2.conf \
  || fail "52-microos-pm2.conf does not set session.dont-restore-off-profile"
grep -qE 'api\.alsa\.soft-mixer"? *[=:] *true' /usr/share/wireplumber/wireplumber.conf.d/50-microos-soft-mixer.conf \
  || fail "50-microos-soft-mixer.conf does not set api.alsa.soft-mixer"
grep -qE 'dither\.method"? *[=:] *"?triangular' /usr/share/wireplumber/wireplumber.conf.d/55-microos-bt.conf \
  || fail "55-microos-bt.conf does not set dither.method triangular"
ucm=$(mktemp -d)/ucm2
cp -a /usr/share/alsa/ucm2 "$ucm"
sed -i 's/[$]{CardId}/0/g' "$ucm/Qualcomm/sm8250/PocketMICRO2-HiFi.conf"
mkdir -p "$ucm/conf.virt.d"
ln -s ../conf.d/sm8250/PocketMICRO2.conf "$ucm/conf.virt.d/PocketMICRO2.conf"
ucmdevs=$(ALSA_CONFIG_UCM2=$ucm alsaucm -c PocketMICRO2 list _devices/HiFi 2>/dev/null) || fail "alsaucm cannot list the PocketMICRO2 devices"
for d in Headphones Speaker Headset; do
  grep -qE "^ +[0-9]+: $d\$" <<< "$ucmdevs" || fail "alsaucm lists no $d device"
done
rm -rf "${ucm%/ucm2}"
for f in /usr/libexec/microos/microos-dp-audio /usr/libexec/microos/microos-dp-audio-sleep; do
  [[ -f $f && ! -L $f && $(stat -c '%a %U %G' "$f") == '755 root root' ]] || fail "$f missing, mode or owner"
done
dprules=/usr/lib/udev/rules.d/70-microos-dp-audio.rules
grep -qE '^ACTION=="change", SUBSYSTEM=="drm", KERNEL=="card0", RUN\+="/usr/bin/systemd-run .* -p TimeoutStopSec=2 /usr/libexec/microos/microos-dp-audio hotplug"$' \
  "$dprules" || fail "$dprules lacks the card0 change rule through systemd-run"
! grep -q HOTPLUG "$dprules" || fail "$dprules matches HOTPLUG"
[[ -f /usr/share/wireplumber/scripts/microos/dp-sink.lua ]] || fail "wireplumber dp-sink.lua missing"
grep -qE '^ *provides *= *monitor\.microos\.dp-sink$' /usr/share/wireplumber/wireplumber.conf.d/53-microos-dp.conf \
  || fail "53-microos-dp.conf does not provide monitor.microos.dp-sink"
grep -qE '^ *monitor\.microos\.dp-sink *= *optional$' /usr/share/wireplumber/wireplumber.conf.d/53-microos-dp.conf \
  || fail "53-microos-dp.conf does not add monitor.microos.dp-sink to the main profile as optional"

rpm -q python3-gobject python3-evdev upower gstreamer1 gstreamer1-plugins-base gstreamer1-plugins-good pipewire-gstreamer \
  >/dev/null || fail "steam service or USB display rpms missing"
[[ $(rpm -q --qf '%{VENDOR}' steamos-manager) == MicroOS ]] || fail "steamos-manager is not the MicroOS build"
! rpm -q iwd >/dev/null 2>&1 || fail "iwd is installed"
for u in steamos-manager.service upower.service microos-powerd.service microos-vpower.service microsetd.service; do
  [[ $(systemctl is-enabled "$u") == enabled ]] || fail "$u is not enabled"
done
for u in steamos-manager.service microos-audio-sleep.service microos-audio.service microos-bt-reconnect.service; do
  [[ $(systemctl --global is-enabled "$u") == enabled ]] || fail "user $u is not enabled"
done
[[ $(systemctl --global is-enabled steamos-manager-session-cleanup.service) != enabled ]] \
  || fail "user steamos-manager-session-cleanup.service is enabled"
[[ -f /usr/share/steamos-manager/devices/microos-pm2.toml ]] || fail "microos-pm2.toml missing"
for f in /usr/lib/hwsupport/format-device.sh /usr/lib/hwsupport/trim-devices.sh /usr/lib/hwsupport/format-sdcard.sh \
  /usr/bin/steamos-polkit-helpers/steamos-format-device /usr/bin/steamos-polkit-helpers/steamos-format-sdcard \
  /usr/bin/steamos-polkit-helpers/steamos-trim-devices /usr/libexec/microos/microos-storage \
  /usr/libexec/microos/microos-pad-hold; do
  [[ -f $f && ! -L $f && -x $f ]] || fail "$f is not a regular executable"
  [[ $(stat -c '%a %U %G' "$f") == '755 root root' ]] || fail "$f mode or owner"
done
for f in /usr/share/polkit-1/actions/net.seilent.MicroOs.storage.policy /usr/share/polkit-1/rules.d/50-microos-storage.rules; do
  [[ $(stat -c '%a %U %G' "$f") == '644 root root' ]] || fail "$f missing, mode or owner"
done
for h in format-device format-sdcard trim-devices; do
  grep -qF "<action id=\"net.seilent.MicroOs.storage.$h\">" /usr/share/polkit-1/actions/net.seilent.MicroOs.storage.policy \
    || fail "storage policy lacks net.seilent.MicroOs.storage.$h"
  grep -qF ">/usr/bin/steamos-polkit-helpers/steamos-$h</annotate>" /usr/share/polkit-1/actions/net.seilent.MicroOs.storage.policy \
    || fail "storage policy lacks the steamos-$h exec.path"
  grep -qF "\"net.seilent.MicroOs.storage.$h\"" /usr/share/polkit-1/rules.d/50-microos-storage.rules \
    || fail "50-microos-storage.rules lacks net.seilent.MicroOs.storage.$h"
done
for a in eject-media filesystem-unmount-others; do
  grep -qF "\"org.freedesktop.udisks2.$a\"" /usr/share/polkit-1/rules.d/50-microos-storage.rules \
    || fail "50-microos-storage.rules lacks org.freedesktop.udisks2.$a"
done
grep -qF 'udisks.indexOf(action.id) >= 0 && device && device.indexOf("/dev/mmcblk") == 0' \
  /usr/share/polkit-1/rules.d/50-microos-storage.rules || fail "50-microos-storage.rules udisks2 actions not limited to /dev/mmcblk"
python3 - /usr/share/polkit-1/rules.d/50-microos-storage.rules <<'PY' || fail "50-microos-storage.rules udisks2 NO lines"
import re, sys
rule = open(sys.argv[1]).read()
m = re.search(r"var deny = \[(.*?)\];", rule, re.S)
deny = re.findall(r'"([^"]+)"', m.group(1)) if m else []
want = ["org.freedesktop.udisks2." + a for a in ("modify-device", "modify-device-system", "modify-device-other-seat",
                                               "open-device", "open-device-system", "loop-setup", "manage-md-raid",
                                               "filesystem-take-ownership")]
no = rule.find("if (deny.indexOf(action.id) >= 0) {\n    return polkit.Result.NO;")
user = rule.find('if (subject.user != "micro") {')
yes = rule.find("polkit.Result.YES")
if sorted(deny) != sorted(want) or not 0 <= user < no < yes:
    sys.exit("deny %s, user check at %d, NO at %d, first YES at %d" % (deny, user, no, yes))
PY
grep -qx 'd /run/microos/hold 0755 root root -' /usr/lib/tmpfiles.d/microos.conf || fail "tmpfiles lacks /run/microos/hold"
grep -qx 'f /run/microos/hold/.lock 0600 root root -' /usr/lib/tmpfiles.d/microos.conf || fail "tmpfiles lacks the root 0600 hold lock"
grep -qx 'f /run/microos/hold/.lock-keys 0600 root root -' /usr/lib/tmpfiles.d/microos.conf \
  || fail "tmpfiles lacks the root 0600 keys hold lock"
inputro=/usr/lib/udev/rules.d/72-microos-input-ro.rules
[[ $(stat -c '%a %U %G' "$inputro") == '644 root root' ]] || fail "$inputro missing, mode or owner"
udevadm verify --resolve-names=never "$inputro" > /dev/null 2>&1 || fail "$inputro does not verify"
python3 - "$inputro" <<'PY' || fail "$inputro sets a mode outside the root trusted nodes"
import re, sys
v20 = {
    "AYANEO Controller": ("0003", "4001", "0428", "!="),
    "aya-keys": ("0019", "0001", "0001", "!="),
    "gpio-keys": ("0019", "0001", "0001", "!="),
    "pm8941_pwrkey": ("0000", "0000", "0000", "!="),
    "pm8941_resin": ("0000", "0000", "0000", "!="),
    "InputPlumber Keyboard": ("0003", "1234", "5678", "=="),
}
bad, seen = [], []
for n, line in enumerate(open(sys.argv[1]).read().splitlines(), 1):
    if not line.strip():
        continue
    kv = re.findall(r'([A-Z_]+(?:\{[^}]*\})?)(==|!=|-=|\+=|:=|=)"([^"]*)"', line)
    d = {k: (op, v) for k, op, v in kv}
    if ", ".join('%s%s"%s"' % t for t in kv) != line.strip():
        bad.append("line %d does not parse: %s" % (n, line))
        continue
    name = d.get("ATTRS{name}", ("", ""))[1]
    ids = v20.get(name)
    pad = name == "AYANEO Controller"
    ok = (ids is not None and len(kv) == len(d)
          and d.get("SUBSYSTEM") == ("==", "input") and d.get("KERNEL") == ("==", "event*|js*" if pad else "event*")
          and d.get("DEVPATH") == (ids[3], "/devices/virtual/*")
          and d.get("ATTRS{id/bustype}") == ("==", ids[0]) and d.get("ATTRS{id/vendor}") == ("==", ids[1])
          and d.get("ATTRS{id/product}") == ("==", ids[2])
          and d.get("MODE") == ("=", "0600" if pad else "0640")
          and d.get("GROUP", (None, None)) == (("=", "root") if pad else (None, None))
          and d.get("TAG", (None, None)) == (("-=", "uaccess") if pad else (None, None))
          and d.get("ENV{ID_SEAT}", (None, None)) == (("=", "seat-none") if pad else (None, None))
          and set(d) <= {"SUBSYSTEM", "KERNEL", "DEVPATH", "ATTRS{name}", "ATTRS{id/bustype}", "ATTRS{id/vendor}",
                         "ATTRS{id/product}", "MODE", "GROUP", "TAG", "ENV{ID_SEAT}"})
    if not ok:
        bad.append("line %d: %s" % (n, line))
    seen.append(name)
if sorted(seen) != sorted(v20):
    bad.append("nodes %s" % seen)
if bad:
    sys.exit("\n".join(bad))
PY
python3 - <<'PY' || fail "udev rule order around 72-microos-input-ro.rules"
import os, sys
eff = {}
for d in ("/usr/lib/udev/rules.d", "/run/udev/rules.d", "/etc/udev/rules.d"):
    if os.path.isdir(d):
        for f in os.listdir(d):
            if f.endswith(".rules"):
                eff[f] = os.path.join(d, f)
names = sorted(eff)
ours, late = "72-microos-input-ro.rules", "73-seat-late.rules"
bad = [f for f in ("70-uaccess.rules", "71-seat.rules", ours, late) if f not in eff]
if not bad:
    if eff[ours] != "/usr/lib/udev/rules.d/" + ours:
        bad.append("%s overridden by %s" % (ours, eff[ours]))
    if not names.index("70-uaccess.rules") < names.index("71-seat.rules") < names.index(ours) < names.index(late):
        bad.append("order")
    if 'RUN{builtin}+="uaccess"' not in open(eff[late]).read():
        bad.append("%s does not apply the uaccess ACL" % late)
    for f in names[names.index(ours) + 1:names.index(late)]:
        if 'TAG+="uaccess"' in open(eff[f]).read():
            bad.append("%s adds uaccess after %s" % (eff[f], ours))
    for f in names[names.index(late) + 1:]:
        for n, line in enumerate(open(eff[f]).read().splitlines(), 1):
            if 'TAG+="uaccess"' not in line or line.lstrip().startswith("#"):
                continue
            if not any(g in line for g in ('SUBSYSTEM=="hidraw"', 'KERNEL=="hidraw*"', 'ENV{USE_INPUTPLUMBER}=="1"')):
                bad.append("%s:%d adds uaccess after %s: %s" % (eff[f], n, late, line))
    for d in ("/usr/lib/udev/rules.d", "/run/udev/rules.d", "/etc/udev/rules.d"):
        for f in sorted(os.listdir(d)) if os.path.isdir(d) else []:
            if "ENV{USE_INPUTPLUMBER}=" in open(os.path.join(d, f)).read().replace("ENV{USE_INPUTPLUMBER}==", ""):
                bad.append("%s/%s sets USE_INPUTPLUMBER" % (d, f))
    for d in ("/usr/lib/udev/hwdb.d", "/etc/udev/hwdb.d"):
        for f in sorted(os.listdir(d)) if os.path.isdir(d) else []:
            match = []
            for line in open(os.path.join(d, f)).read().splitlines():
                if not line.strip() or line.startswith("#"):
                    match = []
                elif not line[0].isspace():
                    match.append(line)
                elif line.strip().startswith("USE_INPUTPLUMBER=") and any(not m.startswith("dmi:") for m in match):
                    bad.append("%s/%s sets USE_INPUTPLUMBER on %s" % (d, f, [m for m in match if not m.startswith("dmi:")]))
if bad:
    sys.exit("\n".join(bad))
PY
rpm -q f3 udisks2 exfatprogs dosfstools e2fsprogs >/dev/null || fail "storage rpms missing"
for c in f3probe pkexec wipefs sfdisk mkfs.ext4 mkfs.exfat fsck.ext4 fstrim flock jq busctl blkid findmnt iconv; do
  command -v "$c" >/dev/null || fail "$c is not on PATH"
done
cu=/usr/lib/systemd/system/microos-content.service
[[ $(systemctl is-enabled microos-content.service) == enabled ]] || fail "microos-content.service is not enabled"
grep -qxF 'ExecStartPre=/usr/libexec/microos/microos-storage content' "$cu" || fail "microos-content.service ExecStartPre is not content"
grep -qxF 'ExecStart=/usr/libexec/microos/microos-storage content-watch' "$cu" || fail "microos-content.service ExecStart is not content-watch"
SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --man=no "$cu" || fail "systemd-analyze verify microos-content.service"
for l in ProtectSystem=strict ReadWritePaths=/run/microos ProtectHome=yes PrivateNetwork=yes RestrictAddressFamilies=AF_UNIX \
  NoNewPrivileges=yes CapabilityBoundingSet=; do
  grep -qxF "$l" "$cu" || fail "microos-content.service lacks $l"
done
for d in ROMs BIOS BIOS/retroarch Saves States Screenshots Media Music PC; do
  grep -qxF "d %h/$d 0755 - - -" /usr/share/user-tmpfiles.d/microos-content.conf || fail "microos-content.conf lacks $d 0755"
done
[[ -x /usr/libexec/microos/microos-powerd ]] || fail "microos-powerd missing"
[[ -x /usr/libexec/microos/microos-vpower ]] || fail "microos-vpower missing"
! grep -qE 'pwm|hwmon|thermal' /usr/libexec/microos/microos-powerd || fail "microos-powerd names a pwm, hwmon or thermal path"
pu=/usr/lib/systemd/system/microos-powerd.service
for l in CapabilityBoundingSet=CAP_DAC_OVERRIDE DevicePolicy=closed "DeviceAllow=char-input r" ProtectKernelTunables=yes \
  "ReadWritePaths=/sys/devices/system/cpu -/sys/class/devfreq/3d00000.gpu /sys/fs/cgroup /run/microos/hold -/sys/devices/platform/soc@0/3d00000.gpu/gpu_levels" \
  RuntimeDirectory=microos/gpu-undervolt RuntimeDirectoryPreserve=restart StateDirectory=microos/gpu-undervolt \
  "InaccessiblePaths=-/dev/shm -/dev/mqueue" ProtectKernelModules=yes ProtectKernelLogs=yes ProtectClock=yes \
  RestrictNamespaces=yes LockPersonality=yes SystemCallArchitectures=native; do
  grep -qxF "$l" "$pu" || fail "microos-powerd.service lacks $l"
done
! grep -q '^PrivateDevices=' "$pu" || fail "microos-powerd.service sets PrivateDevices"
ut=/usr/lib/tmpfiles.d/microos-usb-display.conf
grep -qx 'd /run/microos/usb-display 0755 root root -' "$ut" || fail "$ut lacks /run/microos/usb-display"
grep -qx 'd /var/lib/microos/usb-display 0700 root root -' "$ut" || fail "$ut lacks /var/lib/microos/usb-display"
au=/usr/lib/systemd/system/microos-usb-display-arm.service
for l in NoNewPrivileges=yes CapabilityBoundingSet=CAP_DAC_READ_SEARCH DevicePolicy=closed "DeviceAllow=char-input r" \
  RestrictAddressFamilies=AF_UNIX ProtectSystem=strict "ReadWritePaths=/run/microos/usb-display /run/microos/hold" \
  ProtectHome=yes PrivateTmp=yes SystemCallArchitectures=native; do
  grep -qxF "$l" "$au" || fail "microos-usb-display-arm.service lacks $l"
done
gu=/usr/lib/systemd/system/microos-usb-display-gadget.service
for l in NoNewPrivileges=yes "CapabilityBoundingSet=CAP_SYS_ADMIN CAP_NET_ADMIN CAP_SYS_MODULE" \
  "RestrictAddressFamilies=AF_UNIX AF_NETLINK" SystemCallArchitectures=native; do
  grep -qxF "$l" "$gu" || fail "microos-usb-display-gadget.service lacks $l"
done
gcat=$(systemctl cat microos-usb-display-gadget.service) || fail "systemctl cat microos-usb-display-gadget.service"
! grep -qE '^(PrivateMounts|PrivateTmp|PrivateDevices|PrivateNetwork|NetworkNamespacePath|PrivateUsers|PrivateIPC|IPCNamespacePath|PrivatePIDs|PrivateBPF|ProtectKernelTunables|ProtectKernelModules|ProtectKernelLogs|ProtectControlGroups|ProtectProc|ProcSubset|ProtectSystem|ProtectHome|ReadWritePaths|ReadOnlyPaths|InaccessiblePaths|ExecPaths|NoExecPaths|TemporaryFileSystem|BindPaths|BindReadOnlyPaths|MountFlags|MountAPIVFS|BindLogSockets|RootDirectory|RootImage|RootEphemeral|MountImages|ExtensionImages|ExtensionDirectories|LogNamespace|DynamicUser)=' <<< "$gcat" \
  || fail "microos-usb-display-gadget.service or a drop-in sets a file system or network namespace option"
while read -r rn; do
  case $rn in
    no | false | off | 0) ;;
    "~"*) [[ " ${rn#"~"} " != *" net "* && " ${rn#"~"} " != *" mnt "* ]] || fail "gadget RestrictNamespaces=$rn denies net or mnt" ;;
    *) [[ " $rn " == *" net "* && " $rn " == *" mnt "* ]] || fail "gadget RestrictNamespaces=$rn lacks net or mnt" ;;
  esac
done < <(sed -n 's/^RestrictNamespaces=//p' <<< "$gcat")
lu=/usr/lib/systemd/system/microos-usb-display-link.service
for l in DynamicUser=yes LoadCredential=key:/var/lib/microos/usb-display/key NoNewPrivileges=yes CapabilityBoundingSet= \
  RestrictAddressFamilies=AF_UNIX InaccessiblePaths=/run/dbus ProtectSystem=strict ProtectHome=yes PrivateTmp=yes \
  PrivateDevices=yes SystemCallArchitectures=native SystemCallFilter=@system-service MemoryMax=256M; do
  grep -qxF "$l" "$lu" || fail "microos-usb-display-link.service lacks $l"
done
! grep -q '^ProtectProc=' "$lu" || fail "microos-usb-display-link.service hides /proc"
for f in /usr/libexec/microos/microos-usb-display /usr/libexec/microos/microos-usb-display-arm \
  /usr/libexec/microos/microos-usb-display-gadget /usr/libexec/microos/microos-usb-display-link; do
  [[ -f $f && ! -L $f && $(stat -c '%a %U %G' "$f") == '755 root root' ]] || fail "$f is not a root 0755 regular file"
done
[[ ! -e /usr/lib/systemd/user/microos-usb-display.service ]] || fail "the Steam only usb display unit is still shipped"
! grep -rqsE --include='*.conf' '^[[:space:]]*rc[[:space:]]+hold([[:space:]]|$)' /usr/lib/microos/hotkeys.d \
  || fail "a hotkeys.d table or drop-in has an rc hold row"
uvconf=/usr/lib/microos/gpu-undervolt.conf
[[ $(stat -c '%a %U %G' "$uvconf") == '644 root root' ]] || fail "$uvconf missing, mode or owner"
python3 - "$uvconf" /usr/lib/modules/*/dtb/qcom/sm8250-ayaneo-pocket-micro2.dtb <<'PY' || fail "$uvconf rows break the level rules"
import struct
import sys

gfx = {0, 48, 64, 128, 144, 192, 224, 256, 320, 384, 416}
blob = open(sys.argv[2], "rb").read()
off_struct, off_strings = struct.unpack(">II", blob[8:16])
nodes, stack, pos = {}, [], off_struct
while True:
    token = struct.unpack(">I", blob[pos:pos + 4])[0]
    pos += 4
    if token == 1:
        end = blob.index(b"\0", pos)
        stack.append(blob[pos:end].decode())
        nodes["/".join(stack)] = {}
        pos = (end + 4) & ~3
    elif token == 2:
        stack.pop()
    elif token == 3:
        size, name = struct.unpack(">II", blob[pos:pos + 8])
        key = blob[off_strings + name:blob.index(b"\0", off_strings + name)].decode()
        nodes["/".join(stack)][key] = blob[pos + 8:pos + 8 + size]
        pos = (pos + 8 + size + 3) & ~3
    elif token == 9:
        break
phandles = {struct.unpack(">I", p["phandle"])[0]: n for n, p in nodes.items() if "phandle" in p}
gpus = [p for p in nodes.values() if b"qcom,adreno\0" in p.get("compatible", b"")]
if len(gpus) != 1:
    sys.exit(f"{len(gpus)} GPU nodes")
table = phandles[struct.unpack(">I", gpus[0]["operating-points-v2"])[0]]
opps = sorted((struct.unpack(">Q", p["opp-hz"])[0], struct.unpack(">I", p["opp-level"])[0])
              for n, p in nodes.items() if n.startswith(table + "/") and "opp-hz" in p)
names = set()
for raw in open(sys.argv[1]):
    fields = raw.split()
    if not fields:
        continue
    if len(fields) != 3 or fields[0] in names | {"off"}:
        sys.exit(f"bad row {raw.strip()}")
    names.add(fields[0])
    row = [tuple(int(v) for v in pair.split(":")) for pair in fields[2].split(",")]
    if [f for f, _ in row] != [f for f, _ in opps]:
        sys.exit(f"{fields[0]}: frequencies {[f for f, _ in row]} are not the GPU OPPs {[f for f, _ in opps]}")
    levels = [l for _, l in row]
    for (f, l), (_, dt) in zip(row, opps):
        if l not in gfx or l > dt:
            sys.exit(f"{fields[0]}: {f}:{l} not a gfx.lvl level at most the DT level {dt}")
    if levels != sorted(levels) or levels[0] < opps[0][1]:
        sys.exit(f"{fields[0]}: levels {levels} decrease or drop below {opps[0][1]}")
if not names:
    sys.exit("no rows")
PY
grep -qxF "low Low 305000000:64,400000000:128,441600000:128,490000000:128,525000000:144,587000000:192" "$uvconf" ||
  fail "$uvconf lacks the measured low row"
uvrules=/usr/lib/udev/rules.d/70-microos-gpu-undervolt.rules
udevadm verify --resolve-names=never "$uvrules" > /dev/null 2>&1 || fail "$uvrules does not verify"
for e in 'ENV{GPU_LEVELS_FALLBACK}=="?*"' 'ENV{GPU_LEVELS_APPLIED}=="1"'; do
  grep -F 'ACTION=="change", SUBSYSTEM=="platform", KERNEL=="3d00000.gpu", '"$e"', RUN+="/usr/bin/busctl --timeout=5 call net.seilent.MicroOs.Power /net/seilent/MicroOs/Power net.seilent.MicroOs.Power1 Reload"' \
    "$uvrules" > /dev/null || fail "$uvrules lacks the $e rule"
done
uvclean=/usr/lib/systemd/system/microos-gpu-undervolt-clean.service
for l in DefaultDependencies=no Conflicts=shutdown.target \
  "Before=shutdown.target display-manager.service user@1000.service systemd-user-sessions.service" \
  "After=systemd-tmpfiles-setup.service microos-powerd.service" Type=oneshot RemainAfterExit=yes \
  ExecStop=/usr/libexec/microos/microos-gpu-undervolt-clean ProtectSystem=strict \
  ReadWritePaths=-/var/lib/microos/gpu-undervolt CapabilityBoundingSet=; do
  grep -qxF "$l" "$uvclean" || fail "microos-gpu-undervolt-clean.service lacks $l"
done
f=/usr/libexec/microos/microos-gpu-undervolt-clean
[[ -f $f && ! -L $f && $(stat -c '%a %U %G' "$f") == '755 root root' ]] || fail "$f is not a regular executable"
! grep -q '/recorded' /usr/libexec/microos/microos-powerd "$f" || fail "the undervolt recorded marker is still named"
[[ $(rpm -q --qf '%{VENDOR}' microset) == MicroOS ]] || fail "microset is not the MicroOS build"
! rpm -q microset-devel >/dev/null 2>&1 || fail "microset-devel is installed"
[[ $(rpm -qf /usr/share/fonts/microset/selawk.ttf) == microset-fonts-* ]] || fail "Selawik is not in microset-fonts"
schema=/usr/share/microset/schema.d/10-microset.json
enum() { jq -er --arg k "$1" '.keys[$k].enum | sort | join(" ")' "$schema" || fail "$schema has no enum for $1"; }
[[ $(jq -r '.keys["display.brightness"].applier' "$schema") == backlight ]] \
  || fail "$schema has no display.brightness with applier backlight"
for k in audio.bt_codec audio.bt_codec_headphones; do
  codecs=$(python3 -c 'import re
s = open("/usr/libexec/microos/microos-audio").read()
print(" ".join(sorted(re.findall(r"\"(\w+)\": \"[^\"]+\"", re.search(r"^CODECS = \{(.*)\}$", s, re.M).group(1))) + ["auto"]))') \
    || fail "no CODECS table in microos-audio"
  for c in $(enum "$k"); do
    [[ " $codecs " == *" $c "* ]] || fail "$k value $c is not in microos-audio CODECS ($codecs)"
  done
done
profiles=$(sed -n 's/^\[\(.*\)\]$/\1/p' /usr/lib/microos/power-profiles.conf | grep -vx tdp | sort | paste -sd' ')
schemaprofiles=$(enum power.profile)
[[ $schemaprofiles == "$profiles" ]] || fail "power.profile enum $schemaprofiles, power-profiles.conf $profiles"
read -ra offered < "$(dirname "$0")/fixtures/pm2-scaling-available-governors.txt"
governors=$(enum power.governor)
for g in $governors; do
  [[ " ${offered[*]} " == *" $g "* ]] || fail "power.governor $g is not offered by the PM2"
done
tdps=$(sed -n '/^\[tdp\]$/,/^\[/s/^\([0-9]\+\)=.*/\1/p' /usr/lib/microos/power-profiles.conf | sort -n)
[[ $(jq -r '.keys["power.tdp"] | "\(.min) \(.max)"' "$schema") == "$(head -1 <<< "$tdps") $(tail -1 <<< "$tdps")" ]] \
  || fail "power.tdp range differs from the [tdp] table"
clocks="$(sed -n 's/^CLOCK_MIN = \([0-9]\+\)$/\1/p' /usr/libexec/microos/microos-powerd) $(sed -n 's/^CLOCK_MAX = \([0-9]\+\)$/\1/p' /usr/libexec/microos/microos-powerd)"
[[ $(jq -r '.keys["power.gpu_clock"] | "\(.min) \(.max)"' "$schema") == "$clocks" ]] \
  || fail "power.gpu_clock range differs from microos-powerd CLOCK_MIN CLOCK_MAX $clocks"
floors="$(sed -n 's/^FLOOR_MIN = \([0-9]\+\)$/\1/p' /usr/libexec/microos/microos-powerd) $(sed -n 's/^FLOOR_MAX = \([0-9]\+\)$/\1/p' /usr/libexec/microos/microos-powerd)"
[[ $(jq -r '.keys["power.game_floor"] | "\(.min) \(.max)"' "$schema") == "$floors" ]] \
  || fail "power.game_floor range differs from microos-powerd FLOOR_MIN FLOOR_MAX $floors"
rpm -q sddm sddm-wayland-generic steam-devices dbus-tools gtk2 openal-soft sdl2-compat libXcomposite libXdamage libXfixes libXi \
  libXinerama libXrandr libXrender libXtst libSM libICE at-spi2-atk cups-libs libssh2 libva libvdpau \
  google-noto-sans-cjk-vf-fonts google-noto-color-emoji-fonts google-noto-sans-arabic-vf-fonts \
  google-noto-sans-hebrew-vf-fonts google-noto-sans-thai-vf-fonts google-noto-sans-devanagari-vf-fonts \
  google-noto-sans-mono-vf-fonts >/dev/null \
  || fail "game mode rpms missing"
[[ $(rpm -q --qf '%{VENDOR}' mangohud) == MicroOS ]] || fail "mangohud is not the MicroOS build"
command -v mangoapp >/dev/null || fail "mangoapp is not on PATH"
! rpm -q mangohud-mangoplot >/dev/null 2>&1 || fail "mangohud-mangoplot is installed"
[[ $(rpm -q --qf '%{VENDOR}' lsfg-vk) == MicroOS ]] || fail "lsfg-vk is not the MicroOS build"
[[ -f /usr/share/vulkan/implicit_layer.d/VkLayer_LSFGVK_frame_generation.aarch64.json ]] || fail "lsfg-vk layer manifest missing"
[[ -f /usr/lib64/liblsfg-vk-layer.so ]] || fail "lsfg-vk layer library missing"
! rpm -q lsfg-vk-tests >/dev/null 2>&1 || fail "lsfg-vk-tests is installed"
[[ $(rpm -q --qf '%{VENDOR}' rocknix-abl) == MicroOS ]] || fail "rocknix-abl is not the MicroOS build"
abl=/usr/lib/microos/abl
for f in abl_signed-SM8250.elf abl_signed-SM8250.elf.sha256 manifest releases.tsv \
  esp/README esp/backup_abl.sh esp/flash_abl.sh esp/restore_backup_abl.sh; do
  [[ -f $abl/$f ]] || fail "rocknix-abl ships no $f"
done
[[ $(wc -l < "$abl/manifest") -eq 6 ]] || fail "rocknix-abl manifest is not six lines"
bad=$(grep -vE '^MICROOS_ABL_(FORMAT|VERSION|SOC|LENGTH|SHA256|ADMITTED)=[0-9A-Za-z.]+$' "$abl/manifest" || true)
[[ -z $bad ]] || fail "rocknix-abl manifest lines: $bad"
ablkey() { sed -n "s/^$1=//p" "$abl/manifest"; }
[[ $(ablkey MICROOS_ABL_FORMAT) == 1 ]] || fail "rocknix-abl manifest format is not 1"
[[ $(ablkey MICROOS_ABL_SOC) == SM8250 ]] || fail "rocknix-abl manifest soc is not SM8250"
ablsum=$(sha256sum < "$abl/abl_signed-SM8250.elf" | cut -d' ' -f1)
[[ $(ablkey MICROOS_ABL_SHA256) == "$ablsum" ]] || fail "rocknix-abl elf and manifest differ"
[[ $(ablkey MICROOS_ABL_ADMITTED) == "$ablsum" ]] || fail "rocknix-abl admitted hash is not the payload"
(cd "$abl" && sha256sum -c abl_signed-SM8250.elf.sha256 > /dev/null) || fail "rocknix-abl elf fails its .sha256"
[[ $(head -n 1 "$abl/releases.tsv") == "$(printf 'order\tversion\tsoc\tlength\tsha256')" ]] \
  || fail "rocknix-abl releases.tsv header"
ablrows=$(awk -F'\t' -v v="$(ablkey MICROOS_ABL_VERSION)" -v l="$(ablkey MICROOS_ABL_LENGTH)" -v s="$ablsum" \
  '$2 == v && $3 == "SM8250" && $4 == l && $5 == s' "$abl/releases.tsv")
[[ $(grep -c . <<<"$ablrows") -eq 1 ]] || fail "rocknix-abl releases.tsv rows for the payload: $ablrows"
abltop=$(awk -F'\t' 'NR > 1 && $1 + 0 >= m { m = $1 + 0; v = $2 } END { print v }' "$abl/releases.tsv")
[[ $(ablkey MICROOS_ABL_VERSION) == "$abltop" ]] || fail "rocknix-abl manifest version is not the highest order row"
[[ ! -e $abl/write ]] || fail "the ABL enable flag /usr/lib/microos/abl/write is in the image"
for p in gamescope gamescope-session gamescope-session-steam; do
  [[ $(rpm -q --qf '%{VENDOR}' "$p") == MicroOS ]] || fail "$p is not the MicroOS build"
done
[[ -z $(rpm -qa 'kwin*' 'plasma*' xorg-x11-server-Xorg fedora-logos) ]] \
  || fail "desktop rpms installed: $(rpm -qa 'kwin*' 'plasma*' xorg-x11-server-Xorg fedora-logos | tr '\n' ' ')"
[[ $(readlink /etc/systemd/system/display-manager.service) == */sddm.service ]] || fail "display-manager.service is not sddm"
for f in /etc/subuid /etc/subgid; do
  [[ $(< "$f") == micro:524288:65536 ]] || fail "$f is not micro:524288:65536"
  [[ $(stat -c '%a %U %G' "$f") == '644 root root' ]] || fail "$f mode or owner"
done
for p in hyprland hyprutils hyprlang hyprgraphics hyprwire hyprcursor aquamarine hyprgrass; do
  [[ $(rpm -q --qf '%{VENDOR}' "$p") == MicroOS ]] || fail "$p is not the MicroOS build"
done
mapfile -t hyprutils < <(find /usr/lib64 -maxdepth 1 -name 'libhyprutils.so.*' | grep -E '\.so\.[0-9]+$')
[[ ${#hyprutils[@]} -eq 1 ]] || fail "expected one libhyprutils SONAME, found ${hyprutils[*]}"
for b in /usr/bin/Hyprland /usr/bin/hyprctl /usr/lib64/libhyprgrass.so; do
  [[ -f $b ]] || fail "$b missing"
  ! ldd "$b" | grep -q 'not found' || fail "$b has unresolved libraries"
done
command -v wvkbd-mobintl >/dev/null || fail "wvkbd-mobintl is not on PATH"
! command -v hyprpm >/dev/null || fail "hyprpm is installed"
hyprjson=$(Hyprland --version-json) || fail "Hyprland --version-json failed"
grep -q 0aa6745f705f2c4b0a5004eb019ef76e5bbdb426 <<< "$hyprjson" \
  || fail "Hyprland --version-json does not name 0aa6745f705f2c4b0a5004eb019ef76e5bbdb426"
rpm -q mako foot grim xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk xorg-x11-server-Xwayland >/dev/null \
  || fail "spike desktop rpms missing"
rt=$(mktemp -d)
chown 1000:1000 "$rt"
chmod 700 "$rt"
verify=$(XDG_RUNTIME_DIR=$rt setpriv --reuid=1000 --regid=1000 --clear-groups \
  Hyprland --verify-config --config /usr/share/microos/hypr/hyprland.lua 2>&1) \
  || fail "Hyprland --verify-config: $verify"
rm -rf "${rt:?}"

for p in es-de microemu; do
  [[ $(rpm -q --qf '%{VENDOR}' "$p") == MicroOS ]] || fail "$p is not the MicroOS build"
done
for b in /usr/bin/es-de /usr/bin/es-pdf-convert /usr/bin/retroarch; do
  ! ldd "$b" | grep -q 'not found' || fail "$b has unresolved libraries"
done
[[ $(rpm -qf --qf '%{VENDOR}' /usr/bin/retroarch) == 'Fedora Project' ]] || fail "retroarch is not Fedora's"
rpm -q gtk3 python3-gobject python3-cairo pango xprop >/dev/null || fail "MicroEMU OSD rpms missing"
[[ $(stat -c '%a %U' /usr/libexec/microos/microos-openh264) == '755 root' ]] || fail "microos-openh264 mode"
for c in curl rpmkeys rpm rpm2cpio cpio python3; do
  command -v "$c" >/dev/null || fail "$c is not on PATH (microos-openh264)"
done
python3 -c 'from compression import zstd' || fail "python3 has no compression.zstd (microos-openh264)"
grep -qx 'ExecStart=/usr/libexec/microos/microos-openh264' /usr/lib/systemd/system/microos-openh264.service || fail "microos-openh264.service ExecStart"
for kv in User=microos-openh264 Group=microos-openh264 StateDirectory=microos/openh264 StateDirectoryMode=0755 MemoryMax=512M; do
  grep -qx "$kv" /usr/lib/systemd/system/microos-openh264.service || fail "microos-openh264.service lacks $kv"
done
grep -qx 'u microos-openh264 - "MicroOS openh264 fetch" /var/lib/microos/openh264 /usr/sbin/nologin' /usr/lib/sysusers.d/microos-openh264.conf \
  || fail "sysusers has no microos-openh264"
grep -qx 'CapabilityBoundingSet=' /usr/lib/systemd/system/microos-openh264.service || fail "microos-openh264.service keeps capabilities"
[[ $(systemctl is-enabled microos-openh264.timer) == enabled ]] || fail "microos-openh264.timer is not enabled"
h264db=$(mktemp -d)
rpmkeys --dbpath "$h264db" --import /usr/share/microos/openh264/RPM-GPG-KEY-fedora-44-primary || fail "openh264 key does not import"
[[ $(rpm --dbpath "$h264db" -q gpg-pubkey --qf '%{VERSION}\n') == 36f612dcf27f7d1a48a835e4dbfcf71c6d9f90a6 ]] \
  || fail "openh264 key is not the Fedora 44 primary key"
cmp -s /usr/share/microos/openh264/RPM-GPG-KEY-fedora-44-primary /etc/pki/rpm-gpg/RPM-GPG-KEY-fedora-44-primary \
  || fail "openh264 key differs from fedora-gpg-keys"
rm -rf "$h264db"
[[ ! -e /usr/lib/microemu && ! -e /usr/lib/armada && ! -e /usr/lib/extension-release.d/extension-release.microemu ]] \
  || fail "MicroEMU sysext or bundled tree left"
elf=$(rpm -ql microemu | python3 -c '
import os, sys
for p in sys.stdin.read().splitlines():
    if os.path.isfile(p) and not os.path.islink(p) and open(p, "rb").read(4) == b"\x7fELF":
        print(p)
')
[[ -z $elf ]] || fail "microemu ships ELF files: $elf"
emucores=$(python3 - <<'PY'
import xml.etree.ElementTree as ET
text = open("/usr/share/microemu/es-de/es_systems.xml").read()
for c in ET.fromstring("<root>" + text.split("?>", 1)[-1] + "</root>").iter("command"):
    w = (c.text or "").split()
    if w and w[0] == "/usr/libexec/microemu/bin/retroarch" and "-L" in w:
        print(w[w.index("-L") + 1])
    elif w:
        print(w[0])
PY
) || fail "cannot read es_systems.xml"
[[ -n $emucores ]] || fail "es_systems.xml has no commands"
while read -r f; do
  [[ -f $f && ( $f == *.so || -x $f ) ]] || fail "es_systems.xml runs $f, which is missing"
  [[ $f != /usr/lib64/libretro/* || $(rpm -qf --qf '%{VENDOR}' "$f") == 'Fedora Project' ]] || fail "$f is not from a Fedora core package"
done < <(sort -u <<< "$emucores")
hits=$(grep -rlE 'armada|/run/armada|session-control|date \+%s|EPOCHREALTIME' /usr/libexec/microemu /usr/bin/microemu-* \
  /usr/lib/microos/sessions.d/microemu.conf \
  /usr/lib/microos/hotkeys.d/microemu.conf /usr/share/gamescope-session-plus/sessions.d/microemu /usr/share/microemu/retroarch || true)
[[ -z $hits ]] || fail "Armada names or wall clock waits in MicroEMU files: $hits"
[[ -d /usr/share/microemu/android/steam-empty && ! -L /usr/share/microemu/android/steam-empty \
  && -z $(find /usr/share/microemu/android/steam-empty -mindepth 1) ]] \
  || fail "/usr/share/microemu/android/steam-empty is not an empty dir"

rpm -q podman passt catatonit attr jq android-tools util-linux util-linux-core procps-ng ncurses iproute inotify-tools which \
  >/dev/null || fail "Lepton host rpms missing"
for c in podman pasta setpgid flock pgrep pkill tput setfattr inotifywait which jq ip adb systemctl awk sha256sum timeout \
  realpath readlink xargs; do
  command -v "$c" >/dev/null || fail "$c is not on PATH (Lepton)"
done
! command -v avahi-publish-service >/dev/null || fail "avahi-publish-service is on PATH"
! compgen -G '/usr/share/steam/compatibilitytools.d/lepton*' >/dev/null || fail "a Lepton compat tool in /usr/share/steam/compatibilitytools.d"
[[ -z $(find /etc/systemd /usr/lib/systemd -name usr-share-guestos-android.mount) ]] || fail "usr-share-guestos-android.mount in the image"
adb=/usr/lib/android-sdk/platform-tools/adb
[[ -L $adb && $adb -ef /usr/bin/adb ]] || fail "$adb does not resolve to /usr/bin/adb"
[[ $(stat -c '%a %U %G' /usr/bin/steamvr) == '755 root root' ]] || fail "/usr/bin/steamvr mode or owner"
! grep -qi armada /usr/bin/steamvr || fail "/usr/bin/steamvr names Armada"
for v in 'path .local/share/microos-lepton/steamvr/runtime' 'configpath .local/share/microos-lepton/steamvr/config' \
  'logpath .local/state/microos-lepton/steamvr-logs'; do
  vrdir=$(env -u XDG_DATA_HOME -u XDG_STATE_HOME HOME="$tmp/steamvr" steamvr "${v%% *}") || fail "steamvr ${v%% *} failed"
  [[ $vrdir == "$tmp/steamvr/${v#* }" && -d $vrdir ]] || fail "steamvr ${v%% *} printed $vrdir"
done
[[ $(env XDG_DATA_HOME="$tmp/steamvr/data" HOME="$tmp/steamvr" steamvr configpath) == "$tmp/steamvr/data/microos-lepton/steamvr/config" ]] \
  || fail "steamvr configpath ignores XDG_DATA_HOME"
[[ $(env XDG_STATE_HOME="$tmp/steamvr/state" HOME="$tmp/steamvr" steamvr logpath) == "$tmp/steamvr/state/microos-lepton/steamvr-logs" ]] \
  || fail "steamvr logpath ignores XDG_STATE_HOME"
[[ $(cd "$tmp" && env XDG_DATA_HOME=data HOME="$tmp/steamvr" steamvr path) == "$tmp/steamvr/.local/share/microos-lepton/steamvr/runtime" ]] \
  || fail "steamvr path takes a relative XDG_DATA_HOME"
[[ $(cd "$tmp" && env XDG_STATE_HOME=state HOME="$tmp/steamvr" steamvr logpath) == "$tmp/steamvr/.local/state/microos-lepton/steamvr-logs" ]] \
  || fail "steamvr logpath takes a relative XDG_STATE_HOME"
[[ ! -e $tmp/data && ! -e $tmp/state ]] || fail "steamvr made a dir from a relative XDG value"
rc=0
env HOME="$tmp/steamvr" steamvr launch >/dev/null 2>&1 || rc=$?
[[ $rc == 1 ]] || fail "steamvr launch exited $rc, not 1"
[[ $(rpm -q --qf '%{VENDOR}' microos-android-guestos) == MicroOS ]] || fail "microos-android-guestos is not the MicroOS build"
guestos=/usr/share/guestos/android
[[ -d $guestos && ! -L $guestos ]] || fail "$guestos missing"
lsfglayer=/usr/share/guestos/android-lsfg/vulkan/libVkLayer_lsfg.so
[[ -f $lsfglayer && ! -L $lsfglayer ]] || fail "$lsfglayer missing"
while IFS= read -r f; do
  owners=$(rpm -qf --qf '%{NAME}\n' "$f" | sort -u | paste -sd' ' || true)
  [[ $owners == microos-android-guestos ]] || fail "$f is owned by $owners"
done < <(find "$guestos" /usr/share/guestos/android-lsfg)
! grep -rqi armada "$guestos" /usr/share/guestos/android-lsfg /usr/share/vulkan/guestos-android || fail "guestos files name Armada"
mapfile -t fzid < <(find /usr/share/vulkan -name '*.json' -type f -print0 | xargs -0 jq -r '.. | objects
  | select(.library_path? | type == "string" and endswith("libVkLayer_fossilize.so")) | .name?' | grep -v '^null$')
[[ ${#fzid[@]} == 1 && ${fzid[0]} == VK_LAYER_fossilize ]] || fail "Fossilize layer ids under /usr/share/vulkan: ${fzid[*]}"
fzlib=$(jq -r .layer.library_path /usr/share/vulkan/guestos-android/VkLayer_fossilize.json)
[[ $fzlib == "$guestos/vendor/vulkan_layers/libVkLayer_fossilize.so" && -f $fzlib ]] || fail "Fossilize layer JSON names $fzlib"
[[ $(< "$guestos/vendor/etc/init/microos-noubwc.rc") == $'on early-init\n    setprop debug.mesa.tu.debug noubwc' ]] \
  || fail "microos-noubwc.rc content"
[[ ! -e $guestos/system/bin/cmd ]] || fail "a second guest cmd under $guestos"
[[ $(< /usr/share/microos-android/display) == $'width=960\nheight=640\ndensity=213\nubwc=0' ]] || fail "/usr/share/microos-android/display"
[[ $(rpm -q --qf '%{VENDOR}' microos-android-guest-apks) == MicroOS ]] ||
  fail "microos-android-guest-apks is not the MicroOS build"
! rpm -q microos-android-guest-systemui > /dev/null 2>&1 || fail "microos-android-guest-systemui is installed"
[[ ! -e /usr/share/microos-android/overlay.d ]] || fail "/usr/share/microos-android/overlay.d is in the image"
guestfiles=/usr/share/microos-android/overlay
guestlist=/usr/share/microos-android/overlay.manifest
[[ $(rpm -qf --qf '%{NAME}' "$guestlist" 2>/dev/null) == microos-android-guest-apks ]] ||
  fail "$guestlist is not microos-android-guest-apks's"
guestset=$(printf '%s\n' '0755 system/bin/hw/android.hardware.lights-service.microos' \
  '0755 system/bin/hw/android.hardware.vibrator-service.microos' \
  '0644 system/etc/init/android.hardware.lights-service.microos.rc' \
  '0644 system/etc/init/android.hardware.vibrator-service.microos.rc' \
  '0644 system/etc/vintf/manifest/android.hardware.lights-service.microos.xml' \
  '0644 system/etc/vintf/manifest/android.hardware.vibrator-service.microos.xml' \
  '0644 system/priv-app/MicroOsHelper/MicroOsHelper.apk' \
  '0644 system/product/overlay/MicroOsDisplay/MicroOsDisplayOverlay.apk' \
  '0644 system/product/overlay/MicroOsTelephony/MicroOsTelephonyOverlay.apk' \
  '0644 vendor/etc/audio_policy_volumes.xml' '0644 vendor/etc/vintf/manifest.xml' \
  '0644 vendor/lib64/hw/audio.primary.waydroid.so' '0644 vendor/lib64/hw/hwcomposer.waydroid.so' \
  '0644 vendor_extra/etc/seccomp_policy/mediaswcodec.policy')
[[ $(cut -d' ' -f2- "$guestlist") == "$guestset" ]] ||
  fail "$guestlist does not list the lights and vibrator HALs, the helper, the display and telephony overlays," \
    "the volume curves, the VINTF manifest, the audio HAL, the composer and the media.swcodec seccomp policy"
vendorpin=$(sed -n 's/^VENDOR_SHA256=//p' /usr/share/microos-android/images.env)
[[ -n $vendorpin && $(< /usr/share/microos-android/overlay.vendor) == "VENDOR_SHA256=$vendorpin" ]] ||
  fail "/usr/share/microos-android/overlay.vendor is not made for the vendor image images.env pins"
while read -r sum mode path; do
  [[ -f $guestfiles/$path && ! -L $guestfiles/$path ]] || fail "$guestfiles/$path missing"
  [[ $(rpm -qf --qf '%{NAME}' "$guestfiles/$path" 2>/dev/null) == microos-android-guest-apks ]] ||
    fail "$guestfiles/$path is not microos-android-guest-apks's"
  [[ $(sha256sum < "$guestfiles/$path") == "$sum  -" && $(stat -c %04a "$guestfiles/$path") == "$mode" ]] ||
    fail "$guestfiles/$path does not match $guestlist"
done < "$guestlist"
[[ $(find "$guestfiles" -type f | wc -l) == $(wc -l < "$guestlist") ]] ||
  fail "$guestfiles holds files $guestlist does not list"

rpm -q waydroid lxc >/dev/null || fail "waydroid or lxc missing"
for c in waydroid lxc-start; do
  command -v "$c" >/dev/null || fail "$c missing, Waydroid needs it"
done
! command -v waydroid-sensord >/dev/null || fail "waydroid-sensord is on the PM2, its sensor source is not proven"
for f in Waydroid.desktop waydroid.market.desktop waydroid.app.install.desktop; do
  [[ ! -e /usr/share/applications/$f ]] || fail "/usr/share/applications/$f is in the image"
done
[[ $(readlink /usr/share/waydroid-extra/images) == /var/lib/microos-android/images/current ]] ||
  fail "/usr/share/waydroid-extra/images is not the link to /var/lib/microos-android/images/current"
[[ $(< /usr/lib/tmpfiles.d/microos-waydroid.conf) == $'d /var/cache/lxc 0755 root root -\nd /var/lib/lxc 0755 root root -\nd /var/lib/lxcfs 0755 root root -\nd /var/lib/waydroid 0755 root root -\nd /run/microos-android 0755 root root -\nf /run/microos-android/images.lock 0644 root root -\nd /var/lib/microos-android/images 0755 root root -\nd /var/cache/microos-android/images 0755 root root -' ]] \
  || fail "tmpfiles microos-waydroid.conf"
[[ ! -e /var/lib/waydroid ]] || fail "/var/lib/waydroid is in the image, tmpfiles makes it"
[[ $(systemctl is-enabled waydroid-container.service) == disabled ]] ||
  fail "waydroid-container.service is $(systemctl is-enabled waydroid-container.service), D-Bus activation starts it"
grep -qx 'SystemdService=waydroid-container.service' /usr/share/dbus-1/system-services/id.waydro.Container.service ||
  fail "id.waydro.Container.service does not activate waydroid-container.service"
[[ $(systemctl is-enabled dev-binderfs.mount) == enabled ]] || fail "dev-binderfs.mount is not enabled"
grep -qx 'Type=binder' /usr/lib/systemd/system/dev-binderfs.mount || fail "dev-binderfs.mount is not a binder mount"
wcb=/usr/lib/waydroid/data/configs/config_base
[[ $(sha256sum < "$wcb") == 'e42a696066defbcd5fd12528404cb2342b3bcc27ff337a1e94c7565fd35cf31b  -' ]] ||
  fail "$wcb is not waydroid-1.6.3-1.fc44's file plus allow a, the block deny and the c 1:1 and c 1:4 denies"
wih=/usr/lib/waydroid/tools/interfaces/IHardware.py
[[ $(sha256sum < "$wih") == '989512f352217ca9011d2008799c1df5e8d08ac8a0ad88ecfd6752cb4cd2f690  -' ]] ||
  fail "$wih is not waydroid-1.6.3-1.fc44's file with the caller gate (uid 0 or 1000, never upgrade)"
! compgen -G '/usr/lib/waydroid/tools/interfaces/__pycache__/IHardware.*' > /dev/null ||
  fail "IHardware bytecode from before the caller gate is in the image"
dropin=$(printf '%s\n' '[Unit]' 'Before=systemd-user-sessions.service' '' '[Service]' \
  'ExecStartPre=/usr/libexec/microos/microos-android-guard' 'ExecStartPre=/usr/libexec/microos/microos-android-overlay')
[[ $(< /usr/lib/systemd/system/waydroid-container.service.d/10-microos.conf) == "$dropin" ]] ||
  fail "waydroid-container.service.d/10-microos.conf"
[[ $(stat -c %a /usr/libexec/microos/microos-android-guard) == 755 ]] || fail "microos-android-guard is not 755"
[[ $(stat -c %a /usr/libexec/microos/microos-android-overlay) == 755 ]] || fail "microos-android-overlay is not 755"
mkdir "$tmp/overlay"
out=$(MICROOS_WAYDROID_OVERLAY=$tmp/overlay MICROOS_ANDROID_OVERLAY_STATE=$tmp/overlay.manifest \
  /usr/libexec/microos/microos-android-overlay) || fail "microos-android-overlay exited $? on an empty overlay"
[[ $out == "microos-android-overlay: $(wc -l < "$guestlist") files, $(wc -l < "$guestlist") copied, 0 removed" ]] ||
  fail "microos-android-overlay printed: $out"
cmp -s <(grep -v ' vendor_extra/' "$guestlist") "$tmp/overlay.manifest" &&
  cmp -s <(grep ' vendor_extra/' "$guestlist") "$tmp/overlay.vendor_extra.manifest" ||
  fail "microos-android-overlay did not record $guestlist"
while read -r _ mode path; do
  cmp -s "$guestfiles/$path" "$tmp/overlay/$path" && [[ $(stat -c %04a "$tmp/overlay/$path") == "$mode" ]] ||
    fail "microos-android-overlay did not place $path"
done < "$guestlist"
command -v nft >/dev/null || fail "nft missing, the Waydroid bridge and its forward policy need it"
for c in NF_NAT NF_TABLES NF_TABLES_INET NFT_CT NFT_MASQ NFT_NAT NFT_REJECT; do
  grep -qx "CONFIG_$c=[my]" "/usr/lib/modules/$kver/config" || fail "the kernel has no CONFIG_$c, the Waydroid bridge and shared connections need it"
done
[[ $(< /usr/share/microos/waydroid-forward.nft) == $'destroy table inet microos_waydroid\ntable inet microos_waydroid {\n\tchain prerouting {\n\t\ttype filter hook prerouting priority filter; policy accept;\n\t\tiifname "waydroid0" udp sport 5353 @th,80,1 1 drop\n\t\tiifname "waydroid0" udp sport 5353 @th,128,16 != 0 drop\n\t}\n\tchain input {\n\t\ttype filter hook input priority filter; policy accept;\n\t\tiifname != "waydroid0" accept\n\t\tct state established,related accept\n\t\ticmp type echo-request accept\n\t\tudp dport { 53, 67 } accept\n\t\ttcp dport 53 accept\n\t\tip daddr 224.0.0.251 udp dport 5353 accept\n\t\tdrop\n\t}\n\tchain forward {\n\t\ttype filter hook forward priority filter; policy accept;\n\t\tmeta nfproto ipv4 ct state != { established, related } meta mark set meta mark | 0x10000000\n\t\tiifname "waydroid0" oifname "wl*" accept\n\t\tiifname "wl*" oifname "waydroid0" ct state established,related accept\n\t\tiifname "waydroid0" drop\n\t\toifname "waydroid0" drop\n\t\tip saddr 192.168.240.0/24 drop\n\t}\n\tchain postrouting {\n\t\ttype filter hook postrouting priority srcnat + 1; policy accept;\n\t\tmeta mark & 0x10000000 == 0 accept\n\t\tct status snat meta mark set meta mark & 0xefffffff accept\n\t\tct status dnat meta mark set meta mark & 0xefffffff accept\n\t\tdrop\n\t}\n}' ]] \
  || fail "waydroid-forward.nft does not keep waydroid0 to Wi-Fi and to DHCP, DNS, ping and mDNS on the host, or lets a connection through that is not shared"
[[ $(systemctl is-enabled microos-waydroid-forward.service) == enabled ]] || fail "microos-waydroid-forward.service is not enabled"
systemctl cat microos-waydroid-forward.service | grep -qx 'ExecStart=/usr/sbin/nft -f /usr/share/microos/waydroid-forward.nft' ||
  fail "microos-waydroid-forward.service does not load waydroid-forward.nft"
[[ $(stat -c %a /usr/libexec/microos/microos-mdns-relay) == 755 ]] || fail "microos-mdns-relay is not 755"
for l in BindsTo=sys-subsystem-net-devices-waydroid0.device WantedBy=sys-subsystem-net-devices-waydroid0.device \
  'ExecStart=/usr/libexec/microos/microos-mdns-relay wlp1s0 waydroid0' DynamicUser=yes CapabilityBoundingSet= \
  'RestrictAddressFamilies=AF_INET AF_NETLINK' SystemCallFilter=@system-service MemoryDenyWriteExecute=yes; do
  systemctl cat microos-mdns-relay.service | grep -qxF "$l" || fail "microos-mdns-relay.service lacks $l"
done
[[ $(systemctl is-enabled microos-mdns-relay.service) == enabled \
  && -L /etc/systemd/system/sys-subsystem-net-devices-waydroid0.device.wants/microos-mdns-relay.service ]] \
  || fail "microos-mdns-relay.service is not wanted by sys-subsystem-net-devices-waydroid0.device"
! grep -qE '^ *enable-reflector *= *yes' /etc/avahi/avahi-daemon.conf 2>/dev/null \
  || fail "avahi reflects mDNS, the relay forwards it"
[[ $(< /usr/share/microos-android/images.env) == $'SET=los20av-20260927-20261022\nSYSTEM_URL=https://sourceforge.net/projects/waydroid/files/images/system/lineage/waydroid_arm64_only/lineage-20.0-20260927-VANILLA-waydroid_arm64_only-system.zip/download\nSYSTEM_SIZE=733009660\nSYSTEM_SHA256=a7806741ea8ca5be917d0c66b031d97a60abb7a95031ca5b35c40620b6273ccd\nVENDOR_URL=https://sourceforge.net/projects/waydroid/files/images/vendor/waydroid_arm64_only/lineage-20.0-20261022-MAINLINE-waydroid_arm64_only-vendor.zip/download\nVENDOR_SIZE=77356908\nVENDOR_SHA256=b634f6376cd20accfa835a78381e16f076057f8ca9a538a17282f25af04b44cc' ]] \
  || fail "images.env is not the VANILLA system and MAINLINE vendor of the arm64_only set"
[[ $(stat -c %a /usr/libexec/microos/microos-android-images) == 755 ]] || fail "microos-android-images is not 755"
[[ $(systemctl is-enabled microos-android-images.service) == enabled ]] || fail "microos-android-images.service is not enabled"
[[ $(systemctl is-enabled microos-android-images-net.path) == enabled ]] || fail "microos-android-images-net.path is not enabled"
for l in Type=exec 'After=network-online.target microos-android-images-net.path' StartLimitIntervalSec=0 'ExecCondition=/usr/libexec/microos/microos-android-images --startable' ExecStart=/usr/libexec/microos/microos-android-images Nice=19 IOSchedulingClass=idle RuntimeMaxSec=3h; do
  systemctl cat microos-android-images.service | grep -qxF "$l" || fail "microos-android-images.service lacks $l"
done
systemctl cat microos-android-images-net.path | grep -qxF PathChanged=/run/systemd/resolve/resolv.conf ||
  fail "microos-android-images-net.path does not watch the name servers"
for l in StartLimitIntervalSec=0 'ExecCondition=/usr/libexec/microos/microos-android-images --unfetched' \
  'ExecStart=-/usr/bin/chronyc waitsync 12 0 0 5' 'ExecStart=/usr/bin/systemctl start --no-block microos-android-images.service'; do
  systemctl cat microos-android-images-net.service | grep -qxF "$l" || fail "microos-android-images-net.service lacks $l"
done
grep -qF 'props=("ro.sf.lcd_density=$density" ro.adb.secure=1 ro.debuggable=1 persist.waydroid.suspend=false persist.waydroid.fake_wifi=com.android.systemui)' \
  /usr/libexec/microos/microos-android-images || fail "microos-android-images does not set the adb, debuggable, suspend and fake Wi-Fi props"
grep -qxF 'props+=(debug.stagefright.ccodec=4)' /usr/libexec/microos/microos-android-images ||
  fail "microos-android-images does not turn Codec2 on"
for c in flock unzip debugfs df lxc-info sha256sum getent timeout chronyc; do
  command -v "$c" >/dev/null || fail "$c missing, microos-android-images needs it"
done
[[ -x /usr/libexec/microos/microos-fetch ]] || fail "microos-fetch missing, microos-android-images needs it"
[[ $(/usr/libexec/microos/microos-android-images --stamp) =~ ^[0-9a-f]{64}$ ]] || fail "microos-android-images --stamp does not print a sha256"
systemctl --global cat gamescope-session-plus@android.service | grep -qxF Wants=microos-android-pad.service \
  || fail "gamescope-session-plus@android.service does not want microos-android-pad.service"

seedrpm=(/seed-rpm/microos-steam-seed-*.aarch64.rpm)
[[ ${#seedrpm[@]} -eq 1 && -f ${seedrpm[0]} ]] || fail "expected one microos-steam-seed RPM in /seed-rpm"
! rpm -q microos-steam-seed >/dev/null 2>&1 || fail "microos-steam-seed is installed as an RPM"
[[ $(rpm -qp --qf '%{FILEDIGESTALGO}' "${seedrpm[0]}") == 8 ]] || fail "seed RPM file digests are not sha256"
[[ -f /usr/share/microos-seed/steam-seed.tar.zst ]] || fail "seed tar missing"
while IFS='|' read -r path digest mode; do
  if [[ $mode == 100* ]]; then
    [[ $(sha256sum < "$path" | cut -d' ' -f1) == "$digest" ]] || fail "$path differs from the seed RPM"
    [[ $(stat -c '%a' "$path") == "${mode: -3}" ]] || fail "$path mode differs from the seed RPM"
  else
    [[ -d $path ]] || fail "$path missing"
  fi
done < <(rpm -qp --qf '[%{FILENAMES}|%{FILEDIGESTS}|%{FILEMODES:octal}\n]' "${seedrpm[0]}")
[[ $(find /usr/share/microos-seed -mindepth 1 | sort) == "$(rpm -qlp "${seedrpm[0]}" | grep '^/usr/share/microos-seed/' | sort)" ]] \
  || fail "/usr/share/microos-seed holds files outside the seed RPM"
for f in /usr/libexec/microos/microos-slpi-sensors /usr/lib/systemd/system-sleep/microos-hexagonrpcd; do
  [[ -f $f && ! -L $f && $(stat -c '%a %U %G' "$f") == '755 root root' ]] || fail "$f missing, mode or owner"
done
command -v hexagonrpcd >/dev/null || fail "hexagonrpcd is not on PATH"
slpirules=/usr/lib/udev/rules.d/70-microos-slpi.rules
for r in 'SUBSYSTEM=="remoteproc", ATTR{name}=="slpi", TAG+="systemd", ENV{SYSTEMD_WANTS}+="microos-slpi-sensors.service"' \
  'SUBSYSTEM=="misc", KERNEL=="fastrpc-sdsp", GROUP="hexagonrpc", MODE="0660", TAG+="systemd", ENV{SYSTEMD_WANTS}+="microos-hexagonrpcd.service"'; do
  grep -qxF "$r" "$slpirules" || fail "$slpirules lacks $r"
done
grep -qx 'ExecStart=/usr/bin/hexagonrpcd -f /dev/fastrpc-sdsp -d sdsp -s -R /var/lib/microos/slpi/current/hexagonfs' \
  /usr/lib/systemd/system/microos-hexagonrpcd.service || fail "microos-hexagonrpcd.service ExecStart"
grep -qx 'DynamicUser=yes' /usr/lib/systemd/system/microos-hexagonrpcd.service || fail "microos-hexagonrpcd.service is not DynamicUser"
grep -qx 'd /var/lib/microos/slpi 0755 root root -' /usr/lib/tmpfiles.d/microos.conf || fail "tmpfiles lacks /var/lib/microos/slpi"
f=/usr/libexec/microos/microos-bt-address
[[ -f $f && ! -L $f && $(stat -c '%a %U %G' "$f") == '755 root root' ]] || fail "$f missing, mode or owner"
command -v btmgmt >/dev/null || fail "btmgmt is not on PATH"
f=/usr/lib/systemd/system-sleep/microos-bt-sleep
[[ -f $f && ! -L $f && $(stat -c '%a %U %G' "$f") == '755 root root' ]] || fail "$f missing, mode or owner"
grep -qxF 'SUBSYSTEM=="bluetooth", KERNEL=="hci0", TAG+="systemd", ENV{SYSTEMD_WANTS}+="microos-bt-address.service"' \
  /usr/lib/udev/rules.d/70-microos-bt.rules || fail "70-microos-bt.rules lacks the hci0 rule"
grep -qx 'Before=bluetooth.service' /usr/lib/systemd/system/microos-bt-address.service || fail "microos-bt-address.service is not before bluetooth.service"
. "$repo/packages/networkmanager/SOURCE.env"
[[ $(< /usr/lib/NetworkManager/conf.d/10-microos.conf) == $'[keyfile]\npath=/var/lib/NetworkManager/system-connections\n\n[connection-microos]\nconnection.auth-retries=5' ]] \
  || fail "NetworkManager 10-microos.conf"
while read -r n r; do
  [[ $r == "$NETWORKMANAGER_EVR.microos" ]] || fail "$n is $r, pin $NETWORKMANAGER_EVR.microos"
done < <(rpm -q --qf '%{NAME} %{VERSION}-%{RELEASE}\n' NetworkManager NetworkManager-{cloud-setup,libnm,tui,wifi})
[[ $(< /usr/lib/systemd/system.conf.d/50-microos.conf) == $'[Manager]\nRuntimeWatchdogSec=30s\nRuntimeWatchdogPreSec=5s\nRuntimeWatchdogPreGovernor=panic\nRebootWatchdogSec=off' ]] \
  || fail "system.conf.d 50-microos.conf"
grep -qx 'w /sys/power/pm_freeze_timeout - - - - 5000' /usr/lib/tmpfiles.d/microos.conf ||
  fail "tmpfiles leaves the freezer its 20 s, the watchdog would end a failed sleep"
[[ $(systemctl is-enabled systemd-pstore.service) == enabled ]] || fail "systemd-pstore.service is not enabled, a crash log would stay in the ramoops region"
rpm -q plymouth plymouth-scripts plymouth-plugin-script >/dev/null || fail "plymouth rpms missing"
while read -r n r; do
  [[ $r == *.microos ]] || fail "$n release $r is not ours"
done < <(rpm -qa --qf '%{NAME} %{RELEASE}\n' 'plymouth*')
retain='Closing FB %u (retaining)'
grep -qaF "$retain" /usr/lib64/plymouth/renderers/drm.so || fail "renderers/drm.so lacks '$retain'"
for f in microos.plymouth microos.script wordmark.png starting.png updating.png micro-dap.png micro-emu.png steam-os.png \
  abl-prompt.png abl-updating.png abl-failed.png abl-unrestored.png; do
  [[ -f /usr/share/plymouth/themes/microos/$f ]] || fail "plymouth theme lacks $f"
done
while read -r h f; do
  [[ $(sha256sum "/usr/share/plymouth/themes/microos/$f" | cut -d' ' -f1) == "$h" ]] || fail "plymouth theme $f sha256"
done <<'EOF'
58bcb04911a993446f2c66125a5bcebff53cb77793729dde5137b790c8def530 wordmark.png
66710e9609fc93ca3c4beb90f72fabb561979f5118ab5b392f38b60602eabef4 starting.png
bcdf7ae9b099ff425628cce9233e68b88fc738d83f6690fae2f91535ba4510c8 updating.png
fc260da897c77c7f6cadedb5778a6cad3e9ffdd096e8e08ff660c58a23d2a316 micro-dap.png
1707d4b1dd3b21080243c5c1aaf3c5f69dabea01b34b94ba16645f07bfeab83b micro-emu.png
99de3f2ed66b6cba2a343ecba55c7a3c8ee50322c7f4ac856386e5ac4b30825c steam-os.png
b268d2792e6d715113f85378224a5fa6388e20f01ac0bea11cede9bfa2220b39 abl-prompt.png
ea49a1f0dde8ff617291a4bec28b58f51e9ffac441006daa82cb070aeba1a660 abl-updating.png
f2e8f9b01526031d99dea70a83b45651205a9ed9be5471e3daf8e6dbafde4ce9 abl-failed.png
d49f76b50c3757f7f8159693e30670108479f368fb1536fdbe1b1e7cec40b014 abl-unrestored.png
EOF
abltheme=/usr/share/plymouth/themes/microos
while read -r t v i; do
  grep -qxF "$v = Image(\"$i\");" "$abltheme/microos.script" || fail "microos.script does not load $i"
  [[ $(grep -A1 -F "text == \"$t\")" "$abltheme/microos.script") == "  else if (text == \"$t\")
    show($v);" ]] || fail "microos.script does not map $t to $v"
done <<'EOF'
microos-abl-prompt ablprompt abl-prompt.png
microos-abl-updating ablupdating abl-updating.png
microos-abl-failed ablfailed abl-failed.png
microos-abl-unrestored ablunrestored abl-unrestored.png
EOF
grep -A1 -F 'text == "microos-abl-skip")' "$abltheme/microos.script" | grep -qxF '    show(wordmark);' \
  || fail "microos.script does not map microos-abl-skip to the wordmark"
python3 - "$abltheme" <<'PY' || fail "an ABL splash PNG is not 8 bit RGB with two colours and 76 or 161 px high, or the prompt lacks a line"
import struct, sys, zlib
root = sys.argv[1]
want = {(0, 0, 0), (255, 255, 255)}
for name in ("abl-prompt.png", "abl-updating.png", "abl-failed.png", "abl-unrestored.png"):
    d = open(f"{root}/{name}", "rb").read()
    if d[:8] != b"\x89PNG\r\n\x1a\n":
        sys.exit(f"{name}: not a PNG")
    i, idat = 8, b""
    w = h = depth = ctype = inter = 0
    while i < len(d):
        n, t = struct.unpack(">I4s", d[i:i + 8])
        if t == b"IHDR":
            w, h, depth, ctype, comp, filt, inter = struct.unpack(">IIBBBBB", d[i + 8:i + 21])
        elif t == b"IDAT":
            idat += d[i + 8:i + 8 + n]
        i += 12 + n
    if (depth, ctype, inter) != (8, 2, 0) or h not in (76, 161):
        sys.exit(f"{name}: {w}x{h} depth {depth} type {ctype} interlace {inter}")
    raw = zlib.decompress(idat)
    stride = w * 3
    prev, pos, seen, ink = bytearray(stride), 0, set(), []
    for y in range(h):
        f = raw[pos]
        pos += 1
        line = bytearray(raw[pos:pos + stride])
        pos += stride
        for x in range(stride):
            a = line[x - 3] if x >= 3 else 0
            b = prev[x]
            c = prev[x - 3] if x >= 3 else 0
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + ((a + b) >> 1)) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        seen.update(tuple(line[x:x + 3]) for x in range(0, stride, 3))
        ink.append(any(line[i:i + 3] == b"\xff\xff\xff" for i in range(0, stride, 3)))
        prev = line
    if seen != want:
        sys.exit(f"{name}: colours {sorted(seen)[:4]}")
    if name == "abl-prompt.png" and not (any(ink[15:76]) and any(ink[100:161])):
        sys.exit(f"{name}: the two prompt lines are not both drawn")
PY
[[ $(< /etc/plymouth/plymouthd.conf) == $'[Daemon]\nTheme=microos\nShowDelay=0\nDeviceScale=1' ]] || fail "plymouthd.conf"
[[ $(plymouth-set-default-theme) == microos ]] || fail "plymouth default theme is $(plymouth-set-default-theme)"
for f in /usr/libexec/microos/microos-splash-quit /usr/libexec/microos/microos-splash-update \
  /usr/libexec/microos/microos-splash-switch /usr/libexec/microos/microos-splash-gate /usr/libexec/microos/microos-shm-reap; do
  [[ -f $f && ! -L $f && $(stat -c '%a %U %G' "$f") == '755 root root' ]] || fail "$f missing, mode or owner"
done
[[ -L /etc/systemd/system/display-manager.service.wants/microos-splash-quit.service ]] \
  || fail "microos-splash-quit.service is not wanted by display-manager.service"
[[ -f /usr/lib/systemd/system/microos-splash-switch.service ]] || fail "microos-splash-switch.service missing"
grep -qxF 'f /run/microos/splash.lock 0644 root root -' /usr/lib/tmpfiles.d/microos.conf || fail "tmpfiles lacks /run/microos/splash.lock"
pre=$(systemctl --global cat gamescope-session-plus@microdap.service | awk 'index($0, "ExecStartPre=") == 1 { v = substr($0, 14); if (v == "") n = 0; else l[++n] = v }
  END { for (i = 1; i <= n; i++) print l[i] }') || fail "systemctl --global cat gamescope-session-plus@microdap.service"
grep -qxF -- '-/usr/libexec/microos/microos-splash-gate' <<< "$pre" \
  || fail "effective gamescope-session-plus@microdap.service ExecStartPre lacks the splash gate: $pre"
for s in steam microdap microemu; do
  for k in ExecStartPre ExecStopPost; do
    v=$(systemctl --global cat "gamescope-session-plus@$s.service" | awk -v k="$k=" 'index($0, k) == 1 { v = substr($0, length(k) + 1); if (v == "") n = 0; else l[++n] = v }
      END { for (i = 1; i <= n; i++) print l[i] }') || fail "systemctl --global cat gamescope-session-plus@$s.service"
    grep -qxF -- '-/usr/bin/systemctl --user start --no-block microos-shm-reap-request.service' <<< "$v" \
      || fail "effective gamescope-session-plus@$s.service $k lacks the shm reap request with the - prefix: $v"
  done
done
for s in steam microdap microemu recovery; do
  unit=$(systemctl --global cat "gamescope-session-plus@$s.service") || fail "systemctl --global cat gamescope-session-plus@$s.service"
  for k in ExecStart ExecStartPre ExecStopPost; do
    v=$(awk -v k="$k=" 'index($0, k) == 1 { v = substr($0, length(k) + 1); if (v == "") n = 0; else l[++n] = v }
      END { for (i = 1; i <= n; i++) print l[i] }' <<< "$unit")
    if [[ $k == ExecStart ]]; then
      [[ $v == '/usr/share/gamescope-session-plus/gamescope-session-plus %i' ]] \
        || fail "effective gamescope-session-plus@$s.service ExecStart does not pass the instance as the client: $v"
    else
      grep -qxF -- '-/usr/bin/rm -f %t/gamescope-session-plus/%i.env' <<< "$v" \
        || fail "effective gamescope-session-plus@$s.service $k lacks the Wayland display file removal: $v"
    fi
  done
done
on=$'[Unit]\nOnSuccess=microos-shm-reap-request.service\nOnFailure=microos-shm-reap-request.service'
for d in app-steam-.scope.d microemu-game.scope.d; do
  [[ $(< "/usr/lib/systemd/user/$d/50-microos-shm-reap.conf") == "$on" ]] || fail "$d shm reap drop-in"
done
reaper=$(systemctl cat microos-shm-reap@1000.service) || fail "systemctl cat microos-shm-reap@1000.service"
for l in 'CapabilityBoundingSet=CAP_SYS_PTRACE CAP_DAC_READ_SEARCH CAP_SETUID' NoNewPrivileges=yes \
  ProtectSystem=strict TimeoutStartSec=30 ProtectHome=yes PrivateNetwork=yes RestrictAddressFamilies=AF_UNIX \
  ProtectKernelTunables=yes ProtectKernelModules=yes ProtectKernelLogs=yes ProtectControlGroups=yes RestrictNamespaces=yes \
  LockPersonality=yes SystemCallArchitectures=native RestrictSUIDSGID=yes; do
  grep -qxF "$l" <<< "$reaper" || fail "microos-shm-reap@.service lacks $l"
done
! grep -qE '^(PrivateDevices|ProtectProc|AmbientCapabilities|User)=' <<< "$reaper" || fail "microos-shm-reap@.service hides /dev/shm or /proc or drops CAP_SETUID"
[[ $(< /usr/share/polkit-1/rules.d/50-microos-shm-reap.rules) == 'polkit.addRule(function(action, subject) {
  if (action.id != "org.freedesktop.systemd1.manage-units" || subject.user != "micro") {
    return;
  }
  if (action.lookup("verb") == "start" && action.lookup("unit") == "microos-shm-reap@1000.service") {
    return polkit.Result.YES;
  }
});' ]] || fail "50-microos-shm-reap.rules"
quit="-/bin/sh -c '/usr/bin/plymouth deactivate || /usr/bin/plymouth quit'"
execs() {
  systemctl cat "$1" | awk -v k="$2=" 'index($0, k) == 1 { v = substr($0, length(k) + 1); if (v == "") n = 0; else l[++n] = v }
    END { for (i = 1; i <= n; i++) print l[i] }'
}
[[ $(< /usr/lib/microos/usb-console.conf) == $'gadget=enabled\nserial=pm2' ]] || fail "usb-console.conf"
[[ ! -e /etc/microos/usb-console && ! -e /var/lib/microos/usb-console ]] || fail "the image switches the USB console on"
[[ $(execs microos-usb-console.service ExecCondition) == '/usr/libexec/microos/microos-usb-console wanted' ]] \
  || fail "microos-usb-console.service ExecCondition: $(execs microos-usb-console.service ExecCondition)"
[[ $(execs serial-getty@ttyGS0.service ExecCondition) == '/usr/libexec/microos/microos-usb-console allowed' ]] \
  || fail "serial-getty@ttyGS0.service ExecCondition: $(execs serial-getty@ttyGS0.service ExecCondition)"
[[ $(execs serial-getty@ttyGS0.service StandardInput | tail -n 1) == null && -z $(execs serial-getty@ttyGS0.service TTYPath) ]] \
  || fail "serial-getty@ttyGS0.service gets its tty from systemd, which hangs without a PC"
! /usr/libexec/microos/microos-usb-console wanted || fail "the USB console is on in a plain image"
[[ $(execs bluetooth.service ExecStart) == "/usr/libexec/bluetooth/bluetoothd -P admin" ]] \
  || fail "effective bluetooth.service ExecStart: $(execs bluetooth.service ExecStart)"
[[ $(execs bluetooth.service ConfigurationDirectory) == bluetooth ]] || fail "bluetooth.service ConfigurationDirectory is not bluetooth"
btd=$(timeout 5 /usr/libexec/bluetooth/bluetoothd -n -d 2>&1 || true)
grep -qF 'parsing /etc/bluetooth/main.conf' <<< "$btd" && grep -qF 'General.Experimental = true' <<< "$btd" \
  || fail "bluetoothd does not read Experimental = true from /etc/bluetooth/main.conf"
! grep -qE 'Unknown (key|group)' <<< "$btd" || fail "bluetoothd rejects a key in /etc/bluetooth/main.conf: $(grep -E 'Unknown (key|group)' <<< "$btd")"
attempts=$(python3 -c 'from gi.repository import GLib
k = GLib.KeyFile()
k.load_from_file("/etc/bluetooth/main.conf", GLib.KeyFileFlags.NONE)
print(k.get_integer("Policy", "ReconnectAttempts"))') || fail "no Policy.ReconnectAttempts in /etc/bluetooth/main.conf"
[[ $attempts == 0 ]] || fail "Policy.ReconnectAttempts is $attempts"
! grep -rqs 'bluez5\.auto-connect' /usr/share/wireplumber /etc/wireplumber || fail "a WirePlumber config sets bluez5.auto-connect"
systemd-analyze cat-config systemd/logind.conf | grep -qx 'UserStopDelaySec=infinity' || fail "logind.conf lacks UserStopDelaySec=infinity"
starting="-/bin/sh -c '/usr/bin/plymouth display-message --text=microos-starting; /usr/bin/plymouth deactivate || /usr/bin/plymouth quit'"
[[ $(execs plymouth-quit.service ExecStart) == "$starting" ]] || fail "effective plymouth-quit.service ExecStart: $(execs plymouth-quit.service ExecStart)"
execs sddm.service ExecStartPre | grep -qxF -- "$quit" || fail "sddm.service has no plymouth deactivate ExecStartPre"
for u in plymouth-reboot plymouth-poweroff plymouth-halt; do
  [[ $(execs $u.service ExecStartPost) == $'-/usr/libexec/microos/microos-splash-update\n-/usr/bin/plymouth show-splash' ]] \
    || fail "effective $u.service ExecStartPost: $(execs $u.service ExecStartPost)"
done
while read -r u p; do
  [[ $p == -* || $p == /sys/* ]] && continue
  grep -qE "^d $p [0-7]+ " /usr/lib/tmpfiles.d/*.conf || fail "${u##*/} ReadWritePaths=$p has no tmpfiles line"
done < <(awk -F= '/^ReadWritePaths=/ { n = split($2, a, " "); for (i = 1; i <= n; i++) print FILENAME, a[i] }' \
  /usr/lib/systemd/system/microos-*)
leak=$(find / -xdev \( -path '*/qcom/sm8250/ayaneo/*' -o -type d \( -name slpi -o -name hexagonfs \) \
  -o -name slpi.mdt -o -name 'slpi.b[0-9][0-9]' \) -print -quit 2>/dev/null || true)
[[ -z $leak ]] || fail "SLPI firmware or HexagonFS tree in the image: $leak"
SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --man=no "${units[@]}" /usr/lib/systemd/system/steamos-manager.service \
  /usr/lib/systemd/system/sshd.service /usr/lib/systemd/system/bootc-generic-growpart.service \
  /usr/lib/systemd/system/ostree-finalize-staged.service /usr/lib/systemd/system/sddm.service \
  /usr/lib/systemd/system/plymouth-quit.service /usr/lib/systemd/system/plymouth-reboot.service \
  /usr/lib/systemd/system/plymouth-poweroff.service /usr/lib/systemd/system/plymouth-halt.service || fail "systemd-analyze verify"
mkdir -p "$tmp/xdg"
XDG_RUNTIME_DIR=$tmp/xdg SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --user --man=no \
  /usr/lib/systemd/user/microos-*.service /usr/lib/systemd/user/steamos-manager.service gamescope-session-plus@steam.service \
  /usr/lib/systemd/user/game.slice || fail "systemd-analyze verify --user"
SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --man=no microos-shm-reap@1000.service || fail "systemd-analyze verify microos-shm-reap@1000.service"
XDG_RUNTIME_DIR=$tmp/xdg SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --user --man=no microos-shm-reap-request.service \
  || fail "systemd-analyze verify --user microos-shm-reap-request.service"
XDG_RUNTIME_DIR=$tmp/xdg SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --user --man=no \
  /usr/lib/systemd/user/microos-steam-compat-refresh.path /usr/lib/systemd/user/microos-steam-compat-refresh.service \
  || fail "systemd-analyze verify --user microos-steam-compat-refresh"
systemctl --global cat gamescope-session-plus@steam.service | grep -qxF Wants=microos-steam-compat-refresh.path \
  || fail "gamescope-session-plus@steam.service does not want microos-steam-compat-refresh.path"
lepton=/usr/lib/systemd/user/microos-lepton-install.service
for line in BindsTo=gamescope-session-plus@steam.service After=gamescope-session-plus@steam.service \
  ConditionPathExists=%S/microos-lepton/lepton-install-requested Type=oneshot TimeoutStartSec=330 \
  'ExecStart=/usr/libexec/microos/microos-steam-compat lepton-install'; do
  grep -qxF "$line" "$lepton" || fail "microos-lepton-install.service lacks $line"
done
[[ $(grep -c '^After=' "$lepton") == 1 ]] || fail "microos-lepton-install.service has more than one After="
grep -qxF Wants=microos-lepton-install.service /usr/lib/systemd/user/gamescope-session-plus@steam.service.d/10-microos.conf \
  || fail "the Steam session does not want microos-lepton-install.service"
grep -qE '^(After|Before|Requires|Requisite|BindsTo)=.*microos-lepton-install' \
  /usr/lib/systemd/user/gamescope-session-plus@steam.service.d/10-microos.conf \
  && fail "the Steam drop-in orders or requires microos-lepton-install.service"
[[ -f /usr/lib/systemd/user/microos-steam-seed.service ]] || fail "microos-steam-seed.service missing"
steampy=/usr/share/microos/python/microos_steam
for f in __init__ vdf appinfo compat config libraries licensecache packageinfo; do
  [[ -f $steampy/$f.py && ! -L $steampy/$f.py && $(stat -c '%a %U %G' "$steampy/$f.py") == '644 root root' ]] \
    || fail "$steampy/$f.py missing, mode or owner"
done
python3 -B -c 'import sys; sys.path.insert(0, "/usr/share/microos/python"); import microos_steam as m; assert m.compat.vdf is m.vdf' \
  || fail "microos_steam does not import"
compat=/usr/libexec/microos/microos-steam-compat
[[ -f $compat && ! -L $compat && $(stat -c '%a %U %G' "$compat") == '755 root root' ]] || fail "$compat missing, mode or owner"
python3 -B - "$steampy" <<'PY' || fail "$steampy has no checked hash bytecode for its sources"
import importlib.util
import pathlib
import sys

for src in pathlib.Path(sys.argv[1]).glob("*.py"):
    head = pathlib.Path(importlib.util.cache_from_source(str(src))).read_bytes()[:16]
    assert head[:8] == importlib.util.MAGIC_NUMBER + b"\3\0\0\0", src
    assert head[8:] == importlib.util.source_hash(src.read_bytes()), src
PY
grep -qxF '    m=$(timeout -k 1 3 /usr/libexec/microos/microos-steam-compat "$mode") || m=""' /usr/bin/steam \
  || fail "/usr/bin/steam does not run $compat"
mkdir -p "$tmp/compat-home"
[[ -z $(HOME=$tmp/compat-home "$compat" forward 2> "$tmp/compat-err") ]] || fail "$compat prints mappings for an empty home"
grep -qF 'absent: no appcache/appinfo.vdf' "$tmp/compat-err" || fail "$compat in the image: $(cat "$tmp/compat-err")"
out=$(HOME=$tmp/compat-home "$compat" refresh 2> "$tmp/compat-err") || fail "$compat refresh exit $?: $(cat "$tmp/compat-err")"
[[ -z $out ]] || fail "$compat refresh prints on stdout"
grep -qF 'absent: no appcache/appinfo.vdf' "$tmp/compat-err" || fail "$compat refresh in the image: $(cat "$tmp/compat-err")"
vkf=/usr/libexec/microos/microos-vk-features
[[ -f $vkf && ! -L $vkf && $(stat -c '%a %U %G' "$vkf") == '755 root root' ]] || fail "$vkf missing, mode or owner"
command -v vulkaninfo > /dev/null || fail "vulkaninfo is not on PATH"
[[ $(systemctl is-enabled microos-vk-features.service) == enabled ]] || fail "microos-vk-features.service is not enabled"
grep -qx 'Before=display-manager.service' /usr/lib/systemd/system/microos-vk-features.service \
  || fail "microos-vk-features.service is not before display-manager.service"
SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --man=no microos-vk-features.service \
  || fail "systemd-analyze verify microos-vk-features.service"
lsfg=/usr/libexec/microos/microos-lsfg
[[ -f $lsfg && ! -L $lsfg && $(stat -c '%a %U %G' "$lsfg") == '755 root root' ]] || fail "$lsfg missing, mode or owner"
lsfgdata=/usr/share/microos/lsfg/branches.json
[[ -f $lsfgdata && $(stat -c '%a %U %G' "$lsfgdata") == '644 root root' ]] || fail "$lsfgdata missing, mode or owner"
python3 -c 'import json, sys; w = json.load(open(sys.argv[1]))["working"]; assert w and all(type(b) is str for b in w)' "$lsfgdata" \
  || fail "$lsfgdata names no branch"
XDG_RUNTIME_DIR=$tmp/xdg SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --user --man=no \
  microos-lsfg.service microos-lsfg-send@auto.service microos-lsfg-send@manual.service microos-lsfg-retry.timer \
  microos-lsfg.path microos-lsfg-account@424242.path "microos-lsfg-library@$(systemd-escape --path /var/home/micro/.local/share/Steam).path" \
  || fail "systemd-analyze verify --user microos-lsfg units"
systemctl --global cat gamescope-session-plus@steam.service | grep -qxF 'Wants=microos-lsfg.path microos-lsfg.service' \
  || fail "gamescope-session-plus@steam.service does not want microos-lsfg.path and microos-lsfg.service"
mkdir -p "$tmp/lsfg-home"
HOME=$tmp/lsfg-home "$lsfg" detect > "$tmp/lsfg-out" 2> "$tmp/lsfg-err" || fail "$lsfg detect exit $?: $(cat "$tmp/lsfg-err")"
[[ ! -s $tmp/lsfg-out ]] || fail "$lsfg detect prints on stdout"
python3 -c 'import json, sys; s = json.load(open(sys.argv[1])); assert s["owned"] == "unknown" and s["install"] == "none"' \
  "$tmp/lsfg-home/.local/state/microos-lsfg/state.json" || fail "$lsfg detect on an empty home: $(cat "$tmp/lsfg-err")"
protonhook=/usr/share/microos/proton
for f in hook.py user_settings_stub.py; do
  [[ -f $protonhook/$f && ! -L $protonhook/$f && $(stat -c '%a %U %G' "$protonhook/$f") == '644 root root' ]] \
    || fail "$protonhook/$f missing, mode or owner"
  python3 -B -c 'import sys; compile(open(sys.argv[1], "rb").read(), sys.argv[1], "exec", dont_inherit=True)' "$protonhook/$f" \
    || fail "$protonhook/$f does not compile"
done
[[ $(stat -c '%a %U' /usr/libexec/microos/microos-proton-hook) == '755 root' ]] || fail "microos-proton-hook mode"
for u in microos-proton-hook.service microos-proton-hook-lib@.path microos-proton-hook-dir@.path microos-proton-hook-media.path; do
  [[ -f /usr/lib/systemd/user/$u ]] || fail "$u missing"
done
XDG_RUNTIME_DIR=$tmp/xdg SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --user --man=no microos-proton-hook-media.path \
  'microos-proton-hook-lib@var-home-micro-.local-share-Steam.path' \
  'microos-proton-hook-dir@var-home-micro-.local-share-Steam-steamapps-common-Proton\x2011.0\x20\x28ARM64\x29.path' \
  || fail "systemd-analyze verify --user microos-proton-hook path units"
grep -qx 'Wants=microos-proton-hook.service' /usr/lib/systemd/user/gamescope-session-plus@steam.service.d/10-microos.conf \
  || fail "the Steam session does not pull in microos-proton-hook.service"
pt="$tmp/proton-home/.local/share/Steam/steamapps/common/Proton 11.0 (ARM64)"
mkdir -p "$pt"
printf '#!/bin/sh\n' > "$pt/proton"
printf '"manifest"\n{\n\t"require_tool_appid"\t\t"4185400"\n}\n' > "$pt/toolmanifest.vdf"
HOME=$tmp/proton-home XDG_RUNTIME_DIR=$tmp/xdg /usr/libexec/microos/microos-proton-hook > "$tmp/proton-hook.log" 2>&1 \
  || fail "microos-proton-hook: $(cat "$tmp/proton-hook.log")"
cmp -s "$pt/user_settings.py" "$protonhook/user_settings_stub.py" || fail "microos-proton-hook did not write the image stub"
[[ -f $protonhook/profiles.json && ! -L $protonhook/profiles.json && $(stat -c '%a %U %G' "$protonhook/profiles.json") == '644 root root' ]] \
  || fail "$protonhook/profiles.json missing, mode or owner"
QT_FORCE_STDERR_LOGGING=1 /usr/libexec/microsetd --check-profiles "$protonhook/profiles.json" > "$tmp/check-profiles.log" 2>&1 \
  || fail "microsetd --check-profiles $protonhook/profiles.json: $(cat "$tmp/check-profiles.log")"
lsfg=/usr/libexec/microos/microos-lsfg
[[ -f $lsfg && ! -L $lsfg && $(stat -c '%a %U %G' "$lsfg") == '755 root root' ]] || fail "$lsfg missing, mode or owner"
lsfgdata=/usr/share/microos/lsfg/branches.json
[[ -f $lsfgdata && $(stat -c '%a %U %G' "$lsfgdata") == '644 root root' ]] || fail "$lsfgdata missing, mode or owner"
python3 -c 'import json, sys; w = json.load(open(sys.argv[1]))["working"]; assert w and all(type(b) is str for b in w)' "$lsfgdata" \
  || fail "$lsfgdata names no branch"
XDG_RUNTIME_DIR=$tmp/xdg SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --user --man=no \
  microos-lsfg.service microos-lsfg-send@auto.service microos-lsfg-send@manual.service microos-lsfg-retry.timer \
  microos-lsfg.path microos-lsfg-account@424242.path "microos-lsfg-library@$(systemd-escape --path /var/home/micro/.local/share/Steam).path" \
  || fail "systemd-analyze verify --user microos-lsfg units"
systemctl --global cat gamescope-session-plus@steam.service | grep -qxF 'Wants=microos-lsfg.path microos-lsfg.service' \
  || fail "gamescope-session-plus@steam.service does not want microos-lsfg.path and microos-lsfg.service"
mkdir -p "$tmp/lsfg-home"
HOME=$tmp/lsfg-home "$lsfg" detect > "$tmp/lsfg-out" 2> "$tmp/lsfg-err" || fail "$lsfg detect exit $?: $(cat "$tmp/lsfg-err")"
[[ ! -s $tmp/lsfg-out ]] || fail "$lsfg detect prints on stdout"
python3 -c 'import json, sys; s = json.load(open(sys.argv[1])); assert s["owned"] == "unknown" and s["install"] == "none"' \
  "$tmp/lsfg-home/.local/state/microos-lsfg/state.json" || fail "$lsfg detect on an empty home: $(cat "$tmp/lsfg-err")"
grep -qxF CPUWeight=100 /usr/lib/systemd/user/game.slice || fail "game.slice lacks CPUWeight=100"
[[ $(systemctl --global is-enabled game.slice) == enabled ]] || fail "user game.slice is not enabled"
[[ $(systemctl --global is-enabled microos-android-status.service) == enabled ]] \
  || fail "microos-android-status.service is not enabled through the user preset"
[[ -L /etc/systemd/user/default.target.wants/microos-android-status.service ]] \
  || fail "microos-android-status.service has no default.target.wants link"
[[ $(< /usr/lib/systemd/user/app-steam-.scope.d/50-microos-game-slice.conf) == $'[Scope]\nSlice=game.slice' ]] \
  || fail "Steam game scope drop-in"
[[ $(< /usr/lib/systemd/user/gamescope-session-plus@.service.d/20-microos-hotkeyd.conf) == $'[Unit]\nWants=microos-hotkeyd@%i.service' ]] \
  || fail "hotkeyd drop-in"
[[ -e /usr/lib/systemd/user/microos-hotkeyd.service || -e /usr/lib/systemd/user/gamescope-session-plus@steam.service.d/20-microos-hotkeyd.conf ]] \
  && fail "Steam only hotkeyd unit or drop-in present"
grep -qx 'ExecStart=/usr/libexec/microos/microos-hotkeyd %i' /usr/lib/systemd/user/microos-hotkeyd@.service || fail "hotkeyd unit ExecStart"
grep -qx 'BindsTo=gamescope-session-plus@%i.service' /usr/lib/systemd/user/microos-hotkeyd@.service || fail "hotkeyd unit BindsTo"
grep -qx 'After=gamescope-session-plus@%i.service' /usr/lib/systemd/user/microos-hotkeyd@.service || fail "hotkeyd unit After"
[[ -f /usr/lib/microos/hotkeys.d/steam.conf && -f /usr/lib/microos/hotkeys.d/recovery.conf && -f /usr/lib/microos/hotkeys.d/android.conf ]] \
  || fail "hotkeys.d tables missing"
grep -qxF 'guide hold none' /usr/lib/microos/hotkeys.d/recovery.conf || fail "recovery.conf lacks guide hold none"
grep -qxF $'steam\tSteam OS\tyes' <<< "$(microos-session list)" || fail "microos-session list lacks steam as Steam OS"
grep -qxF 'ExecStart=/usr/bin/microos-session install %i' /usr/lib/systemd/user/microos-session-install@.service ||
  fail "microos-session-install@.service ExecStart"
[[ -f /usr/lib/systemd/user/gamescope-session-plus@steam.service.d/10-microos.conf ]] || fail "gamescope-session-plus@steam drop-in missing"
grep -qx 'ExecStartPre=-/usr/libexec/microos/microos-pad-target deck-uhid keyboard' \
  /usr/lib/systemd/user/gamescope-session-plus@steam.service.d/30-microos-pad.conf || fail "steam pad target drop-in"
[[ $(stat -c '%a %U' /usr/libexec/microos/microos-pad-target) == '755 root' ]] || fail "microos-pad-target mode"
[[ $(rpm -q --qf '%{VENDOR}' microset-settings) == MicroOS ]] || fail "microset-settings is not the MicroOS build"
ou=/usr/lib/systemd/user/microset-overlay@.service
grep -qxF 'ExecStart=/usr/bin/microset-settings --overlay' "$ou" || fail "microset-overlay@ ExecStart"
grep -qxF 'BindsTo=gamescope-session-plus@%i.service' "$ou" || fail "microset-overlay@ BindsTo"
XDG_RUNTIME_DIR=$tmp/xdg SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --user --man=no microset-overlay@steam.service \
  || fail "systemd-analyze verify --user microset-overlay@steam.service"
for s in steam microdap microemu android; do
  [[ $(< "/usr/lib/systemd/user/gamescope-session-plus@$s.service.d/30-microset-overlay.conf") == $'[Unit]\nWants=microset-overlay@'"$s"'.service' ]] \
    || fail "$s session overlay drop-in"
  [[ $(< "/usr/lib/microos/hotkeys.d/$s.conf.d/60-microset.conf") == 'rc tap call net.seilent.MicroSet.Overlay /net/seilent/MicroSet/Overlay net.seilent.MicroSet.Overlay1 Toggle' ]] \
    || fail "$s overlay hotkey drop-in"
done
python3 - <<'PY' || fail "hotkeyd rc tap is not the overlay toggle in every session"
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("hotkeyd", "/usr/libexec/microos/microos-hotkeyd")
h = importlib.util.module_from_spec(importlib.util.spec_from_loader("hotkeyd", loader))
loader.exec_module(h)
want = ("call", "net.seilent.MicroSet.Overlay", "/net/seilent/MicroSet/Overlay", "net.seilent.MicroSet.Overlay1", "Toggle")
bad = [s for s in ("steam", "microdap", "microemu", "android") if h.load_table(s).get(("rc", "tap")) != want]
if bad:
    print(f"FAIL: rc tap in {bad}", file=sys.stderr)
    sys.exit(1)
PY

python3 - <<'PY' || fail "a session still has its own Guide hold or LC hold switch row"
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("hotkeyd", "/usr/libexec/microos/microos-hotkeyd")
h = importlib.util.module_from_spec(importlib.util.spec_from_loader("hotkeyd", loader))
loader.exec_module(h)
bad = []
for s in ("steam", "microdap", "microemu", "android"):
    t = h.load_table(s)
    if t.get(("guide", "hold")) != ("session-menu",) or t.get(("lc", "hold"), ("",))[0] == "switch":
        bad.append(s)
if bad:
    print(f"FAIL: guide hold or lc hold in {bad}", file=sys.stderr)
    sys.exit(1)
PY

python3 - <<'PY' || fail "hotkeyd android table lacks grab or its rows"
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("hotkeyd", "/usr/libexec/microos/microos-hotkeyd")
h = importlib.util.module_from_spec(importlib.util.spec_from_loader("hotkeyd", loader))
loader.exec_module(h)
want = {("power", "tap"): ("suspend",), ("guide", "hold"): ("session-menu",), ("volup", "press"): ("volume", "up"),
        ("voldown", "press"): ("volume", "down"), ("power", "hold"): ("session-menu",)}
t = h.load_table("android")
if {k: t.get(k) for k in want} != want or not h.table_grabs("android"):
    print(f"FAIL: android table {t}", file=sys.stderr)
    sys.exit(1)
PY

qtbase=$(rpm -q --qf '%{VERSION}' qt6-qtbase)
rpm -q layer-shell-qt >/dev/null || fail "layer-shell-qt is not installed"
lsqt=$(rpm -q --requires layer-shell-qt | sed -n 's/^libQt6WaylandClient\.so\.6(Qt_\([0-9]\+\.[0-9]\+\)_PRIVATE_API\(.*\)$/\1/p' | sort -u)
[[ $lsqt =~ ^[0-9]+\.[0-9]+$ ]] || fail "layer-shell-qt names no one Qt Wayland client private API minor: $lsqt"
[[ ${qtbase%.*} == "$lsqt" ]] || fail "layer-shell-qt targets Qt $lsqt, qt6-qtbase is ${qtbase%.*}"
qwayland=/usr/lib64/qt6/plugins/platforms/libqwayland.so
[[ -f $qwayland ]] || fail "the Qt Wayland platform plugin libqwayland.so is missing"
[[ $(rpm -qf --qf '%{VERSION}' "$qwayland") == "$qtbase" ]] || fail "$qwayland and qt6-qtbase versions differ"
[[ $(rpm -q --qf '%{VENDOR}' microset-launcher) == MicroOS ]] || fail "microset-launcher is not the MicroOS build"
[[ -x /usr/bin/microset-launcher ]] || fail "/usr/bin/microset-launcher missing or not executable"
[[ -f /usr/share/dbus-1/services/net.seilent.MicroSet.Launcher.service ]] || fail "the launcher D-Bus activation file is missing"

[[ $(grep '^ExecStop=' /usr/lib/systemd/system/ostree-finalize-staged.service) == 'ExecStop=/usr/bin/ostree admin finalize-staged' ]] \
  || fail "ostree-finalize-staged.service ExecStop changed"
stops=$(systemctl cat ostree-finalize-staged.service \
  | awk '/^ExecStop=/ { sub(/^ExecStop=/, ""); if ($0 == "") n = 0; else l[++n] = $0 } END { for (i = 1; i <= n; i++) print l[i] }') \
  || fail "systemctl cat ostree-finalize-staged.service"
[[ $stops == '-/usr/libexec/microos/microos-splash-update --finalize'$'\n''/usr/libexec/microos/microos-bootlog run finalize-staged -- /usr/bin/ostree admin finalize-staged'$'\n''-/usr/libexec/microos/microos-bootlog run finalize -- /usr/libexec/microos/microos-bootimg-update' ]] \
  || fail "effective ostree-finalize-staged.service ExecStop: $stops"
after=$(systemctl cat microos-boot-ok.service | sed -n 's/^After=//p' | tr ' ' '\n') || fail "systemctl cat microos-boot-ok.service"
for u in ostree-finalize-staged.service microos-bootimg-regen.service; do
  grep -qx "$u" <<< "$after" || fail "microos-boot-ok.service is not After=$u"
done
aunit=/usr/lib/systemd/system/microos-abl.service
for l in 'Description=Back up and write the ROCKNIX ABL when a newer payload ships' DefaultDependencies=no \
  ConditionPathExists=/run/ostree-booted 'After=local-fs.target systemd-journal-flush.service' \
  'Before=microos-bootimg-regen.service ostree-finalize-staged.service display-manager.service final.target' \
  Conflicts=final.target 'RequiresMountsFor=/sysroot /boot /boot/efi /var/lib/microos' Type=oneshot RemainAfterExit=yes \
  TimeoutStopSec=90 TimeoutAbortSec=30 \
  'ExecStop=-/usr/libexec/microos/microos-bootlog run abl -- /usr/libexec/microos/microos-abl shutdown' \
  WantedBy=multi-user.target; do
  grep -qxF "$l" "$aunit" || fail "microos-abl.service lacks $l"
done
grep -qxF 'enable microos-*' /usr/lib/systemd/system-preset/50-microos.preset || fail "50-microos.preset does not enable microos-*"
[[ $(systemctl is-enabled microos-abl.service) == enabled ]] || fail "microos-abl.service is not enabled by the preset"
before=$(systemctl cat microos-abl.service | sed -n 's/^Before=//p' | tr ' ' '\n') || fail "systemctl cat microos-abl.service"
grep -qx microos-bootimg-regen.service <<< "$before" \
  || fail "microos-abl.service does not stop after microos-bootimg-regen.service"

pol=/etc/containers/policy.json
keys=(/usr/share/microos/keys/microos.pub /usr/share/microos/keys/microos-backup.pub /usr/share/microos/keys/microos-next.pub)
jq -e '.default == [{"type": "reject"}]' "$pol" >/dev/null || fail "policy default is not reject"
[[ $(sed -n 's/^repo=//p' /usr/bin/microos-update) == "$image" ]] || fail "microos-update repo= is not $image"
jq -e --arg i "$image" '.transports.docker[$i] == [{"type": "sigstoreSigned", "keyPaths": $ARGS.positional,
  "signedIdentity": {"type": "matchRepository"}}]' --args "${keys[@]}" < "$pol" >/dev/null || fail "policy scope $image"
jq -e --arg i "$image" '[.transports.docker | to_entries[] | select(any(.value[]; .type == "sigstoreSigned")) | .key] == [$i]' "$pol" >/dev/null \
  || fail "policy has a signed scope other than $image"
[[ $(sed -n 's/^IMAGE=//p' "$repo/devices/$dev/device.env") == "$image" ]] || fail "devices/$dev/device.env IMAGE is not $image"
for e in "$repo"/devices/*/device.env; do
  [[ $e != "$repo/devices/$dev/device.env" ]] || continue
  o=$(sed -n 's/^IMAGE=//p' "$e")
  [[ -n $o ]] || fail "no IMAGE in ${e#"$repo/"}"
  jq -e --arg o "$o" '.transports.docker[$o] == [{"type": "reject"}]' "$pol" >/dev/null || fail "policy does not reject $o"
done
for k in "${keys[@]}"; do
  openssl pkey -pubin -noout -in "$k" 2>/dev/null || fail "$k is not a public key"
done
[[ $(< /etc/containers/registries.d/ghcr-microos.yaml) == $'docker:\n  '"$image"$':\n    use-sigstore-attachments: true' ]] \
  || fail "registries.d ghcr-microos.yaml is not for $image"

owned=$(rpm -qa --qf '[%{FILENAMES}\n]' | LC_ALL=C sort -u)
declare -A src=()
for t in "$repo/system_files" "$repo/devices/$dev/system_files"; do
  while IFS= read -r -d '' f; do
    src[/${f#"$t/"}]=$f
  done < <(find "$t" ! -type d -print0)
done
for p in "${!src[@]}"; do
  f=${src[$p]}
  if [[ -L $f ]]; then
    [[ -L $p && $(readlink "$p") == "$(readlink "$f")" ]] || fail "$p is not the link of ${f#"$repo/"}"
  elif [[ ! -f $p || -L $p ]]; then
    fail "$p of ${f#"$repo/"} is not in the image"
  elif [[ $(sha256sum < "$p") != "$(sha256sum < "$f")" ]]; then
    fail "$p differs from ${f#"$repo/"}"
  fi
done
for t in "$repo"/devices/*/system_files; do
  [[ $t != "$repo/devices/$dev/system_files" ]] || continue
  while IFS= read -r -d '' f; do
    p=/${f#"$t/"}
    [[ -z ${src[$p]:-} && ( -e $p || -L $p ) ]] || continue
    grep -qxF -- "$p" <<< "$owned" || fail "$p of ${f#"$repo/"} is in the $dev image and no rpm owns it"
    [[ -L $f || -L $p || ! -f $p || $(sha256sum < "$p") != "$(sha256sum < "$f")" ]] || fail "$p in the $dev image is ${f#"$repo/"}"
  done < <(find "$t" ! -type d -print0)
done

mkdir -p "$tmp/etc/ssh"
ssh-keygen -A -f "$tmp" >/dev/null
hk=()
for k in "$tmp"/etc/ssh/ssh_host_*_key; do hk+=(-h "$k"); done
sshd -T "${hk[@]}" > "$tmp/sshd"
for kv in 'passwordauthentication no' 'kbdinteractiveauthentication no' 'permitrootlogin no' 'allowusers micro' \
  'authenticationmethods publickey' 'x11forwarding no' 'gssapiauthentication no'; do
  grep -qx "$kv" "$tmp/sshd" || fail "sshd -T lacks '$kv'"
done

systemd-sysusers >/dev/null 2>&1
[[ $(id -u micro):$(id -g micro) == 1000:1000 ]] || fail "micro is not 1000:1000"
groups=$(id -nG micro)
for g in wheel systemd-journal input video render audio; do
  [[ " $groups " == *" $g "* ]] || fail "micro is not in $g"
done
[[ $(getent passwd micro | cut -d: -f6,7) == /var/home/micro:/bin/bash ]] || fail "micro home or shell"
h264user=$(getent passwd microos-openh264) || fail "user microos-openh264 missing"
(( $(cut -d: -f3 <<< "$h264user") < 1000 )) || fail "microos-openh264 is not a system user"
[[ $(cut -d: -f7 <<< "$h264user") == */nologin ]] || fail "microos-openh264 has a login shell"
microset=$(getent passwd microset) || fail "user microset missing"
(( $(cut -d: -f3 <<< "$microset") < 1000 )) || fail "microset is not a system user"
[[ $(cut -d: -f7 <<< "$microset") == */nologin ]] || fail "microset has a login shell"
hexgid=$(getent group hexagonrpc | cut -d: -f3) || fail "group hexagonrpc missing"
(( hexgid < 1000 )) || fail "hexagonrpc is not a system group"
rules=$(sudo -l -U micro)
grep -q '(ALL) ALL' <<< "$rules" || fail "micro has no wheel sudo rule"
! grep -q NOPASSWD <<< "$rules" || fail "micro has a NOPASSWD rule"
! grep -qE '/tee( |,|$)' <<< "$rules" || fail "micro has a sudo rule for tee"

[[ $(rpm -q --qf '%{VENDOR}' microdap) == MicroOS ]] || fail "microdap is not the MicroOS build"
[[ ! -e /usr/lib/extension-release.d && ! -e /var/lib/extensions ]] || fail "sysext tree in the image"
for p in microdap microemu; do
  rpm -q "$p" >/dev/null 2>&1 || continue
  while IFS= read -r f; do
    [[ -f $f && ! -L $f ]] || continue
    owners=$(rpm -qf --qf '%{NAME}\n' "$f" | sort -u | paste -sd' ')
    [[ $owners == "$p" ]] || fail "$f is owned by $owners"
    ! grep -qiI armada "$f" || fail "text file $f names armada"
    ! grep -q set-default-sink "$f" || fail "$f runs set-default-sink"
  done < <(rpm -ql "$p")
done
sessions=$(microos-session list) || fail "microos-session list"
grep -qxF $'microdap\tMicro DAP\tyes' <<< "$sessions" || fail "microos-session list lacks microdap: $(tr '\n' ' ' <<< "$sessions")"
grep -qxF $'microemu\tMicro EMU\tyes' <<< "$sessions" || fail "microos-session list lacks microemu: $(tr '\n' ' ' <<< "$sessions")"
grep -qxF $'desktop\tDesktop\tyes' <<< "$sessions" || fail "microos-session list lacks desktop: $(tr '\n' ' ' <<< "$sessions")"
for u in microdap-radio.service microdap-usb-audio.service; do
  [[ $(systemctl is-enabled "$u") == enabled ]] || fail "$u is not enabled"
done
for u in microdap-overlay.service microdap-bt.service; do
  [[ $(systemctl --global is-enabled "$u") == enabled ]] || fail "user $u is not enabled"
done
SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --man=no /usr/lib/systemd/system/microdap-radio.service \
  /usr/lib/systemd/system/microdap-usb-audio.service || fail "systemd-analyze verify microdap system units"
mkdir -p "$tmp/xdg-microdap"
XDG_RUNTIME_DIR=$tmp/xdg-microdap SYSTEMD_LOG_LEVEL=warning systemd-analyze verify --user --man=no \
  /usr/lib/systemd/user/microdap-*.service gamescope-session-plus@microdap.service || fail "systemd-analyze verify --user microdap units"

grep -qx 'CONFIG_LSM="landlock,lockdown,yama,loadpin,safesetid,ipe,bpf"' "/usr/lib/modules/$kver/config" \
  || fail "the PM2 kernel LSM list changed: $(grep '^CONFIG_LSM=' "/usr/lib/modules/$kver/config")"
img=/usr/lib/modules/$kver/initramfs.img
list=$(lsinitrd "$img")
for m in erofs overlay btrfs sdhci-msm ufs-qcom; do
  grep -qE "/$m\.ko" <<< "$list" || grep -qE "/$m\.ko$" "/usr/lib/modules/$kver/modules.builtin" || fail "initramfs lacks $m"
done
dropin=usr/lib/systemd/system/ostree-prepare-root.service.d/10-microos-remap.conf
for f in usr/lib/ostree/ostree-prepare-root usr/libexec/microos/prepare-root usr/bin/sh usr/bin/realpath usr/bin/mkdir "$dropin" \
  usr/bin/plymouthd usr/bin/plymouth etc/plymouth/plymouthd.conf usr/share/plymouth/themes/microos/microos.plymouth \
  usr/share/plymouth/themes/microos/microos.script usr/share/plymouth/themes/microos/wordmark.png \
  usr/share/plymouth/themes/microos/starting.png usr/share/plymouth/themes/microos/updating.png \
  usr/share/plymouth/themes/microos/micro-dap.png usr/share/plymouth/themes/microos/micro-emu.png \
  usr/share/plymouth/themes/microos/steam-os.png; do
  grep -qE " $f( |$)" <<< "$list" || fail "initramfs lacks $f"
done
grep -qE "/plymouth/script\.so( |$)" <<< "$list" || fail "initramfs lacks the plymouth script plugin"
grep -qE "/plymouth/renderers/drm\.so( |$)" <<< "$list" || fail "initramfs lacks the plymouth drm renderer"
! grep -qE "/kernel/drivers/(gpu|pwm|video/backlight)/.*\.ko" <<< "$list" || fail "initramfs has a GPU, PWM or backlight module"
[[ $(lsinitrd -f "$dropin" "$img") == $'[Service]\nExecStart=\nExecStart=/usr/libexec/microos/prepare-root' ]] || fail "remap drop-in content"
lsinitrd -f usr/lib/systemd/system/ostree-prepare-root.service "$img" | grep -qx 'ExecStart=/usr/lib/ostree/ostree-prepare-root /sysroot' \
  || fail "ostree-prepare-root.service ExecStart changed"

[[ -x /usr/bin/microos-update ]] || fail "/usr/bin/microos-update missing"
scripts=()
for f in /usr/libexec/microos/* /usr/lib/microos/* /usr/lib/dracut/modules.d/91microos-ostree-remap/* /usr/bin/microos-*; do
  [[ -f $f ]] && scripts+=("$f")
done
etc=$(grep -nE '(^|[^[:alnum:]_.}-])/etc/' "${scripts[@]}" \
  | grep -vxE '/usr/bin/microos-update:[0-9]+:[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=/etc/containers/policy\.json' \
  | grep -vE '== /etc/\*' || true)
[[ -z $etc ]] || fail "MicroOS scripts reference /etc: $etc"

chmod 711 "$tmp"
esp=$tmp/esp
mkdir -p "$esp/microos"
printf '[connection]\nid=home\ntype=wifi\n' > "$esp/microos/home.nmconnection"
printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA test\n' > "$esp/microos/authorized_keys"
printf 'pw:with colon\n' > "$esp/microos/password"
env MICROOS_ESP="$esp" MICROOS_RUNDIR="$tmp/run" MICROOS_NMDIR="$tmp/nm" MICROOS_HOME="$tmp/home" \
  /usr/libexec/microos/microos-provision >/dev/null || fail "provision failed"
[[ -z $(ls -A "$esp/microos") ]] || fail "provision left files on the ESP: $(ls -A "$esp/microos")"
[[ $(stat -c '%a %U' "$tmp/nm/home.nmconnection") == '600 root' ]] || fail "nmconnection mode"
[[ $(stat -c '%a %U' "$tmp/home/.ssh") == '700 micro' ]] || fail ".ssh mode"
[[ $(stat -c '%a %U' "$tmp/home/.ssh/authorized_keys") == '600 micro' ]] || fail "authorized_keys mode"
hash=$(getent shadow micro | cut -d: -f2)
[[ $hash == \$* ]] || fail "micro password not set"
[[ -e $tmp/run/bootimg.lock ]] || fail "provision did not take the bootimg lock"

printf '[connection]\nid=kept\n' > "$esp/microos/kept.nmconnection"
printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB test\n' > "$esp/microos/authorized_keys"
touch "$tmp/nmfile"
if env MICROOS_ESP="$esp" MICROOS_RUNDIR="$tmp/run" MICROOS_NMDIR="$tmp/nmfile/sub" MICROOS_HOME="$tmp/home" \
  /usr/libexec/microos/microos-provision >/dev/null 2>&1; then
  fail "provision passed with an unwritable connection dir"
fi
[[ -f $esp/microos/kept.nmconnection ]] || fail "failed import removed the file"
[[ ! -e $esp/microos/authorized_keys ]] || fail "authorized_keys not imported next to a failed import"

install -d -m 0755 "$tmp/victim"
for kind in symlink file; do
  rm -rf "$tmp/home2"
  install -d -m 0700 -o micro -g micro "$tmp/home2"
  if [[ $kind == symlink ]]; then
    ln -s "$tmp/victim" "$tmp/home2/.ssh"
  else
    touch "$tmp/home2/.ssh"
  fi
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC test\n' > "$esp/microos/authorized_keys"
  if env MICROOS_ESP="$esp" MICROOS_RUNDIR="$tmp/run" MICROOS_NMDIR="$tmp/nm" MICROOS_HOME="$tmp/home2" \
    /usr/libexec/microos/microos-provision >/dev/null 2>&1; then
    fail "provision passed with a $kind .ssh"
  fi
  [[ -f $esp/microos/authorized_keys ]] || fail "$kind .ssh: authorized_keys removed from the ESP"
done
[[ $(stat -c '%a %U %G' "$tmp/victim") == '755 root root' ]] || fail "symlinked .ssh changed its target"
[[ ! -e $tmp/victim/authorized_keys ]] || fail "symlinked .ssh: key written into the target"
rm -f "$esp/microos/authorized_keys" "$esp/microos/kept.nmconnection"

root=$tmp/initrd
mkdir -p "$root"
(cd "$root" && lsinitrd --unpack "$img")
[[ -x $root/usr/libexec/microos/prepare-root && -x $root/usr/bin/sh ]] || fail "unpacked initramfs lacks the wrapper"

s=$tmp/sysroot
a=$(printf 'a%.0s' {1..64}).0
b=$(printf 'b%.0s' {1..64}).0
ca=$(printf 'c%.0s' {1..64})
cb=$(printf 'd%.0s' {1..64})
mkdir -p "$s/ostree/deploy/default/deploy/$a" "$s/ostree/deploy/default/deploy/$b" "$s/ostree/boot.1.1/default/$ca" \
  "$s/ostree/boot.1.1/default/$cb"
ln -s boot.1.1 "$s/ostree/boot.1"
ln -s "../../../deploy/default/deploy/$a" "$s/ostree/boot.1.1/default/$ca/0"
ln -s "../../../deploy/default/deploy/$b" "$s/ostree/boot.1.1/default/$cb/1"

cat > "$tmp/prep" <<'PREP'
#!/bin/sh
printf '%s\n' "$#" "$@" > "$PREP_OUT"
PREP
chmod 755 "$tmp/prep"

remap() {
  local path=$1 cmdline=$2
  printf '%s\n' "$cmdline" > "$tmp/cmdline"
  rm -rf "$tmp/rrun" "$tmp/out"
  env -i PATH="$path" PREP_OUT="$tmp/out" MICROOS_PREPARE_ROOT="$tmp/prep" MICROOS_SYSROOT="$s" \
    MICROOS_CMDLINE="$tmp/cmdline" MICROOS_RUNDIR="$tmp/rrun" MICROOS_KMSG="$tmp/kmsg" \
    "$root/usr/bin/sh" "$root/usr/libexec/microos/prepare-root"
}
ipath=$root/usr/bin:$root/usr/sbin
base="root=UUID=x rw rootflags=subvol=root,noatime,compress=zstd:1 console=tty0"
expect_unchanged() {
  [[ $(cat "$tmp/out") == "1"$'\n'"$s" ]] || fail "$1: expected unchanged, got $(tr '\n' ' ' < "$tmp/out")"
  [[ ! -e $tmp/rrun/remapped ]] || fail "$1: remapped written"
}
expect_remap() {
  [[ $(cat "$tmp/out") == "2"$'\n'"$s"$'\n'"$2" ]] || fail "$1: got $(tr '\n' ' ' < "$tmp/out")"
  [[ $(cat "$tmp/rrun/remapped") == "$3 $4" ]] || fail "$1: remapped is $(cat "$tmp/rrun/remapped")"
}

good=/ostree/boot.1/default/$ca/0
remap "$ipath" "ostree=$good $base microos.deploy=$a"
expect_unchanged match

remap "$ipath" "ostree=$good $base"
expect_unchanged "no microos.deploy"

stale=/ostree/boot.0/default/$ca/0
remap "$ipath" "ostree=$stale $base microos.deploy=$a"
expect_remap "stale, one match" "ostree=$good $base microos.deploy=$a" "$stale" "$good"

remap "$ipath" "ostree=/ostree/boot.1/default/$cb/1 $base microos.deploy=$a"
expect_remap "link names another deployment" "ostree=$good $base microos.deploy=$a" "/ostree/boot.1/default/$cb/1" "$good"

remap "$ipath" "ostree=$stale $base microos.deploy=$(printf 'e%.0s' {1..64}).0"
expect_unchanged "stale, no match"

mkdir -p "$s/ostree/boot.0.1/default/$ca"
ln -s boot.0.1 "$s/ostree/boot.0"
ln -s "../../../deploy/default/deploy/$a" "$s/ostree/boot.0.1/default/$ca/0"
remap "$ipath" "ostree=/ostree/boot.1/default/$cb/1 $base microos.deploy=$a"
[[ $(sed -n 1p "$tmp/out") == 2 ]] || fail "same dir via both boot.N: not remapped"
grep -qE "^ostree=/ostree/boot\.[01]/default/$ca/0 " <(sed -n 3p "$tmp/out") || fail "same dir via both boot.N: wrong link"

mkdir -p "$s/ostree/deploy/other/deploy/$a" "$s/ostree/boot.1.1/other/$ca"
ln -s "../../../deploy/other/deploy/$a" "$s/ostree/boot.1.1/other/$ca/0"
remap "$ipath" "ostree=/ostree/boot.1/default/$cb/1 $base microos.deploy=$a"
expect_unchanged "two different dirs"
rm -rf "$s/ostree/boot.1.1/other" "$s/ostree/deploy/other"

mkdir -p "$tmp/broken"
cp -a "$root/usr/bin/." "$tmp/broken/"
printf '#!/bin/sh\nexit 1\n' > "$tmp/broken/realpath"
chmod 755 "$tmp/broken/realpath"
remap "$tmp/broken:$root/usr/sbin" "ostree=$stale $base microos.deploy=$a"
expect_unchanged "broken realpath"
printf '#!/bin/sh\necho\n' > "$tmp/broken/realpath"
remap "$tmp/broken:$root/usr/sbin" "ostree=$stale $base microos.deploy=$a"
expect_unchanged "empty realpath"

echo "image: ok ($kver)"
