#!/usr/bin/env bash
set -euo pipefail

dir=${1:?usage: pkg-matugen.sh <rpmdir>}
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
. "$dir/SOURCE.env"
version=${MATUGEN_VERSION:?SOURCE.env has no MATUGEN_VERSION}

rpm=$(find "$dir" -maxdepth 1 -name "matugen-$version-*.rpm" ! -name '*.src.rpm')
if [[ -z $rpm || $(wc -l <<<"$rpm") -ne 1 ]]; then
  echo "FAIL: expected one matugen RPM in $dir" >&2
  exit 1
fi
if [[ -z $(find "$dir" -maxdepth 1 -name "matugen-$version-*.src.rpm") ]]; then fail "SRPM missing"; fi
if [[ -n $(find "$dir" -maxdepth 1 \( -name '*-debuginfo-*' -o -name '*-debugsource-*' \)) ]]; then fail "debug RPM present"; fi

if [[ $(rpm -qp --qf '%{RELEASE}' "$rpm") != *.microos ]]; then fail "release"; fi
if [[ $(rpm -qp --qf '%{VENDOR}' "$rpm") != MicroOS ]]; then fail "vendor"; fi

writable=$(rpm -qp --qf '[%{FILEMODES:perms} %{FILENAMES}\n]' "$rpm" | awk 'substr($1, 1, 1) != "l" && (substr($1, 6, 1) == "w" || substr($1, 9, 1) == "w")')
if [[ -n $writable ]]; then fail "group or other writable: $writable"; fi

files=$(rpm -qlp "$rpm")
for f in /usr/bin/matugen /usr/share/licenses/matugen/LICENSE; do
  if ! grep -qx "$f" <<<"$files"; then fail "missing $f"; fi
done

exit "$rc"
