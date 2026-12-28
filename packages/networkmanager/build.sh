#!/usr/bin/env bash
set -euo pipefail

out=${1:?usage: build.sh <outdir>}
src=$(cd "$(dirname "$0")" && pwd)
. "$src/SOURCE.env"

die() { echo "build.sh: $*" >&2; exit 1; }

top=$(mktemp -d)
trap 'rm -rf "${top:?}"' EXIT
mkdir -p "$top/SOURCES"

srpm=$top/NetworkManager-$NETWORKMANAGER_EVR.src.rpm
curl -fsSL --retry 3 -o "$srpm" \
  "$KOJI_URL/NetworkManager/${NETWORKMANAGER_EVR%%-*}/${NETWORKMANAGER_EVR#*-}/data/signed/$KOJI_KEY/src/${srpm##*/}"
echo "$NETWORKMANAGER_SRPM_SHA256  $srpm" | sha256sum -c -
(cd "$top/SOURCES" && rpm2cpio "$srpm" | cpio -idm --quiet)
fedora=$top/SOURCES/NetworkManager.spec
spec=$top/NetworkManager.spec

[[ $(grep -cE '^Release: [0-9]+%\{\?dist\}$' "$fedora") == 1 ]] || die "the spec has no single Release line to mark"
[[ $(grep -c '^\s-Dtests=yes \\$' "$fedora") == 1 ]] || die "the spec has no single -Dtests=yes line to turn off"
last=$(awk -F: '/^Patch[0-9]+:/ { n = NR } END { print n + 0 }' "$fedora")
((last)) || die "the spec has no Patch line"
{
  echo '%global debug_package %{nil}'
  head -n "$last" "$fedora" | sed -E 's/^(Release: [0-9]+%\{\?dist\})$/\1.microos\nVendor: MicroOS/'
  for p in "$src"/patches/*.patch; do
    f=${p##*/}
    cp "$p" "$top/SOURCES/"
    echo "Patch$((10#${f%%-*})): $f"
  done
  tail -n +"$((last + 1))" "$fedora" | sed -E 's/^(\s-Dtests=)yes /\1no /'
} > "$spec"
rm "$fedora"
cmp "$spec" "$src/NetworkManager.spec" || die "the spec derived from the $NETWORKMANAGER_EVR SRPM differs from NetworkManager.spec"

rpmbuild -ba --define "_topdir $top" "$spec"

for n in NetworkManager NetworkManager-libnm NetworkManager-wifi NetworkManager-tui NetworkManager-cloud-setup; do
  f=$(find "$top/RPMS" -name "$n-$NETWORKMANAGER_EVR.microos.*.rpm")
  [[ -n $f ]] || die "no $n RPM"
  cp "$f" "$out/"
done
cp "$top"/SRPMS/*.src.rpm "$src/SOURCE.env" "$out/"
