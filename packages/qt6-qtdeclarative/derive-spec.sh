#!/usr/bin/env bash
set -euo pipefail

usage="usage: derive-spec.sh <fedora spec> <out>"
fedora=${1:?$usage}
out=${2:?$usage}
src=$(cd "$(dirname "$0")" && pwd)

die() { echo "derive-spec.sh: $*" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
spec=$tmp/qt6-qtdeclarative.spec

if ! patch --forward --fuzz=0 -r "$tmp/spec.rej" -o "$spec" "$fedora" "$src/spec.patch" >&2; then
  [[ ! -f $tmp/spec.rej ]] || cat "$tmp/spec.rej" >&2
  die "spec.patch does not apply to $fedora"
fi

version='^Version:[[:space:]]+([^[:space:]]+)$'
release='^(Release:[[:space:]]+([0-9]+)%\{\?dist\})$'
name='^(Name:[[:space:]]+)qt6-%\{qt_module\}$'
changelog='^%changelog$'
for re in "$version" "$release" "$name" "$changelog"; do
  n=$(grep -cE "$re" "$spec" || true)
  [[ $n == 1 ]] || die "$n lines of $fedora match $re, expected 1"
done
evr=$(sed -n -E "s/$version/\\1/p" "$spec")-$(sed -n -E "s/$release/\\2/p" "$spec").microos
[[ -r $src/changelog && $(head -n 1 "$src/changelog") == "* "*" - $evr" ]] \
  || die "$src/changelog has no entry for $evr at its top"
n=$(grep -c '^\* ' "$src/changelog" || true)
[[ $n == 1 ]] || die "$src/changelog holds $n entries, expected 1"
top=$(sed -n '/^%changelog$/,${/^\* /{p;q}}' "$spec")
[[ -n $top ]] || die "$fedora has no entry after %changelog"
ours=$(date -d "$(head -n 1 "$src/changelog" | awk '{print $3, $4, $5}')" +%F)
theirs=$(date -d "$(awk '{print $3, $4, $5}' <<<"$top")" +%F)
[[ ! $ours < "$theirs" ]] || die "$src/changelog is dated $ours, before Fedora's top entry of $theirs"
{ cat "$src/changelog"; echo; } > "$tmp/changelog"
sed -i -E -e "s/$release/\\1.microos/" -e "s/$name/\\1qt6-qtdeclarative/" -e "/$changelog/r $tmp/changelog" "$spec"

cp "$spec" "$out"
