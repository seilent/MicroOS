#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
tool=$tree/usr/libexec/microos/microos-unixnu-boota
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
tmp=$(realpath "$tmp")
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
same() { [[ $(sha256sum < "$1") == $(sha256sum < "$2") ]]; }

export FAKE_STATE=$tmp/fake MICROOS_BOOT_A=$tmp/boot_a MICROOS_BOOT_B=$tmp/boot_b
export MICROOS_BOOTB_LIB=$tree/usr/libexec/microos/microos-bootb MICROOS_SLOT=$here/unixnu-boota/bin/microos-slot
export PATH=$here/unixnu-boota/bin:$PATH
as=()
(( EUID == 0 )) || as=(unshare -r)
size=100663296

img=$tmp/macos.img
truncate -s "$size" "$img"
printf 'ANDROID!' | dd of="$img" conv=notrunc status=none
printf '\x02' | dd of="$img" bs=1 seek=40 conv=notrunc status=none
head -c 65536 /dev/urandom | dd of="$img" bs=4096 seek=1 conv=notrunc status=none
head -c 65536 /dev/urandom | dd of="$img" bs=1048576 seek=95 conv=notrunc status=none
old=$tmp/old.img
truncate -s "$size" "$old"
head -c 1048576 /dev/urandom | dd of="$old" conv=notrunc status=none
cp "$old" "$tmp/boot_b"

reset() {
  rm -rf "$FAKE_STATE"
  mkdir -p "$FAKE_STATE"
  cp "$old" "$MICROOS_BOOT_A"
}
run() { r=0; "${as[@]}" "$tool" "$@" > "$tmp/out" 2>&1 || r=$?; }
untouched() {
  same "$MICROOS_BOOT_A" "$old" || fail "$1: boot_a changed"
  [[ ! -s $FAKE_STATE/events ]] || fail "$1: boot_a written: $(cat "$FAKE_STATE/events")"
  same "$tmp/boot_b" "$old" || fail "$1: boot_b changed"
}
refused() {
  local name=$1 why=$2
  shift 2
  run "$@"
  [[ $r == 1 ]] || fail "$name: exit $r: $(cat "$tmp/out")"
  [[ $(cat "$tmp/out") == *"$why"* ]] || fail "$name: $(cat "$tmp/out")"
}

reset
run "$img"
[[ $r == 0 ]] || fail "write: exit $r: $(cat "$tmp/out")"
same "$MICROOS_BOOT_A" "$img" || fail "write: boot_a differs from the image"
same "$tmp/boot_b" "$old" || fail "write: boot_b changed"
grep -qxF "microos-unixnu-boota: $MICROOS_BOOT_A holds $img, sha256 $(sha256sum < "$img" | cut -d' ' -f1)" "$tmp/out" \
  || fail "write: $(cat "$tmp/out")"
mapfile -t ev < <(cat "$FAKE_STATE/events" 2> /dev/null)
[[ ${#ev[@]} == 4 && ${ev[0]} == *" if=/dev/zero "*" count=1 "* && ${ev[1]} == *" if=$img "*" skip=4096 seek=4096 "* \
  && ${ev[2]} == *" if=$img "*" count=1 "* && ${ev[3]} == "dd if=$MICROOS_BOOT_A bs=1048576 count=$size iflag=direct,count_bytes status=none" ]] \
  || fail "write order: $(cat "$FAKE_STATE/events")"

reset
truncate -s $(( size - 4096 )) "$tmp/short.img"
refused "short image" "is $(( size - 4096 )) bytes, not $size" "$tmp/short.img"
untouched "short image"
truncate -s $(( size + 4096 )) "$tmp/long.img"
refused "long image" "is $(( size + 4096 )) bytes, not $size" "$tmp/long.img"
untouched "long image"

reset
truncate -s $(( size + 4096 )) "$MICROOS_BOOT_A"
cp "$MICROOS_BOOT_A" "$tmp/big.part"
refused "boot_a of another size" "$MICROOS_BOOT_A is $(( size + 4096 )) bytes, not $size" "$img"
same "$MICROOS_BOOT_A" "$tmp/big.part" || fail "boot_a of another size: boot_a changed"
[[ ! -s $FAKE_STATE/events ]] || fail "boot_a of another size: boot_a written"

reset
cp "$img" "$tmp/nomagic.img"
printf 'ANDROID?' | dd of="$tmp/nomagic.img" conv=notrunc status=none
refused "no ANDROID! magic" "$tmp/nomagic.img is not an ANDROID! v2 boot image" "$tmp/nomagic.img"
untouched "no ANDROID! magic"
cp "$img" "$tmp/v3.img"
printf '\x03' | dd of="$tmp/v3.img" bs=1 seek=40 conv=notrunc status=none
refused "v3 header" "$tmp/v3.img is not an ANDROID! v2 boot image" "$tmp/v3.img"
untouched "v3 header"

reset
FAKE_PARTLABEL=boot_b refused "partlabel boot_b" "has partlabel 'boot_b', not boot_a" "$img"
untouched "partlabel boot_b"
reset
FAKE_PARTLABEL=boot_a_old refused "partlabel boot_a_old" "has partlabel 'boot_a_old', not boot_a" "$img"
untouched "partlabel boot_a_old"

reset
MICROOS_BOOT_A=$tmp/boot_b refused "boot_b node" "is the boot_b node $tmp/boot_b" "$img"
untouched "boot_b node"
ln -s boot_b "$tmp/boot_b.link"
MICROOS_BOOT_A=$tmp/boot_b.link refused "boot_b node by a link" "is the boot_b node $tmp/boot_b" "$img"
untouched "boot_b node by a link"

reset
FAKE_SLOT_FAIL=1 refused "boot_a not unique" "microos-slot status failed" "$img"
untouched "boot_a not unique"
reset
FAKE_PKNAME=sda refused "boot_a on another disk" "is not on /dev/sde, the disk that holds boot_b" "$img"
untouched "boot_a on another disk"

reset
FAKE_DD_BAD=1 refused "read back differs" "writing $img to $MICROOS_BOOT_A failed or its read back differs" "$img"
same "$MICROOS_BOOT_A" "$img" || fail "read back differs: boot_a differs from the image"
reset
FAKE_DD_FAIL_BULK=1 refused "bulk write fails" "writing $img to $MICROOS_BOOT_A failed" "$img"
[[ $(head -c 4096 "$MICROOS_BOOT_A" | tr -d '\0' | wc -c) == 0 ]] || fail "bulk write fails: block 0 not zeroed first"
same <(tail -c +4097 "$MICROOS_BOOT_A") <(tail -c +4097 "$old") || fail "bulk write fails: bytes past block 0 changed"

reset
run
[[ $r == 1 && $(cat "$tmp/out") == "microos-unixnu-boota: usage: microos-unixnu-boota <boot image>" ]] || fail "usage: exit $r: $(cat "$tmp/out")"
untouched "usage"
refused "no image" "no image $tmp/none" "$tmp/none"
untouched "no image"

if (( rc == 0 )); then
  echo "unixnu-boota: ok"
fi
exit "$rc"
