#!/usr/bin/env bash
set -euo pipefail

dir=${1:?usage: pkg-qt6-qtdeclarative.sh <rpmdir>}
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
. "$dir/SOURCE.env"
evr=${QTDECLARATIVE_EVR:?SOURCE.env has no QTDECLARATIVE_EVR}
arch=$(rpm --eval '%{_arch}')
if [[ $arch != aarch64 ]]; then
  echo "FAIL: SOURCE.env names aarch64 RPMs only, this is $arch" >&2
  exit 1
fi

declare -A rpms
for name in qt6-qtdeclarative qt6-qtdeclarative-devel qt6-qtdeclarative-static; do
  rpm=$(find "$dir" -maxdepth 1 -name "$name-[0-9]*.$arch.rpm")
  if [[ -z $rpm || $(wc -l <<<"$rpm") -ne 1 ]]; then
    echo "FAIL: expected one $name RPM in $dir" >&2
    exit 1
  fi
  rpms[$name]=$rpm
  if [[ $(rpm -qp --qf '%{VERSION}-%{RELEASE}' "$rpm") != "$evr.microos" ]]; then fail "$name is not $evr.microos"; fi
  if [[ $(rpm -qp --qf '%{VENDOR}' "$rpm") != MicroOS ]]; then fail "$name: vendor"; fi
  writable=$(rpm -qp --qf '[%{FILEMODES:perms} %{FILENAMES}\n]' "$rpm" | awk 'substr($1, 1, 1) != "l" && (substr($1, 6, 1) == "w" || substr($1, 9, 1) == "w")')
  if [[ -n $writable ]]; then fail "$name: group or other writable: $writable"; fi
done
bins=$(find "$dir" -maxdepth 1 -name '*.rpm' ! -name '*.src.rpm' | wc -l)
if (( bins != 3 )); then fail "$bins binary RPMs, expected 3"; fi
if [[ -n $(find "$dir" -maxdepth 1 \( -name '*-debuginfo-*' -o -name '*-debugsource-*' -o -name '*-examples-*' \)) ]]; then fail "debug or examples RPM present"; fi

srpm=$dir/qt6-qtdeclarative-$evr.microos.src.rpm
if [[ ! -f $srpm ]]; then
  fail "SRPM missing"
else
  if ! rpm -qp --qf '[%{PATCH}\n]' "$srpm" | grep -qx 0001-FolderListModel-resolve-a-file-URL-to-its-local-path.patch; then fail "SRPM spec lacks the FolderListModel patch"; fi
  if ! rpm -qp --qf '[%{SOURCE}\n]' "$srpm" | grep -qx folderlistmodel-decoys.sh; then fail "SRPM spec lacks folderlistmodel-decoys.sh"; fi
  if ! rpm -qp --qf '[%{PATCH}\n]' "$srpm" | grep -qx 0002-QQmlListCompositor-count-joined-rows-by-their-own-flags.patch; then fail "SRPM spec lacks the QQmlListCompositor patch"; fi
  if ! rpm -qp --qf '[%{SOURCE}\n]' "$srpm" | grep -qx qmlmodels-autotests.sh; then fail "SRPM spec lacks qmlmodels-autotests.sh"; fi
fi
if ! rpm -qlp "${rpms[qt6-qtdeclarative]}" | grep -qE '^/usr/share/licenses/qt6-qtdeclarative/(.*/)?LGPL'; then fail "qt6-qtdeclarative has no LGPL license file"; fi

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
declare -A fedora
while read -r name rarch sum; do
  [[ -n $name ]] || continue
  f=$tmp/$name-$evr.$rarch.rpm
  curl -fsSL --retry 5 --retry-all-errors -o "$f" "$KOJI_URL/qt6-qtdeclarative/${evr%%-*}/${evr#*-}/data/signed/$KOJI_KEY/$rarch/$name-$evr.$rarch.rpm"
  echo "$sum  $f" | sha256sum -c --quiet - || { echo "FAIL: $name-$evr.$rarch from koji fails sha256" >&2; exit 1; }
  fedora[$name]=$f
done <<<"$QTDECLARATIVE_RPMS"
for name in qt6-qtdeclarative qt6-qtdeclarative-devel; do
  if [[ -z ${fedora[$name]:-} ]]; then
    echo "FAIL: SOURCE.env QTDECLARATIVE_RPMS has no $name" >&2
    exit 1
  fi
done

same() {
  local what=$1 theirs=$2 ours=$3
  if ! diff -u "$theirs" "$ours" > "$tmp/diff"; then
    fail "$what differs from Fedora's $evr"
    head -n 40 "$tmp/diff" >&2
  fi
}
unpack() {
  mkdir "$2"
  (cd "$2" && rpm2cpio "$1" | cpio -idm --quiet)
}

ours=${rpms[qt6-qtdeclarative]}
theirs=${fedora[qt6-qtdeclarative]}
for side in theirs ours; do
  rpm -qp --qf '[%{FILEMODES:perms} %{FILENAMES}\n]' "${!side}" | grep -vE ' /usr/lib/\.build-id(/|$)' | LC_ALL=C sort > "$tmp/$side.files"
  for dep in provides requires; do
    rpm -qp "--$dep" "${!side}" | sed -E 's/\.microos$//' | LC_ALL=C sort -u > "$tmp/$side.$dep"
  done
  unpack "${!side}" "$tmp/$side"
done
same "qt6-qtdeclarative file list" "$tmp/theirs.files" "$tmp/ours.files"
same "qt6-qtdeclarative provides" "$tmp/theirs.provides" "$tmp/ours.provides"
same "qt6-qtdeclarative requires" "$tmp/theirs.requires" "$tmp/ours.requires"

defined() {
  nm -D --defined-only --with-symbol-versions "$1" | awk '{ print $2, $3 }' | LC_ALL=C sort
}
patch_imports="
/usr/lib64/libQt6LabsFolderListModel.so.${evr%%-*} U _ZNK4QUrl11isLocalFileEv@Qt_6
"
patched=()
qtlines=0
imports() {
  local rel=$1 theirs=$2 ours=$3 side line
  for side in theirs ours; do
    nm -D --undefined-only --with-symbol-versions "${!side}" | awk '{ print $1, $2 }' | LC_ALL=C sort > "$tmp/$side.und"
    awk '$2 ~ /@Qt_/' "$tmp/$side.und" > "$tmp/$side.qt"
    awk '$1 == "w" || $1 == "v"' "$tmp/$side.und" > "$tmp/$side.weak"
  done
  qtlines=$(( qtlines + $(wc -l < "$tmp/theirs.qt") ))
  awk -v rel="$rel" '$1 == rel { print $2, $3 }' <<<"$patch_imports" > "$tmp/allowed"
  if [[ -s $tmp/allowed ]]; then
    patched+=("$rel")
    while IFS= read -r line; do
      if ! grep -qxF "$line" "$tmp/ours.qt"; then fail "$rel lacks '$line', so the FolderListModel patch is not compiled in"; fi
    done < "$tmp/allowed"
    LC_ALL=C sort -u -o "$tmp/theirs.qt" "$tmp/theirs.qt" "$tmp/allowed"
  fi
  same "$rel Qt tagged imports" "$tmp/theirs.qt" "$tmp/ours.qt"
  same "$rel weak imports" "$tmp/theirs.weak" "$tmp/ours.weak"
  readelf -W -V "$ours" | awk '
    /^Version needs section/ { r = 1; next }
    /^Version (definition|symbols) section/ { r = 0 }
    r { for (i = 1; i < NF; i++) { if ($i == "File:") file = $(i + 1); if ($i == "Name:" && $(i + 1) !~ /^Qt_/) print file "(" $(i + 1) ")(64bit)" } }
  ' >> "$tmp/caps"
  if [[ -n $(awk '$1 == "U" && $2 !~ /@/' "$tmp/ours.und") ]]; then
    readelf -W -d "$ours" | awk '$2 == "(NEEDED)" { gsub(/[][]/, "", $NF); print $NF "()(64bit)" }' >> "$tmp/caps"
  fi
}
provided() {
  local cap got
  if [[ ! -s $tmp/caps ]]; then fail "no versioned import outside Qt read from qt6-qtdeclarative"; fi
  while IFS= read -r cap; do
    if ! got=$(dnf -q --repo=fedora --repo=updates repoquery --qf '%{name}\n' --whatprovides "$cap" < /dev/null); then
      fail "dnf repoquery --whatprovides '$cap' failed"
    elif [[ -z $got ]]; then
      fail "fedora and updates provide no $cap"
    fi
  done < <(LC_ALL=C sort -u "$tmp/caps")
}

: > "$tmp/caps"
elves=0
while IFS= read -r -d '' f; do
  rel=${f#"$tmp/theirs"}
  readelf -h "$f" > /dev/null 2>&1 || continue
  elves=$(( elves + 1 ))
  if [[ ! -f $tmp/ours$rel ]]; then
    fail "$rel missing"
    continue
  fi
  defined "$f" > "$tmp/theirs.syms"
  defined "$tmp/ours$rel" > "$tmp/ours.syms"
  same "$rel dynamic symbols" "$tmp/theirs.syms" "$tmp/ours.syms"
  imports "$rel" "$f" "$tmp/ours$rel"
done < <(find "$tmp/theirs" -type f -print0)
if (( elves == 0 )); then fail "no ELF file in Fedora's qt6-qtdeclarative $evr"; fi
if (( qtlines == 0 )); then fail "no Qt tagged import read from Fedora's qt6-qtdeclarative $evr"; fi
while read -r rel _; do
  if [[ -n $rel && " ${patched[*]} " != *" $rel "* ]]; then fail "$rel, where the FolderListModel patch adds an import, is not in Fedora's qt6-qtdeclarative $evr"; fi
done <<<"$patch_imports"
provided

unpack "${fedora[qt6-qtdeclarative-devel]}" "$tmp/theirs-devel"
unpack "${rpms[qt6-qtdeclarative-devel]}" "$tmp/ours-devel"
for side in theirs ours; do
  (cd "$tmp/$side-devel" && find . -type f \( -name '*-config.h' -o -name '*-config_p.h' \) | LC_ALL=C sort) > "$tmp/$side.config"
done
same "qt6-qtdeclarative-devel config header list" "$tmp/theirs.config" "$tmp/ours.config"
if [[ ! -s $tmp/theirs.config ]]; then fail "no config header in Fedora's qt6-qtdeclarative-devel $evr"; fi
while IFS= read -r h; do
  if [[ -f $tmp/ours-devel/$h ]] && ! cmp -s "$tmp/theirs-devel/$h" "$tmp/ours-devel/$h"; then fail "qt6-qtdeclarative-devel ${h#.} differs from Fedora's $evr"; fi
done < "$tmp/theirs.config"

exit "$rc"
