#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
tool=$tree/usr/libexec/microos/microos-unixnu-userdata
tmp=$(mktemp -d)
srv=""
trap '[[ -z $srv ]] || kill "$srv" 2> /dev/null; rm -rf "${tmp:?}"' EXIT
tmp=$(realpath "$tmp")
rc=0
fails=0
fail() { echo "FAIL: $*" >&2; rc=1; fails=$(( fails + 1 )); }
same() { [[ $(sha256sum < "$1") == $(sha256sum < "$2") ]]; }
sha() { sha256sum < "$1" | cut -d' ' -f1; }

for t in age age-keygen; do
  command -v "$t" > /dev/null || { echo "FAIL: $t missing" >&2; exit 1; }
done

sys=$tmp/sys
dev=$tmp/dev
node=$dev/sda16
cap=274877906944
stage=$tmp/stage
key=$tmp/age.key
export MICROOS_UNIXNU_TEST=1 MICROOS_UNIXNU_SYSBLOCK=$sys/class/block MICROOS_UNIXNU_DEV=$dev
export MICROOS_UNIXNU_CONF=$tmp/unixnu.conf MICROOS_UNIXNU_KEPT=$tmp/unixnu-kept
export MICROOS_UNIXNU_RESTORING=$tmp/unixnu-restore MICROOS_RUNDIR=$tmp/run MICROOS_SLEEP_BLOCKED=1
printf 'MICROOS_UNIXNU_REPO=seilent/UniXNU-tb321fu\nMICROOS_UNIXNU_TOKEN=%s\nMICROOS_UNIXNU_STAGE=%s\nMICROOS_UNIXNU_AGE_KEY=%s\n' \
  "$tmp/token" "$stage" "$key" > "$MICROOS_UNIXNU_CONF"
for k in "$key" "$tmp/second.key" "$tmp/wrong.key"; do
  age-keygen -pq -o "$k" 2> /dev/null
done
{ age-keygen -y "$key"; age-keygen -y "$tmp/second.key"; } > "$tmp/recipients"
grep -v AGE_KEY "$MICROOS_UNIXNU_CONF" > "$tmp/nokey.conf"
keyconf() { sed "s|^MICROOS_UNIXNU_AGE_KEY=.*|MICROOS_UNIXNU_AGE_KEY=$1|" "$MICROOS_UNIXNU_CONF" > "$tmp/key.conf"; }

disk() {
  mkdir -p "$sys/block/$1" "$sys/class/block"
  printf 'MAJOR=8\nDEVNAME=%s\nDEVTYPE=disk\n' "$1" > "$sys/block/$1/uevent"
  ln -sfn "../../block/$1" "$sys/class/block/$1"
  : > "$dev/$1"
}
part() {
  local d=$sys/block/$1/$2
  mkdir -p "$d"
  echo "$3" > "$d/partition"
  printf 'MAJOR=8\nDEVNAME=%s\nDEVTYPE=partition\nPARTN=%s\nPARTNAME=%s\n' "$2" "$3" "$4" > "$d/uevent"
  echo "${5:-0}" > "$d/start"
  echo "${6:-0}" > "$d/size"
  ln -sfn "../../block/$1/$2" "$sys/class/block/$2"
}
layout() {
  rm -rf "$sys" "$dev"
  mkdir -p "$dev/disk/by-partlabel"
  disk sda
  disk sde
  part sda sda1 1 proinfo 48 6144
  part sda sda15 15 pstoredump 28770304 131072
  part sda sda16 16 userdata 28904768 536870912
  part sda sda17 17 microos_efi 565775680 2097152
  part sda sda18 18 microos 567872832 1418735432
  part sde sde11 11 boot_a 896048 196608
  part sde sde41 41 boot_b 3635632 196608
  cp "$tmp/old.img" "$node"
  ln -sfn ../../sda16 "$dev/disk/by-partlabel/userdata"
}
seal() { age -R "$tmp/recipients" -o "$2" "$1"; }
mkzip() {
  python3 - "$@" << 'EOF'
import hashlib, json, sys, zipfile
out, img, member = sys.argv[1:4]
data = open(img, "rb").read()
m = {"image_bytes": len(data), "image_sha256": hashlib.sha256(data).hexdigest(), "userdata_bytes": 274877906944, "windows": []}
m.update(json.loads(sys.argv[4]) if len(sys.argv) > 4 else {})
with zipfile.ZipFile(out, "w", zipfile.ZIP_STORED) as z:
    z.writestr("userdata-root.json", json.dumps(m))
    z.write(member, "userdata-root.img.age" if member.endswith(".age") else "userdata-root.img")
EOF
}
payload() {
  python3 - "$@" << 'EOF'
import sys
src, out, op, i = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
data = bytearray(open(src, "rb").read())
at = data.index(b"\n", data.index(b"\n--- ") + 1) + 1 + 16 + i * (65536 + 16)
if op == "cut":
    del data[at:]
else:
    data[at + 100] ^= 1
open(out, "wb").write(data)
EOF
}
run() { r=0; "$tool" "$@" > "$tmp/out" 2>&1 || r=$?; }
untouched() { same "$node" "$tmp/old.img" || fail "$1: userdata changed"; }
refused() {
  local name=$1 why=$2
  shift 2
  run "$@"
  [[ $r == 1 ]] || fail "$name: exit $r: $(cat "$tmp/out")"
  [[ $(cat "$tmp/out") == *"$why"* ]] || fail "$name: $(cat "$tmp/out")"
}
written() {
  local n im=${2:-$img}
  n=$(stat -c %s "$im")
  [[ $(head -c "$n" "$node" | sha256sum) == $(sha256sum < "$im") ]] || fail "$1: userdata does not start with the image"
  [[ $(tail -c +$(( n + 1 )) "$node" | sha256sum) == $(tail -c +$(( n + 1 )) "$tmp/old.img" | sha256sum) ]] \
    || fail "$1: bytes past the image changed"
}
zeroed() { [[ $(head -c 4096 "$node" | tr -d '\0' | wc -c) == 0 ]] || fail "$1: block 0 is not zero"; }
headless() {
  local n im=${2:-$img}
  n=$(stat -c %s "$im")
  zeroed "$1"
  [[ $(head -c "$n" "$node" | tail -c +4097 | sha256sum) == $(tail -c +4097 "$im" | sha256sum) ]] \
    || fail "$1: the image past block 0 is not written"
}

img=$tmp/root.img
{ printf 'SHNGROOT'; head -c 4088 /dev/urandom; head -c $(( 9 * 1048576 + 4096 )) /dev/urandom; } > "$img"
truncate -s 64M "$tmp/old.img"
head -c 1048576 /dev/urandom | dd of="$tmp/old.img" conv=notrunc status=none
head -c 1048576 /dev/urandom | dd of="$tmp/old.img" bs=1048576 seek=12 conv=notrunc status=none
seal "$img" "$img.age"
zip=$tmp/root.zip
mkzip "$zip" "$img" "$img.age"
cp "$zip" "$tmp/keep.zip"

layout
run status
[[ $r == 0 && $(cat "$tmp/out") == "userdata $node first 3613096 last 70721959"$'\n'"age key $key mode 600 uid $(id -u)" ]] \
  || fail "status: exit $r: $(cat "$tmp/out")"
keyconf "$tmp/none.key"
MICROOS_UNIXNU_CONF=$tmp/key.conf run status
[[ $r == 0 && $(tail -n 1 "$tmp/out") == "age key $tmp/none.key No such file or directory" ]] \
  || fail "status with no age key: exit $r: $(cat "$tmp/out")"
MICROOS_UNIXNU_CONF=$tmp/nokey.conf run status
[[ $r == 0 && $(tail -n 1 "$tmp/out") == "age key - $tmp/nokey.conf lacks MICROOS_UNIXNU_AGE_KEY" ]] \
  || fail "status with no age key in the conf: exit $r: $(cat "$tmp/out")"
run write "$zip"
[[ $r == 0 ]] || fail "write: exit $r: $(cat "$tmp/out")"
written write
[[ $(cat "$tmp/out") == "microos-unixnu-userdata: $node holds $(stat -c %s "$img") bytes, sha256 $(sha "$img"), $zip removed" ]] \
  || fail "write: $(cat "$tmp/out")"
[[ ! -e $zip ]] || fail "write: the zip was not removed"

again() { cp "$tmp/keep.zip" "$zip"; layout; }
kept() { same "$zip" "$tmp/keep.zip" || fail "$1: the zip was not kept"; }

again
ln -sfn ../../sda "$dev/disk/by-partlabel/userdata"
refused "whole disk node" "$dev/sda is not a partition" write "$zip"
untouched "whole disk node"
kept "whole disk node"

again
disk sdb
part sdb sdb3 3 userdata 28904768 536870912
refused "two userdata partitions" "partitions named userdata: sda16 sdb3" write "$zip"
untouched "two userdata partitions"
again
sed -i 's/^PARTNAME=.*/PARTNAME=userdata_old/' "$sys/block/sda/sda16/uevent"
refused "no userdata partition" "partitions named userdata: none" write "$zip"
untouched "no userdata partition"

again
disk sdb
rm -f "$sys/class/block/sda18"
rm -rf "${sys:?}/block/sda/sda18"
part sdb sdb18 18 microos 567872832 1418735432
refused "microos on another disk" "$node is not on the one disk that holds microos" write "$zip"
untouched "microos on another disk"
again
disk sdb
part sdb sdb2 2 microos 2048 4096
refused "two microos partitions" "$node is not on the one disk that holds microos" write "$zip"
untouched "two microos partitions"

again
echo 15 > "$sys/block/sda/sda16/partition"
refused "partition 15" "$node sysfs partition is 15, not 16" write "$zip"
untouched "partition 15"
again
echo 3613096 > "$sys/block/sda/sda16/start"
refused "start in 4096 byte blocks" "$node sysfs start is 3613096, not 28904768" write "$zip"
untouched "start in 4096 byte blocks"
again
echo 67108864 > "$sys/block/sda/sda16/size"
refused "size in 4096 byte blocks" "$node sysfs size is 67108864, not 536870912" write "$zip"
untouched "size in 4096 byte blocks"
again
echo 536870904 > "$sys/block/sda/sda16/size"
refused "size one block short" "$node sysfs size is 536870904, not 536870912" write "$zip"
untouched "size one block short"

again
mkzip "$zip" "$img" "$img.age" "{\"image_bytes\": $(( cap + 4096 ))}"
refused "image over the partition" "image_bytes $(( cap + 4096 )) is over the $cap byte partition" write "$zip"
untouched "image over the partition"
most=$(( 4715671 * 4096 ))
for n in "$cap" $(( most + 4096 )); do
  mkzip "$zip" "$img" "$img.age" "{\"image_bytes\": $n}"
  refused "image of $n bytes" "the image has $(( n / 4096 )) blocks, at most 4715671 fit before the macOS data store" write "$zip"
  untouched "image of $n bytes"
done
mkzip "$zip" "$img" "$img.age" "{\"image_bytes\": $most}"
refused "image that just fits before the store" "userdata-root.img.age holds $(stat -c %s "$img") bytes, image_bytes $most" write "$zip"
untouched "image that just fits before the store"
head -c 10000 "$img" > "$tmp/odd.img"
mkzip "$zip" "$tmp/odd.img" "$img.age"
refused "image of a part block" "image_bytes 10000 is not a whole number of 4096 byte blocks" write "$zip"
untouched "image of a part block"
mkzip "$zip" "$img" "$img.age" '{"image_sha256": "abc"}'
refused "bad image_sha256" "image_sha256 'abc'" write "$zip"
untouched "bad image_sha256"

mkzip "$zip" "$img" "$img"
refused "plain image member" "holds a plain userdata-root.img, the writer takes only userdata-root.img.age" write "$zip"
untouched "plain image member"
mkzip "$zip" "$img" "$img.age"
python3 - "$zip" "$img" << 'EOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "a") as z:
    z.write(sys.argv[2], "userdata-root.img")
EOF
refused "plain image beside the sealed one" "holds a plain userdata-root.img" write "$zip"
untouched "plain image beside the sealed one"

again
MICROOS_UNIXNU_CONF=$tmp/nokey.conf refused "conf with no age key" "lacks MICROOS_UNIXNU_AGE_KEY" write "$zip"
untouched "conf with no age key"
keyconf "$tmp/none.key"
MICROOS_UNIXNU_CONF=$tmp/key.conf refused "missing age key" "$tmp/none.key: No such file or directory, $zip kept" write "$zip"
untouched "missing age key"
mkdir "$tmp/keydir"
keyconf "$tmp/keydir"
MICROOS_UNIXNU_CONF=$tmp/key.conf refused "age key not a file" "$tmp/keydir: Is a directory, $zip kept" write "$zip"
untouched "age key not a file"
MICROOS_UNIXNU_AGE=$tmp/no-age refused "missing age binary" "no $tmp/no-age, $zip kept" write "$zip"
untouched "missing age binary"
keyconf "$tmp/wrong.key"
MICROOS_UNIXNU_CONF=$tmp/key.conf refused "wrong age key" "age -d exited 1: " write "$zip"
[[ $(cat "$tmp/out") == *"any of the recipients"* ]] || fail "wrong age key: $(cat "$tmp/out")"
untouched "wrong age key"
kept "wrong age key"

again
echo "store 8329791 kept since s9a2" > "$MICROOS_UNIXNU_KEPT"
keyconf "$tmp/none.key"
MICROOS_UNIXNU_CONF=$tmp/key.conf refused "kept store" "$MICROOS_UNIXNU_KEPT is there, $zip kept: store 8329791 kept since s9a2" write "$zip"
untouched "kept store"
kept "kept store"
rm "$MICROOS_UNIXNU_KEPT"
run write "$zip"
[[ $r == 0 ]] || fail "write with the mark gone: exit $r: $(cat "$tmp/out")"
written "write with the mark gone"

for fit in "whole chunks:9437184" "one part chunk:12288"; do
  again
  head -c "${fit#*:}" "$img" > "$tmp/fit.img"
  seal "$tmp/fit.img" "$tmp/fit.age"
  mkzip "$zip" "$tmp/fit.img" "$tmp/fit.age"
  run write "$zip"
  [[ $r == 0 ]] || fail "image of ${fit%:*}: exit $r: $(cat "$tmp/out")"
  written "image of ${fit%:*}" "$tmp/fit.img"
done

again
head -c 9437184 "$img" > "$tmp/cut.img"
{ cat "$tmp/cut.img"; head -c 65536 /dev/urandom; } > "$tmp/long.img"
seal "$tmp/long.img" "$tmp/long.age"
payload "$tmp/long.age" "$tmp/cut.age" cut 144
mkzip "$zip" "$tmp/cut.img" "$tmp/cut.age"
cp "$zip" "$tmp/cut.zip"
refused "sealed image cut at a chunk end" "age -d exited 1: unexpected EOF" write "$zip"
headless "sealed image cut at a chunk end" "$tmp/cut.img"
same "$zip" "$tmp/cut.zip" || fail "sealed image cut at a chunk end: the zip was not kept"

again
payload "$img.age" "$tmp/flip.age" flip 50
mkzip "$zip" "$img" "$tmp/flip.age"
refused "corrupted chunk" "age -d exited 1: failed to decrypt and authenticate payload chunk" write "$zip"
zeroed "corrupted chunk"
[[ -e $zip ]] || fail "corrupted chunk: the zip was removed"

again
head -c $(( $(stat -c %s "$img") - 4096 )) "$img" > "$tmp/short.img"
seal "$tmp/short.img" "$tmp/short.age"
mkzip "$zip" "$img" "$tmp/short.age"
refused "plaintext a block short" "userdata-root.img.age holds $(( $(stat -c %s "$img") - 4096 )) bytes, image_bytes $(stat -c %s "$img")" write "$zip"
untouched "plaintext a block short"
{ cat "$img"; head -c 4096 /dev/urandom; } > "$tmp/plus.img"
seal "$tmp/plus.img" "$tmp/plus.age"
mkzip "$zip" "$img" "$tmp/plus.age"
refused "plaintext a block long" "userdata-root.img.age holds $(( $(stat -c %s "$img") + 4096 )) bytes, image_bytes $(stat -c %s "$img")" write "$zip"
untouched "plaintext a block long"

again
python3 - "$zip" << 'EOF'
import struct, sys, zipfile
path = sys.argv[1]
with zipfile.ZipFile(path) as z:
    at = z.start_dir
data = bytearray(open(path, "rb").read())
while data[at:at + 4] == b"PK\x01\x02":
    n, m, k = struct.unpack("<HHH", data[at + 28:at + 34])
    if data[at + 46:at + 46 + n] == b"userdata-root.img.age":
        data[at + 16] ^= 1
    at += 46 + n + m + k
open(path, "wb").write(data)
EOF
refused "zip crc mismatch" "Bad CRC-32 for file 'userdata-root.img.age'" write "$zip"
zeroed "zip crc mismatch"
[[ -e $zip ]] || fail "zip crc mismatch: the zip was removed"

again
mkzip "$zip" "$img" "$img.age" "{\"image_sha256\": \"$(sha "$tmp/odd.img")\"}"
cp "$zip" "$tmp/badsha.zip"
refused "image differs from image_sha256" "does not match image_sha256, block 0 of $node left zero" write "$zip"
headless "image differs from image_sha256"
same "$zip" "$tmp/badsha.zip" || fail "image differs from image_sha256: the zip was not kept"

again
MICROOS_UNIXNU_FAIL=after-bulk refused "torn write" "fail point after the bulk write" write "$zip"
headless "torn write"
kept "torn write"
again
MICROOS_UNIXNU_FAIL=corrupt refused "read back differs" "$node read back differs from image_sha256, block 0 left zero, $zip kept" write "$zip"
headless "read back differs"
kept "read back differs"
again
python3 - "$zip" "$tmp/badhead.zip" << 'EOF'
import struct, sys, zipfile
src, out = sys.argv[1:3]
with zipfile.ZipFile(src) as a, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as b:
    for name in a.namelist():
        b.writestr(name, a.read(name))
with zipfile.ZipFile(out) as z:
    at = z.getinfo("userdata-root.img.age").header_offset
with open(out, "r+b") as f:
    f.seek(at + 26)
    name, extra = struct.unpack("<HH", f.read(4))
    f.seek(at + 30 + name + extra)
    f.write(b"\xff" * 16)
EOF
refused "image that fails at its first read" "while decompressing data" write "$tmp/badhead.zip"
untouched "image that fails at its first read"

again
python3 - "$tool" "$node" "$tmp/calls" write "$zip" > "$tmp/out" 2>&1 << 'EOF' || fail "spied write: $(cat "$tmp/out")"
import os, runpy, sys
tool, node, log = sys.argv[1:4]
calls, fds = [], set()
real = os.open, os.close, os.pwritev, os.preadv


def spy_open(path, flags, *args, **kwargs):
    fd = real[0](path, flags, *args, **kwargs)
    if os.path.realpath(path) == node:
        fds.add(fd)
        calls.append(f"open {'write' if flags & (os.O_WRONLY | os.O_RDWR) else 'read'} {'direct' if flags & os.O_DIRECT else 'cached'}")
    return fd


def spy_close(fd):
    fds.discard(fd)
    return real[1](fd)


def spy_pwritev(fd, bufs, offset, *args):
    n = real[2](fd, bufs, offset, *args)
    if fd in fds:
        calls.append(f"write {offset} {n} {'zero' if not any(bytes(bufs[0])) else 'data'}")
    return n


def spy_preadv(fd, bufs, offset, *args):
    n = real[3](fd, bufs, offset, *args)
    if fd in fds:
        calls.append(f"read {offset} {n}")
    return n


os.open, os.close, os.pwritev, os.preadv = spy_open, spy_close, spy_pwritev, spy_preadv
sys.argv = [tool] + sys.argv[4:]
try:
    runpy.run_path(tool, run_name="__main__")
finally:
    open(log, "w").write("\n".join(calls) + "\n")
EOF
written "spied write"
python3 - "$tmp/calls" "$(stat -c %s "$img")" << 'EOF' || fail "spied write: $(paste -sd, "$tmp/calls")"
import sys
calls, n = open(sys.argv[1]).read().split("\n")[:-1], int(sys.argv[2])
opens = [c for c in calls if c.startswith("open")]
writes = [c.split() for c in calls if c.startswith("write")]
first_read = next(i for i, c in enumerate(calls) if c.startswith("read"))
reads = [c.split() for c in calls[first_read:]]
bulk = writes[1:-1]
ok = (opens == ["open write direct", "open read direct"]
      and writes[0] == ["write", "0", "4096", "zero"] and writes[-1] == ["write", "0", "4096", "data"]
      and [int(w[1]) for w in bulk] == [4096 + sum(int(x[2]) for x in bulk[:i]) for i in range(len(bulk))]
      and 4096 + sum(int(w[2]) for w in bulk) == n and all(w[3] == "data" for w in bulk)
      and calls.index("open read direct") > max(i for i, c in enumerate(calls) if c.startswith("write"))
      and all(r[0] == "read" for r in reads)
      and [int(r[1]) for r in reads] == [sum(int(x[2]) for x in reads[:i]) for i in range(len(reads))]
      and sum(int(r[2]) for r in reads) == n)
sys.exit(not ok)
EOF

mac=$here/unixnu-userdata/store
copy=$stage/store.copy
mark=$MICROOS_UNIXNU_RESTORING
mkdir "$tmp/run"
"$mac" make "$tmp/saved.img"
cp --sparse=always "$tmp/saved.img" "$tmp/later.img"
"$mac" add "$tmp/later.img"
saved=$("$mac" store "$tmp/saved.img")
around=$("$mac" outside "$tmp/saved.img")
[[ $("$mac" store "$tmp/later.img") != "$saved" && $("$mac" outside "$tmp/later.img") == "$around" ]] || fail "made up store"
cp "$tmp/old.img" "$tmp/old.keep"
: > "$tmp/old.img"
layout
"$mac" gpt "$dev/sda"
mac() { rm -f "$node"; cp --sparse=always "$tmp/$1.img" "$node"; }
bare() { rm -rf "${stage:?}" "$mark" "$mark.tmp"; }
spied() {
  r=0
  rm -f "$tmp/log" "$tmp/log.open"
  { "$mac" spy "$tmp/log" "$1" "$2" "$tool" store "$3" > "$tmp/out" 2>&1; } 2> /dev/null || r=$?
}
ends() { awk '{ s[NR] = $0 } END { for (i = 1; i <= NR; i++) if (s[i] != s[i - 1] || s[i] != s[i + 1]) print i, s[i] }' "$1"; }
held() { [[ $("$mac" whole "$node") == "$2" ]] || fail "$1: userdata changed"; }
kept_copy() { [[ $(sha "$copy") == "$copysum" && $(stat -c %a "$copy") == 600 ]] || fail "$1: the copy changed"; }
intact() {
  [[ $("$mac" store "$node") == "$saved" ]] || fail "$1: the store is not the saved one"
  [[ $("$mac" outside "$node") == "$around" ]] || fail "$1: written outside the store"
  [[ ! -e $mark ]] || fail "$1: the mark stays"
}
seen=$fails
passed() {
  (( fails > seen )) || echo "unixnu-userdata: $*"
  seen=$fails
}
savedwhole=$("$mac" whole "$tmp/saved.img")
laterwhole=$("$mac" whole "$tmp/later.img")
used=1527
bytes=$(( (used + 1896 + 3) * 4096 ))

mac saved
bare
(umask 0; "$tool" store save) > "$tmp/out" 2>&1 || fail "save: $(cat "$tmp/out")"
[[ $(tail -n 1 "$tmp/out") == "microos-unixnu-userdata: $copy holds $used pages, $bytes bytes" ]] || fail "save: $(cat "$tmp/out")"
[[ $(stat -c '%a %s' "$copy") == "600 $bytes" && $(ls "$stage") == store.copy ]] || fail "save: $(ls -l "$stage")"
[[ $(head -c 32 <(tail -c 4096 "$copy") | od -An -v -tx1 | tr -d ' \n') == $(head -c -4096 "$copy" | sha256sum | cut -d' ' -f1) ]] || fail "save: the SHA-256 at the end"
! grep -qE '[0-9a-f]{16}' "$tmp/out" || fail "save: a digest in the output"
held save "$savedwhole"
copysum=$(sha "$copy")
passed "save: ok"
refused "copy already there" "$copy is there, store drop removes it" store save
kept_copy "copy already there"
passed "save with a copy there: refused"

mac later
run store restore
[[ $r == 0 && $(tail -n 1 "$tmp/out") == "microos-unixnu-userdata: $node holds the $used pages of $copy" ]] || fail "restore: exit $r: $(cat "$tmp/out")"
intact restore
kept_copy restore
passed "restore with pages added and changed after the save: ok"

mac later
spied list 0 restore
[[ $r == 0 ]] || fail "listed restore: exit $r: $(cat "$tmp/out")"
intact "listed restore"
[[ $(uniq "$tmp/log" | paste -sd,) == "check store.copy,read header,sync unixnu-restore.tmp,rename unixnu-restore,sync ${tmp##*/},write no header,sync store,write pages,sync store,write bitmap,sync store,read bitmap,read pages,write header,sync store,read header,remove unixnu-restore,sync ${tmp##*/}" ]] \
  || fail "order of a restore: $(uniq "$tmp/log" | paste -sd,)"
passed "order of a restore: ok"
[[ $(cat "$tmp/log.open") == "write alone direct" ]] || fail "restore opens the partition: $(cat "$tmp/log.open")"
passed "restore opens the partition for itself alone: ok"
cp "$tmp/log" "$tmp/steps"
while read -r n step; do
  modes=kill
  [[ $step != write* ]] || modes="kill torn lost"
  [[ $step != "sync store" ]] || modes="kill lost"
  for mode in $modes; do
    name="restore cut at $n, $step, $mode"
    mac later
    rm -f "$mark"
    spied "$mode" "$n" restore
    [[ $r == 137 && $(wc -l < "$tmp/log") == "$n" ]] || fail "$name: exit $r: $(cat "$tmp/out")"
    kept_copy "$name"
    [[ $("$mac" outside "$node") == "$around" ]] || fail "$name: written outside the store"
    if [[ -e $mark ]]; then
      [[ $("$mac" whole "$node") == "$laterwhole" || $("$mac" starts "$node") == stopped || $("$mac" store "$node") == "$saved" ]] || fail "$name: half a store starts"
      refused "$name, drop" "$mark is there, the restore needs $copy; to give the copy up, remove $mark first" store drop
    else
      [[ $("$mac" whole "$node") == "$laterwhole" || $("$mac" store "$node") == "$saved" ]] || fail "$name: no mark on a half store"
    fi
    run store restore
    [[ $r == 0 ]] || fail "$name, again: exit $r: $(cat "$tmp/out")"
    intact "$name, again"
  done
  passed "restore cut at step $n, $step ($modes), then run again: ok"
done < <(ends "$tmp/steps")

for part in bitmap pages header; do
  mac later
  spied badread "$(awk -v want="read $part" '$0 == want { n = NR } END { print n }' "$tmp/steps")" restore
  [[ $r == 1 && $(cat "$tmp/out") == *"read back differs"*"run store restore again"* && -e $mark && $("$mac" starts "$node") == stopped ]] \
    || fail "$part reads back wrong: exit $r, $("$mac" starts "$node"): $(cat "$tmp/out")"
  run store restore
  [[ $r == 0 ]] || fail "$part reads back wrong, again: exit $r: $(cat "$tmp/out")"
  intact "$part reads back wrong, again"
  passed "restore whose $part read back wrong: refused, mark kept, run again ok"
done

base=4716695
mac later
"$mac" poke "$node" "$base" header 62128128 2
other=$("$mac" whole "$node")
refused "wrong seed" "the store on $node has another seed or size than $copy" store restore
held "wrong seed" "$other"
"$mac" poke "$node" "$base" header 62095360 1
other=$("$mac" whole "$node")
refused "other page count" "the store on $node has another seed or size than $copy" store restore
held "other page count" "$other"
[[ ! -e $mark ]] || fail "wrong seed: a mark"
passed "restore on a store of another seed: refused"
"$mac" poke "$node" "$base" zero
run store restore
[[ $r == 0 && $(cat "$tmp/out") == *"has no valid header, no seed there to compare"* ]] || fail "store with no header: exit $r: $(cat "$tmp/out")"
intact "store with no header"
passed "restore on a store with no header: ok"

mac later
cp "$copy" "$tmp/good.copy"
for at in 200 4100 $(( 4096 * 2 + 5 )) $(( bytes - 8192 )) $(( bytes - 4096 )) $(( bytes - 1 )); do
  printf '\xa7' | dd of="$copy" bs=1 seek="$at" conv=notrunc status=none
  run store restore
  [[ $r == 1 && ! -e $mark ]] || fail "copy changed at $at: exit $r: $(cat "$tmp/out")"
  held "copy changed at $at" "$laterwhole"
  cp "$tmp/good.copy" "$copy"
done
printf '\xa7' | dd of="$copy" bs=1 seek=$(( bytes - 8192 )) conv=notrunc status=none
refused "wrong hash" "$copy does not match its SHA-256" store restore
passed "restore with a wrong hash: refused"
cp "$tmp/good.copy" "$copy"
truncate -s -4096 "$copy"
refused "copy cut short" "$copy has $(( bytes - 4096 )) bytes, not $bytes" store restore
truncate -s 0 "$copy"
run store restore
[[ $r == 1 ]] || fail "empty copy: exit $r"
held "damaged copies" "$laterwhole"
cp "$tmp/good.copy" "$copy"
passed "restore with a copy cut short: refused"

"$mac" gpt "$dev/sda" 12
refused "another disk" "$copy was made from another disk" store restore
"$mac" gpt "$dev/sda" 11 23
refused "another partition" "$copy was made from another partition" store restore
"$mac" gpt "$dev/sda" 11 22 3613352
refused "partition elsewhere" "entry 16 of sda is at 3613352 to 70722215, not 3613096 to 70721959" store restore
"$mac" gpt "$dev/sda"
echo 3613096 > "$sys/block/sda/sda16/start"
refused "start moved" "$node sysfs start is 3613096, not 28904768" store restore
echo 28904768 > "$sys/block/sda/sda16/start"
held "another disk or place" "$laterwhole"
[[ ! -e $mark ]] || fail "another disk or place: a mark"
passed "restore on another disk, partition or place: refused"
for lock in "$tmp/run/update.lock" "$tmp/run/unixnu-restore.lock" "$stage"; do
  exec 7< "$lock"
  flock 7
  refused "lock on $lock" "$lock is busy" store restore
  exec 7<&-
done
held "a lock held" "$laterwhole"
passed "restore beside an update or another store run: refused"

touch "$mark"
refused "drop with a mark" "$mark is there, the restore needs $copy; to give the copy up, remove $mark first" store drop
kept_copy "drop with a mark"
rm "$copy"
refused "restore without a copy" "no $copy" store restore
refused "save with a mark" "$mark is there, the restore is not finished" store save
rm "$mark"
held "a mark" "$laterwhole"
passed "save and drop with the mark there: refused"
refused "drop with no copy" "no $copy" store drop
cp "$tmp/good.copy" "$copy"
touch "$copy.part"
run store drop
[[ $r == 0 && -z $(ls "$stage") ]] || fail "drop: exit $r: $(cat "$tmp/out") $(ls "$stage")"
held drop "$laterwhole"
passed "drop: ok"

mac saved
bare
FREE=$(( bytes + 21474836480 - 1 )) spied list 0 save
[[ $r == 1 && $(cat "$tmp/out") == *"the copy needs $bytes and 21474836480 have to stay free"* && -z $(ls "$stage") ]] || fail "no room: exit $r: $(cat "$tmp/out")"
FREE=$(( bytes + 21474836480 )) spied list 0 save
[[ $r == 0 && $(sha "$copy") == "$copysum" ]] || fail "just enough room: exit $r: $(cat "$tmp/out")"
! grep -q write "$tmp/log" || fail "save writes: $(grep write "$tmp/log")"
passed "save with no room: refused"
[[ $(uniq "$tmp/log" | paste -sd,) == "read header,read bitmap,read pages,read header,read bitmap,read pages,sync store.copy.part,check store.copy.part,rename store.copy,sync stage" ]] \
  || fail "order of a save: $(uniq "$tmp/log" | paste -sd,)"
passed "order of a save: ok"
[[ $(cat "$tmp/log.open") == "read alone direct" ]] || fail "save opens the partition: $(cat "$tmp/log.open")"
passed "save opens the partition for itself alone: ok"
cp "$tmp/log" "$tmp/steps"
while read -r n step; do
  [[ $step == read* || $step == check* ]] || continue
  bare
  spied badread "$n" save
  [[ $r == 1 && -z $(ls "$stage") ]] || fail "save with a wrong byte at step $n, $step: exit $r, $(ls "$stage"): $(cat "$tmp/out")"
  passed "save with a wrong byte at step $n, $step: refused"
done < <(ends "$tmp/steps")
while read -r n step; do
  bare
  spied kill "$n" save
  name="save cut at $n, $step"
  [[ $r == 137 ]] || fail "$name: exit $r: $(cat "$tmp/out")"
  if [[ -e $copy ]]; then
    [[ $step == "sync stage" ]] || fail "$name: a copy is there"
    kept_copy "$name"
  else
    run store save
    [[ $r == 0 ]] || fail "$name, again: exit $r: $(cat "$tmp/out")"
    kept_copy "$name, again"
  fi
  [[ $(ls "$stage") == store.copy ]] || fail "$name: left $(ls "$stage")"
  passed "save cut at step $n, $step, then run again: ok"
done < <(ends "$tmp/steps")
held "save cuts" "$savedwhole"

mkdir "$tmp/fake"
for v in save restore; do
  bare
  [[ $v == save ]] || "$tool" store save > /dev/null
  rm -f "$tmp/fake/inhibit.log"
  r=0
  env -u MICROOS_SLEEP_BLOCKED FAKE_STATE="$tmp/fake" PATH="$here/unixnu-start/bin:$PATH" "$tool" store "$v" > "$tmp/out" 2>&1 || r=$?
  [[ $r == 0 && $(cat "$tmp/fake/inhibit.log") == "--what=sleep:shutdown --mode=block "*" $(realpath "$tool") store $v" ]] \
    || fail "$v holds sleep off: exit $r: $(cat "$tmp/out" "$tmp/fake/inhibit.log")"
done
mkdir "$tmp/nologind"
printf '#!/usr/bin/env bash\nexit 3\n' > "$tmp/nologind/systemctl"
chmod +x "$tmp/nologind/systemctl"
r=0
env -u MICROOS_SLEEP_BLOCKED PATH="$tmp/nologind:$PATH" "$tool" store restore > "$tmp/out" 2>&1 || r=$?
[[ $r == 1 && $(cat "$tmp/out") == *"sleep and shutdown cannot be held off"* && ! -e $mark ]] || fail "restore with no logind: exit $r: $(cat "$tmp/out")"
held "sleep held off" "$savedwhole"
passed "save and restore hold sleep and shutdown off: ok"
python3 - "$tool" << 'EOF' || fail "a place outside the store is taken"
import runpy, sys
m = runpy.run_path(sys.argv[1])
s = m["Store"].__new__(m["Store"])
assert s.place(0, bytes(4096)) == 4716695 * 4096 and s.place(62130024, bytes(4096)) == 66846719 * 4096
for block, size in ((-1, 4096), (62130025, 4096), (62130024, 8192), (0, 512)):
    try:
        s.place(block, bytes(size))
    except m["Refuse"]:
        continue
    sys.exit(f"{block} {size}")
EOF
passed "write outside the store: refused"

for c in "zero:holds no macOS data store" "junk:holds no macOS data store" "header 62095360 1:is for 62095360 pages, its place has 62130025 blocks"; do
  mac saved
  bare
  "$mac" poke "$node" "$base" ${c%%:*}
  refused "save of ${c%%:*}" "${c#*:}" store save
  [[ -z $(ls "$stage") ]] || fail "save of ${c%%:*}: left $(ls "$stage")"
done
passed "save of no store: refused"
rm -f "$tmp/saved.img" "$tmp/later.img" "$tmp/good.copy"
bare
mv "$tmp/old.keep" "$tmp/old.img"

again
run
[[ $r == 2 ]] || fail "usage: exit $r"
for v in store "store keep" "store save now"; do
  run $v
  [[ $r == 2 ]] || fail "usage $v: exit $r"
done
run write
[[ $r == 2 ]] || fail "usage write: exit $r"
untouched "usage"
r=0
env -u MICROOS_UNIXNU_TEST "$tool" status > "$tmp/out" 2>&1 || r=$?
[[ $r == 1 && $(cat "$tmp/out") == *"no /dev/disk/by-partlabel/userdata"* ]] || fail "hooks without MICROOS_UNIXNU_TEST: exit $r: $(cat "$tmp/out")"
untouched "hooks without MICROOS_UNIXNU_TEST"

python3 - "$tmp" "$zip" << 'EOF' &
import http.server, json, os, sys
root, served = sys.argv[1:3]
base = "/repos/seilent/UniXNU-tb321fu/actions/artifacts/"


class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, code, body=b"", headers=()):
        self.send_response(code)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        auth = self.headers.get("Authorization")
        with open(os.path.join(root, "requests"), "a") as f:
            f.write(f"{self.path} {auth or '-'}\n")
        if self.path.startswith("/blob/"):
            if auth:
                return self.send(403)
            data = open(served, "rb").read()
            if self.path != "/blob/46.zip":
                return self.send(200, data)
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data[:len(data) // 2])
            return
        if not self.path.startswith(base):
            return self.send(404)
        if auth != "Bearer tok":
            return self.send(401)
        art = self.path[len(base):]
        if art.endswith("/zip"):
            return self.send(302, headers=[("Location", f"http://127.0.0.1:{self.server.server_port}/blob/{art[:-4]}.zip")])
        sizes = {"42": os.path.getsize(served), "43": 1, "44": 10 ** 18, "46": os.path.getsize(served)}
        if art not in sizes:
            return self.send(404)
        return self.send(200, json.dumps({"id": int(art), "size_in_bytes": sizes[art], "expired": art == "43"}).encode())


s = http.server.HTTPServer(("127.0.0.1", 0), H)
with open(os.path.join(root, "port.tmp"), "w") as f:
    f.write(str(s.server_port))
os.rename(os.path.join(root, "port.tmp"), os.path.join(root, "port"))
s.serve_forever()
EOF
srv=$!
for _ in $(seq 1 50); do
  [[ -e $tmp/port ]] && break
  sleep 0.1
done
export MICROOS_UNIXNU_API=http://127.0.0.1:$(cat "$tmp/port")
echo tok > "$tmp/token"

again
run fetch 42
[[ $r == 0 && $(cat "$tmp/out") == "$stage/42.zip" ]] || fail "fetch: exit $r: $(cat "$tmp/out")"
same "$stage/42.zip" "$zip" || fail "fetch: the zip differs from the artifact"
[[ ! -e $stage/42.zip.part && $(stat -c %a "$stage") == 700 ]] || fail "fetch: stage $(stat -c %a "$stage"), $(ls "$stage")"
[[ $(cat "$tmp/requests") == $'/repos/seilent/UniXNU-tb321fu/actions/artifacts/42 Bearer tok\n/repos/seilent/UniXNU-tb321fu/actions/artifacts/42/zip Bearer tok\n/blob/42.zip -' ]] \
  || fail "fetch requests: $(cat "$tmp/requests")"
run write "$stage/42.zip"
[[ $r == 0 ]] || fail "write of the fetched zip: exit $r: $(cat "$tmp/out")"
written "write of the fetched zip"
[[ ! -e $stage/42.zip ]] || fail "write of the fetched zip: the zip was not removed"

again

refused "expired artifact" "artifact 43: expired True" fetch 43
refused "artifact over the free space" "bytes free, artifact 44 is $(( 10 ** 18 ))" fetch 44
[[ ! -e $stage/44.zip && ! -e $stage/44.zip.part ]] || fail "artifact over the free space: downloaded"
refused "unknown artifact" "HTTP 404" fetch 45
refused "artifact id" "artifact id 4x is not a number" fetch 4x
seen=$(wc -l < "$tmp/requests")
refused "artifact id in other digits" "artifact id ٤٢ is not a number" fetch ٤٢
[[ $(wc -l < "$tmp/requests") == "$seen" ]] || fail "artifact id in other digits: a request went out: $(tail -n 1 "$tmp/requests")"
refused "short download" "artifact 46: received $(( $(stat -c %s "$zip") / 2 )) of $(stat -c %s "$zip") bytes" fetch 46
[[ ! -e $stage/46.zip && ! -e $stage/46.zip.part ]] || fail "short download: left $(ls "$stage")"
echo bad > "$tmp/token"
refused "bad token" "/repos/seilent/UniXNU-tb321fu/actions/artifacts/42: HTTP 401" fetch 42
echo tok > "$tmp/token"
grep -v TOKEN "$MICROOS_UNIXNU_CONF" > "$tmp/notoken.conf"
MICROOS_UNIXNU_CONF=$tmp/notoken.conf refused "conf with no token path" "lacks MICROOS_UNIXNU_TOKEN" fetch 42
[[ $(grep -c '^/blob/42.zip' "$tmp/requests") == 1 ]] || fail "blob fetched again: $(cat "$tmp/requests")"
untouched "fetch refusals"

if (( rc == 0 )); then
  echo "unixnu-userdata: ok"
fi
exit "$rc"
