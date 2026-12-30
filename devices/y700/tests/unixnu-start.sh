#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
tool=$tree/usr/libexec/microos/microos-unixnu-start
lib=$tree/usr/libexec/microos/microos-bootb
bin=$here/unixnu-start/bin
base=$(mktemp -d)
trap 'kill $(jobs -p) 2> /dev/null || true; rm -rf "${base:?}"' EXIT
base=$(realpath "$base")
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
sha() { sha256sum < "$1" | cut -d' ' -f1; }

export MICROOS_UNIXNU_TEST=1 MICROOS_SDAM_TRIES=1 MICROOS_STOP_WAIT=1 PATH=$bin:$PATH
export MICROOS_BOOTB_LIB=$lib MICROOS_SDAM_LIB=$tree/usr/libexec/microos/microos-sdam MICROOS_SLOT=$bin/microos-slot
export MICROOS_UNIXNU_KEYS=$bin/microos-unixnu-keys
as=()
(( EUID == 0 )) || as=(unshare -r)
size=104857600
S=16183296
T=104787968
L=104853504

grep -qxF 'stock=16064acef69762f6263108417cd8282067247fa484efd189f1c931c09d3974ee' "$tool" || fail "sha256 of stock's recovery_b"
grep -qxF 'pvstock=2e5df3801cd0d78ee861d9ad511c6f8c1ecb80ceb4dfecee0230f4b55f341d3c' "$tool" || fail "sha256 of stock's pvmfw_b"

grep -qxF 'restoring=$statedir/unixnu-restore' "$tool" && grep -qF 'else "/var/lib/microos/unixnu-restore"' "${tool%start}userdata" &&
  grep -qxF 'restorelock=$rundir/unixnu-restore.lock' "$tool" && grep -qF 'hold(os.path.join(RUNDIR, "unixnu-restore.lock")' "${tool%start}userdata" ||
  fail "the restore mark or lock has another path in ${tool%start}userdata"

python3 - "$base" << 'EOF'
import os, struct, sys
tmp = sys.argv[1]
SIZE, S, T, L = 104857600, 16183296, 104787968, 104853504
MIB = 1 << 20


def image(name, version, kernel, overlay, at, block):
    with open(os.path.join(tmp, name), "wb") as f:
        def put(offset, data):
            f.seek(offset)
            f.write(data)
        f.truncate(SIZE)
        put(4096, os.urandom(MIB))
        put(14 * MIB, os.urandom(3 * MIB))
        put(60 * MIB, os.urandom(MIB))
        put(99 * MIB, os.urandom(T - 99 * MIB))
        head = bytearray(4096)
        head[:8] = b"ANDROID!"
        struct.pack_into("<I", head, 8, kernel)
        struct.pack_into("<I", head, 40, version)
        struct.pack_into("<I", head, 1632, overlay)
        head[2048:] = os.urandom(2048)
        put(0, head)
        aux = block - 256 - 576
        room = aux - 208 - 1032
        desc = struct.pack(">QQQ32sIIII60x", 2, 192, at, b"sha256", 8, 32, 32, 0) + b"recovery" + os.urandom(64)
        desc += bytes(208 - len(desc)) + struct.pack(">QQQQ", 0, room - 16, 1, room - 35) + b"p" + bytes(1) + b"v" * (room - 35) + bytes(1)
        desc += bytes(208 + room - len(desc))
        sig = struct.pack(">4sIIQQI", b"AVB0", 1, 0, 576, aux, 2)
        sig += struct.pack(">10Q", 0, 32, 32, 512, len(desc), 1032, 0, 0, 0, len(desc)) + struct.pack(">QII", 0, 0, 0)
        sig += b"avbtool 1.3.0".ljust(48, b"\0") + bytes(80) + os.urandom(544) + bytes(32) + desc + os.urandom(1032)
        put(at, sig.ljust(4096, b"\0"))
        foot = bytearray(4096)
        struct.pack_into(">4sIIQQQ", foot, 4032, b"AVBf", 1, 0, at, at, block)
        put(L, foot)


image("stock.img", 4, 0, 0, S, 2240)
image("ours.img", 2, 9000000, 4096, T, 2240)
image("long.img", 2, 9000000, 4096, T, 2496)
image("short.img", 2, 9000000, 4096, T, 2112)
pv = bytearray(os.urandom(MIB))
pv[:12] = b"ANDROID!" + struct.pack("<I", 0xBBE80)
pv[40:44] = pv[5000:5004] = bytes(4)
open(os.path.join(tmp, "pvstock.img"), "wb").write(pv)
pv[8:12] = bytes(4)
open(os.path.join(tmp, "pvoff.img"), "wb").write(pv)
EOF
declare -A sum
for i in stock ours long short pvstock pvoff; do
  sum[$i]=$(sha "$base/$i.img")
done
[[ $("$bin/abl" "$base/stock.img") == "good parked" ]] || fail "stock.img: $("$bin/abl" "$base/stock.img")"
for i in ours long short; do
  [[ $("$bin/abl" "$base/$i.img") == "good kernel" ]] || fail "$i.img: $("$bin/abl" "$base/$i.img")"
done
export MICROOS_STOCK_RECOVERY=${sum[stock]} MICROOS_STOCK_PVMFW=${sum[pvstock]}

enter() {
  tmp=$1
  mkdir "$tmp"
  ln "$base"/*.img "$tmp/"
  export FAKE_STATE=$tmp/fake MICROOS_RUNDIR=$tmp/run MICROOS_STATEDIR=$tmp/state
  export MICROOS_BOOT_B=$tmp/boot_b MICROOS_RECOVERY_B=$tmp/recovery_b MICROOS_PVMFW_B=$tmp/pvmfw_b MICROOS_MISC=$tmp/misc
  export MICROOS_NVMEM_ROOT=$tmp/nvmem MICROOS_CMDLINE=$tmp/cmdline MICROOS_POWER=$tmp/power
  rec=$MICROOS_RECOVERY_B
  pv=$MICROOS_PVMFW_B
  state=$MICROOS_STATEDIR/unixnu-start
  nv=$MICROOS_NVMEM_ROOT/spmi_sdam1/nvmem
  truncate -s 100663296 "$MICROOS_BOOT_B"
  truncate -s 4096 "$MICROOS_MISC"
  poke "$MICROOS_BOOT_B" 0 'ANDROID!'
  poke "$MICROOS_BOOT_B" 40 '\x02'
}

setup() {
  rm -rf "${FAKE_STATE:?}" "${MICROOS_RUNDIR:?}" "${MICROOS_STATEDIR:?}" "${MICROOS_NVMEM_ROOT:?}"
  mkdir -p "$FAKE_STATE" "$state" "$MICROOS_NVMEM_ROOT/spmi_sdam1" "$tmp/dt/nvram@7100"
  head -c 256 /dev/zero > "$MICROOS_NVMEM_ROOT/spmi_sdam1/nvmem"
  ln -s "$tmp/dt/nvram@7100" "$MICROOS_NVMEM_ROOT/spmi_sdam1/of_node"
  touch "$MICROOS_STATEDIR/update-pause"
  cp "$tmp/$1.img" "$rec"
  cp "$tmp/pvoff.img" "$pv"
  if [[ $1 != stock ]]; then
    ln "$tmp/stock.img" "$state/stock.img"
    echo "${sum[$1]} $1" > "$state/start.id"
  fi
}
ran() { echo >> "$tmp/runs"; }
run() { ran; r=0; "${as[@]}" "$tool" "$@" > "$tmp/out" 2>&1 || r=$?; }
go() {
  rm -f "$FAKE_STATE/writes" "$FAKE_STATE/events" "$FAKE_STATE/verdicts" "$FAKE_STATE/flags"
  if [[ $1 == stock ]]; then run restore; else run write "$tmp/$1.img" "${sum[$1]}"; fi
}
writes() { cat "$FAKE_STATE/writes" 2> /dev/null || echo 0; }
verdicts() { cat "$FAKE_STATE/verdicts" 2> /dev/null || true; }
events() { cat "$FAKE_STATE/events" 2> /dev/null || true; }
flags() { [[ ! -e $FAKE_STATE/flags ]] || fail "$1: without direct or sync: $(cat "$FAKE_STATE/flags")"; }
told() {
  sed -nE -e "s/^microos-unixnu-start: writing $1, leave the power button alone until this ends\$/start/p" \
    -e "s/^microos-unixnu-start: the writes to $1 took [0-9]+\\.[0-9] s\$/time/p" "$tmp/out" | paste -sd,
}
done_as() {
  local name=$1 to=$2 last="good kernel" n
  flags "$name"
  [[ $to != stock ]] || last="good parked"
  [[ $r == 0 ]] || fail "$name: exit $r: $(cat "$tmp/out")"
  [[ $(sha "$rec") == "${sum[$to]}" ]] || fail "$name: recovery_b is not $to"
  [[ $(told recovery_b) == start,time ]] || fail "$name: the lines around the writes: $(cat "$tmp/out")"
  [[ ! -e $state/writing && ! -e $state/last ]] || fail "$name: left $(ls "$state")"
  if [[ $to == stock ]]; then
    [[ ! -e $state/start.id ]] || fail "$name: start.id stays"
    [[ $(tail -n 1 "$FAKE_STATE/keys" 2> /dev/null) == clear ]] || fail "$name: the network keys stay"
  else
    [[ $(cat "$state/start.id" 2> /dev/null) == "${sum[$to]} $to" ]] || fail "$name: start.id"
  fi
  n=$(writes)
  [[ $(verdicts | wc -l) == "$n" && $(verdicts | sed -n '$p') == "$last" ]] || fail "$name: $(verdicts | paste -sd,)"
  [[ $(verdicts | sed '$d' | LC_ALL=C sort -u) == "good parked" ]] || fail "$name: a stop on the way: $(verdicts | paste -sd,)"
}
cut_at() {
  local name=$1 to=$2 n=$3 total=$4 want="good parked"
  flags "$name"
  [[ $r == 137 ]] || fail "$name: exit $r: $(cat "$tmp/out")"
  [[ $(cat "$state/writing" 2> /dev/null) == "${sum[$to]}" ]] || fail "$name: no note"
  [[ $(told recovery_b) == start ]] || fail "$name: the line before the first write: $(cat "$tmp/out")"
  [[ $n != "$total" || $to == stock ]] || want="good kernel"
  [[ $n != 0 || $5 == stock ]] || want="good kernel"
  [[ $("$bin/abl" "$rec") == "$want" ]] || fail "$name: $("$bin/abl" "$rec"), not $want"
}
block() { dd if="$1" bs=4096 count=1 skip=$(( $2 / 4096 )) status=none | sha256sum; }
bulk() { events | grep -c ' bs=1048576 ' || true; }
spoiled() {
  local line=$1 last=$2 n=$3
  [[ $r == 1 ]] || { echo "exit $r"; return 1; }
  [[ $(cat "$tmp/out") == *"line $line of the write failed"* ]] || { cat "$tmp/out"; return 1; }
  [[ $(block "$rec" "$L") == $(block "$tmp/$last.img" "$L") ]] || { echo "the last block is not $last's"; return 1; }
  [[ $("$bin/abl" "$rec") == "good parked" ]] || { "$bin/abl" "$rec"; return 1; }
  [[ $(bulk) == 0 && $(writes) == "$n" ]] || { echo "$(writes) writes, $(bulk) of line 7"; return 1; }
  [[ -e $state/writing ]] || { echo "no note"; return 1; }
}
foot() { printf '\xa5' | dd of="$rec" bs=1 seek=$(( L + 4032 )) conv=notrunc status=none; rm -f "$FAKE_STATE/events" "$FAKE_STATE/writes"; }
warned() { [[ $(sed -n '$p' "$tmp/out") == *"no good signature block: do NOT restart or power off, run microos-unixnu-start restore now" ]]; }
back() {
  local name=$1 n=$2 want=$3
  [[ $r == 0 && $(sha "$rec") == "${sum[stock]}" && $(writes) == "$n" ]] || fail "$name: exit $r, $(writes) writes: $(cat "$tmp/out")"
  [[ $(told recovery_b) == start,time,start,time ]] || fail "$name: the lines around the writes: $(cat "$tmp/out")"
  [[ $(verdicts | sed -n "$want,\$p" | cut -d' ' -f1 | LC_ALL=C sort -u) == good ]] || fail "$name: $(verdicts | paste -sd,)"
  [[ ! -e $state/writing && ! -e $state/start.id ]] || fail "$name: left $(ls "$state")"
}
mended() {
  [[ $r != 0 && $("$bin/abl" "$rec") == good* && $(cat "$tmp/out") == *"stock's signature block is back"* ]] && ! warned \
    || fail "$1: exit $r, $("$bin/abl" "$rec"): $(cat "$tmp/out")"
}
line10() { [[ $r == 1 && $("$bin/abl" "$rec") == "good parked" && $(cat "$tmp/out") == *"line 10 of the write failed"* && -e $state/writing ]]; }
red() {
  sed "$2" "$lib" > "$tmp/red-$1"
  [[ $(sha "$tmp/red-$1") != $(sha "$lib") ]] || fail "red: $1: $lib has no such line"
}
pvcase() { cp "$tmp/$1.img" "$pv"; rm -f "$FAKE_STATE/events"; }
refused() {
  local name=$1 why=$2 before
  shift 2
  rm -f "$FAKE_STATE/events"
  before=$(sha "$rec")
  run "$@"
  [[ $r == 1 && $(cat "$tmp/out") == *"$why"* ]] || fail "$name: exit $r: $(cat "$tmp/out")"
  [[ -z $(events) && $(sha "$rec") == "$before" && -z $(told recovery_b) ]] || fail "$name: written: $(events) $(cat "$tmp/out")"
}
bad() {
  cp "$tmp/ours.img" "$tmp/bad.img"
  printf "$2" | dd of="$tmp/bad.img" bs=1 seek="$1" conv=notrunc status=none
  sum[bad]=$(sha "$tmp/bad.img")
}
cell() { od -An -tx1 -j72 -N1 "$nv" | tr -d ' \n'; }
setcell() { printf "\\x$1" | dd of="$nv" bs=1 seek=72 conv=notrunc status=none; }
poke() {
  printf "$3" | dd of="$1" bs=1 seek="$2" conv=notrunc status=none
  rm -f "$FAKE_STATE/events"
}
asking() {
  setup ours
  mkdir -p "$MICROOS_RUNDIR" "$MICROOS_POWER/battery" "$MICROOS_POWER/pen"
  echo aaaa.0 > "$MICROOS_RUNDIR/boot-confirmed"
  echo "root=PARTLABEL=microos microos.id=0123456789ab" > "$MICROOS_CMDLINE"
  poke "$MICROOS_BOOT_B" 64 'root=PARTLABEL=microos microos.id=0123456789ab'
  echo Battery | tee "$MICROOS_POWER/battery/type" > "$MICROOS_POWER/pen/type"
  echo Device > "$MICROOS_POWER/pen/scope"
  echo 30 > "$MICROOS_POWER/battery/capacity"
  echo 5 > "$MICROOS_POWER/pen/capacity"
  rm -f "$MICROOS_MISC"
  truncate -s 1048576 "$MICROOS_MISC"
}
missed() {
  local name=$1 want=$2 why=$3 before
  before=$(cell)
  run ask
  [[ $r == 1 && $(cat "$tmp/out") == *"$why"* ]] || fail "ask, $name: exit $r: $(cat "$tmp/out")"
  [[ $(wc -l < "$tmp/out") == 1 ]] || fail "ask, $name: more than one line: $(cat "$tmp/out")"
  [[ $(cat "$MICROOS_RUNDIR/unixnu-start" 2> /dev/null) == "$want" ]] || fail "ask, $name: sentence: $(cat "$MICROOS_RUNDIR/unixnu-start" 2> /dev/null)"
  [[ $(cell) == "$before" ]] || fail "ask, $name: the cell went from $before to $(cell)"
  [[ ! -e $FAKE_STATE/reboots && -z $(events) ]] || fail "ask, $name: a restart or a write: $(events)"
  [[ ! -e $FAKE_STATE/keys ]] || fail "ask, $name: wrote the network keys"
}

cuts() {
  local from=$1 to=$2 total=$3 other=$4 name n
  name="$from to $to"
  setup "$from"
  go "$to"
  done_as "$name" "$to"
  [[ $(writes) == "$total" ]] || fail "$name: $(writes) writes, not $total"
  [[ $(sha "$state/stock.img") == "${sum[stock]}" ]] || fail "$name: stock.img is not stock's"
  grep -q -- '--what=sleep:shutdown --mode=block' "$FAKE_STATE/inhibit.log" || fail "$name: no sleep block"
  for n in $(seq 0 "$total") "half $(( total - 2 ))" "half $(( total - 1 ))"; do
    setup "$from"
    if [[ $n == half* ]]; then
      FAKE_HALF=${n#half } go "$to"
    else
      FAKE_CUT=$n go "$to"
    fi
    cut_at "$name cut at $n" "$to" "$n" "$total" "$from"
    [[ $other == - ]] || cp "$rec" "$tmp/cut.part"
    go "$to"
    done_as "$name again after a cut at $n" "$to"
    [[ $other != - ]] || continue
    cp "$tmp/cut.part" "$rec"
    echo "${sum[$to]}" > "$state/writing"
    go "$other"
    done_as "$name cut at $n, then to $other" "$other"
  done
}

spoils() {
  setup stock
  FAKE_CUT_NOTE=1 go ours
  [[ $r == 137 && -e $state/writing && $(cat "$state/start.id") == "${sum[ours]} ours" ]] || fail "cut before the note goes: exit $r"
  [[ $("$bin/abl" "$rec") == "good kernel" ]] || fail "cut before the note goes: $("$bin/abl" "$rec")"
  go ours
  done_as "again after a cut before the note goes" ours

  for c in "3 2 $S ours 2" "4 3 $(( L + 4032 )) ours 4" "4 3 $S ours 4" "5 4 $T stock 4" "6 5 $(( L + 4032 )) stock 6" "6 5 $T stock 6"; do
    read -r line n at last total <<< "$c"
    setup ours
    FAKE_SPOIL=$n FAKE_SPOIL_AT=$at go long
    why=$(spoiled "$line" "$last" "$total") || fail "line $line, bad at $at: $why"
    go long
    done_as "again after line $line, bad at $at" long
  done
  setup ours
  FAKE_SPOIL="3 4" FAKE_SPOIL_AT=$(( L + 4032 )) go long
  why=$(spoiled 4 ours 5) || fail "line 4 and its way back read back bad: $why"
}

lost() {
  setup ours
  FAKE_SPOIL="3 4 5" FAKE_SPOIL_AT=$(( L + 4032 )) go long
  [[ $r == 1 && $(cat "$tmp/out") == *"line 4 of the write failed"*"stock's image is back"* && $(writes) == 11 ]] && ! warned \
    || fail "line 4 and both ways back read back bad: exit $r, $(writes) writes: $(cat "$tmp/out")"
  [[ $(told recovery_b) == start,time ]] || fail "line 4 and both ways back read back bad: the lines around the writes: $(cat "$tmp/out")"
  [[ $(sha "$rec") == "${sum[stock]}" && $(ls "$state") == stock.img ]] || fail "line 4 and both ways back read back bad: $(ls "$state")"
  setup ours
  FAKE_SPOIL="3 4 5 7 9 11" FAKE_SPOIL_AT=$(( L + 4032 )) go long
  [[ $r == 1 && $(writes) == 11 && $(bulk) == 0 && -e $state/writing ]] && warned \
    || fail "stock's last block reads back bad too: exit $r, $(writes) writes: $(cat "$tmp/out")"
  for n in second third; do
    FAKE_SPOIL="2 4 6" FAKE_SPOIL_AT=$(( L + 4032 )) go stock
    [[ $r == 1 && $(writes) == 6 && $(bulk) == 0 ]] && warned || fail "$n restore reads back bad: exit $r, $(writes) writes: $(cat "$tmp/out")"
  done
  go stock
  back "restore after a lost last block" 6 2

  setup ours
  FAKE_KEYS_FAIL=1 go stock
  done_as "restore with network keys that stay" stock
  [[ $(cat "$tmp/out") == *"the network keys for macOS are still there, run "*" clear"* ]] || fail "restore with network keys that stay: $(cat "$tmp/out")"

  setup ours
  echo 25599 > "$FAKE_STATE/unread"
  go stock
  back "restore over an unreadable last block" 6 2
  setup ours
  echo 25599 > "$FAKE_STATE/unread"
  go long
  done_as "write over an unreadable last block" long
  [[ $(writes) == 8 ]] || fail "write over an unreadable last block: $(writes) writes"
  setup ours
  FAKE_BADREAD=25599 go stock
  [[ $r == 1 && $(bulk) == 0 ]] && warned || fail "a last block that stays unreadable: exit $r: $(cat "$tmp/out")"
  setup ours
  foot
  FAKE_RO=1 go stock
  mended "restore with a read only state dir"
  setup ours
  foot
  FAKE_NOWRITE=0 go stock
  mended "restore with block 0 not writable"
  [[ $(cat "$tmp/out") == *"line 2 of the write failed"* ]] || fail "restore with block 0 not writable: $(cat "$tmp/out")"
  setup ours
  foot
  FAKE_SYSTEM=stopping go stock
  mended "restore in a shutdown"
  setup ours
  foot
  rm "$MICROOS_STATEDIR/update-pause"
  go stock
  mended "restore with no update-pause"
  [[ $(cat "$tmp/out") == *"block 0 of $rec is not parked"* ]] || fail "restore with no update-pause: $(cat "$tmp/out")"
  setup ours
  foot
  mkdir "$MICROOS_RUNDIR"
  exec 7> "$MICROOS_RUNDIR/update.lock"
  flock 7
  MICROOS_LOCK_WAIT=1 go stock
  [[ $r == 1 && $(writes) == 0 && $(cat "$tmp/out") == *"update.lock is busy"* ]] && warned \
    || fail "restore of a bad last block with a busy lock: exit $r: $(cat "$tmp/out")"
  exec 7>&-
  (
    exec 7> "$MICROOS_RUNDIR/update.lock"
    flock 7
    touch "$FAKE_STATE/locked"
    sleep 2
  ) &
  for _ in $(seq 1 50); do
    [[ ! -e $FAKE_STATE/locked ]] || break
    sleep 0.1
  done
  go stock
  back "restore that waits for the lock" 6 2
  wait
  setup ours
  foot
  rm "$state/stock.img"
  { cat "$tmp/stock.img"; echo; } > "$state/stock.img"
  go stock
  [[ $r == 1 && $(writes) == 0 && $(cat "$tmp/out") == *"stock.img does not hold stock's bytes"* ]] && warned \
    || fail "restore of a bad last block with a save too long: exit $r: $(cat "$tmp/out")"
  setup ours
  foot
  rm "$state/stock.img"
  go stock
  [[ $r == 1 && $(writes) == 0 && $(cat "$tmp/out") == *"stock.img does not hold stock's bytes"* ]] && warned \
    || fail "restore of a bad last block with no save: exit $r: $(cat "$tmp/out")"
  setup ours
  foot
  run write "$tmp/none.img" "${sum[ours]}"
  [[ $r == 1 ]] && warned || fail "write that stops early over a bad last block: exit $r: $(cat "$tmp/out")"
}

fails() {
  setup ours
  dd if="$tmp/stock.img" of="$rec" bs=4096 count=1 skip=$(( L / 4096 )) seek=$(( L / 4096 )) oflag=direct,sync conv=notrunc status=none
  [[ $("$bin/abl" "$rec") == bad* ]] || fail "a footer at S over our body: $("$bin/abl" "$rec")"
  go long
  [[ $r == 0 && $(writes) == 8 && $(sha "$rec") == "${sum[long]}" && $(verdicts | sed -n '2,$p' | cut -d' ' -f1 | LC_ALL=C sort -u) == good ]] \
    || fail "a footer at S over our body: exit $r, $(writes) writes, $(verdicts | paste -sd,): $(cat "$tmp/out")"

  for n in $(seq 1 8); do
    setup ours
    FAKE_FAIL=$n go long
    want="good parked"
    [[ $n != 1 ]] || want="good kernel"
    [[ $r == 1 && $("$bin/abl" "$rec") == "$want" && -e $state/writing ]] || fail "write $n fails: exit $r, $("$bin/abl" "$rec"): $(cat "$tmp/out")"
    [[ $(cat "$tmp/out") == *"block 0 of $rec is not parked"* ]] && p=1 || p=0
    [[ $p == $(( n == 1 )) ]] || fail "write $n fails: $(cat "$tmp/out")"
  done
  for c in "3951 3" "25583 5"; do
    read -r n line <<< "$c"
    setup ours
    FAKE_BADREAD=$n go long
    [[ $r == 1 && $("$bin/abl" "$rec") == "good parked" && $(cat "$tmp/out") == *"line $line of the write failed"* && $(bulk) == 0 ]] \
      || fail "block $n does not read: exit $r, $("$bin/abl" "$rec"): $(cat "$tmp/out")"
  done
  setup ours
  FAKE_RO=1 go long
  [[ $r == 1 && $(writes) == 0 ]] || fail "write with a read only state dir: exit $r, $(writes) writes"

  setup stock
  printf 'x' | dd of="$rec" bs=1 seek=$(( S + 820 )) conv=notrunc status=none
  ln "$tmp/stock.img" "$state/stock.img"
  go stock
  [[ $r == 1 && $("$bin/abl" "$rec") == "good parked" && $(cat "$tmp/out") == *"block 3951 is good but not stock's and in use"* ]] \
    || fail "another good block at S: exit $r: $(cat "$tmp/out")"
  go ours
  done_as "another good block at S, then an image" ours
  go stock
  done_as "another good block at S, then stock" stock
}

bodies() {
  setup ours
  FAKE_SPOIL=6 FAKE_SPOIL_AT=$(( 8 * 1048576 )) go long
  [[ $r == 1 && $(cat "$tmp/out") == *"line 8 of the write failed"* && $("$bin/abl" "$rec") == "good parked" && $(writes) == 7 ]] \
    || fail "line 7 reads back bad: exit $r, $("$bin/abl" "$rec"): $(cat "$tmp/out")"
  setup ours
  FAKE_SPOIL=8 FAKE_SPOIL_AT=100 go long
  [[ $r == 1 && $(cat "$tmp/out") == *"line 9 of the write failed"* && $("$bin/abl" "$rec") == "good parked" ]] \
    || fail "line 9 reads back bad: exit $r, $("$bin/abl" "$rec"): $(cat "$tmp/out")"
  [[ $(cat "$state/start.id") == "${sum[ours]} ours" ]] || fail "line 9 reads back bad: start.id changed"

  setup ours
  FAKE_SPOIL="8 9" FAKE_SPOIL_AT=8 go long
  [[ $r == 1 && $("$bin/abl" "$rec") == "good parked" && $(writes) == 10 && $(cat "$tmp/out") != *"is not parked"* ]] \
    || fail "line 9 and its way back read back bad: exit $r, $("$bin/abl" "$rec"): $(cat "$tmp/out")"
  setup ours
  FAKE_SPOIL="8 9 10" FAKE_SPOIL_AT=8 go long
  [[ $r == 1 && $(writes) == 10 && $("$bin/abl" "$rec") == good* && $(cat "$tmp/out") == *"block 0 of $rec is not parked"* ]] \
    || fail "line 9 and both ways back read back bad: exit $r: $(cat "$tmp/out")"

  setup ours
  FAKE_SPOIL=8 FAKE_SPOIL_AT=$(( 8 * 1048576 )) go long
  line10 || fail "the body goes bad after line 8: exit $r, $("$bin/abl" "$rec"): $(cat "$tmp/out")"

  red line10 's/^    \[ "$(bootb_sha "$2" "$bootb_rec_full")" != "$4" \] || return 0$/    return 0/'
  setup ours
  MICROOS_BOOTB_LIB=$tmp/red-line10 FAKE_SPOIL=8 FAKE_SPOIL_AT=$(( 8 * 1048576 )) go long
  ! line10 || fail "red: a write without line 10 passes its case"
  echo "unixnu-start: red: without line 10 a bad body ends with exit $r"
  red put-direct '/^bootb_put()/,/^}/s/oflag=direct,sync/oflag=sync/'
  red put-sync '/^bootb_put()/,/^}/s/oflag=direct,sync/oflag=direct/'
  red span-direct '/^bootb_span()/,/^}/s/seek_bytes,direct,sync/seek_bytes,sync/'
  red span-sync '/^bootb_span()/,/^}/s/seek_bytes,direct,sync/seek_bytes,direct/'
  red block-direct '/^bootb_block()/,/^}/s/ iflag=direct//'
  red rest-direct '/^bootb_rest()/,/^}/s/iflag=direct,skip_bytes/iflag=skip_bytes/'
  red hex-direct '/^bootb_hex()/,/^}/s/ iflag=direct//'
  red sha-direct '/^bootb_sha()/,/^}/s/iflag=direct,count_bytes/iflag=count_bytes/'
  for f in put-direct put-sync span-direct span-sync block-direct rest-direct hex-direct sha-direct; do
    setup stock
    MICROOS_BOOTB_LIB=$tmp/red-$f go ours
    [[ -s $FAKE_STATE/flags ]] || fail "red: $f dropped and nothing says so"
  done
  echo "unixnu-start: red: a dropped direct or sync is seen in all 8 places"

  { cat "$lib"; printf 'bootb_ordered() {\n  bootb_line=old\n  bootb_write "$1" "$2" "$4"\n}\n'; } > "$tmp/red-order"
  setup stock
  MICROOS_BOOTB_LIB=$tmp/red-order FAKE_HALF=2 go ours
  [[ $r == 137 && $("$bin/abl" "$rec") == bad* ]] || fail "red: the order of bootb_write leaves $("$bin/abl" "$rec") at a stop, exit $r"
  echo "unixnu-start: red: the order of bootb_write stopped half way leaves: $("$bin/abl" "$rec")"
  red judge 's/ && \[ "$(bootb_judge "$2")" = "$3" \] && return 0$/ \&\& return 0/'
  setup ours
  MICROOS_BOOTB_LIB=$tmp/red-judge FAKE_SPOIL=3 FAKE_SPOIL_AT=$S go long
  ! why=$(spoiled 4 ours 4) || fail "red: line 4 without its judging passes its case"
  grep -q ^bad <<< "$(verdicts)" || fail "red: line 4 without its judging leaves no bad stop: $(verdicts | paste -sd,)"
  echo "unixnu-start: red: line 4 without its judging: $why"
}

pvmfw() {
  setup stock
  pvcase pvstock
  run pvmfw off
  [[ $r == 0 && $(sha "$pv") == "${sum[pvoff]}" && $(sha "$state/pvmfw.img") == "${sum[pvstock]}" ]] || fail "pvmfw off: exit $r: $(cat "$tmp/out")"
  [[ $(told pvmfw_b) == start,time ]] || fail "pvmfw off: the lines around the write: $(cat "$tmp/out")"
  [[ $(events) == "dd if=$state/pvmfw.new of=$pv bs=4096 count=1 skip=0 seek=0 "* && $(events | wc -l) == 1 ]] || fail "pvmfw off: $(events)"
  python3 - "$tmp/pvstock.img" "$pv" << 'EOF' || fail "pvmfw off: bytes outside the kernel size differ"
import sys
a, b = (open(p, "rb").read() for p in sys.argv[1:])
sys.exit(not (len(a) == len(b) and a[:8] == b[:8] and a[8:12] == bytes.fromhex("80be0b00") and b[8:12] == bytes(4) and a[12:] == b[12:]))
EOF
  rm -f "$FAKE_STATE/events"
  run pvmfw off
  [[ $r == 0 && -z $(events) && -z $(told pvmfw_b) && $(sha "$pv") == "${sum[pvoff]}" ]] || fail "second pvmfw off: exit $r, $(events)"
  run pvmfw on
  [[ $r == 0 && $(sha "$pv") == "${sum[pvstock]}" ]] || fail "pvmfw on: exit $r: $(cat "$tmp/out")"
  rm -f "$FAKE_STATE/events"
  run pvmfw on
  [[ $r == 0 && -z $(events) ]] || fail "second pvmfw on: exit $r, $(events)"
  pvcase pvoff
  rm -f "$state/pvmfw.img"
  run pvmfw on
  [[ $r == 0 && $(sha "$pv") == "${sum[pvstock]}" ]] || fail "pvmfw on with no save: exit $r: $(cat "$tmp/out")"
  rm -f "$FAKE_STATE/events"
  touch "$FAKE_STATE/pvunread"
  run pvmfw off
  [[ $r == 1 && -z $(events) && $(cat "$tmp/out") == *"has sha256 unreadable, not stock's"* ]] || fail "pvmfw off over an unreadable block 0: exit $r: $(cat "$tmp/out")"
  run pvmfw on
  [[ $r == 0 && $(sha "$pv") == "${sum[pvstock]}" && ! -e $FAKE_STATE/pvunread ]] || fail "pvmfw on over an unreadable block 0: exit $r: $(cat "$tmp/out")"
  cp "$tmp/pvstock.img" "$tmp/pvodd.img"
  printf 'x' | dd of="$tmp/pvodd.img" bs=1 seek=5000 conv=notrunc status=none
  for s in "a save" "no save"; do
    pvcase pvodd
    [[ $s == "a save" ]] || rm -f "$state/pvmfw.img"
    run pvmfw off
    [[ $r == 1 && -z $(events) && $(cat "$tmp/out") == *"not stock's"* ]] || fail "pvmfw off over another hash with $s: exit $r: $(cat "$tmp/out")"
    run pvmfw on
    [[ $r == 1 && -z $(events) && $(cat "$tmp/out") == *"not stock's"* ]] || fail "pvmfw on over another hash with $s: exit $r: $(cat "$tmp/out")"
  done
}

refusals() {
  w=(write "$tmp/ours.img" "${sum[ours]}")
  setup stock
  as_user=()
  (( EUID != 0 )) || as_user=(setpriv --reuid=65534 --regid=65534 --clear-groups)
  ran
  r=0
  "${as_user[@]}" "$tool" "${w[@]}" > "$tmp/out" 2>&1 || r=$?
  [[ $r == 1 && $(cat "$tmp/out") == "microos-unixnu-start: run as root" ]] || fail "not root: exit $r: $(cat "$tmp/out")"
  FAKE_PARTLABEL=boot_b refused "partlabel" "has partlabel 'boot_b', not recovery_b" "${w[@]}"
  FAKE_PVLABEL=pvmfw_a refused "pvmfw partlabel" "has partlabel 'pvmfw_a', not pvmfw_b" "${w[@]}"
  FAKE_TWIN=recovery_b refused "two nodes" "2 partitions are named recovery_b" "${w[@]}"
  FAKE_PKNAME=sda refused "another disk" "is not on /dev/sde, the disk that holds boot_b" "${w[@]}"
  FAKE_SLOT_FAIL=1 refused "slot status" "microos-slot status failed" "${w[@]}"
  MICROOS_RECOVERY_B=$MICROOS_BOOT_B refused "boot_b node" "is the boot_b node" "${w[@]}"
  MICROOS_RECOVERY_B=$tmp/none refused "no node" "no $tmp/none" "${w[@]}"
  truncate -s $(( size + 4096 )) "$rec"
  refused "size of recovery_b" "is $(( size + 4096 )) bytes, not $size" "${w[@]}"
  setup stock
  rm "$MICROOS_STATEDIR/update-pause"
  refused "no update-pause" "no $MICROOS_STATEDIR/update-pause" "${w[@]}"
  refused "restore with no update-pause" "no $MICROOS_STATEDIR/update-pause" restore
  refused "pvmfw off with no update-pause" "no $MICROOS_STATEDIR/update-pause" pvmfw off
  setup stock
  FAKE_SYSTEM=stopping refused "shutdown" "the system is shutting down" "${w[@]}"
  mkdir -p "$MICROOS_RUNDIR"
  exec 7> "$MICROOS_RUNDIR/update.lock"
  flock 7
  refused "update.lock" "update.lock is busy" "${w[@]}"
  exec 7>&-
  refused "another sha256" "does not have sha256 ${sum[long]}" write "$tmp/ours.img" "${sum[long]}"
  refused "no image" "no image $tmp/none.img" write "$tmp/none.img" "${sum[ours]}"
  refused "a part of a sha256" "usage: " write "$tmp/ours.img" "${sum[ours]:0:12}"
  refused "no verb" "usage: "
  truncate -s $(( size - 4096 )) "$tmp/cut.img"
  refused "size of the image" "is $(( size - 4096 )) bytes, not $size" write "$tmp/cut.img" "$(sha "$tmp/cut.img")"

  cp "$tmp/pvstock.img" "$pv"
  refused "pvmfw_b on" "pvmfw_b holds an image" "${w[@]}"
  setup stock
  FAKE_TWO_READS=1 refused "two reads" "two reads of $rec differ" "${w[@]}"
  setup ours
  rm "$state/stock.img"
  refused "no save and no stock" "does not hold stock's bytes" write "$tmp/long.img" "${sum[long]}"
  refused "restore with no save" "does not hold stock's bytes" restore
  cp "$tmp/ours.img" "$state/stock.img"
  refused "our image as the save" "does not hold stock's bytes" restore


  setup ours
  rm -f "$FAKE_STATE/events"
  run status
  [[ $r == 0 && -z $(events) ]] || fail "status: exit $r: $(cat "$tmp/out")"
  for l in "recovery_b $rec $size bytes, sha256 ${sum[ours]}, header 2, kernel 9000000" "recovery_b signature block good at $T" \
    "pvmfw_b $pv 1048576 bytes, sha256 ${sum[pvoff]}, header 0, kernel 0" "stock.img sha256 ${sum[stock]}" "start.id ${sum[ours]} ours" \
    "writing none" "boot reason cell 0x00" "misc empty" "b boot_b: active 1 priority 3 retry 7 successful 0 unbootable 0 (0x3f)"; do
    grep -qxF "$l" "$tmp/out" || fail "status lacks '$l': $(cat "$tmp/out")"
  done
}

images() {
  setup stock
  for c in "0|x|is not an ANDROID! v2 boot image" "40|\\x03|is not an ANDROID! v2 boot image" "8|\\0\\0\\0\\0|has no kernel" \
    "1632|\\0\\0\\0\\0|has no overlay" "$T|x|has no good signature block at $T" "$(( T + 123 ))|\\x02|has no good signature block at $T" \
    "$(( T + 18 ))|\\x20|has no good signature block at $T" "$(( L + 4032 ))|x|has no good signature block at $T" \
    "$(( L + 4052 ))|\\0\\0\\0\\0\\0\\xf6\\xf0\\0|has no good signature block at $T" \
    "$(( L + 4060 ))|\\0\\0\\0\\0\\0\\0\\x10\\x01|has no good signature block at $T"; do
    IFS='|' read -r at bytes why <<< "$c"
    bad "$at" "$bytes"
    refused "image with byte $at changed" "$why" write "$tmp/bad.img" "${sum[bad]}"
  done
  for c in "$(( L + 4039 ))|\\x02|no signature block" "$(( T + 7 ))|\\x02|version" "$(( T + 11 ))|\\x03|version" "$(( T + 175 ))|x|release string" \
    "$(( T + 19 ))|\\x41|sizes in 64s" "$(( T + 27 ))|\\x81|sizes in 64s" "$(( T + 31 ))|\\x07|algorithm" "$(( T + 47 ))|\\x40|hash size" "$(( T + 839 ))|\\x04|descriptor tag" "$(( T + 839 ))|\\x03|descriptor tag" \
    "$(( T + 839 ))|\\x01|descriptor tag" "$(( T + 103 ))|\\x01|descriptor place" "$(( T + 964 ))|\\x52|name" "$(( T + 891 ))|\\x07|name" "$(( T + 38 ))|\\x7f|hash" "$(( T + 54 ))|\\x7f|signature" \
    "$(( T + 70 ))|\\x7f|key" "$(( T + 86 ))|\\x7f|key data" "$(( T + 110 ))|\\x7f|descriptors" "$(( T + 847 ))|\\xc4|descriptor size" \
    "$(( T + 846 ))|\\x7f|descriptor size" "$(( T + 847 ))|\\x08|hash descriptor" "$(( T + 894 ))|\\x7f|hash descriptor"; do
    IFS='|' read -r at bytes why <<< "$c"
    bad "$at" "$bytes"
    [[ $("$bin/abl" "$tmp/bad.img") == "bad kernel $why" ]] || fail "reader over byte $at: $("$bin/abl" "$tmp/bad.img"), not $why"
    refused "image with byte $at changed" "has no good signature block at $T" write "$tmp/bad.img" "${sum[bad]}"
  done
}

asks() {
  asking
  for c in "00 02" "01 03" "04 02" "05 03" "0a 02"; do
    read -r before after <<< "$c"
    setcell "$before"
    (. "$MICROOS_SDAM_LIB"; sdam_find && sdam_put start) || fail "sdam_put start at $before"
    [[ $(cell) == "$after" ]] || fail "sdam_put start at $before: $(cell), not $after"
  done
  setcell 05
  ! (. "$MICROOS_SDAM_LIB"; sdam_find && sdam_put begin) || fail "sdam_put takes an unknown word"
  [[ $(cell) == 05 ]] || fail "sdam_put with an unknown word: $(cell)"

  for c in "00 02" "01 03"; do
    read -r before after <<< "$c"
    asking
    setcell "$before"
    echo "an old sentence" > "$MICROOS_RUNDIR/unixnu-start"
    run ask
    [[ $r == 0 && $(cell) == "$after" && $(cat "$FAKE_STATE/reboots") == "$after" ]] || fail "ask at $before: exit $r, cell $(cell): $(cat "$tmp/out")"
    [[ ! -e $MICROOS_RUNDIR/unixnu-start && -z $(events) ]] || fail "ask at $before: a sentence or a write"
    [[ $(cat "$FAKE_STATE/lock") == held ]] || fail "ask at $before: update.lock is $(cat "$FAKE_STATE/lock") at the restart"
    [[ $(cat "$FAKE_STATE/keys") == write ]] || fail "ask at $before: network keys: $(cat "$FAKE_STATE/keys")"
    run clear
    [[ $r == 0 && $(cell) == "$after" ]] || fail "clear while stopping: exit $r, cell $(cell)"
  done
  asking
  setcell 00
  FAKE_KEYS_FAIL=1 run ask
  [[ $r == 0 && $(cell) == 02 && $(cat "$tmp/out") == *"the network keys for macOS were not written"* ]] ||
    fail "ask with keys that fail: exit $r, cell $(cell): $(cat "$tmp/out")"

  asking
  exec 7> "$MICROOS_RUNDIR/update.lock"
  flock 7
  missed "update.lock" "A MicroOS update is running." "update.lock is busy"
  exec 6> "$MICROOS_RUNDIR/unixnu-restore.lock"
  missed "an update after a restore" "A MicroOS update is running." "update.lock is busy"
  flock 6
  missed "a restore that checks its copy" "The macOS data is being restored." "$MICROOS_RUNDIR/unixnu-restore.lock is busy"
  echo "store restore" > "$MICROOS_STATEDIR/unixnu-restore"
  missed "a restore at work" "The macOS data is being restored." "$MICROOS_RUNDIR/unixnu-restore.lock is busy"
  exec 6>&-
  missed "an update after a cut restore" "The macOS data is not fully restored." "$MICROOS_STATEDIR/unixnu-restore is there"
  exec 7>&-
  missed "a cut restore" "The macOS data is not fully restored." "$MICROOS_STATEDIR/unixnu-restore is there"
  rm "$MICROOS_STATEDIR/unixnu-restore"
  echo bbbb.1 > "$MICROOS_RUNDIR/boot-confirmed"
  missed "another start confirmed" "MicroOS is still starting." "aaaa.0 is not confirmed"
  rm "$MICROOS_RUNDIR/boot-confirmed"
  missed "not confirmed" "MicroOS is still starting." "aaaa.0 is not confirmed"
  asking
  poke "$MICROOS_BOOT_B" 64 'root=PARTLABEL=microos microos.id=ba9876543210'
  missed "boot_b holds an update" "Restart MicroOS once first." "running image 0123456789ab"
  asking
  for l in "active 0 priority 3 retry 7 successful 0 unbootable 0 (0x3b)" "active 1 priority 3 retry 6 successful 0 unbootable 0 (0x37)" \
    "active 1 priority 3 retry 7 successful 0 unbootable 1 (0xbf)"; do
    FAKE_SLOT_B=$l missed "slot b $l" "Not ready. Restart MicroOS and try again." "$l"
  done
  FAKE_GPT="gpt: the backup differs" missed "gpt" "Not ready. Restart MicroOS and try again." "gpt: the backup differs"
  FAKE_SLOT_FAIL=1 missed "slot status" "macOS could not be started." "microos-slot status failed"
  echo "${sum[ours]}" > "$state/writing"
  missed "a note" "The macOS setup is not finished." "$state/writing is there"
  asking
  rm "$state/start.id"
  missed "no start.id" "macOS is not set up." "no $state/start.id"
  asking
  cp "$tmp/pvstock.img" "$pv"
  missed "pvmfw_b on" "The macOS setup is not finished." "pvmfw_b holds an image"
  asking
  cp "$tmp/stock.img" "$rec"
  missed "stock in recovery_b" "The macOS setup is damaged." "is not an ANDROID! v2 boot image"
  cp "$tmp/ours.img" "$rec"
  poke "$rec" "$T" x
  missed "a bad signature block" "The macOS setup is damaged." "has no good signature block at $T"
  cp "$tmp/long.img" "$rec"
  missed "another image in recovery_b" "The macOS setup is damaged." "$rec is not the image of start.id"
  asking
  poke "$MICROOS_MISC" 0 boot-recovery
  missed "misc asks for a start" "Another restart is already requested." "misc holds one"
  asking
  poke "$MICROOS_MISC" 64 'recovery\n--wipe_data\n'
  missed "misc asks for a wipe" "Another restart is already requested." "misc holds one"
  asking
  truncate -s 100 "$MICROOS_MISC"
  missed "misc too short" "macOS could not be started." "$MICROOS_MISC has 100 of 832 bytes"
  asking
  echo 29 > "$MICROOS_POWER/battery/capacity"
  missed "battery" "Charge the battery to 30% first." "battery 29"
  rm "$MICROOS_POWER/battery/type"
  missed "no battery" "macOS could not be started." "no battery under $MICROOS_POWER"
  for v in 02 04 05; do
    asking
    setcell "$v"
    missed "boot reason $v" "Another restart is already requested." "boot reason $(( 0x$v & 254 )) in spmi_sdam1"
  done
  asking
  FAKE_PARTLABEL=recovery_a missed "partlabel" "macOS could not be started." "has partlabel 'recovery_a', not recovery_b"
  rm "$MICROOS_NVMEM_ROOT/spmi_sdam1/of_node"
  missed "no cell" "macOS could not be started." "no SDAM nvram@7100"
}

restarts() {
  for c in "00 02" "01 03"; do
    read -r before asked <<< "$c"
    asking
    setcell "$before"
    FAKE_REFUSE=1 run ask
    [[ $r == 1 && $(cell) == "$before" && $(cat "$FAKE_STATE/reboots") == "$asked" ]] || fail "refused restart at $before: exit $r, cell $(cell)"
    [[ $(cat "$MICROOS_RUNDIR/unixnu-start") == "The restart was refused." ]] || fail "refused restart: $(cat "$tmp/out")"
    [[ $(cat "$FAKE_STATE/keys") == $'write\nclear' ]] || fail "refused restart: network keys: $(cat "$FAKE_STATE/keys")"
    FAKE_HANG=1 run ask
    [[ $r == 1 && $(cell) == "$before" ]] || fail "no shutdown at $before: exit $r, cell $(cell)"
    [[ $(cat "$MICROOS_RUNDIR/unixnu-start") == "The restart did not begin." ]] || fail "no shutdown: $(cat "$tmp/out")"
    [[ $(cat "$FAKE_STATE/keys") == $'write\nclear\nwrite\nclear' ]] || fail "no shutdown: network keys: $(cat "$FAKE_STATE/keys")"
    for s in TERM KILL; do
      rm -f "$FAKE_STATE/reboots"
      ran
      FAKE_HANG=1 MICROOS_STOP_WAIT=30 "${as[@]}" "$tool" ask > "$tmp/out" 2>&1 &
      p=$!
      for _ in $(seq 1 300); do
        [[ ! -s $FAKE_STATE/reboots ]] || break
        sleep 0.1
      done
      [[ $(cell) == "$asked" ]] || fail "$s at $before: cell $(cell) before it: $(cat "$tmp/out")"
      kill -"$s" "$p"
      wait "$p" 2> /dev/null || true
      if [[ $s == KILL ]]; then
        [[ $(cell) == "$asked" ]] || fail "KILL at $before: cell $(cell)"
        run clear
        [[ $r == 0 ]] || fail "clear after a KILL: exit $r: $(cat "$tmp/out")"
      fi
      [[ $(cell) == "$before" ]] || fail "$s at $before: cell $(cell) after it"
      [[ $s == KILL || $(tail -n 1 "$FAKE_STATE/keys") == clear ]] || fail "$s at $before: the network keys stay"
    done
  done
  for c in "00 02" "01 03"; do
    read -r before asked <<< "$c"
    asking
    setcell "$before"
    ran
    FAKE_HANG=1 MICROOS_STOP_WAIT=30 "${as[@]}" "$tool" ask > "$tmp/out" 2>&1 &
    p=$!
    for _ in $(seq 1 300); do
      [[ ! -s $FAKE_STATE/reboots ]] || break
      sleep 0.1
    done
    sleep 0.2
    kill -TERM "$p"
    : > "$FAKE_STATE/stopping"
    r=0
    wait "$p" || r=$?
    [[ $r == 1 && $(cell) == "$asked" ]] || fail "TERM of a shutdown at $before: exit $r, cell $(cell): $(cat "$tmp/out")"
    [[ $(cat "$FAKE_STATE/keys") == write ]] || fail "TERM of a shutdown at $before: network keys: $(cat "$FAKE_STATE/keys")"
    run clear
    [[ $r == 0 && $(cell) == "$asked" ]] || fail "clear in a shutdown at $before: exit $r, cell $(cell)"
  done

  asking
  setcell 02
  exec 7> "$MICROOS_RUNDIR/update.lock"
  flock 7
  run clear
  [[ $r == 0 && $(cell) == 00 && $(cat "$tmp/out") == *"update.lock is busy, clearing the boot reason all the same"* ]] \
    || fail "clear with a busy lock: exit $r, cell $(cell): $(cat "$tmp/out")"
  setcell 02
  touch "$FAKE_STATE/stopping"
  run clear
  [[ $r == 0 && $(cell) == 02 ]] || fail "clear with a busy lock in a shutdown: exit $r, cell $(cell)"
  exec 7>&-

  asking
  setcell 01
  FAKE_STUCK=1 run ask
  [[ $r == 1 && $(cell) == 01 && ! -e $FAKE_STATE/reboots && $(cat "$MICROOS_RUNDIR/unixnu-start") == "macOS could not be started." ]] \
    || fail "a byte that does not set: exit $r, cell $(cell): $(cat "$tmp/out")"
  asking
  setcell 01
  FAKE_REFUSE=1 FAKE_STUCK=2 run ask
  [[ $r == 1 && $(cell) == 03 && $(cat "$MICROOS_RUNDIR/unixnu-start") == "The next restart may start macOS." ]] \
    || fail "a byte that does not clear: exit $r, cell $(cell): $(cat "$tmp/out")"
  rm "$FAKE_STATE/cellwrites" "$MICROOS_RUNDIR/unixnu-start"
  FAKE_STUCK=1 run clear
  [[ $r == 1 && $(cell) == 03 && $(cat "$MICROOS_RUNDIR/unixnu-start") == "The next restart may start macOS." ]] \
    || fail "clear of a byte that does not clear: exit $r, cell $(cell): $(cat "$tmp/out")"
  run clear
  [[ $r == 0 && $(cell) == 01 && ! -e $MICROOS_RUNDIR/unixnu-start ]] || fail "clear at the second try: exit $r, cell $(cell): $(cat "$tmp/out")"
  for v in 00 01 04 05 0a; do
    setcell "$v"
    run clear
    [[ $r == 0 && $(cell) == "$v" ]] || fail "clear at $v: exit $r, cell $(cell)"
  done
}

unit=$tree/usr/lib/systemd/system/microos-unixnu-start.service
for l in Type=oneshot CollectMode=inactive-or-failed "ExecStart=/usr/libexec/microos/microos-unixnu-start ask" "ExecStopPost=/usr/libexec/microos/microos-unixnu-start clear"; do
  grep -qxF "$l" "$unit" || fail "${unit##*/} lacks $l"
done
! grep -q '^\[Install\]' "$unit" || fail "${unit##*/} can be enabled"

groups=("cuts ours long 8 stock" "cuts ours stock 6 long" "cuts long short 8 -" "cuts stock ours 6 -" restarts images asks lost spoils fails bodies pvmfw refusals)
for i in "${!groups[@]}"; do
  (( i < 4 )) || wait -n || true
  (
    rc=0
    SECONDS=0
    enter "$base/$i"
    ${groups[i]}
    echo "unixnu-start: ${groups[i]}: $(wc -l < "$tmp/runs") runs of the tool in $SECONDS s"
    rm -rf "${tmp:?}"
    echo "$rc" > "$base/rc.$i"
  ) > "$base/log.$i" 2>&1 &
done
wait
for i in "${!groups[@]}"; do
  cat "$base/log.$i"
  [[ $(cat "$base/rc.$i" 2> /dev/null) == 0 ]] || fail "group ${groups[i]}"
done
for i in stock ours long short pvstock pvoff; do
  [[ $(sha "$base/$i.img") == "${sum[$i]}" ]] || fail "a case wrote into $i.img"
done

if (( rc == 0 )); then
  echo "unixnu-start: ok"
fi
exit "$rc"
