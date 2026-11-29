#!/usr/bin/env bash
set -euo pipefail

dir=${1:?usage: pkg-android-guest-apks.sh <rpmdir>}
here=$(cd "$(dirname "$0")" && pwd)
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
. "$dir/SOURCE.env"
readelf=/opt/android-ndk-$NDK_VERSION/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf
tools=/opt/android-build-tools-$BUILD_TOOLS_VERSION
share=/usr/share/microos-android
overlay=$share/overlay
manifest=$share/overlay.manifest
vendorpin=$share/overlay.vendor
hal=android.hardware.lights-service.microos
bin=$overlay/system/bin/hw/$hal
initrc=$overlay/system/etc/init/$hal.rc
vintf=$overlay/system/etc/vintf/manifest/$hal.xml
vib=android.hardware.vibrator-service.microos
vbin=$overlay/system/bin/hw/$vib
vinitrc=$overlay/system/etc/init/$vib.rc
vvintf=$overlay/system/etc/vintf/manifest/$vib.xml
helper=$overlay/system/priv-app/MicroOsHelper/MicroOsHelper.apk
rro=$overlay/system/product/overlay/MicroOsTelephony/MicroOsTelephonyOverlay.apk
display=$overlay/system/product/overlay/MicroOsDisplay/MicroOsDisplayOverlay.apk
volumes=$overlay/vendor/etc/audio_policy_volumes.xml
vendorvintf=$overlay/vendor/etc/vintf/manifest.xml
hwc=$overlay/vendor/lib64/hw/hwcomposer.waydroid.so
audiohal=$overlay/vendor/lib64/hw/audio.primary.waydroid.so
swpolicy=$overlay/vendor_extra/etc/seccomp_policy/mediaswcodec.policy
licdir=/usr/share/licenses/microos-android-guest-apks
licenses=(COPYING.wayland COPYING.wayland-protocols LICENSE.hardware-waydroid LICENSE.libffi LICENSE.libxkbcommon
  NOTICE.bionic NOTICE.hardware-waydroid NOTICE.libxkbcommon-parser NOTICE.libhardware LGPL.pulseaudio COPYING.alsa-lib)
hwcpatches=(0001-hwc-private-roundtrip-queue.patch 0002-hwc-pen-on-touch-device.patch 0003-hwc-vsync-presented-grid.patch)
audiopatches=(0001-audio-pulse-output.patch)

rpm=$(find "$dir" -maxdepth 1 -name 'microos-android-guest-apks-1-*.microos.aarch64.rpm')
srpm=$(find "$dir" -maxdepth 1 -name 'microos-android-guest-apks-1-*.src.rpm')
if [[ -z $rpm || $(wc -l <<<"$rpm") -ne 1 || -z $srpm || $(wc -l <<<"$srpm") -ne 1 ]]; then
  echo "FAIL: expected one microos-android-guest-apks aarch64 RPM and one SRPM in $dir" >&2
  exit 1
fi
others=$(find "$dir" -maxdepth 1 -name '*.rpm' ! -samefile "$rpm" ! -samefile "$srpm")
if [[ -n $others ]]; then fail "other RPMs: $others"; fi

if [[ $(rpm -qp --qf '%{VENDOR}' "$rpm") != MicroOS ]]; then fail "vendor"; fi
if [[ $(rpm -qp --qf '%{RELEASE}' "$rpm") != *.microos ]]; then fail "release"; fi
if [[ $(rpm -qp --qf '%{SOURCERPM}' "$rpm") != "${srpm##*/}" ]]; then fail "SOURCERPM"; fi
license=$(rpm -qp --qf '%{LICENSE}' "$rpm")
want='GPL-2.0-or-later AND Apache-2.0 AND MIT AND BSD-2-Clause AND BSD-3-Clause AND HPND AND HPND-sell-variant'
if [[ $license != "$want AND GPL-3.0-or-later WITH Bison-exception-2.2 AND LGPL-2.1-or-later" ]]; then
  fail "license tag: $license"
fi
if requires=$(rpm -qp --requires "$rpm" | grep -v '^rpmlib('); then fail "requires: $requires"; fi

sources=$(rpm -qp --qf '[%{SOURCE}\n]' "$srpm" | sort)
want=$(printf '%s\n' overlay.manifest service.c "$hal.rc" "$hal.xml" vibrator.c "$vib.rc" "$vib.xml" build.sh \
  SOURCE.env microos-android-guest-apks-helper.tar.gz microos-android-guest-apks-telephony.tar.gz \
  microos-android-guest-apks-display.tar.gz audio_policy_volumes.xml manifest.xml hwcomposer.waydroid.so \
  "${hwcpatches[@]}" hwc.env "${licenses[@]}" audio_hw.c "${audiopatches[@]}" audio.env alsa-headers.sh \
  microos-android-guest-apks-audio.tar.gz mediaswcodec.policy | sort)
if [[ $sources != "$want" ]]; then fail "SRPM sources: $(tr '\n' ' ' <<<"$sources")"; fi

files=$(rpm -qlp "$rpm" | LC_ALL=C sort)
expected=$(printf '%s\n' "$share" "$manifest" "$vendorpin" "$overlay" "$overlay/system" \
  "$overlay/system/bin" "${bin%/*}" "$bin" "$vbin" \
  "$overlay/system/etc" "${initrc%/*}" "$initrc" "$vinitrc" "$overlay/system/etc/vintf" "${vintf%/*}" "$vintf" \
  "$vvintf" \
  "$overlay/system/priv-app" "${helper%/*}" "$helper" "$overlay/system/product" "${rro%/*/*}" "${rro%/*}" "$rro" \
  "${display%/*}" "$display" \
  "$overlay/vendor" "${volumes%/*}" "$volumes" "${vendorvintf%/*}" "$vendorvintf" "$overlay/vendor/lib64" \
  "${hwc%/*}" "$hwc" "$audiohal" "$overlay/vendor_extra" "$overlay/vendor_extra/etc" "${swpolicy%/*}" "$swpolicy" \
  "$licdir" "${licenses[@]/#/$licdir/}" | LC_ALL=C sort)
if [[ $files != "$expected" ]]; then
  fail "file list: $(diff <(echo "$expected") <(echo "$files") | grep '^[<>]' | tr '\n' ' ')"
fi
modes=$(rpm -qp --qf '[%{FILEMODES:perms} %{FILENAMES}\n]' "$rpm" \
  | awk -v bin="$bin" -v vbin="$vbin" '
    $2 == bin || $2 == vbin ? $1 != "-rwxr-xr-x" : $1 != "drwxr-xr-x" && $1 != "-rw-r--r--"')
if [[ -n $modes ]]; then fail "modes other than 755 dirs, 755 HALs and 644 files: $modes"; fi

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
mkdir "$tmp/root" "$tmp/src"
rpm2cpio "$rpm" > "$tmp/rpm.cpio"
rpm2cpio "$srpm" > "$tmp/srpm.cpio"
(cd "$tmp/root" && cpio -idm --quiet < "$tmp/rpm.cpio")
(cd "$tmp/src" && cpio -idm --quiet < "$tmp/srpm.cpio")
root=$tmp/root

pins=$(printf '%s\n' \
  "d3b51bf93e9a626a36c288b772313367b2a3cd8220f1427d4b5e1464136495c7 0755 ${bin#"$overlay"/}" \
  "d58f19243ee3494a2f009a0cf3335a2f4c676cba263a11556c736be7d0270d5c 0755 ${vbin#"$overlay"/}" \
  "1a9f711f51b113e3e5326ef35c076e470a1c732ee667197df8effca34803c56c 0644 ${initrc#"$overlay"/}" \
  "6a9741eba52cc880f8affa75dfa3e830e67f2c067b923dd6e669dafb84569f4c 0644 ${vinitrc#"$overlay"/}" \
  "b163a203c7ddc5c2886f6030c3c531341b68d7d0a6b6d2d2aaa46eb0cf12efd7 0644 ${vintf#"$overlay"/}" \
  "c8e42691c4d54d52877ce0602d7036a074bdf5009119c3c75d1450906953877c 0644 ${vvintf#"$overlay"/}" \
  "1bea3541ad971602a40620f72231d40d421ec26aea80092e8e3573ac51b1a223 0644 ${helper#"$overlay"/}" \
  "59e26f9b74cc394eee5a989d55654759dbcff651f7dd7541a90801a0ebf0a9f5 0644 ${display#"$overlay"/}" \
  "01870ad79f25ac482a18a3c0c7ae0474f8e2d51dd1e963f1dcba16c1eba3e3de 0644 ${rro#"$overlay"/}" \
  "4ef8bc89e575d9be09ce25975e368493ee0b04256a67ab1b584bf1717a894166 0644 ${volumes#"$overlay"/}" \
  "3e0242a9cb3a1b9460a946f89a57189161c428747f505ebdf2c1709e77355a1f 0644 ${vendorvintf#"$overlay"/}" \
  "a4d86db7c7f6c6b10ef1713af59f7a4dfc96a99271a1b557cc494b1d33ed0633 0644 ${audiohal#"$overlay"/}" \
  "83ec0b77a6dc967872b7ae935d082a3037fdd35bd3c5ac0f1d352eddba8fdce0 0644 ${hwc#"$overlay"/}" \
  "e9c93ab6c9e227d5753723d4ab6ecdf0044c631b3995c8907fa7fb57e1a966c8 0644 ${swpolicy#"$overlay"/}")
[[ $(< "$root$manifest") == "$pins" ]] ||
  fail "$manifest is not the pinned lights and vibrator HALs, helper, telephony and display overlay, volume, VINTF," \
    "audio HAL, composer and media.swcodec seccomp policy set: $(< "$root$manifest")"
while read -r sum mode path; do
  echo "$sum  $root$overlay/$path" | sha256sum -c --status - || fail "$overlay/$path does not match its manifest sha256"
  [[ $(stat -c %04a "$root$overlay/$path") == "$mode" ]] || fail "$overlay/$path is not $mode"
done < "$root$manifest"
[[ $(find "$root$overlay" -type f | wc -l) == $(wc -l < "$root$manifest") ]] ||
  fail "$overlay holds files its manifest does not list"

cmp -s "$tmp/src/$hal.rc" "$root$initrc" || fail "$initrc is not the SRPM's $hal.rc"
cmp -s "$tmp/src/$hal.xml" "$root$vintf" || fail "$vintf is not the SRPM's $hal.xml"
cmp -s "$tmp/src/$vib.rc" "$root$vinitrc" || fail "$vinitrc is not the SRPM's $vib.rc"
cmp -s "$tmp/src/$vib.xml" "$root$vvintf" || fail "$vvintf is not the SRPM's $vib.xml"
cmp -s "$tmp/src/audio_policy_volumes.xml" "$root$volumes" || fail "$volumes is not the SRPM's audio_policy_volumes.xml"
cmp -s "$tmp/src/manifest.xml" "$root$vendorvintf" || fail "$vendorvintf is not the SRPM's manifest.xml"
[[ $(< "$root$swpolicy") == 'sched_setscheduler: arg1 == 3' ]] &&
  cmp -s "$tmp/src/mediaswcodec.policy" "$root$swpolicy" ||
  fail "$swpolicy is not the SRPM's mediaswcodec.policy allowing only SCHED_BATCH"
[[ $(< "$root$vendorpin") == "VENDOR_SHA256=$VENDOR_SHA256" ]] || fail "$vendorpin is not SOURCE.env's VENDOR_SHA256"
[[ -z $(find "$tmp/src" \( -name '*.so' ! -name hwcomposer.waydroid.so \) -o -name '*.zip' -o -name "$hal" \
  -o -name "$vib") ]] ||
  fail "the SRPM holds a binary other than the composer or an NDK file"
mkdir "$tmp/helper"
tar -xzf "$tmp/src/microos-android-guest-apks-helper.tar.gz" -C "$tmp/helper"
tar -xzf "$tmp/src/microos-android-guest-apks-telephony.tar.gz" -C "$tmp/helper"
tar -xzf "$tmp/src/microos-android-guest-apks-display.tar.gz" -C "$tmp/helper"
keys=$(find "$tmp/src" "$tmp/helper" -name '*.keystore' -o -name '*.jks' -o -name '*.p12' -o -name '*.pk8' \
  -o -name '*.pem' -o -name 'keystore.properties' -o -name '*.apk' -o -name '*.dex' -o -name '*.jar')
[[ -z $keys ]] || fail "the SRPM holds a key or a built file: $keys"
[[ -z $(find "$root$overlay" -path '*/etc/permissions/*' -o -path '*/etc/sysconfig/*') ]] ||
  fail "$overlay holds a privapp-permissions or sysconfig file"

for b in "$bin" "$vbin"; do
  out=$("$readelf" -l -S "$root$b") || fail "llvm-readelf cannot read $b"
  grep -qF '[Requesting program interpreter: /system/bin/linker64]' <<<"$out" ||
    fail "$b is not an Android arm64 executable"
  if grep -qF .symtab <<<"$out"; then fail "$b is not stripped"; fi
done

cmp -s "$tmp/src/hwcomposer.waydroid.so" "$root$hwc" || fail "$hwc is not the SRPM's hwcomposer.waydroid.so"
pin() { sed -n "s/^$1=//p" "$tmp/src/hwc.env"; }
apin() { sed -n "s/^$1=//p" "$tmp/src/audio.env"; }
one_series() {
  (cd "$tmp/src" && awk '
    /^diff --git a\// { file = $3 }
    /^index [0-9a-f]+\.\.[0-9a-f]+ / {
      split($2, blob, /\.\./)
      if (file in post && substr(post[file], 1, 7) != substr(blob[1], 1, 7)) print FILENAME, file
      post[file] = blob[2]
    }' "$@")
}
[[ $(sha256sum < "$root$hwc") == "$(pin HWC_SHA256)  -" ]] || fail "$hwc is not the library hwc.env pins"
for i in "${!hwcpatches[@]}"; do
  [[ $(sha256sum < "$tmp/src/${hwcpatches[i]}") == "$(pin "HWC_PATCH$((i + 1))_SHA256")  -" ]] ||
    fail "${hwcpatches[i]} is not the patch hwc.env pins"
done
series=$(one_series "${hwcpatches[@]}")
[[ -z $series ]] || fail "the composer patches are not one series in order: $series"
[[ $(pin VENDOR_SHA256) == "$VENDOR_SHA256" ]] || fail "hwc.env's VENDOR_SHA256 is not SOURCE.env's"
out=$("$readelf" -h -n "$root$hwc") || fail "llvm-readelf cannot read $hwc"
grep -qE '^ +Machine: +AArch64$' <<<"$out" || fail "$hwc is not aarch64"
grep -qE '^ +Build ID: 4594e9ca8272df47a1043cda4b535f06$' <<<"$out" || fail "$hwc BuildId"
[[ $(pin HWC_BUILD_ID) == 4594e9ca8272df47a1043cda4b535f06 ]] || fail "hwc.env's HWC_BUILD_ID"

mkdir "$tmp/audio"
tar -xzf "$tmp/src/microos-android-guest-apks-audio.tar.gz" -C "$tmp/audio"
cp "$tmp/src/audio_hw.c" "$tmp/audio/audio_hw.c"
filepins=$(sed -n 's/^FILE=//p' "$tmp/src/audio.env")
while read -r path repo repopath sum; do
  case $path in
    licenses/*) file=$tmp/src/${path#licenses/} ;;
    *) file=$tmp/audio/$path ;;
  esac
  [[ $(apin "${repo}_URL") == https://github.com/* && $(apin "${repo}_COMMIT") =~ ^[0-9a-f]{40}$ && -n $repopath ]] ||
    fail "audio.env names no repo URL, commit and path for $path"
  [[ -f $file && $(sha256sum < "$file") == "$sum  -" ]] || fail "$path is not the file audio.env pins"
done <<<"$filepins"
unpinned=$(LC_ALL=C comm -23 <(cd "$tmp/audio" && find audio_hw.c include alsa -type f | LC_ALL=C sort) \
  <(cut -d' ' -f1 <<<"$filepins" | LC_ALL=C sort))
[[ -z $unpinned ]] || fail "vendored audio files audio.env does not pin: $(tr '\n' ' ' <<<"$unpinned")"
for f in NOTICE.libhardware LGPL.pulseaudio COPYING.alsa-lib; do
  grep -qx "licenses/$f .*" <<<"$filepins" || fail "audio.env does not pin the license text $f"
done
for i in "${!audiopatches[@]}"; do
  [[ $(sha256sum < "$tmp/src/${audiopatches[i]}") == "$(apin "PATCH$((i + 1))_SHA256")  -" ]] ||
    fail "${audiopatches[i]} is not the patch audio.env pins"
done
series=$(one_series "${audiopatches[@]}")
[[ -z $series ]] || fail "the audio patches are not one series in order: $series"
size=$(stat -c %s "$tmp/audio/audio_hw.c")
base=$({ printf 'blob %s\0' "$size"; cat "$tmp/audio/audio_hw.c"; } | sha1sum | cut -c1-7)
grep -qE "^index ${base}[0-9a-f]*\.\." "$tmp/src/${audiopatches[0]}" ||
  fail "${audiopatches[0]} does not start from the audio_hw.c audio.env pins"
[[ $(apin MANIFEST_COMMIT) == "$(pin MANIFEST_COMMIT)" ]] || fail "audio.env's MANIFEST_COMMIT is not hwc.env's"
out=$("$readelf" -h -l -S -d --dyn-syms -W "$root$audiohal") || fail "llvm-readelf cannot read $audiohal"
grep -qE '^ +Machine: +AArch64$' <<<"$out" || fail "$audiohal is not aarch64"
grep -qE '^ +Type: +DYN ' <<<"$out" || fail "$audiohal is not a shared object"
if grep -qE '^ +INTERP ' <<<"$out"; then fail "$audiohal names an interpreter"; fi
if grep -qF .symtab <<<"$out"; then fail "$audiohal is not stripped"; fi
if grep -qF TEXTREL <<<"$out"; then fail "$audiohal has text relocations"; fi
needed=$(sed -n 's/.*(NEEDED) *Shared library: \[\(.*\)\]$/\1/p' <<<"$out" | LC_ALL=C sort | paste -sd' ')
[[ $needed == "libasound.so libc.so libcutils.so liblog.so libpulse.so" ]] || fail "$audiohal NEEDED: $needed"
[[ -n $(awk '$4 == "OBJECT" && $5 == "GLOBAL" && $7 != "UND" && $8 == "HMI"' <<<"$out") ]] ||
  fail "$audiohal does not export HMI"
patch -s -p2 -d "$tmp/audio" < "$tmp/src/${audiopatches[0]}" || fail "${audiopatches[0]} does not apply"
bash "$tmp/src/alsa-headers.sh" "$tmp/audio/alsa" "$tmp/audio/include" || fail "alsa-headers.sh"
if gcc -std=gnu11 -O2 -g -Wall -Wextra -Wno-unused-parameter -Wno-unused-but-set-variable -Werror -DNDEBUG \
  -D_GNU_SOURCE '-D__unused=__attribute__((unused))' -isystem "$tmp/audio/include" -I "$here/pkg-android-guest-apks" \
  -pthread -o "$tmp/audiotest" "$tmp/audio/audio_hw.c" "$here/pkg-android-guest-apks/fakepulse.c" \
  "$here/pkg-android-guest-apks/audiotest.c"; then
  "$tmp/audiotest" || fail "audiotest"
else
  fail "the audio HAL does not build against fakepulse"
fi
licfiles=$(rpm -qp --licensefiles "$rpm" | LC_ALL=C sort)
[[ $licfiles == "$(printf '%s\n' "${licenses[@]/#/$licdir/}" | LC_ALL=C sort)" ]] ||
  fail "license files: $(tr '\n' ' ' <<<"$licfiles")"
for f in "${licenses[@]}"; do
  cmp -s "$tmp/src/$f" "$root$licdir/$f" || fail "$licdir/$f is not the SRPM's $f"
done

check_signed() {
  local apk=$root$1 cert=$2 out
  "$tools/zipalign" -c -p 4 "$apk" > /dev/null || fail "$1 is not 4 byte aligned"
  [[ $(unzip -Z "$apk" resources.arsc | awk '{ print $6 }') == stor ]] || fail "$1 stores resources.arsc compressed"
  out=$(java --enable-native-access=ALL-UNNAMED -jar "$tools/lib/apksigner.jar" verify -v --print-certs \
    --min-sdk-version 24 "$apk") || { fail "$1 signature"; return; }
  grep -qx 'Verified using v1 scheme (JAR signing): false' <<<"$out" || fail "$1 has a v1 signature"
  grep -qx 'Verified using v2 scheme (APK Signature Scheme v2): true' <<<"$out" || fail "$1 has no v2 signature"
  grep -qx 'Verified using v3 scheme (APK Signature Scheme v3): true' <<<"$out" || fail "$1 has no v3 signature"
  grep -qx 'Number of signers: 1' <<<"$out" || fail "$1 signers"
  grep -qx "Signer #1 certificate SHA-256 digest: $cert" <<<"$out" || fail "$1 is not signed with $cert"
}

check_helper() {
  local apk=$root$helper pkg=net.seilent.microos.helper perm=android.permission.BIND_QUICK_SETTINGS_TILE out want
  out=$("$tools/aapt2" dump badging "$apk") || { fail "aapt2 cannot read $helper"; return; }
  grep -q "^package: name='$pkg' versionCode='1' versionName='1.0' " <<<"$out" ||
    fail "$helper package line: $(head -n 1 <<<"$out")"
  grep -qx "minSdkVersion:'$SDK_API'" <<<"$out" || fail "$helper minSdkVersion"
  grep -qx "targetSdkVersion:'$SDK_API'" <<<"$out" || fail "$helper targetSdkVersion"
  [[ $(grep '^uses-permission:' <<<"$out") == "uses-permission: name='android.permission.MODIFY_AUDIO_SETTINGS'" ]] ||
    fail "$helper permissions: $(grep '^uses-permission:' <<<"$out" | tr '\n' ' ')"
  if grep -q '^launchable-activity:' <<<"$out"; then fail "$helper has a launcher activity"; fi
  out=$("$tools/aapt2" dump xmltree --file AndroidManifest.xml "$apk") || { fail "aapt2 cannot dump $helper"; return; }
  grep -qF ':persistent(0x0101000d)=true' <<<"$out" || fail "$helper is not persistent"
  grep -qF ':allowBackup(0x01010280)=false' <<<"$out" || fail "$helper allows backup"
  if grep -qF ':sharedUserId(' <<<"$out"; then fail "$helper sets a sharedUserId"; fi
  if grep -qE '^ *E: (receiver|provider) ' <<<"$out"; then fail "$helper declares a receiver or a provider"; fi
  out=$(awk '
    /^ *E: / {
      if (kind != "" && exported == "true") print kind, name, permission
      kind = $2 ~ /^(activity|activity-alias|service|receiver|provider)$/ ? $2 : ""
      name = "-"; exported = "false"; permission = "-"
      next
    }
    kind != "" && /:name\(0x01010003\)="/ { split($0, v, "\""); name = v[2] }
    kind != "" && /:exported\(0x01010010\)=true/ { exported = "true" }
    kind != "" && /:permission\(0x01010006\)="/ { split($0, v, "\""); permission = v[2] }
    END { if (kind != "" && exported == "true") print kind, name, permission }
  ' <<<"$out" | LC_ALL=C sort)
  want=$(printf '%s\n' "activity $pkg.TilePrefsActivity $perm" "service $pkg.BluetoothTile $perm" \
    "service $pkg.InternetTile $perm" | LC_ALL=C sort)
  [[ $out == "$want" ]] || fail "$helper exported components: $(tr '\n' ' ' <<<"$out")"
  [[ $(unzip -Z "$apk" classes.dex | awk '{ print $6 }') == stor ]] || fail "$helper stores classes.dex compressed"
  check_signed "$helper" "$HELPER_CERT_SHA256"
}

check_rro() {
  local path=$1 pkg=$2 line=$3 want=$4 apk=$root$1 out cert
  [[ $(unzip -Z1 "$apk" | sort | paste -sd' ') == 'AndroidManifest.xml resources.arsc' ]] ||
    fail "$path entries: $(unzip -Z1 "$apk" | paste -sd' ')"
  out=$("$tools/aapt2" dump badging "$apk") || { fail "aapt2 cannot read $path"; return; }
  grep -q "^package: name='$pkg' versionCode='1' versionName='1.0' " <<<"$out" ||
    fail "$path package line: $(head -n 1 <<<"$out")"
  grep -qxF "overlay: targetPackage='android' $line" <<<"$out" || fail "$path overlay line: $(grep '^overlay:' <<<"$out")"
  if grep -qE '^(launchable-activity|uses-permission):' <<<"$out"; then
    fail "$path declares an activity or a permission"
  fi
  out=$("$tools/aapt2" dump xmltree --file AndroidManifest.xml "$apk") || { fail "aapt2 cannot dump $path"; return; }
  grep -qF ':hasCode(0x0101000c)=false' <<<"$out" || fail "$path does not set hasCode false"
  if grep -qE '^ *E: (activity|activity-alias|service|receiver|provider|uses-permission) ' <<<"$out"; then
    fail "$path declares a component or a permission"
  fi
  out=$("$tools/aapt2" dump resources "$apk" | awk '
    function flush() { if (name != "") print name "=" value; name = "" }
    $1 == "resource" { flush(); name = $3; value = ""; next }
    $1 == "type" || $1 == "Package" || $1 == "Binary" { flush(); next }
    name != "" { line = $0; gsub(/^ +| +$/, "", line); sub(/^\(\) /, "", line); value = value (value == "" ? "" : " ") line }
    END { flush() }' | LC_ALL=C sort | paste -sd'|') ||
    { fail "aapt2 cannot dump the resources of $path"; return; }
  [[ $out == "$want" ]] || fail "$path resources: $out"
  cert=$(openssl x509 -in /opt/android-testkey/testkey.x509.pem -outform DER | sha256sum | cut -d' ' -f1)
  check_signed "$path" "$cert"
}

check_volumes() {
  local file=$root$volumes
  python3 - "$file" << 'PY' || fail "$volumes music entries are not the five flat curves"
import sys
import xml.etree.ElementTree as ET

music = [v for v in ET.parse(sys.argv[1]).getroot().iter("volume") if v.get("stream") == "AUDIO_STREAM_MUSIC"]
want = ["HEADSET", "SPEAKER", "EARPIECE", "EXT_MEDIA", "HEARING_AID"]
ok = [v.get("deviceCategory") for v in music] == ["DEVICE_CATEGORY_" + c for c in want]
ok = ok and all(v.get("ref") is None and [p.text for p in v] == ["1,0", "100,0"] for v in music)
sys.exit(0 if ok else 1)
PY
  [[ $(python3 - "$file" << 'PY' | sha256sum
import re
import sys

refs = {
    b"HEADSET": b"DEFAULT_MEDIA_VOLUME_CURVE",
    b"SPEAKER": b"DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE",
    b"EARPIECE": b"DEFAULT_MEDIA_VOLUME_CURVE",
    b"EXT_MEDIA": b"DEFAULT_MEDIA_VOLUME_CURVE",
    b"HEARING_AID": b"DEFAULT_HEARING_AID_VOLUME_CURVE",
}
flat = re.compile(b'    <volume stream="AUDIO_STREAM_MUSIC" deviceCategory="DEVICE_CATEGORY_([A-Z_]+)">\n'
                  b'        <point>1,0</point>\n        <point>100,0</point>\n    </volume>\n')
ref = b'    <volume stream="AUDIO_STREAM_MUSIC" deviceCategory="DEVICE_CATEGORY_%s"\n' + b' ' * 40 + b'ref="%s"/>\n'
with open(sys.argv[1], "rb") as f:
    sys.stdout.buffer.write(flat.sub(lambda m: ref % (m.group(1), refs[m.group(1)]), f.read()))
PY
  ) == "$VOLUMES_SHA256  -" ]] || fail "$volumes with its music curves put back is not the vendor's file"
}

check_vintf() {
  [[ $(python3 - "$root$vendorvintf" << 'PY' | sha256sum
import sys

omx = (b'    <hal format="hidl">\n        <name>android.hardware.media.omx</name>\n'
       b'        <transport>hwbinder</transport>\n        <version>1.0</version>\n'
       b'        <interface>\n            <name>IOmx</name>\n            <instance>default</instance>\n'
       b'        </interface>\n        <interface>\n            <name>IOmxStore</name>\n'
       b'            <instance>default</instance>\n        </interface>\n'
       b'        <fqname>@1.0::IOmx/default</fqname>\n        <fqname>@1.0::IOmxStore/default</fqname>\n'
       b'    </hal>\n')
memtrack = b'    <hal format="hidl">\n        <name>android.hardware.memtrack</name>\n'
with open(sys.argv[1], "rb") as f:
    data = f.read()
sys.stdout.buffer.write(data.replace(memtrack, omx + memtrack) if data.count(memtrack) == 1 else b"")
PY
  ) == "$VINTF_SHA256  -" ]] || fail "$vendorvintf with its media.omx HAL put back is not the vendor's manifest.xml"
}

check_helper
check_rro "$rro" net.seilent.microos.overlay.telephony "priority='1' isStatic='true'" \
  'bool/config_sms_capable=false|bool/config_voice_capable=false|string/config_customAdbPublicKeyConfirmationComponent="android/.MicroOsAdbKeysOnly"|string/config_customAdbPublicKeyConfirmationSecondaryUserComponent="android/.MicroOsAdbKeysOnly"'
check_rro "$display" net.seilent.microos.overlay.display \
  "priority='2' isStatic='true' requiredPropertyName='ro.vendor.microos.light_sensor' requiredPropertyValue='1'" \
  'array/config_autoBrightnessLcdBacklightValues=(array) size=15 [11, 11, 26, 42, 50, 56, 64, 70, 76, 86, 95, 105, 111, 118, 130]|array/config_autoBrightnessLevels=(array) size=14 [5, 15, 40, 100, 180, 400, 550, 1000, 1500, 2000, 2500, 3000, 4000, 5000]|bool/config_automatic_brightness_available=true'
check_volumes
check_vintf

exit "$rc"
