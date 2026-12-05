#!/usr/bin/env bash
set -euo pipefail

pkgs=$(cd "$(dirname "$0")/../packages" && pwd)
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
. "$pkgs/pipewire-aptx/SOURCE.env"

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
dnf -q download --destdir "$tmp/signed" cpio > /dev/null
signed=("$tmp"/signed/cpio-*.rpm)
[[ -f ${signed[0]} ]] || { echo "FAIL: no Fedora 44 signed cpio RPM downloaded" >&2; exit 1; }

koji=$tmp/koji
pwdir=$koji/pipewire/${PIPEWIRE_EVR%%-*}/${PIPEWIRE_EVR#*-}/data/signed/$KOJI_KEY
wpdir=$koji/wireplumber/${WIREPLUMBER_EVR%%-*}/${WIREPLUMBER_EVR#*-}/data/signed/$KOJI_KEY
mkdir -p "$pwdir/src" "$pwdir/aarch64" "$wpdir/aarch64"
cp "${signed[0]}" "$pwdir/src/pipewire-$PIPEWIRE_EVR.src.rpm"
while read -r name _; do
  [[ -n $name ]] || continue
  cp "${signed[0]}" "$pwdir/aarch64/$name-$PIPEWIRE_EVR.aarch64.rpm"
done <<<"$PIPEWIRE_RPMS"
missing=
while read -r name _; do
  [[ -n $name ]] || continue
  cp "${signed[0]}" "$wpdir/aarch64/$name-$WIREPLUMBER_EVR.aarch64.rpm"
  missing=$name-$WIREPLUMBER_EVR.aarch64.rpm
done <<<"$WIREPLUMBER_RPMS"
rm "${wpdir:?}/aarch64/${missing:?}"

state() { (cd "$tmp" && ls -A pkg eq && sha256sum pkg/SOURCE.env eq/SOURCE.env); }

bump() {
  rm -rf "${tmp:?}/pkg" "${tmp:?}/eq"
  cp -a "$pkgs/pipewire-aptx" "$tmp/pkg"
  cp -a "$pkgs/microos-eq" "$tmp/eq"
  sed -i "s|^KOJI_URL=.*|KOJI_URL=$1|" "$tmp/pkg/SOURCE.env"
  before=$(state)
  if BUMP_IN_FEDORA=1 BUMP_EQ_DIR="$tmp/eq" "$tmp/pkg/bump.sh" "$PIPEWIRE_EVR" "$WIREPLUMBER_EVR" > "$tmp/out" 2>&1; then
    fail "bump.sh with $2 exited 0"
  fi
  if ! grep -qF "$3" "$tmp/out"; then
    fail "bump.sh with $2 did not stop at $3"
    cat "$tmp/out" >&2
  fi
  if [[ $(state) != "$before" ]]; then fail "bump.sh with $2 changed a SOURCE.env or a package dir"; fi
}

bump https://koji.invalid/packages "KOJI_URL https://koji.invalid/packages" koji.invalid
bump "file://$koji" "$missing missing from KOJI_URL" "$missing"

exit "$rc"
