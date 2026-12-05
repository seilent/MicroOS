#!/usr/bin/env bash
set -euo pipefail

out=${1:?usage: build.sh <outdir>}
src=$(cd "$(dirname "$0")" && pwd)
. "$src/SOURCE.env"

die() { echo "build.sh: $*" >&2; exit 1; }

top=$(mktemp -d)
trap 'rm -rf "${top:?}"' EXIT
mkdir -p "$top/SOURCES"

stage() {
  echo "build.sh: $1 at $(date -u +%H:%M:%S)"
  df -h / "$top"
  du -sh "$top" 2>/dev/null || true
  free -m
}

lscpu | grep '^Model name:' || true
echo "build.sh: nproc $(nproc)"
qtbase=$(rpm -q --qf '%{VERSION}-%{RELEASE}' qt6-qtbase-devel)
echo "build.sh: qt6-qtbase-devel $qtbase"
echo "build.sh: toolchain"
rpm -q gcc gcc-c++ cpp libstdc++ binutils glibc annobin-plugin-gcc redhat-rpm-config rpm-build cmake ninja-build qt6-rpm-macros || true
version=${QTDECLARATIVE_EVR%%-*}
[[ ${qtbase%%-*} == "$version" ]] || die "qt6-qtbase-devel is $qtbase, the pair is qt6-qtdeclarative $QTDECLARATIVE_EVR with qt6-qtbase $version"

srpm=$top/qt6-qtdeclarative-$QTDECLARATIVE_EVR.src.rpm
curl -fsSL --retry 3 -o "$srpm" \
  "$KOJI_URL/qt6-qtdeclarative/$version/${QTDECLARATIVE_EVR#*-}/data/signed/$KOJI_KEY/src/qt6-qtdeclarative-$QTDECLARATIVE_EVR.src.rpm"
echo "$QTDECLARATIVE_SRPM_SHA256  $srpm" | sha256sum -c -
(cd "$top/SOURCES" && rpm2cpio "$srpm" | cpio -idm --quiet)
mv "$top/SOURCES/qt6-qtdeclarative.spec" "$top/fedora.spec"
"$src/derive-spec.sh" "$top/fedora.spec" "$top/derived.spec"
cmp "$top/derived.spec" "$src/qt6-qtdeclarative.spec" \
  || die "derive-spec.sh of the $QTDECLARATIVE_EVR SRPM differs from qt6-qtdeclarative.spec"
evr=$(rpmspec -q --srpm --qf '%{VERSION}-%{RELEASE}' "$src/qt6-qtdeclarative.spec")
[[ $evr == "$QTDECLARATIVE_EVR.microos" ]] || die "spec is $evr, SOURCE.env $QTDECLARATIVE_EVR.microos"
cp "$src/folderlistmodel-decoys.sh" "$src"/patches/*.patch "$top/SOURCES/"

if [[ -d /ccache ]]; then
  export CCACHE_DIR=/ccache CCACHE_BASEDIR=$top CCACHE_NOHASHDIR=1 CCACHE_MAXSIZE=3G CCACHE_COMPRESS=1
  export CCACHE_SLOPPINESS=include_file_mtime,include_file_ctime,pch_defines,time_macros
  export CMAKE_C_COMPILER_LAUNCHER=ccache CMAKE_CXX_COMPILER_LAUNCHER=ccache
  ccache -z > /dev/null
fi

stage "rpmbuild start"
rpmbuild -ba --define "_topdir $top" --define "_smp_ncpus_max 6" "$src/qt6-qtdeclarative.spec" 2>&1 | {
  last=$SECONDS
  while IFS= read -r line; do
    printf '%s\n' "$line"
    if [[ $line == Executing\(%* ]]; then
      stage "${line%%:*}"
      last=$SECONDS
    elif (( SECONDS - last >= 600 )); then
      stage "$(( SECONDS / 60 )) min"
      last=$SECONDS
    fi
  done
}
stage "rpmbuild end"

[[ ! -d /ccache ]] || ccache -s

find "$top/RPMS" "$top/SRPMS" -name '*.rpm' -exec cp -t "$out" {} +
cp "$src/SOURCE.env" "$out/"
