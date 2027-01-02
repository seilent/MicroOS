#!/usr/bin/env bash
set -euo pipefail

dir=${1:?usage: pkg-retroarch.sh <rpmdir>}
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
. "$dir/SOURCE.env"

mapfile -t found < <(find "$dir" -maxdepth 1 -name '*.rpm' ! -name '*.src.rpm')
[[ ${#found[@]} == 1 ]] || { echo "FAIL: expected one RPM in $dir, found ${#found[@]}" >&2; exit 1; }
rpm=${found[0]}
got=$(rpm -qp --qf '%{NAME} %{VERSION}-%{RELEASE} %{VENDOR}' "$rpm")
[[ $got == "retroarch $RETROARCH_EVR.microos MicroOS" ]] || fail "the RPM is $got"

srpm=$dir/retroarch-$RETROARCH_EVR.microos.src.rpm
if [[ ! -f $srpm ]]; then
  fail "SRPM missing"
else
  patches=$(rpm -qp --qf '[%{PATCH}\n]' "$srpm")
  p=0101-x11-answer-the-per-frame-window-poll-from-events.patch
  grep -qxF "$p" <<< "$patches" || fail "SRPM spec lacks $p"
fi

root=$(mktemp -d)
trap 'rm -rf "${root:?}"' EXIT
rpm2cpio "$rpm" > "$root/retroarch.cpio"
(cd "$root" && cpio -idm --quiet < retroarch.cpio)
bin=$root/usr/bin/retroarch
if [[ ! -f $bin ]]; then
  fail "/usr/bin/retroarch is missing"
elif ! grep -qaF XSetInputFocus "$bin"; then
  fail "retroarch is built without X11"
elif grep -qaF XGetInputFocus "$bin"; then
  fail "retroarch asks the X server for the focus on every input read"
fi

exit "$rc"
