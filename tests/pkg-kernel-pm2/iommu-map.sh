#!/usr/bin/env bash
set -euo pipefail

src=${1:?usage: iommu-map.sh <kernel source dir> <dtb>}
dtb=${2:?usage: iommu-map.sh <kernel source dir> <dtb>}
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "iommu-map: $*" >&2; exit 1; }

dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT

func() { awk -v n="$2" '!on && index($0, n "(") && /^[a-z]/ { buf = $0; on = 1; if (/;$/) on = 0; else print; next } on { print } on && /^}/ { exit }' "$1"; }
{
  func "$src/drivers/of/base.c" of_check_bad_map
  func "$src/drivers/of/property.c" parse_iommu_maps
} > "$dir/iommu_map_gen.inc"
gcc -std=gnu11 -Wall -Werror -Wno-unused-function -I"$dir" -o "$dir/map" "$here/iommu-map/iommu-map.c" || die "the parser does not build"

expect() {
  local got
  got=$(printf '%s\n' "$2" | "$dir/map" $3)
  [[ $got == "$4" ]] || die "$1: suppliers '$got', expected '$4'"
}
expect "two cells" $'31 2\n100 -1' '0 31 1c00 0 1 100 31 1c01 0 1' '31:2 31:2'
expect "one cell for a two cell iommu" $'31 2\n100 -1\n1 -1' '0 31 1c00 1 100 31 1c01 1' '31:2 31:2'
expect "one cell" $'31 1\n100 -1' '0 31 1c00 1 100 31 1c01 1' '31:1 31:1'
expect "two iommus" $'31 2\n32 1\n100 -1' '0 31 1c00 0 1 100 32 1c01 1' '31:2 32:1'

nodes=$(dtc -q -I dtb -O dts "$dtb" | awk '
  /\{[[:space:]]*$/ { d++; ph[d] = ""; cells[d] = -1; next }
  /^[[:space:]]*\};[[:space:]]*$/ { if (ph[d] != "") print ph[d], cells[d]; d--; next }
  /^[[:space:]]*phandle = </ { gsub(/.*<0x|>.*/, ""); ph[d] = $0; next }
  /^[[:space:]]*#iommu-cells = </ { gsub(/.*<0x|>.*/, ""); cells[d] = $0 + 0 }')
n=0
for p in $(fdtget -l "$dtb" /soc@0); do
  m=$(fdtget -t x "$dtb" "/soc@0/$p" iommu-map 2> /dev/null) || continue
  got=$(printf '%s\n' "$nodes" | "$dir/map" $m)
  cells=$(wc -w <<< "$m")
  for s in $got; do
    cells=$((cells - 3 - ${s#*:}))
  done
  [[ $got != *:-1* && $cells == 0 ]] || die "$p: iommu-map '$m' read as '$got'"
  n=$((n + 1))
done
((n > 0)) || die "no iommu-map in $dtb"
echo "iommu-map: $n maps ok"
