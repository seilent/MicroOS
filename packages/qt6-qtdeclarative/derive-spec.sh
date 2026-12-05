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

release='^(Release:[[:space:]]+[0-9]+%\{\?dist\})$'
name='^(Name:[[:space:]]+)qt6-%\{qt_module\}$'
for re in "$release" "$name"; do
  n=$(grep -cE "$re" "$spec" || true)
  [[ $n == 1 ]] || die "$n lines of $fedora match $re, expected 1"
done
sed -i -E -e "s/$release/\\1.microos/" -e "s/$name/\\1qt6-qtdeclarative/" "$spec"

cp "$spec" "$out"
