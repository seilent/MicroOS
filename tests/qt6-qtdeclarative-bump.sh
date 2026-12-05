#!/usr/bin/env bash
set -euo pipefail

src=$(cd "$(dirname "$0")/../packages/qt6-qtdeclarative" && pwd)
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
. "$src/SOURCE.env"

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
dnf -q download --destdir "$tmp/signed" cpio > /dev/null
signed=("$tmp"/signed/cpio-*.rpm)
[[ -f ${signed[0]} ]] || { echo "FAIL: no Fedora 44 signed cpio RPM downloaded" >&2; exit 1; }

koji=$tmp/koji
dir=$koji/qt6-qtdeclarative/${QTDECLARATIVE_EVR%%-*}/${QTDECLARATIVE_EVR#*-}/data/signed/$KOJI_KEY
mkdir -p "$dir/src" "$dir/aarch64"
cp "${signed[0]}" "$dir/src/qt6-qtdeclarative-$QTDECLARATIVE_EVR.src.rpm"
short=
while read -r name _; do
  [[ -n $name ]] || continue
  cp "${signed[0]}" "$dir/aarch64/$name-$QTDECLARATIVE_EVR.aarch64.rpm"
  short=$name-$QTDECLARATIVE_EVR.aarch64.rpm
done <<<"$QTDECLARATIVE_RPMS"
truncate -s 4096 "$dir/aarch64/${short:?}"

state() { (cd "$tmp/pkg" && ls -A && sha256sum SOURCE.env qt6-qtdeclarative.spec); }

bump() {
  rm -rf "${tmp:?}/pkg"
  cp -a "$src" "$tmp/pkg"
  sed -i "s|^KOJI_URL=.*|KOJI_URL=$1|" "$tmp/pkg/SOURCE.env"
  before=$(state)
  if BUMP_IN_FEDORA=1 "$tmp/pkg/bump.sh" "$QTDECLARATIVE_EVR" > "$tmp/out" 2>&1; then
    fail "bump.sh with $2 exited 0"
  fi
  if ! grep -qF "$3" "$tmp/out"; then
    fail "bump.sh with $2 did not stop at $3"
    cat "$tmp/out" >&2
  fi
  if [[ $(state) != "$before" ]]; then fail "bump.sh with $2 changed SOURCE.env, the spec or the package dir"; fi
}

bump https://koji.invalid/packages "KOJI_URL https://koji.invalid/packages" koji.invalid
bump "file://$koji" "$short cut short at KOJI_URL" "$short is not signed"

want=${QTDECLARATIVE_EVR%.*}.microos
lines=$(( $(wc -l < "$src/changelog") + 1 ))
awk -v n="$lines" 'skip { skip--; next } { print } /^%changelog$/ { skip = n }' "$src/qt6-qtdeclarative.spec" \
  | sed -E -e 's/^(Release:[[:space:]]+[0-9]+%\{\?dist\})\.microos$/\1/' \
    -e 's/^(Name:[[:space:]]+)qt6-qtdeclarative$/\1qt6-%{qt_module}/' > "$tmp/unsed.spec"
patch -R -s --fuzz=0 -o "$tmp/fedora.spec" "$tmp/unsed.spec" "$src/spec.patch"
awk 'top || !seen || !/^\* / { print; if (/^%changelog$/) seen = 1; next }
  { sub(/^\* [A-Za-z]+ [A-Za-z]+ [0-9]+ [0-9]+ /, "* Fri Jan 15 2027 "); print; top = 1 }' \
  "$tmp/fedora.spec" > "$tmp/older.spec"

derive() {
  rm -rf "${tmp:?}/derive" "${tmp:?}/derived.spec"
  cp -a "$src" "$tmp/derive"
  fedora=$tmp/fedora.spec
  case $1 in
    other) sed -i "1s/ - $want\$/ - 0-0.microos/" "$tmp/derive/changelog" ;;
    none) rm "${tmp:?}/derive/changelog" ;;
    two) cat "$src/changelog" >> "$tmp/derive/changelog" ;;
    older) fedora=$tmp/older.spec ;;
  esac
  "$tmp/derive/derive-spec.sh" "$fedora" "$tmp/derived.spec" > "$tmp/out" 2>&1
}

if ! derive same || [[ $(sha256sum < "$tmp/derived.spec") != "$(sha256sum < "$src/qt6-qtdeclarative.spec")" ]]; then
  fail "derive-spec.sh on the rebuilt Fedora spec does not give qt6-qtdeclarative.spec"
  cat "$tmp/out" >&2
fi
for c in "other|has no entry for $want at its top" "none|has no entry for $want at its top" \
  "two|holds 2 entries, expected 1" "older|before Fedora's top entry of 2027-01-15"; do
  k=${c%%|*} stop=${c#*|}
  if derive "$k"; then fail "derive-spec.sh with changelog case $k exited 0"; fi
  if ! grep -qF "$stop" "$tmp/out"; then
    fail "derive-spec.sh with changelog case $k did not stop at $stop"
    cat "$tmp/out" >&2
  fi
  if [[ -e $tmp/derived.spec ]]; then fail "derive-spec.sh with changelog case $k wrote a spec"; fi
done

exit "$rc"
