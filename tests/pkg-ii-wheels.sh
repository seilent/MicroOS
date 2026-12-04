#!/usr/bin/env bash
set -euo pipefail

dir=${1:?usage: pkg-ii-wheels.sh <rpmdir>}
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
. "$dir/SOURCE.env"
snapdate=${II_WHEELS_SNAPDATE:?SOURCE.env has no II_WHEELS_SNAPDATE}
arch=$(rpm --eval '%{_arch}')

rpm=$(find "$dir" -maxdepth 1 -name "microos-ii-wheels-0^$snapdate-*.rpm" ! -name '*.src.rpm')
if [[ -z $rpm || $(wc -l <<<"$rpm") -ne 1 ]]; then
  echo "FAIL: expected one microos-ii-wheels RPM in $dir" >&2
  exit 1
fi
srpm=$(find "$dir" -maxdepth 1 -name "microos-ii-wheels-0^$snapdate-*.src.rpm")
if [[ -n $(find "$dir" -maxdepth 1 \( -name '*-debuginfo-*' -o -name '*-debugsource-*' \)) ]]; then fail "debug RPM present"; fi
if [[ $(rpm -qp --qf '%{RELEASE}' "$rpm") != *.microos ]]; then fail "release"; fi
if [[ $(rpm -qp --qf '%{VENDOR}' "$rpm") != MicroOS ]]; then fail "vendor"; fi
writable=$(rpm -qp --qf '[%{FILEMODES:perms} %{FILENAMES}\n]' "$rpm" | awk 'substr($1, 1, 1) != "l" && (substr($1, 6, 1) == "w" || substr($1, 9, 1) == "w")')
if [[ -n $writable ]]; then fail "group or other writable: $writable"; fi

lic=/usr/share/licenses/microos-ii-wheels
wh=/usr/share/microos/ii-wheels
want=$(printf '%s\n' "$lic" "$lic/click-LICENSE.txt" "$lic/loguru-LICENSE" "$lic/material-color-utilities-LICENSE" \
  "$lic/materialyoucolor-LICENSE" "$lic/pybind11-LICENSE" "$lic/tqdm-LICENCE" \
  "$wh" "$wh/click-$CLICK_VERSION-py3-none-any.whl" "$wh/ii-venv.txt" "$wh/loguru-$LOGURU_VERSION-py3-none-any.whl" \
  "$wh/materialyoucolor-$MATERIALYOUCOLOR_VERSION-cp314-cp314-linux_$arch.whl" "$wh/tqdm-$TQDM_VERSION-py3-none-any.whl" | LC_ALL=C sort)
files=$(rpm -qlp "$rpm" | LC_ALL=C sort)
if [[ $files != "$want" ]]; then fail "file list: $files"; fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ -z $srpm || $(wc -l <<<"$srpm") -ne 1 ]]; then
  fail "expected one SRPM"
else
  want=$(printf '%s\n' microos-ii-wheels.spec "${MATERIALYOUCOLOR_URL##*/}" "${CLICK_URL##*/}" "${LOGURU_URL##*/}" \
    "${TQDM_URL##*/}" loguru-LICENSE material-color-utilities-LICENSE pybind11-LICENSE | LC_ALL=C sort)
  got=$(rpm -qlp "$srpm" | LC_ALL=C sort)
  if [[ $got != "$want" ]]; then fail "SRPM files: $got"; fi
  mkdir "$tmp/src"
  (cd "$tmp/src" && rpm2cpio "$srpm" | cpio -idm --quiet)
  for s in "${MATERIALYOUCOLOR_URL##*/} $MATERIALYOUCOLOR_SHA256" "${CLICK_URL##*/} $CLICK_SHA256" \
    "${LOGURU_URL##*/} $LOGURU_SHA256" "${TQDM_URL##*/} $TQDM_SHA256" "loguru-LICENSE $LOGURU_LICENSE_SHA256" \
    "material-color-utilities-LICENSE $MCU_LICENSE_SHA256" "pybind11-LICENSE $PYBIND11_LICENSE_SHA256"; do
    f=$tmp/src/${s% *}
    [[ -f $f && $(sha256sum < "$f" | cut -d' ' -f1) == "${s#* }" ]] || fail "SRPM ${s% *} sha256"
  done
fi

mkdir "$tmp/rpm"
(cd "$tmp/rpm" && rpm2cpio "$rpm" | cpio -idm --quiet)
reqs=$tmp/rpm$wh/ii-venv.txt
want=$(printf '%s\n' "click==$CLICK_VERSION" "loguru==$LOGURU_VERSION" "materialyoucolor==$MATERIALYOUCOLOR_VERSION" "tqdm==$TQDM_VERSION")
got=$(sed 's/ --hash=sha256:[0-9a-f]\{64\}$//' "$reqs")
if [[ $got != "$want" ]]; then fail "ii-venv.txt: $(cat "$reqs")"; fi
while read -r pin hash; do
  f=$(compgen -G "$tmp/rpm$wh/${pin%%==*}-${pin#*==}-*.whl" || true)
  [[ -n $f && ${hash#--hash=sha256:} == "$(sha256sum < "$f" | cut -d' ' -f1)" ]] || fail "ii-venv.txt hash of ${pin%%==*}"
done < "$reqs"

exit "$rc"
