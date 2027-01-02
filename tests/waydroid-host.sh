#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
tmp=$(mktemp -d)
trap 'chmod -R u+w "$tmp"; rm -rf "$tmp"' EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

guard=$tree/usr/libexec/microos/microos-android-guard
images=$tree/usr/libexec/microos/microos-android-images
w=$tmp/img
pins=$w/images.env
mkdir -p "$w"
cp "$tree/usr/share/microos-android/images.env" "$pins"
. "$pins"
printf 'width=2560\ndensity=400\nubwc=0\n' > "$w/display"
printf 'lxc.cgroup2.devices.deny = b *:* rwm\n' > "$w/config_base"
st() { MICROOS_ANDROID_PINS=$pins MICROOS_DISPLAY_FILE=$w/display MICROOS_WAYDROID_BASE=$w/config_base "$images" --stamp; }
cfg=$tmp/config
devs=$tmp/devices
base=$'lxc.rootfs.path = /var/lib/waydroid/rootfs\nlxc.cgroup2.devices.allow = a\nlxc.cgroup2.devices.deny = b *:* rwm\nlxc.cgroup2.devices.deny = c 1:1 rwm\nlxc.cgroup2.devices.deny = c 1:4 rwm\nlxc.include = /var/lib/waydroid/lxc/waydroid/config_nodes'
printf 'Character devices:\n  1 mem\n 10 misc\n247 bsg\n\nBlock devices:\n  8 sd\n250 bsg\n' > "$devs"
gd() {
  MICROOS_LXC_CONFIG=$cfg MICROOS_PROC_DEVICES=$devs MICROOS_ANDROID_PINS=$pins MICROOS_DISPLAY_FILE=$w/display \
    MICROOS_WAYDROID_BASE=$w/config_base MICROOS_ANDROID_IMAGES=$w/images MICROOS_ANDROID_STATE=$w/state \
    MICROOS_ANDROID_INPUTS=$w/inputs MICROOS_ANDROID_IMAGES_BIN=$images "$guard"
}
mkdir -p "$w/images/$SET"
ln -s "$SET" "$w/images/current"
ready=$'state=ready\nset='"$SET"
printf '%s\n' "$ready" > "$w/state"
st > "$w/inputs"

printf '%s\n' "$base" > "$cfg"
out=$(gd) || fail "guard exited $? on a guarded config"
[[ $out == 'microos-android-guard: bsg 247' ]] || fail "guard printed: $out"
[[ $(< "$cfg") == "$base"$'\nlxc.cgroup2.devices.deny = c 247:* rwm' ]] || fail "guard did not deny the char bsg major: $(< "$cfg")"
sed -i 's/^247 bsg/239 bsg/' "$devs"
gd > /dev/null || fail "guard exited $? on its second run"
[[ $(< "$cfg") == "$base"$'\nlxc.cgroup2.devices.deny = c 239:* rwm' ]] || fail "guard kept the old bsg major: $(< "$cfg")"
printf 'Character devices:\n  1 mem\n\nBlock devices:\n  8 sd\n' > "$devs"
out=$(gd) || fail "guard exited $? with no bsg major"
[[ $out == 'microos-android-guard: bsg absent' && $(< "$cfg") == "$base" ]] || fail "guard with no bsg: $out: $(< "$cfg")"
old=$(st)
printf 'width=2560\ndensity=320\nubwc=0\n' > "$w/display"
rc2=0
gd > /dev/null 2> "$tmp/err" || rc2=$?
[[ $rc2 == 1 && $(< "$cfg") == "$base" ]] &&
  grep -qF "$w/inputs reads '$old', the booted OS needs '$(st)', microos-android-images.service applies it" "$tmp/err" ||
  fail "guard with a stale inputs file: rc $rc2: $(< "$tmp/err")"
printf 'width=2560\ndensity=400\nubwc=0\n' > "$w/display"
rm "$w/inputs"
rc2=0
gd > /dev/null 2> "$tmp/err" || rc2=$?
[[ $rc2 == 1 && $(< "$cfg") == "$base" ]] && grep -qF "$w/inputs reads '', the booted OS needs '$(st)'" "$tmp/err" ||
  fail "guard with no inputs file: rc $rc2: $(< "$tmp/err")"
st > "$w/inputs"
printf 'state=fetching\nset=%s\n' "$SET" > "$w/state"
rc2=0
gd > /dev/null 2> "$tmp/err" || rc2=$?
[[ $rc2 == 1 && $(< "$cfg") == "$base" ]] &&
  grep -qF "$w/state reads 'state=fetching set=$SET', the booted OS needs 'state=ready set=$SET', microos-android-images.service applies it" "$tmp/err" ||
  fail "guard with the images fetching: rc $rc2: $(< "$tmp/err")"
printf 'state=ready\nset=los20a-20260927-20261022\n' > "$w/state"
rc2=0
gd > /dev/null 2> "$tmp/err" || rc2=$?
[[ $rc2 == 1 ]] && grep -qF "$w/state reads 'state=ready set=los20a-20260927-20261022', the booted OS needs 'state=ready set=$SET'" "$tmp/err" ||
  fail "guard with a ready state of another set: rc $rc2: $(< "$tmp/err")"
rm "$w/state"
rc2=0
gd > /dev/null 2> "$tmp/err" || rc2=$?
[[ $rc2 == 1 ]] && grep -qF "$w/state reads '', the booted OS needs" "$tmp/err" || fail "guard with no images state: rc $rc2: $(< "$tmp/err")"
printf '%s\n' "$ready" > "$w/state"
ln -sfn los20a-20260927-20261022 "$w/images/current"
rc2=0
gd > /dev/null 2> "$tmp/err" || rc2=$?
[[ $rc2 == 1 && $(< "$cfg") == "$base" ]] &&
  grep -qF "$w/images/current is 'los20a-20260927-20261022', the booted OS needs $SET, microos-android-images.service applies it" "$tmp/err" ||
  fail "guard with current on another set: rc $rc2: $(< "$tmp/err")"
ln -sfn "$SET" "$w/images/current"
gd > /dev/null || fail "guard exited $? once the state, the inputs and current match again"
grep -v 'devices.deny = b' <<< "$base" > "$cfg"
rc2=0
gd > /dev/null 2> "$tmp/err" || rc2=$?
[[ $rc2 == 1 ]] && grep -q 'has no block guard' "$tmp/err" || fail "guard on a config without the block guard: rc $rc2"
rm -f "$cfg"
rc2=0
gd > /dev/null 2> "$tmp/err" || rc2=$?
[[ $rc2 == 1 ]] && grep -q 'waydroid init comes first' "$tmp/err" || fail "guard with no config: rc $rc2"

bin=$w/bin
calls=$w/calls
mkdir -p "$bin"
cat > "$bin/systemctl" <<EOF
#!/bin/sh
if [ "\$*" = "stop waydroid-container.service" ]; then
  echo "systemctl \$*" >> "$calls"
  echo inactive > "$w/unit"
  exit 0
fi
[ "\$*" = "show -P ActiveState waydroid-container.service" ] || exit 9
cat "$w/unit"
EOF
cat > "$bin/lxc-info" <<EOF
#!/bin/sh
[ "\$*" = "-P $w/lxcp -n waydroid -sH" ] || exit 9
cat "$w/container"
EOF
cat > "$bin/waydroid" <<EOF
#!/bin/sh
echo "waydroid \$*" >> "$calls"
if [ "\$*" = "init -f" ]; then
  printf '[waydroid]\nimages_path = /usr/share/waydroid-extra/images\n\n[properties]\npersist.waydroid.multi_windows = true\n' > "$w/waydroid.cfg"
fi
EOF
cat > "$bin/debugfs" <<EOF
#!/bin/sh
[ "\$1 \$2" = "-R cat /system/build.prop" ] || exit 9
echo "debugfs \$3" >> "$calls"
cat "$w/build.prop"
EOF
cat > "$bin/getent" <<EOF
#!/bin/sh
[ "\$*" = "ahosts sourceforge.net" ] || exit 9
echo "getent \$*" >> "$calls"
[ -e "$w/names" ] || exit 2
echo "192.0.2.1 STREAM sourceforge.net"
EOF
cat > "$w/fetch" <<EOF
#!/bin/sh
echo "fetch \$1 \$2 \$3 \$4" >> "$calls"
[ ! -e "$w/term" ] || kill -TERM \$PPID
cp "$w/src/\${4##*/}" "\$4"
EOF
chmod 755 "$bin"/* "$w/fetch"
sysz=${SYSTEM_URL%/download}; sysz=${sysz##*/}
venz=${VENDOR_URL%/download}; venz=${venz##*/}
mkdir -p "$w/src"
python3 - "$w/src/$sysz" "$w/src/$venz" <<'PY2'
import sys, zipfile
for path, name in ((sys.argv[1], "system.img"), (sys.argv[2], "vendor.img")):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr(name, name)
PY2
reset() {
  [[ ! -d $w/images ]] || chmod -R u+w "$w/images"
  rm -rf "$w/images" "$w/cache" "$w/state" "$w/inputs" "$w/waydroid.cfg" "$w/lxcp" "$calls"
  mkdir -p "$w/images/los20a-20260927-20261022" "$w/cache"
  : > "$w/lock"
  echo inactive > "$w/unit"
  echo STOPPED > "$w/container"
  printf 'ro.product.cpu.abilist=arm64-v8a\nro.system.product.cpu.abilist32=\n' > "$w/build.prop"
  printf 'width=2560\ndensity=400\nubwc=0\n' > "$w/display"
}
im() {
  PATH=$bin:$PATH MICROOS_ANDROID_PINS=$pins MICROOS_DISPLAY_FILE=$w/display MICROOS_ANDROID_IMAGES=$w/images MICROOS_ANDROID_CACHE=$w/cache \
    MICROOS_ANDROID_STATE=$w/state MICROOS_ANDROID_INPUTS=$w/inputs MICROOS_ANDROID_LOCK=$w/lock MICROOS_WAYDROID_CFG=$w/waydroid.cfg \
    MICROOS_WAYDROID_BASE=$w/config_base MICROOS_WAYDROID_LXC=$w/lxcp \
    MICROOS_FETCH=$w/fetch MICROOS_SPACE_FLOOR=0 "$images" "$@" > "$w/out" 2> "$w/err"
}
props() { python3 -c 'import configparser, sys; c = configparser.ConfigParser(interpolation=None); c.optionxform = str; c.read(sys.argv[1]); print(" ".join(k + "=" + v for k, v in c["properties"].items()))' "$w/waydroid.cfg"; }
base='persist.waydroid.multi_windows=true ro.sf.lcd_density=400 ro.adb.secure=1 ro.debuggable=1 persist.waydroid.suspend=false persist.waydroid.fake_wifi=com.android.systemui debug.stagefright.ccodec=4'

reset
rm "$w/lock"
s1=$(st)
im --stamp || fail "images --stamp exited $? with no lock: $(< "$w/err")"
[[ $(< "$w/out") == "$s1" && $s1 =~ ^[0-9a-f]{64}$ && $(st) == "$s1" ]] || fail "--stamp printed $(< "$w/out"), then $(st), not one sha256"
[[ ! -e $w/state && ! -e $w/inputs && ! -e $calls && ! -e $w/lock ]] || fail "--stamp wrote the state or the inputs, ran a tool or made the lock"
printf 'width=2560\ndensity=320\nubwc=0\n' > "$w/display"
[[ $(st) != "$s1" ]] || fail "--stamp did not change with the display file"
printf 'width=2560\ndensity=400\nubwc=0\n' > "$w/display"
[[ $(st) == "$s1" ]] || fail "--stamp did not come back with the display file"
printf 'width=2560\ndensity=400\nubwc=0\nhz=165\n' > "$w/display"
[[ $(st) == "$s1" ]] || fail "--stamp changed with hz"
printf 'hz=165\ntouch_mode=1\nwidth=2560\ndensity=400\nnavbar=0\nubwc=0\ngamepads=2\norientation=landscape\n' > "$w/display"
[[ $(st) == "$s1" ]] || fail "--stamp changed with keys the tool does not read"
printf 'width=2560\ndensity=400\nubwc=1\n' > "$w/display"
[[ $(st) != "$s1" ]] || fail "--stamp did not change with ubwc"
printf 'width=2560\ndensity=400\nubwc=0\nlight_sensor=1\n' > "$w/display"
[[ $(st) != "$s1" ]] || fail "--stamp did not change with light_sensor"
printf 'width=2560\ndensity=400\nubwc=0\ndensity=320\n' > "$w/display"
[[ $(st) == "$s1" ]] || fail "--stamp changed with a later density line"
printf 'width=2560\ndensity=400\nubwc=0\n' > "$w/display"
printf 'SET=other\n' >> "$pins"
[[ $(st) != "$s1" ]] || fail "--stamp did not change with the pins file"
cp "$tree/usr/share/microos-android/images.env" "$pins"
printf 'lxc.cgroup2.devices.allow = a\n' >> "$w/config_base"
[[ $(st) != "$s1" ]] || fail "--stamp did not change with Waydroid's config_base"
printf 'lxc.cgroup2.devices.deny = b *:* rwm\n' > "$w/config_base"
cp "$images" "$w/apply"
printf '\n' >> "$w/apply"
[[ $(MICROOS_ANDROID_PINS=$pins MICROOS_DISPLAY_FILE=$w/display MICROOS_WAYDROID_BASE=$w/config_base "$w/apply" --stamp) != "$s1" ]] ||
  fail "--stamp did not change with the script"

reset
im || fail "images exited $? on a new set: $(< "$w/err")"
[[ $(< "$calls") == "fetch $SYSTEM_URL $SYSTEM_SIZE $SYSTEM_SHA256 $w/cache/$sysz"$'\n'"fetch $VENDOR_URL $VENDOR_SIZE $VENDOR_SHA256 $w/cache/$venz"$'\n'"debugfs $w/images/$SET.tmp/system.img"$'\nwaydroid init -f\nwaydroid upgrade -o' ]] \
  || fail "new set calls: $(< "$calls")"
[[ $(readlink "$w/images/current") == "$SET" && $(ls "$w/images") == $'current\n'"$SET" ]] || fail "new set images dir: $(ls "$w/images")"
[[ $(cat "$w/images/$SET/system.img" "$w/images/$SET/vendor.img") == system.imgvendor.img ]] || fail "new set images not unpacked"
[[ -z $(find "$w/images/$SET" -perm /222) ]] || fail "the set is writable"
[[ -z $(ls -A "$w/cache") ]] || fail "zips left in the cache: $(ls "$w/cache")"
[[ $(< "$w/state") == $'state=ready\nset='"$SET" && $(< "$w/inputs") == "$s1" && ! -e $w/inputs.new ]] ||
  fail "state and inputs after a new set: $(< "$w/state"), $(< "$w/inputs")"
[[ $(props) == "$base debug.mesa.fd.mesa.debug=noubwc debug.mesa.tu.debug=noubwc" ]] || fail "props after a new set: $(props)"
printf 'lxc.cgroup2.devices.deny = b *:* rwm\n' > "$cfg"
gd > /dev/null 2> "$tmp/err" || fail "guard exited $? on the state a new set wrote: $(< "$tmp/err")"

rm "$w/inputs"
: > "$calls"
im || fail "images exited $? on a ready state with no inputs file: $(< "$w/err")"
[[ $(< "$calls") == 'waydroid upgrade -o' && $(< "$w/state") == $'state=ready\nset='"$SET" && $(< "$w/inputs") == "$s1" ]] ||
  fail "a ready state with no inputs file: calls $(< "$calls"), state $(< "$w/state")"

: > "$calls"
printf 'width=2560\ndensity=320\nubwc=1\n' > "$w/display"
sed -i 's/^persist.waydroid.fake_wifi = .*/persist.waydroid.fake_wifi = com.example.app/' "$w/waydroid.cfg"
grep -qxF 'persist.waydroid.fake_wifi = com.example.app' "$w/waydroid.cfg" || fail "no fake Wi-Fi line to replace in $w/waydroid.cfg"
sed -i 's/^debug.stagefright.ccodec = .*/debug.stagefright.ccodec = 0/' "$w/waydroid.cfg"
grep -qxF 'debug.stagefright.ccodec = 0' "$w/waydroid.cfg" || fail "no Codec2 line to replace in $w/waydroid.cfg"
im || fail "images exited $? on a ready set: $(< "$w/err")"
[[ $(< "$calls") == 'waydroid upgrade -o' ]] || fail "ready set calls: $(< "$calls")"
[[ $(props) == "${base/400/320}" ]] || fail "props with UBWC on, density 320, another fake Wi-Fi list and Codec2 off: $(props)"
[[ $(st) != "$s1" && $(< "$w/state") == $'state=ready\nset='"$SET" && $(< "$w/inputs") == "$(st)" ]] ||
  fail "state and inputs after a props only run: $(< "$w/state"), $(< "$w/inputs")"
printf 'width=2560\ndensity=400\nubwc=0\nlight_sensor=1\norientation=landscape:0,landscape-flipped:2,portrait:1,portrait-flipped:3\n' > "$w/display"
im || fail "images exited $? with a light sensor: $(< "$w/err")"
[[ $(props) == "$base debug.mesa.fd.mesa.debug=noubwc debug.mesa.tu.debug=noubwc ro.vendor.microos.light_sensor=1" ]] ||
  fail "props with a light sensor: $(props)"
printf 'width=2560\ndensity=400\nubwc=0\n' > "$w/display"
im || fail "images exited $? after the light sensor went: $(< "$w/err")"
[[ $(props) == "$base debug.mesa.fd.mesa.debug=noubwc debug.mesa.tu.debug=noubwc" ]] ||
  fail "props after the light sensor went: $(props)"

: > "$calls"
exec 8< "$w/lock"
flock -s 8
rc2=0
im || rc2=$?
exec 8<&-
[[ $rc2 == 0 && ! -s $calls ]] && grep -qF "the Android session holds $w/lock, $SET is applied" "$w/out" ||
  fail "a held lock on an applied set: rc $rc2, calls $(< "$calls"): $(< "$w/err")"
printf 'width=2560\ndensity=320\nubwc=0\n' > "$w/display"
before=$(< "$w/state")
had=$(< "$w/inputs")
: > "$calls"
exec 8< "$w/lock"
flock -s 8
rc2=0
im || rc2=$?
exec 8<&-
[[ $rc2 == 1 && $(< "$w/state") == "$before" && $(< "$w/inputs") == "$had" && ! -s $calls ]] &&
  grep -qF "the Android session holds $w/lock" "$w/err" || fail "a held lock on a ready set: rc $rc2: $(< "$w/err")"

reset
rc2=0
im --startable || rc2=$?
[[ $rc2 == 1 && $(< "$w/state") == $'state=failed\nset='"$SET" && $(< "$calls") == 'getent ahosts sourceforge.net' ]] &&
  grep -qF 'no name lookup for sourceforge.net' "$w/err" || fail "--startable with no set and no name lookup: rc $rc2: $(< "$w/err")"
im --unfetched || fail "--unfetched exited $? with no set"
: > "$w/names"
im --startable || fail "--startable exited $? with a name lookup: $(< "$w/err")"
rm "$w/names"
truncate -s "$SYSTEM_SIZE" "$w/cache/$sysz"
rc2=0
im --startable || rc2=$?
[[ $rc2 == 1 ]] || fail "--startable exited $rc2 with half of the set in the cache"
truncate -s "$VENDOR_SIZE" "$w/cache/$venz"
im --startable || fail "--startable exited $? with the set in the cache: $(< "$w/err")"
rm "$w/cache/$sysz" "$w/cache/$venz"
im || fail "images exited $? after --startable: $(< "$w/err")"
: > "$calls"
im --startable || fail "--startable exited $? on a ready set: $(< "$w/err")"
rc2=0
im --unfetched || rc2=$?
[[ $rc2 == 1 && ! -s $calls && $(< "$w/state") == $'state=ready\nset='"$SET" ]] || fail "--unfetched on a ready set: rc $rc2, calls $(< "$calls")"

reset
printf 'old\n' > "$w/inputs"
printf 'ro.system.product.cpu.abilist32=armeabi-v7a,armeabi\n' > "$w/build.prop"
rc2=0
im || rc2=$?
[[ $rc2 == 1 ]] && grep -q 'it needs AArch32' "$w/err" || fail "a 64_32 set: rc $rc2: $(< "$w/err")"
[[ ! -e $w/images/current && $(< "$w/state") == $'state=failed\nset='"$SET" && $(< "$w/inputs") == old ]] ||
  fail "a 64_32 set flipped current or left state $(< "$w/state"), inputs $(< "$w/inputs")"
! grep -q '^waydroid init' "$calls" || fail "a 64_32 set ran waydroid init"

reset
printf 'old\n' > "$w/inputs"
mv "$w/src/$sysz" "$w/src/$sysz.off"
rc2=0
im || rc2=$?
mv "$w/src/$sysz.off" "$w/src/$sysz"
[[ $rc2 == 1 && ! -e $w/images/current && $(< "$w/state") == $'state=failed\nset='"$SET" && $(< "$w/inputs") == old ]] ||
  fail "a failed fetch: rc $rc2, state $(< "$w/state"), inputs $(< "$w/inputs")"
! grep -q '^waydroid\|^debugfs' "$calls" || fail "a failed fetch ran: $(< "$calls")"

reset
mkdir -p "$w/lxcp/waydroid"
echo RUNNING > "$w/container"
rc2=0
im || rc2=$?
[[ $rc2 == 1 && ! -e $w/images/current && $(< "$w/state") == $'state=failed\nset='"$SET" && ! -e $w/inputs ]] &&
  grep -qF 'the Waydroid container is RUNNING, stop Android first' "$w/err" || fail "a running container: rc $rc2: $(< "$w/err")"
! grep -q '^waydroid\|^systemctl' "$calls" || fail "a running container ran: $(< "$calls")"

reset
mkdir -p "$w/lxcp/waydroid"
echo active > "$w/unit"
im || fail "images exited $? with the container stopped and its manager active: $(< "$w/err")"
[[ $(grep -v '^fetch \|^debugfs ' "$calls") == $'systemctl stop waydroid-container.service\nwaydroid init -f\nwaydroid upgrade -o' ]] ||
  fail "a stopped container with its manager active: $(< "$calls")"

reset
ln -s los20a-20260927-20261022 "$w/images/current"
printf 'old\n' > "$w/inputs"
exec 8< "$w/lock"
flock -s 8
rc2=0
im || rc2=$?
exec 8<&-
[[ $rc2 == 1 && $(< "$w/state") == $'state=failed\nset='"$SET" && $(< "$w/inputs") == old ]] &&
  grep -qF "the Android session holds $w/lock, $SET is fetched and applies on the next run" "$w/err" ||
  fail "a held lock after the fetch: rc $rc2: $(< "$w/err")"
[[ $(readlink "$w/images/current") == los20a-20260927-20261022 ]] && ! grep -q '^waydroid' "$calls" ||
  fail "a held lock after the fetch flipped current or ran waydroid: $(< "$calls")"
chmod -R u+w "$w/images"
im || fail "images exited $? once the lock was free: $(< "$w/err")"
[[ $(readlink "$w/images/current") == "$SET" && $(< "$w/state") == $'state=ready\nset='"$SET" && $(< "$w/inputs") == "$s1" ]] ||
  fail "the run after a held lock: current $(readlink "$w/images/current"), state $(< "$w/state"), inputs $(< "$w/inputs")"

reset
printf 'old\n' > "$w/inputs"
: > "$w/term"
rc2=0
{ im || rc2=$?; } 2> /dev/null
rm "$w/term"
[[ $rc2 == 143 && $(< "$w/state") == $'state=failed\nset='"$SET" && $(< "$w/inputs") == old ]] ||
  fail "a run stopped during the fetch: rc $rc2, state $(< "$w/state"), inputs $(< "$w/inputs")"

reset
printf 'density=400\n' > "$w/display"
rc2=0
im || rc2=$?
[[ $rc2 == 1 ]] && grep -q 'ubwc= in' "$w/err" || fail "a display file without ubwc: rc $rc2: $(< "$w/err")"

reset
printf 'density=400\nubwc=0\nlight_sensor=yes\n' > "$w/display"
rc2=0
im || rc2=$?
[[ $rc2 == 1 && ! -e $w/state ]] && grep -q 'light_sensor=yes in' "$w/err" ||
  fail "a display file with light_sensor=yes: rc $rc2: $(< "$w/err")"

overlay=$tree/usr/libexec/microos/microos-android-overlay
o=$tmp/ovl
hal=android.hardware.lights-service.microos
halbin=system/bin/hw/$hal
initrc=system/etc/init/$hal.rc
vintf=system/etc/vintf/manifest/$hal.xml
gapp=$o/wd/system/priv-app/Phonesky/Phonesky.apk
mkdir -p "$o/ship/${halbin%/*}" "$o/ship/${initrc%/*}" "$o/ship/${vintf%/*}" "$o/wd/vendor" "${gapp%/*}" "$o/var"
printf 'elf\n' > "$o/ship/$halbin"
printf 'service\n' > "$o/ship/$initrc"
printf 'manifest\n' > "$o/ship/$vintf"
printf 'apk\n' > "$gapp"
mf() {
  while (( $# )); do
    printf '%s %s %s\n' "$(sha256sum < "$o/ship/$2" | cut -d' ' -f1)" "$1" "$2"
    shift 2
  done > "$o/manifest"
}
ov() {
  PATH=$o/bin:$PATH MICROOS_ANDROID_OVERLAY_MANIFEST=$o/manifest MICROOS_ANDROID_OVERLAY_DIR=$o/ship \
    MICROOS_ANDROID_OVERLAY_SETS=$o/sets MICROOS_ANDROID_IMAGES=$o/images MICROOS_WAYDROID_OVERLAY=$o/wd \
    MICROOS_ANDROID_OVERLAY_STATE=$o/var/overlay.manifest "$overlay" > "$o/out" 2> "$o/err"
}
snap() { (cd "$o/wd" && find . -exec stat -c '%n %F %i %y %04a %u %g' {} + | LC_ALL=C sort); }
gstat=$(stat -c '%i %y' "$gapp")
untouched() {
  [[ $(stat -c '%i %y' "$gapp") == "$gstat" && $(< "$gapp") == apk ]] || fail "$1 touched the MindTheGapps file"
}

mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf"
ov || fail "overlay exited $? on a first apply: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 3 files, 3 copied, 0 removed' ]] ||
  fail "first apply printed: $(< "$o/out")"
for p in "$halbin" "$initrc" "$vintf"; do
  cmp -s "$o/ship/$p" "$o/wd/$p" || fail "first apply did not copy $p"
  [[ $(stat -c '%u %g' "$o/wd/$p") == "$(id -u) $(id -g)" ]] ||
    fail "first apply left $p owned by $(stat -c '%u %g' "$o/wd/$p")"
done
[[ $(stat -c %04a "$o/wd/$halbin" "$o/wd/$initrc" "$o/wd/$vintf" | paste -sd' ') == '0755 0644 0644' ]] ||
  fail "first apply modes: $(stat -c %04a "$o/wd/$halbin" "$o/wd/$initrc" "$o/wd/$vintf" | paste -sd' ')"
dirs=$(cd "$o/wd/system" && stat -c %04a bin bin/hw etc etc/init etc/vintf etc/vintf/manifest | sort -u)
[[ $dirs == 0755 ]] || fail "first apply parent modes: $dirs"
cmp -s "$o/manifest" "$o/var/overlay.manifest" || fail "first apply did not record the manifest"
[[ -z $(find "$o/wd" -name '.microos.*') ]] || fail "first apply left temp files: $(find "$o/wd" -name '.microos.*')"
untouched "first apply"

before=$(snap)
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
ov || fail "overlay exited $? on a rerun: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 3 files, 0 copied, 0 removed' ]] || fail "rerun printed: $(< "$o/out")"
[[ $(snap) == "$before" ]] ||
  fail "a rerun rewrote the overlay: $(diff <(echo "$before") <(snap) | grep '^[<>]' | tr '\n' ' ')"
[[ $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" ]] || fail "a rerun rewrote the state"

printf 'service v2\n' > "$o/ship/$initrc"
mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf"
chmod 0600 "$o/wd/$vintf"
bstat=$(stat -c '%i %y' "$o/wd/$halbin")
ov || fail "overlay exited $? on a changed file: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 3 files, 2 copied, 0 removed' ]] ||
  fail "changed file printed: $(< "$o/out")"
[[ $(< "$o/wd/$initrc") == 'service v2' ]] || fail "the changed $initrc was not replaced"
[[ $(stat -c %04a "$o/wd/$vintf") == 0644 ]] || fail "the 0600 $vintf was not set back to 0644"
[[ $(stat -c '%i %y' "$o/wd/$halbin") == "$bstat" ]] || fail "an unchanged $halbin was rewritten"
cmp -s "$o/manifest" "$o/var/overlay.manifest" || fail "the changed manifest was not recorded"
untouched "a changed file"

mf 0755 "$halbin" 0644 "$initrc"
ov || fail "overlay exited $? on a dropped file: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 2 files, 0 copied, 1 removed' ]] ||
  fail "dropped file printed: $(< "$o/out")"
[[ ! -e $o/wd/$vintf && -f $o/wd/$halbin && -f $o/wd/$initrc ]] || fail "the dropped $vintf is still in the overlay"
cmp -s "$o/manifest" "$o/var/overlay.manifest" || fail "the manifest without $vintf was not recorded"
untouched "a dropped file"

mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf"
printf 'tampered\n' > "$o/ship/$halbin"
before=$(snap)
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
rc2=0
ov || rc2=$?
err="microos-android-overlay: $o/ship/$halbin does not match its sha256 in $o/manifest"
[[ $rc2 == 1 && $(< "$o/err") == "$err" ]] ||
  fail "a corrupt shipped file: rc $rc2: $(< "$o/err")"
[[ $(snap) == "$before" && $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" ]] ||
  fail "a corrupt shipped file changed the overlay or the state"
printf 'elf\n' > "$o/ship/$halbin"

perm=system/etc/permissions/microos.xml
mkdir -p "$o/ship/${perm%/*}"
printf 'perm\n' > "$o/ship/$perm"
printf 'blocker\n' > "$o/wd/system/etc/permissions"
mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm"
rc2=0
ov || rc2=$?
[[ $rc2 == 1 && $(< "$o/err") == "microos-android-overlay: $o/wd/system/etc/permissions is not a directory" ]] ||
  fail "a blocked copy: rc $rc2: $(< "$o/err")"
[[ $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" ]] || fail "a failed apply wrote the state"
[[ -z $(find "$o/wd" -name '.microos.*') ]] || fail "a failed apply left temp files: $(find "$o/wd" -name '.microos.*')"
left=2
[[ ! -f $o/wd/$vintf ]] || left=1
rm "$o/wd/system/etc/permissions"
ov || fail "overlay exited $? after the blocker went: $(< "$o/err")"
[[ $(< "$o/out") == "microos-android-overlay: 4 files, $left copied, 0 removed" ]] ||
  fail "after the blocker printed: $(< "$o/out")"
cmp -s "$o/ship/$perm" "$o/wd/$perm" && cmp -s "$o/ship/$vintf" "$o/wd/$vintf" ||
  fail "the apply after the blocker went did not copy every file"
cmp -s "$o/manifest" "$o/var/overlay.manifest" || fail "the apply after the blocker went did not record the manifest"
untouched "a blocked copy"

before=$(snap)
cp "$o/var/overlay.manifest" "$o/state.ok"
printf '%064d 0644 system/../../escape\n' 0 > "$o/manifest"
rc2=0
ov || rc2=$?
[[ $rc2 == 1 && $(< "$o/err") == "microos-android-overlay: line 1 of $o/manifest leaves the overlay" ]] ||
  fail "a manifest path out of the overlay: rc $rc2: $(< "$o/err")"
[[ $(snap) == "$before" ]] && cmp -s "$o/state.ok" "$o/var/overlay.manifest" ||
  fail "a manifest path out of the overlay changed the overlay or the state"

mf 0755 "$halbin"
mv "$o/wd" "$o/wd.off"
rc2=0
ov || rc2=$?
[[ $rc2 == 1 && $(< "$o/err") == "microos-android-overlay: no $o/wd, waydroid init comes first" ]] ||
  fail "no overlay dir: rc $rc2: $(< "$o/err")"
[[ ! -e $o/wd ]] && cmp -s "$o/state.ok" "$o/var/overlay.manifest" ||
  fail "no overlay dir made the dir or wrote the state"
mv "$o/wd.off" "$o/wd"

sui=system/system_ext/priv-app/SystemUI/SystemUI.apk
img=$o/images/current/system.img
mkdir -p "$o/sets/systemui/${sui%/*}" "${img%/*}" "$o/bin"
: > "$img"
printf 'stock\n' > "$o/stock"
printf 'patched\n' > "$o/sets/systemui/$sui"
cat > "$o/bin/debugfs" <<EOF
#!/bin/sh
echo "debugfs \$*" >> "$o/calls"
echo 'debugfs 1.47.3 (8-Jul-2025)' >&2
[ "\$1 \$3" = "-R $img" ] || exit 9
if [ "\$2" != "cat /$sui" ]; then
  echo "\${2#cat }: File not found by ext2_lookup " >&2
elif [ -e "$o/short" ]; then
  head -c 3 "$o/stock"
  echo "/$sui: Attempt to read block from filesystem resulted in short read" >&2
else
  cat "$o/stock"
fi
EOF
chmod 755 "$o/bin/debugfs"
stock=$(sha256sum < "$o/stock" | cut -d' ' -f1)
sm() {
  printf '%s 0644 %s\n' "$(sha256sum < "$o/sets/systemui/$sui" | cut -d' ' -f1)" "$sui" > "$o/sets/systemui.manifest"
}
sb() { printf '%s /%s\n' "$1" "$sui" > "$o/sets/systemui.base"; }

mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm"
sm
sb "$stock"
ov || fail "overlay exited $? on a set with a matching base: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 5 files, 1 copied, 0 removed' ]] ||
  fail "a set with a matching base printed: $(< "$o/out")"
cmp -s "$o/sets/systemui/$sui" "$o/wd/$sui" && [[ $(stat -c %04a "$o/wd/$sui") == 0644 ]] ||
  fail "a set with a matching base did not place $sui"
[[ $(cd "$o/wd/system" && stat -c %04a system_ext system_ext/priv-app system_ext/priv-app/SystemUI | sort -u) == 0755 ]] ||
  fail "a set with a matching base made its parents with other modes"
cmp -s <(cat "$o/manifest" "$o/sets/systemui.manifest") "$o/var/overlay.manifest" ||
  fail "a set with a matching base did not record the union: $(< "$o/var/overlay.manifest")"
[[ $(< "$o/calls") == "debugfs -R cat /$sui $img" ]] || fail "a set with a matching base read the image: $(< "$o/calls")"
untouched "a set with a matching base"

before=$(snap)
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
ov || fail "overlay exited $? on a rerun with a set: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 5 files, 0 copied, 0 removed' ]] ||
  fail "a rerun with a set printed: $(< "$o/out")"
[[ $(snap) == "$before" && $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" ]] ||
  fail "a rerun with a set rewrote the overlay or the state"

printf 'service v3\n' > "$o/ship/$initrc"
printf 'patched v2\n' > "$o/sets/systemui/$sui"
mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm"
sm
other=$(printf 'other\n' | sha256sum | cut -d' ' -f1)
sb "$other"
rc2=0
ov || rc2=$?
[[ $rc2 == 1 && $(< "$o/err") == "microos-android-overlay: /$sui in $img has sha256 $stock, $o/sets/systemui.base wants $other" ]] ||
  fail "a base mismatch: rc $rc2: $(< "$o/err")"
[[ $(snap) == "$before" && $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" ]] ||
  fail "a base mismatch placed a file or wrote the state"
[[ -z $(find "$o/wd" -name '.microos.*') ]] || fail "a base mismatch left temp files: $(find "$o/wd" -name '.microos.*')"
untouched "a base mismatch"
printf 'service v2\n' > "$o/ship/$initrc"
printf 'patched\n' > "$o/sets/systemui/$sui"
sm
sb "$stock"

mkdir -p "$o/ship/${sui%/*}"
cp "$o/sets/systemui/$sui" "$o/ship/$sui"
mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm" 0644 "$sui"
rc2=0
ov || rc2=$?
[[ $rc2 == 1 && $(< "$o/err") == "microos-android-overlay: $sui is in $o/manifest and $o/sets/systemui.manifest" ]] ||
  fail "a path in two manifests: rc $rc2: $(< "$o/err")"
[[ $(snap) == "$before" && $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" ]] ||
  fail "a path in two manifests changed the overlay or the state"
rm -r "${o:?}/ship/system/system_ext"
mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm"

mv "$o/sets/systemui.manifest" "$o/systemui.manifest.off"
ov || fail "overlay exited $? on a set whose manifest is gone: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 4 files, 0 copied, 1 removed' ]] ||
  fail "a set whose manifest is gone printed: $(< "$o/out")"
[[ ! -e $o/wd/$sui && -f $o/wd/$halbin && -f $o/wd/$perm ]] || fail "the gone set's $sui is still in the overlay"
cmp -s "$o/manifest" "$o/var/overlay.manifest" || fail "the state after the set went is not the manifest"
untouched "a set whose manifest is gone"
mv "$o/systemui.manifest.off" "$o/sets/systemui.manifest"
ov || fail "overlay exited $? when the set came back: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 5 files, 1 copied, 0 removed' && -f $o/wd/$sui ]] ||
  fail "the set coming back printed: $(< "$o/out")"

before=$(snap)
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
refused() {
  rc2=0
  ov || rc2=$?
  [[ $rc2 == 1 && $(< "$o/err") == "microos-android-overlay: $1" ]] || fail "$2: rc $rc2: $(< "$o/err")"
  [[ $(snap) == "$before" && $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" ]] ||
    fail "$2 changed the overlay or the state"
  [[ -z $(find "$o/wd" -name '.microos.*') ]] || fail "$2 left temp files"
  untouched "$2"
}
bfile=$o/sets/systemui.base
mv "$img" "$img.off"
refused "no $img, $bfile needs it" "a base with no image"
mv "$img.off" "$img"
printf 'not a sha256 line\n' > "$bfile"
refused "line 1 of $bfile is not a sha256 and an image path" "a malformed base line"
printf '%s /system/../system/%s\n' "$stock" "$sui" > "$bfile"
refused "line 1 of $bfile leaves the image" "a base line with .."
printf '%s /system/missing.apk\n' "$stock" > "$bfile"
refused "debugfs cannot read /system/missing.apk in $img: /system/missing.apk: File not found by ext2_lookup " \
  "a base naming a path the image lacks"
sb "$stock"
: > "$o/short"
refused "debugfs cannot read /$sui in $img: /$sui: Attempt to read block from filesystem resulted in short read" \
  "a debugfs read failure"
rm "$o/short"
mv "$o/stock" "$o/stock.off"
: > "$o/stock"
refused "debugfs cannot read /$sui in $img: it printed nothing" "a debugfs read with no output"
mv "$o/stock.off" "$o/stock"
printf '%s 0644 %s\n' "$stock" "$sui" > "$o/sets/ghost.manifest"
refused "no $o/sets/ghost for $o/sets/ghost.manifest" "a manifest with no set dir"
rm "$o/sets/ghost.manifest"
printf 'tampered\n' > "$o/sets/systemui/$sui"
refused "$o/sets/systemui/$sui does not match its sha256 in $o/sets/systemui.manifest" "a corrupt set file"
printf 'patched\n' > "$o/sets/systemui/$sui"
mkdir -p "$o/sets/alt/${sui%/*}"
cp "$o/sets/systemui/$sui" "$o/sets/alt/$sui"
cp "$o/sets/systemui.manifest" "$o/sets/alt.manifest"
refused "$sui is in $o/sets/alt.manifest and $o/sets/systemui.manifest" "two sets listing the same path"
rm -r "${o:?}/sets/alt" "${o:?}/sets/alt.manifest"
ov || fail "overlay exited $? once the error cases were undone: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 5 files, 0 copied, 0 removed' && $(snap) == "$before" ]] ||
  fail "the run after the error cases printed: $(< "$o/out")"

xp=vendor_extra/etc/seccomp_policy/mediaswcodec.policy
xstate=$o/var/overlay.vendor_extra.manifest
[[ ! -e $xstate ]] || fail "runs with no vendor_extra file made $xstate"
mkdir -p "$o/ship/${xp%/*}"
printf 'sched_setscheduler: arg1 == 3\n' > "$o/ship/$xp"
mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm" 0644 "$xp"
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
ov || fail "overlay exited $? on a vendor_extra file: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 6 files, 1 copied, 0 removed' ]] ||
  fail "a vendor_extra file printed: $(< "$o/out")"
[[ $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" ]] || fail "a vendor_extra file rewrote the state"
cmp -s "$o/ship/$xp" "$o/wd/$xp" && [[ $(stat -c %04a "$o/wd/$xp") == 0644 ]] || fail "$xp was not placed"
cmp -s <(awk -v p="$xp" '$3 != p' "$o/manifest"; cat "$o/sets/systemui.manifest") "$o/var/overlay.manifest" &&
  cmp -s <(awk -v p="$xp" '$3 == p' "$o/manifest") "$xstate" ||
  fail "$xp was not recorded apart from the rest: $(< "$o/var/overlay.manifest") | $(cat "$xstate" 2> /dev/null)"
untouched "a vendor_extra file"

before=$(snap)
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
xst=$(stat -c '%i %y' "$xstate")
printf '%s 0644 vendor_extras/etc/policy\n' "$(sha256sum < "$o/ship/$xp" | cut -d' ' -f1)" >> "$o/manifest"
refused "line 6 of $o/manifest is not a sha256, a mode and an overlay path" "a manifest path under vendor_extras"
[[ $(stat -c '%i %y' "$xstate") == "$xst" ]] || fail "a manifest path under vendor_extras wrote $xstate"
mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm" 0644 "$xp"

cp "$o/var/overlay.manifest" "$o/state.ok"
cp "$xstate" "$o/xstate.ok"
cat "$xstate" >> "$o/var/overlay.manifest"
before=$(snap)
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
xst=$(stat -c '%i %y' "$xstate")
refused "line 6 of $o/var/overlay.manifest is a vendor_extra path" "a vendor_extra line in the state"
[[ $(stat -c '%i %y' "$xstate") == "$xst" ]] || fail "a vendor_extra line in the state wrote $xstate"
cp "$o/state.ok" "$o/var/overlay.manifest"
head -n 1 "$o/var/overlay.manifest" >> "$xstate"
before=$(snap)
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
xst=$(stat -c '%i %y' "$xstate")
refused "line 2 of $xstate is not a vendor_extra path" "a system line in $xstate"
[[ $(stat -c '%i %y' "$xstate") == "$xst" ]] || fail "a system line in $xstate rewrote it"
cp "$o/xstate.ok" "$xstate"
xst=$(stat -c '%i %y' "$xstate")
mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm"

main=$here/waydroid-host/overlay-294c7fd
blob=$(printf 'blob %s\0' "$(stat -c %s "$main")" | cat - "$main" | sha1sum | cut -d' ' -f1)
[[ $blob == c6ad9b5570bef9851d88b23ee07802c8b634a306 ]] || fail "$main is git blob $blob, 294c7fd ships c6ad9b5570be"
rc2=0
PATH=$o/bin:$PATH MICROOS_ANDROID_OVERLAY_MANIFEST=$o/manifest MICROOS_ANDROID_OVERLAY_DIR=$o/ship \
  MICROOS_ANDROID_OVERLAY_SETS=$o/sets MICROOS_ANDROID_IMAGES=$o/images MICROOS_WAYDROID_OVERLAY=$o/wd \
  MICROOS_ANDROID_OVERLAY_STATE=$o/var/overlay.manifest bash "$main" > "$o/out" 2> "$o/err" || rc2=$?
[[ $rc2 == 0 && $(< "$o/out") == 'microos-android-overlay: 5 files, 0 copied, 0 removed' ]] ||
  fail "the 294c7fd script on the split state: rc $rc2: $(< "$o/out") $(< "$o/err")"
[[ -f $o/wd/$xp && $(stat -c '%i %y' "$xstate") == "$xst" ]] || fail "the 294c7fd script touched $xp or $xstate"
cmp -s <(cat "$o/manifest" "$o/sets/systemui.manifest") "$o/var/overlay.manifest" ||
  fail "the 294c7fd script did not record its union"
untouched "the 294c7fd script"

mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm" 0644 "$xp"
before=$(snap)
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
ov || fail "overlay exited $? after the 294c7fd script with $xp still listed: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 6 files, 0 copied, 0 removed' ]] ||
  fail "the run after the 294c7fd script with $xp still listed printed: $(< "$o/out")"
[[ $(snap) == "$before" && $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" &&
  $(stat -c '%i %y' "$xstate") == "$xst" ]] ||
  fail "the run after the 294c7fd script with $xp still listed rewrote the overlay or a state file"
mf 0755 "$halbin" 0644 "$initrc" 0644 "$vintf" 0644 "$perm"

old=$here/waydroid-host/overlay-6fb6323
blob=$(printf 'blob %s\0' "$(stat -c %s "$old")" | cat - "$old" | sha1sum | cut -d' ' -f1)
[[ $blob == 316680801b1b74cc148d22c40948371acc02909e ]] || fail "$old is git blob $blob, 6fb6323 ships 316680801b1b"
rc2=0
MICROOS_ANDROID_OVERLAY_MANIFEST=$o/manifest MICROOS_ANDROID_OVERLAY_DIR=$o/ship MICROOS_WAYDROID_OVERLAY=$o/wd \
  MICROOS_ANDROID_OVERLAY_STATE=$o/var/overlay.manifest bash "$old" > "$o/out" 2> "$o/err" || rc2=$?
[[ $rc2 == 0 && $(< "$o/out") == 'microos-android-overlay: 4 files, 0 copied, 1 removed' ]] ||
  fail "the 6fb6323 script on the union state: rc $rc2: $(< "$o/out") $(< "$o/err")"
[[ ! -e $o/wd/$sui && -f $o/wd/$halbin && -f $o/wd/$initrc && -f $o/wd/$vintf && -f $o/wd/$perm ]] ||
  fail "the 6fb6323 script did not remove only the set's $sui"
cmp -s "$o/manifest" "$o/var/overlay.manifest" || fail "the 6fb6323 script did not record its manifest"
untouched "the 6fb6323 script"
[[ -f $o/wd/$xp && $(stat -c '%i %y' "$xstate") == "$xst" ]] || fail "the 6fb6323 script touched $xp or $xstate"

ov || fail "overlay exited $? after the 6fb6323 script: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 5 files, 1 copied, 1 removed' ]] ||
  fail "the run after the 6fb6323 script printed: $(< "$o/out")"
[[ ! -e $o/wd/$xp && -f $o/wd/$sui && -f $xstate && ! -s $xstate ]] ||
  fail "the run after the 6fb6323 script did not remove the dropped $xp or put $sui back"
cmp -s <(cat "$o/manifest" "$o/sets/systemui.manifest") "$o/var/overlay.manifest" ||
  fail "the run after the 6fb6323 script did not record the union"
st=$(stat -c '%i %y' "$o/var/overlay.manifest")
xst=$(stat -c '%i %y' "$xstate")
ov || fail "overlay exited $? on a rerun with an empty $xstate: $(< "$o/err")"
[[ $(< "$o/out") == 'microos-android-overlay: 5 files, 0 copied, 0 removed' ]] ||
  fail "a rerun with an empty $xstate printed: $(< "$o/out")"
[[ $(stat -c '%i %y' "$o/var/overlay.manifest") == "$st" && $(stat -c '%i %y' "$xstate") == "$xst" ]] ||
  fail "a rerun with an empty $xstate rewrote a state file"

exit "$rc"
