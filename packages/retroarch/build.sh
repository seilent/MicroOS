#!/usr/bin/env bash
set -euo pipefail

out=${1:?usage: build.sh <outdir>}
src=$(cd "$(dirname "$0")" && pwd)
. "$src/SOURCE.env"

die() { echo "build.sh: $*" >&2; exit 1; }

top=$(mktemp -d)
trap 'rm -rf "${top:?}"' EXIT
mkdir -p "$top/SOURCES"

srpm=$top/retroarch-$RETROARCH_EVR.src.rpm
curl -fsSL --retry 3 -o "$srpm" \
  "$KOJI_URL/retroarch/${RETROARCH_EVR%%-*}/${RETROARCH_EVR#*-}/data/signed/$KOJI_KEY/src/${srpm##*/}"
echo "$RETROARCH_SRPM_SHA256  $srpm" | sha256sum -c -
(cd "$top/SOURCES" && rpm2cpio "$srpm" | cpio -idm --quiet)
rm "$srpm"
fedora=$top/SOURCES/retroarch.spec
spec=$top/retroarch.spec

[[ $(grep -cE '^Release:\s+%autorelease$' "$fedora") == 1 ]] || die "the spec has no single Release line to mark"
[[ $(grep -cE '^Name:\s+%\{appname\}%\{\?p_suffix\}$' "$fedora") == 1 ]] || die "the spec has no single Name line to write out"
last=$(awk -F: '/^Patch[0-9]*:/ { n = NR } END { print n + 0 }' "$fedora")
((last)) || die "the spec has no Patch line"
{
  echo '%global debug_package %{nil}'
  head -n "$last" "$fedora" | sed -E -e 's/^(Name:\s+)%\{appname\}%\{\?p_suffix\}$/\1retroarch/' \
    -e 's/^(Release:\s+)%autorelease$/\1%{autorelease}.microos\nVendor:         MicroOS/'
  for p in "$src"/patches/*.patch; do
    f=${p##*/}
    cp "$p" "$top/SOURCES/"
    echo "Patch$((10#${f%%-*})):       $f"
  done
  tail -n +"$((last + 1))" "$fedora"
} > "$spec"
rm "$fedora"
cmp "$spec" "$src/retroarch.spec" || die "the spec derived from the $RETROARCH_EVR SRPM differs from retroarch.spec"

for c in x_ctx x_vk_ctx xegl_ctx; do
  awk -v f="+++ b/gfx/drivers_context/$c.c" '/^diff / { on = 0 } $0 == f { on = 1; next } on && /^[+].*FocusChangeMask/ { ok = 1 } END { exit !ok }' \
    "$src"/patches/0101-*.patch || die "0101 does not select FocusChangeMask in $c.c, its window would never have the focus"
done

rpmbuild -ba --define "_topdir $top" --define "_smp_ncpus_max 6" "$spec"

f=$(find "$top/RPMS" -name "retroarch-$RETROARCH_EVR.microos.*.rpm")
[[ -n $f ]] || die "no retroarch RPM"
cp "$f" "$top"/SRPMS/*.src.rpm "$src/SOURCE.env" "$out/"
