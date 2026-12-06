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

sys=$tmp/sys
dev=$tmp/dev
node=$dev/sda16
cap=274877906944
export MICROOS_UNIXNU_TEST=1 MICROOS_UNIXNU_SYSBLOCK=$sys/class/block MICROOS_UNIXNU_DEV=$dev
export MICROOS_UNIXNU_CONF=$tmp/unixnu.conf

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
mkzip() {
  python3 - "$@" << 'EOF'
import hashlib, json, sys, zipfile
out, img = sys.argv[1], sys.argv[2]
data = open(img, "rb").read()
m = {"image_bytes": len(data), "image_sha256": hashlib.sha256(data).hexdigest(), "userdata_bytes": 274877906944, "windows": []}
m.update(json.loads(sys.argv[3]) if len(sys.argv) > 3 else {})
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("userdata-root.json", json.dumps(m))
    z.write(img, "userdata-root.img")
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
  local n
  n=$(stat -c %s "$img")
  [[ $(head -c "$n" "$node" | sha256sum) == $(sha256sum < "$img") ]] || fail "$1: userdata does not start with the image"
  [[ $(tail -c +$(( n + 1 )) "$node" | sha256sum) == $(tail -c +$(( n + 1 )) "$tmp/old.img" | sha256sum) ]] \
    || fail "$1: bytes past the image changed"
}
headless() {
  local n
  n=$(stat -c %s "$img")
  [[ $(head -c 4096 "$node" | tr -d '\0' | wc -c) == 0 ]] || fail "$1: block 0 is not zero"
  [[ $(head -c "$n" "$node" | tail -c +4097 | sha256sum) == $(tail -c +4097 "$img" | sha256sum) ]] \
    || fail "$1: the image past block 0 is not written"
}

img=$tmp/root.img
{ printf 'SHNGROOT'; head -c 4088 /dev/urandom; head -c $(( 9 * 1048576 + 4096 )) /dev/urandom; } > "$img"
truncate -s 64M "$tmp/old.img"
head -c 1048576 /dev/urandom | dd of="$tmp/old.img" conv=notrunc status=none
head -c 1048576 /dev/urandom | dd of="$tmp/old.img" bs=1048576 seek=12 conv=notrunc status=none
zip=$tmp/root.zip
mkzip "$zip" "$img"
cp "$zip" "$tmp/keep.zip"

layout
run status
[[ $r == 0 && $(cat "$tmp/out") == "userdata $node first 3613096 last 70721959" ]] || fail "status: exit $r: $(cat "$tmp/out")"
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
mkzip "$zip" "$img" "{\"image_bytes\": $(( cap + 4096 ))}"
refused "image over the partition" "image_bytes $(( cap + 4096 )) is over the $cap byte partition" write "$zip"
untouched "image over the partition"
mkzip "$zip" "$img" "{\"image_bytes\": $cap}"
refused "image the partition's size" "userdata-root.img is $(stat -c %s "$img") bytes, image_bytes $cap" write "$zip"
untouched "image the partition's size"
head -c 10000 "$img" > "$tmp/odd.img"
mkzip "$zip" "$tmp/odd.img"
refused "image of a part block" "image_bytes 10000 is not a whole number of 4096 byte blocks" write "$zip"
untouched "image of a part block"
mkzip "$zip" "$img" '{"image_sha256": "abc"}'
refused "bad image_sha256" "image_sha256 'abc'" write "$zip"
untouched "bad image_sha256"

again
mkzip "$zip" "$img" "{\"image_sha256\": \"$(sha "$tmp/odd.img")\"}"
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
import shutil, struct, sys, zipfile
src, out = sys.argv[1:3]
shutil.copy(src, out)
with zipfile.ZipFile(out) as z:
    at = z.getinfo("userdata-root.img").header_offset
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
stage=$tmp/stage
echo tok > "$tmp/token"
printf 'MICROOS_UNIXNU_REPO=seilent/UniXNU-tb321fu\nMICROOS_UNIXNU_TOKEN=%s\nMICROOS_UNIXNU_STAGE=%s\n' "$tmp/token" "$stage" > "$MICROOS_UNIXNU_CONF"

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
