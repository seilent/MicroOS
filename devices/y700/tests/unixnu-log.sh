#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
tool=$tree/usr/libexec/microos/microos-unixnu-log
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
tmp=$(realpath "$tmp")
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
same() { [[ $(sha256sum < "$1") == $(sha256sum < "$2") ]]; }

F=3613096
N=327680
L=$(( F + N - 8192 ))
node=$tmp/userdata.img
export FAKE_NODE=$node FAKE_FIRST=$F FAKE_LAST=$(( F + N - 1 ))
export MICROOS_UNIXNU_USERDATA=$here/unixnu-log/bin/microos-unixnu-userdata

window() {
  python3 - "$node" "$N" "$L" "$tmp" "$@" << 'EOF'
import struct, sys
node, n, first, tmp = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
over = dict(a.split("=") for a in sys.argv[5:])
B = 4096
log = (n - 8192) * B
h = {"version": 4, "header_bytes": 152, "boot_id": 0x1234ABCD, "first_lba": first, "window_blocks": 8192, "msg_first": 1,
     "msg_blocks": 32, "msg_bytes": 0, "slot_first": 33, "slot_blocks": 16, "slot_count": (8192 - 33) // 16,
     "slots_written": (8192 - 33) // 16 + 2, "uptime_s": 42, "rounds": 7, "write_errors": 0, "gpt_open": 0, "gpt_last": 0,
     "state": 2, "export_first": 100, "export_blocks": 65536, "export_bytes": 5000, "export_generation": 3,
     "export_below": 65536, "diag_first": 30000, "diag_bytes": 9000}
msg = b"".join(b"[    %d.000000] line %d\n" % (i, i) for i in range(3000))
h["msg_bytes"] = len(msg)
h.update({k: int(v, 0) for k, v in over.items()})
with open(node, "r+b") as f:
    f.seek(log + B)
    f.write(msg)
    for i in range(max(0, h["slots_written"] - h["slot_count"]), h["slots_written"]):
        f.seek(log + (33 + i % h["slot_count"] * 16) * B)
        f.write(b"#slot %d t=%ds\n" % (i, i * 2))
    at = {"version": 8, "header_bytes": 12, "boot_id": 16, "first_lba": 24, "window_blocks": 32, "msg_first": 36,
          "msg_blocks": 40, "msg_bytes": 44, "slot_first": 48, "slot_blocks": 52, "slot_count": 56, "slots_written": 60,
          "uptime_s": 64, "rounds": 68, "write_errors": 72, "gpt_open": 76, "gpt_last": 80, "state": 84,
          "export_first": 120, "export_blocks": 124, "export_bytes": 128, "export_generation": 132, "export_below": 136,
          "diag_first": 140, "diag_bytes": 144}
    head = bytearray(B)
    head[0:8] = b"SHLOG001"
    head[88:100] = b"kernel-entry"
    for k, o in at.items():
        struct.pack_into("<Q" if k in ("boot_id", "first_lba") else "<I", head, o, h[k])
    f.seek(log)
    f.write(head)
    base = log - h["export_below"] * B
    for name, start, size in (("export", 100, 5000), ("diag", 30000, 9000)):
        data = bytes((i * 7 + start) & 255 for i in range(size))
        f.seek(base + start * B)
        f.write(data)
        open(f"{tmp}/{name}.want", "wb").write(data)
    open(f"{tmp}/msgbuf.want", "wb").write(msg)
    slots = [f"#slot {i} t={i * 2}s\n" for i in range(max(0, h["slots_written"] - h["slot_count"]), h["slots_written"])]
    open(f"{tmp}/slots.want", "w").write("\n".join(slots))
    open(f"{tmp}/latest.want", "w").write(slots[-1])
EOF
}
fresh() {
  rm -f "$node"
  truncate -s $(( N * 4096 )) "$node"
  python3 - "$node" << 'EOF'
import struct, sys
with open(sys.argv[1], "r+b") as f:
    f.write(b"SHNGROOT" + struct.pack("<IIQ", 2, 3, 4096 * 4096))
    f.seek(4096 * 4095)
    f.write(b"root image tail")
EOF
  window "$@"
}
run() { r=0; "$tool" "$@" > "$tmp/out" 2>&1 || r=$?; }
refused() {
  local name=$1 why=$2
  shift 2
  run "$@"
  [[ $r == 1 ]] || fail "$name: exit $r: $(cat "$tmp/out")"
  [[ $(cat "$tmp/out") == *"$why"* ]] || fail "$name: $(cat "$tmp/out")"
}
poke() { printf '%s' "$2" | dd of="$node" bs=4096 seek=$(( $1 - F )) conv=notrunc status=none; }

fresh
cp "$node" "$tmp/start.img"
run read "$tmp/log"
[[ $r == 0 && $(cat "$tmp/out") == "boot 0x1234abcd rounds 7 slots 511 uptime 42s state 2 errors 0 tag kernel-entry" ]] \
  || fail "read: exit $r: $(cat "$tmp/out")"
for f in msgbuf slots latest export diag; do
  ext=txt
  [[ $f != export && $f != diag ]] || ext=bin
  same "$tmp/log/$f.$ext" "$tmp/$f.want" || fail "read: $f.$ext differs"
done
[[ $(sha256sum < "$tmp/log/log.bin") == $(tail -c +$(( (N - 8192) * 4096 + 1 )) "$node" | sha256sum) ]] || fail "read: log.bin is not the window"
grep -qx "first_lba $L" "$tmp/log/header.txt" && grep -qx "version 4" "$tmp/log/header.txt" \
  && grep -qx "tag kernel-entry" "$tmp/log/header.txt" || fail "read: header.txt: $(cat "$tmp/log/header.txt")"
same "$node" "$tmp/start.img" || fail "read wrote to userdata"

fresh version=2
run read "$tmp/v2"
[[ $r == 0 && -f $tmp/v2/msgbuf.txt && ! -e $tmp/v2/export.bin && ! -e $tmp/v2/diag.bin ]] || fail "version 2 read: exit $r, $(ls "$tmp/v2")"
fresh export_bytes=0 diag_bytes=0
run read "$tmp/noexport"
[[ $r == 0 && ! -e $tmp/noexport/export.bin && ! -e $tmp/noexport/diag.bin ]] || fail "no export read: exit $r, $(ls "$tmp/noexport")"

fresh
poke "$L" SHLOG000
refused "no header" "no SHLOG001 header at block 0 of the log window" read "$tmp/bad"
fresh first_lba=$(( L + 1 ))
refused "header of another window" "header names LBA $(( L + 1 )), the log window starts at $L" read "$tmp/bad"
fresh msg_bytes=$(( 32 * 4096 + 1 ))
refused "message buffer past its blocks" "message buffer 1+32 blocks" read "$tmp/bad"
fresh slot_count=600 slots_written=3
refused "slots past the window" "slots 33+600x16 blocks" read "$tmp/bad"
fresh header_bytes=140
refused "version 4 header without the diag fields" "version 4 header of 140 bytes" read "$tmp/bad"
fresh version=3 header_bytes=120
refused "version 3 header without the export fields" "version 3 header of 120 bytes" read "$tmp/bad"
fresh export_first=65535 export_bytes=8192
refused "export past its region" "export 65535+8192 bytes" read "$tmp/bad"
fresh export_below=65537
refused "export region below the window" "export 100+5000 bytes in 65536 blocks 65537 below" read "$tmp/bad"
fresh diag_first=65535 diag_bytes=8192
refused "diag past the region" "diag 65535+8192 bytes" read "$tmp/bad"
FAKE_USERDATA_FAIL=1 refused "userdata refused" "status: exit 1: microos-unixnu-userdata: partitions named userdata: sda16 sdb3" read "$tmp/bad"
[[ ! -e $tmp/bad ]] || fail "refused reads wrote $tmp/bad"

fresh
cp "$node" "$tmp/start.img"
run map "$tmp/m0"
[[ $r == 0 && $(cat "$tmp/out") == "microos-unixnu-log: 1280 chunks of $node in "*" s" ]] || fail "map: exit $r: $(cat "$tmp/out")"
python3 - "$node" "$tmp/m0" "$F" "$(( F + N - 1 ))" << 'EOF' || fail "map: chunk sums differ"
import hashlib, sys
node, path, first, last = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
want = [f"userdata {first} {last} image {4096 * 4096}"]
with open(node, "rb") as f:
    while c := f.read(1 << 20):
        want.append(hashlib.sha256(c).hexdigest())
sys.exit(open(path).read() != "\n".join(want) + "\n")
EOF
same "$node" "$tmp/start.img" || fail "map wrote to userdata"
[[ ! -e $tmp/m0.tmp ]] || fail "map left m0.tmp"

lo() { echo $(( F + ($1 - F) / 256 * 256 )); }
chunk() { echo "$(lo "$1")..$(( $(lo "$1") + 255 ))"; }
run diff "$tmp/m0" "$tmp/m0"
[[ $r == 0 && $(cat "$tmp/out") == unchanged ]] || fail "diff of one map: exit $r: $(cat "$tmp/out")"
poke $(( L + 40 )) "#slot 9999"
poke $(( L - 65536 + 100 )) export
"$tool" map "$tmp/m1" > /dev/null
run diff "$tmp/m0" "$tmp/m1"
[[ $r == 3 && $(cat "$tmp/out") == "changed $(chunk $(( L - 65536 + 100 ))) log"$'\n'"changed $(chunk $(( L + 40 ))) log" ]] \
  || fail "log change, no window open: exit $r: $(cat "$tmp/out")"
run diff "$tmp/m0" "$tmp/m1" log
[[ $r == 0 ]] || fail "log change, log open: exit $r: $(cat "$tmp/out")"
run diff "$tmp/m0" "$tmp/m1" store
[[ $r == 3 ]] || fail "log change, store open: exit $r: $(cat "$tmp/out")"
top=$(( F + N - 1 - 262144 ))
poke "$top" store
poke $(( top - 300 )) store
"$tool" map "$tmp/m2" > /dev/null
run diff "$tmp/m1" "$tmp/m2" store
[[ $r == 0 && $(cat "$tmp/out") == "changed $(lo $(( top - 300 )))..$top store" ]] \
  || fail "store change, store open: exit $r: $(cat "$tmp/out")"
run diff "$tmp/m1" "$tmp/m2" log
[[ $r == 3 ]] || fail "store change, log open: exit $r: $(cat "$tmp/out")"
sed '1s/ image [0-9]*$/ image 0/' "$tmp/m1" > "$tmp/m1.noroot"
sed '1s/ image [0-9]*$/ image 0/' "$tmp/m2" > "$tmp/m2.noroot"
run diff "$tmp/m1.noroot" "$tmp/m2.noroot" log store
[[ $r == 3 && $(cat "$tmp/out") == "changed $(lo $(( top - 300 )))..$top outside" ]] \
  || fail "store change with no root image: exit $r: $(cat "$tmp/out")"
poke $(( F + 4095 )) ROOT
"$tool" map "$tmp/m3" > /dev/null
run diff "$tmp/m2" "$tmp/m3" log store
[[ $r == 3 && $(cat "$tmp/out") == "changed $(chunk $(( F + 4095 ))) root" ]] || fail "root change: exit $r: $(cat "$tmp/out")"
poke $(( F + 4096 )) gap
poke $(( F + 4096 + 1024 )) store
poke $(( top + 1 )) keys
poke $(( top + 257 )) reserve
"$tool" map "$tmp/m4" > /dev/null
run diff "$tmp/m3" "$tmp/m4" log store
[[ $r == 3 && $(cat "$tmp/out") == "changed $(chunk $(( F + 4096 ))) outside"$'\n'"changed $(chunk $(( F + 5120 ))) store"$'\n'"changed $(chunk $(( top + 1 ))) keys"$'\n'"changed $(chunk $(( top + 257 ))) outside" ]] \
  || fail "reserve change: exit $r: $(cat "$tmp/out")"
run diff "$tmp/m0" "$tmp/m4" log store
[[ $r == 3 && $(cut -d' ' -f3 "$tmp/out" | paste -sd' ') == "root outside store store keys outside log log" ]] \
  || fail "all changes: exit $r: $(cat "$tmp/out")"

cp "$tmp/m4" "$tmp/m5.before"
poke $(( top + 128 )) "keys again"
poke $(( top + 256 )) "last key block"
"$tool" map "$tmp/m5" > /dev/null
run diff "$tmp/m5.before" "$tmp/m5" log store
[[ $r == 3 && $(cat "$tmp/out") == "changed $(chunk $(( top + 1 ))) keys" ]] || fail "key change, keys closed: exit $r: $(cat "$tmp/out")"
run diff "$tmp/m5.before" "$tmp/m5" keys
[[ $r == 0 ]] || fail "key change, keys open: exit $r: $(cat "$tmp/out")"
run read "$tmp/keyread"
[[ $r == 0 ]] && ! grep -aq "keys again" "$tmp/keyread"/* || fail "read took the key range along: exit $r"

sed "1s/ $(( F + N - 1 )) / $(( F + N + 255 )) /" "$tmp/m0" > "$tmp/other"
sed -n 2p "$tmp/m0" >> "$tmp/other"
refused "maps of other userdata" "map different userdata or root images" diff "$tmp/m0" "$tmp/other"
head -n 100 "$tmp/m0" > "$tmp/short"
refused "short map" "holds 99 chunks for userdata $F..$(( F + N - 1 ))" diff "$tmp/short" "$tmp/m0"
refused "not a map" "is not a chunk map" diff "$tmp/msgbuf.want" "$tmp/m0"

run
[[ $r == 2 ]] || fail "usage: exit $r"
run diff "$tmp/m0" "$tmp/m1" root
[[ $r == 2 ]] || fail "usage diff root: exit $r"

if (( rc == 0 )); then
  echo "unixnu-log: ok"
fi
exit "$rc"
