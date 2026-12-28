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
fail() { echo "FAIL: $*" >&2; rc=1; }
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

again
run
[[ $r == 2 ]] || fail "usage: exit $r"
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
