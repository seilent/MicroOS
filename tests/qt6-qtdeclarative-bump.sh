#!/usr/bin/env bash
set -euo pipefail

src=$(cd "$(dirname "$0")/../packages/qt6-qtdeclarative" && pwd)
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
. "$src/SOURCE.env"

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
cp -a "$src" "$tmp/pkg"
sed -i 's|^KOJI_URL=.*|KOJI_URL=https://koji.invalid/packages|' "$tmp/pkg/SOURCE.env"
state() { (cd "$tmp/pkg" && ls -A && sha256sum SOURCE.env qt6-qtdeclarative.spec); }
before=$(state)

if BUMP_IN_FEDORA=1 "$tmp/pkg/bump.sh" "$QTDECLARATIVE_EVR" > "$tmp/out" 2>&1; then
  fail "bump.sh with KOJI_URL https://koji.invalid/packages exited 0"
fi
if ! grep -q 'koji\.invalid' "$tmp/out"; then
  fail "bump.sh stopped before it fetched from KOJI_URL"
  cat "$tmp/out" >&2
fi
if [[ $(state) != "$before" ]]; then fail "bump.sh with an unreachable KOJI_URL changed SOURCE.env, the spec or the package dir"; fi

exit "$rc"
