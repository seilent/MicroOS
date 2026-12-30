#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tree=${MICROOS_TREE:-$here/../system_files}
tool=$tree/usr/libexec/microos/microos-unixnu-keys
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
tmp=$(realpath "$tmp")
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }

F=3613096
N=393216
K=$(( N - 262144 ))
node=$tmp/userdata.img
saved=$tmp/saved
export FAKE_NODE=$node FAKE_FIRST=$F FAKE_LAST=$(( F + N - 1 )) MICROOS_UNIXNU_TEST=1
export MICROOS_UNIXNU_USERDATA=$here/unixnu-log/bin/microos-unixnu-userdata
export MICROOS_UNIXNU_NETWORKS=$tmp/networks MICROOS_UNIXNU_SAVED=$saved

fresh() {
  rm -f "${node:?}"
  truncate -s $(( N * 4096 )) "$node"
  printf SHNGROOT | dd of="$node" conv=notrunc status=none
  printf before | dd of="$node" bs=4096 seek=$(( K - 1 )) conv=notrunc status=none
  printf after | dd of="$node" bs=4096 seek=$(( K + 256 )) conv=notrunc status=none
}
sum() { dd if="$node" bs=4096 skip=$(( K - 1 )) count=258 status=none | sha256sum | cut -d' ' -f1; }
block() { dd if="$node" bs=4096 skip=$(( K + $1 )) count=1 status=none; }
blank() { [[ -z $(block "$1" | tr -d '\0') ]]; }
run() { r=0; "$tool" "$@" > "$tmp/out" 2>&1 || r=$?; }
said() { [[ $(cat "$tmp/out") == "$1" ]]; }
holds() {
  python3 - "$node" "$K" "$@" << 'EOF'
import hashlib, struct, sys
node, first, slot, generation = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
with open(node, "rb") as f:
    f.seek((first + slot * 128) * 4096)
    b = f.read(4096)
want = [a.split("=", 1) for a in sys.argv[5:]]
assert b[:8] == b"MOSKEYS1", b[:8]
assert struct.unpack_from("<IIQII", b, 8) == (1, len(want), generation, 72 * len(want), 0), b[8:32]
assert hashlib.sha256(b[:32] + bytes(32) + b[64:]).digest() == b[32:64], "digest"
for i, (name, key) in enumerate(want):
    n, kind, a, z, padded, k = struct.unpack_from("<BBHI32s32s", b, 64 + 72 * i)
    name = bytes.fromhex(name)
    assert (n, kind, a, z) == (len(name), 1, 0, 0) and padded == name.ljust(32, b"\0"), name
    assert k.hex() == key, (name, k.hex())
assert not any(b[64 + 72 * len(want):]), "bytes after the entries"
EOF
}
connection() {
  local file=$1
  shift
  printf '%s\n' "$@" > "$saved/$file.nmconnection"
}

ieee=f42c6fc52df0ebef9ebb4b90b38a5f902e83fe1b135a70e23aed762e9710a12e
zoo=$(python3 -c 'import hashlib; print(hashlib.pbkdf2_hmac("sha1", b" two  words\\", b"a;b", 4096, 32).hex())')
hex=$(printf '0123456789abcdef%.0s' 1 2 3 4)
mkdir "$saved"
connection one '[connection]' 'id=one' 'type=wifi' '' '[wifi]' 'mode=infrastructure' 'ssid=IEEE' '' '[wifi-security]' 'key-mgmt=wpa-psk' 'psk=password'
connection two '# a comment' '[wifi]' 'ssid=a\\;b' '[wifi-security]' 'key-mgmt=wpa-psk' 'psk=\stwo  words\\'
connection three '[wifi]' 'ssid=230;150;135;0;' '[wifi-security]' 'key-mgmt=wpa-psk' "psk=$hex"
connection four '[wifi]' 'ssid=modern' '[wifi-security]' 'key-mgmt=sae' 'psk=longenough'
connection five '[wifi]' 'ssid=asked' '[wifi-security]' 'key-mgmt=wpa-psk' 'psk-flags=1'
connection six '[wifi]' 'ssid=open'
connection seven '[wifi]' 'ssid=short' '[wifi-security]' 'key-mgmt=wpa-psk' 'psk=seven77'
connection eight '[wifi]' 'mode=ap' 'ssid=ours' '[wifi-security]' 'key-mgmt=wpa-psk' 'psk=password'
connection nine '[connection]' 'type=ethernet'
printf '[wifi]\nssid=\xff\xfe\n' > "$saved/ten.nmconnection"
connection twelve '[wifi]' 'ssid= edges ' '[wifi-security]' 'key-mgmt=wpa-psk' "psk=$hex"
connection thirteen '[wifi]' 'ssid=\sedges ' '[wifi-security]' 'key-mgmt=wpa-psk' "psk=$hex"
connection eleven '[802-11-wireless]' 'ssid=old form' '[802-11-wireless-security]' 'key-mgmt=wpa-psk' "psk=$hex"
printf 'password\n' > "$saved/not-a-connection"

fresh
start=$(sum)
run write
[[ $r == 0 && $(sum) == "$start" ]] && said "microos-unixnu-keys: no network for macOS, nothing written" || fail "no list: exit $r: $(cat "$tmp/out")"
: > "$tmp/networks"
run write
[[ $r == 0 && $(sum) == "$start" ]] && said "microos-unixnu-keys: no network for macOS, nothing written" || fail "empty list: exit $r: $(cat "$tmp/out")"
printf '\n\n' > "$tmp/networks"
run write
[[ $r == 0 && $(sum) == "$start" ]] || fail "list of empty lines: exit $r: $(cat "$tmp/out")"
run status
[[ $r == 0 && $(sum) == "$start" ]] && said "slot 0 empty"$'\n'"slot 1 empty" || fail "status of an empty range: $(cat "$tmp/out")"
run clear
[[ $r == 0 && $(sum) == "$start" ]] && said "microos-unixnu-keys: no keys to clear" || fail "clear of an empty range: $(cat "$tmp/out")"

printf 'IEEE\n' > "$tmp/networks"
run write
[[ $r == 0 ]] && said "microos-unixnu-keys: networks for macOS: 1, written" || fail "first write: exit $r: $(cat "$tmp/out")"
holds 0 1 "49454545=$ieee" && blank 128 || fail "first write: the range"
one=$(sum)
run write
[[ $r == 0 && $(sum) == "$one" ]] && said "microos-unixnu-keys: networks for macOS: 1, unchanged" || fail "second write: exit $r: $(cat "$tmp/out")"

printf 'IEEE\na;b\n\xe6\x96\x87\x00\nold form\n' > "$tmp/networks"
run write
[[ $r == 0 ]] && said "microos-unixnu-keys: networks for macOS: 4, written" || fail "four networks: exit $r: $(cat "$tmp/out")"
holds 1 2 "49454545=$ieee" "613b62=$zoo" "e6968700=$hex" "6f6c6420666f726d=$hex" && blank 0 || fail "four networks: the range"
printf 'a;b\n' > "$tmp/networks"
run write
holds 0 3 "613b62=$zoo" && blank 128 || fail "third generation: the range"
run status
said "slot 0 generation 3, 1 networks"$'\n'"slot 1 empty" || fail "status: $(cat "$tmp/out")"

printf 'IEEE\nmodern\nasked\nopen\nshort\nours\nnowhere\n' > "$tmp/networks"
ln -s nothing "$saved/hidden away.nmconnection"
run write
rm "${saved:?}/hidden away.nmconnection"
[[ $r == 0 && $(grep -c 'left out$' "$tmp/out") == 6 ]] || fail "networks left out: exit $r: $(cat "$tmp/out")"
grep -q '^microos-unixnu-keys: line 2 of the list needs WPA3' "$tmp/out" && grep -q '^microos-unixnu-keys: line 7 of the list is no saved network' "$tmp/out" ||
  fail "networks left out, the reasons: $(cat "$tmp/out")"
[[ $(grep -c '^microos-unixnu-keys: a saved network cannot be read, left out: ' "$tmp/out") == 1 ]] || fail "a file that cannot be opened: $(cat "$tmp/out")"
! grep -qE 'IEEE|modern|asked|nowhere|longenough|seven77|hidden away' "$tmp/out" || fail "a name or a password is printed: $(cat "$tmp/out")"
holds 1 4 "49454545=$ieee" || fail "networks left out: the range"

printf 'a;b\n' > "$tmp/networks"
MICROOS_UNIXNU_FAIL=torn run write
[[ $r == 1 && $(cat "$tmp/out") == *"did not read back" ]] || fail "torn write: exit $r: $(cat "$tmp/out")"
holds 1 4 "49454545=$ieee" || fail "torn write: the older generation is lost"
run status
said "slot 0 not valid"$'\n'"slot 1 generation 4, 1 networks" || fail "torn write: status: $(cat "$tmp/out")"
MICROOS_UNIXNU_FAIL=kill run write
[[ $r == 9 ]] || fail "killed write: exit $r: $(cat "$tmp/out")"
holds 0 5 "613b62=$zoo" && holds 1 4 "49454545=$ieee" || fail "killed write: the range"
run write
[[ $r == 0 ]] && said "microos-unixnu-keys: networks for macOS: 1, unchanged" && holds 0 5 "613b62=$zoo" && blank 128 || fail "write after a kill: $(cat "$tmp/out")"
printf x | dd of="$node" bs=1 seek=$(( K * 4096 + 100 )) conv=notrunc status=none
run write
[[ $r == 0 ]] && holds 0 1 "613b62=$zoo" && blank 128 || fail "write over a damaged block: exit $r: $(cat "$tmp/out")"

: > "$tmp/networks"
run write
[[ $r == 0 && $(sum) == "$start" ]] && said "microos-unixnu-keys: no network for macOS, the keys of before are gone" || fail "list emptied: exit $r: $(cat "$tmp/out")"
printf 'IEEE\n' > "$tmp/networks"
run write
run clear
[[ $r == 0 && $(sum) == "$start" ]] && said "microos-unixnu-keys: the keys are gone" || fail "clear: exit $r: $(cat "$tmp/out")"

refused() {
  local name=$1 why=$2
  shift 2
  run "$@"
  [[ $r == 1 && $(cat "$tmp/out") == *"$why"* && $(sum) == "$start" ]] || fail "$name: exit $r: $(cat "$tmp/out")"
}
printf 'IEEE\n' > "$tmp/networks"
FAKE_USERDATA_FAIL=1 refused "userdata refused" "status: exit 1" write
FAKE_LAST=$(( F + 262144 )) refused "a small partition" "too few for the key range" write
printf 'SHNGROOX' | dd of="$node" conv=notrunc status=none
refused "a userdata without macOS" "holds no macOS, nothing written" write
run clear
[[ $r == 0 && $(sum) == "$start" ]] && said "microos-unixnu-keys: no keys to clear" || fail "clear without macOS: exit $r: $(cat "$tmp/out")"
printf SHNGROOT | dd of="$node" conv=notrunc status=none
exec 7< "$node"
flock 7
refused "another writer" "another microos-unixnu-keys is running" write
exec 7<&-
run
[[ $r == 2 ]] || fail "usage: exit $r"
run write now
[[ $r == 2 ]] || fail "usage with two words: exit $r"

printf 'IEEE\n' > "$tmp/networks"
run write
one=$(sum)
printf 'SHNGROOX' | dd of="$node" conv=notrunc status=none
printf 'a;b\n' > "$tmp/networks"
run write
[[ $r == 1 && $(cat "$tmp/out") == *"holds no macOS, nothing written" && $(sum) == "$one" ]] || fail "write with keys and no macOS: exit $r: $(cat "$tmp/out")"
run clear
[[ $r == 0 && $(sum) == "$start" ]] && said "microos-unixnu-keys: the keys are gone" || fail "clear with keys and no macOS: exit $r: $(cat "$tmp/out")"

fresh
for at in 0 128; do
  printf foreign | dd of="$node" bs=4096 seek=$(( K + at )) conv=notrunc status=none
done
foreign=$(sum)
for verb in clear write; do
  : > "$tmp/networks"
  run "$verb"
  [[ $r == 0 && $(sum) == "$foreign" ]] || fail "$verb over foreign bytes: exit $r: $(cat "$tmp/out")"
done
printf 'IEEE\n' > "$tmp/networks"
run write
[[ $r == 0 && $(block 128 | tr -d '\0') == foreign ]] && holds 0 1 "49454545=$ieee" || fail "write beside foreign bytes: exit $r: $(cat "$tmp/out")"

lines() {
  local name=$1 out=$2
  shift 2
  fresh
  run write
  [[ $r == 0 && $(cat "$tmp/out") == "$out" ]] || fail "$name: exit $r: $(cat "$tmp/out")"
  (( $# == 0 )) || holds 0 1 "$@" || fail "$name: the range"
}
written="microos-unixnu-keys: networks for macOS: 1, written"
printf '%033d\nIEEE\nIEEE\n' 0 > "$tmp/networks"
lines "a long name and one twice" "microos-unixnu-keys: line 1 of the list has 33 bytes, a network name has 32 at most, left out
microos-unixnu-keys: line 3 of the list is there twice, left out
$written" "49454545=$ieee"
printf 'IEEE\r\n\r\na;b\n' > "$tmp/networks"
lines "carriage returns" "microos-unixnu-keys: line 1 of the list ends in a carriage return, left out
$written" "613b62=$zoo"
printf ' edges \n' > "$tmp/networks"
lines "spaces around a name" "$written" "20656467657320=$hex"
printf 'edges\n' > "$tmp/networks"
lines "a name without its spaces" "microos-unixnu-keys: line 1 of the list is no saved network, left out
microos-unixnu-keys: no network for macOS, nothing written"
for n in $(seq 1 17); do
  connection "many$n" '[wifi]' "ssid=many$n" '[wifi-security]' 'key-mgmt=wpa-psk' "psk=$hex"
done
many=()
for n in $(seq 1 16); do
  many+=("$(printf 'many%s' "$n" | od -An -tx1 | tr -d ' \n')=$hex")
done
{ seq 1 20; seq -f 'many%g' 1 17; } > "$tmp/networks"
fresh
run write
[[ $r == 0 && $(tail -n 1 "$tmp/out") == "microos-unixnu-keys: networks for macOS: 16, written" && $(grep -c 'is no saved network, left out$' "$tmp/out") == 20 ]] &&
  grep -qx 'microos-unixnu-keys: line 37 of the list comes after 16 networks, the most macOS takes, left out' "$tmp/out" &&
  holds 0 1 "${many[@]}" || fail "17 saved networks after 20 unsaved: exit $r: $(cat "$tmp/out")"

chmod 644 "$tmp/networks"
run write
[[ $r == 0 && $(stat -c %a "$tmp/networks") == 600 ]] || fail "the mode of the list: exit $r, $(stat -c %a "$tmp/networks")"
MICROOS_UNIXNU_SAVED=$tmp/networks run write
[[ $r == 1 && $(sum) == "$start" && $(cat "$tmp/out") == *"/networks cannot be read: Not a directory, the keys of before are gone" ]] || fail "saved networks that cannot be read: exit $r: $(cat "$tmp/out")"
printf 'IEEE\n' > "$tmp/networks"
run write

rm "${tmp:?}/networks"
mkdir "$tmp/networks"
run write
[[ $r == 1 && $(sum) == "$start" && $(cat "$tmp/out") == *"/networks cannot be read: "*", the keys of before are gone" ]] || fail "a list that cannot be read: exit $r: $(cat "$tmp/out")"
run write
[[ $r == 1 && $(sum) == "$start" && $(cat "$tmp/out") != *"are gone"* ]] || fail "a list that cannot be read, no keys: exit $r: $(cat "$tmp/out")"

if (( rc == 0 )); then
  echo "unixnu-keys: ok"
fi
exit "$rc"
