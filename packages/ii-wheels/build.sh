#!/usr/bin/env bash
set -euo pipefail

out=${1:?usage: build.sh <outdir> <workdir>}
work=${2:?usage: build.sh <outdir> <workdir>}
src=$(cd "$(dirname "$0")" && pwd)
. "$src/SOURCE.env"

top=$(mktemp -d)
trap 'rm -rf "$top"' EXIT
mkdir -p "$top/SOURCES"
cp -a "$work"/. "$top/SOURCES/"

rpmbuild -ba \
  --define "_topdir $top" \
  --define "snapdate $II_WHEELS_SNAPDATE" \
  --define "myc_version $MATERIALYOUCOLOR_VERSION" \
  --define "click_version $CLICK_VERSION" \
  --define "loguru_version $LOGURU_VERSION" \
  --define "tqdm_version $TQDM_VERSION" \
  "$src/microos-ii-wheels.spec"

find "$top/RPMS" "$top/SRPMS" -name '*.rpm' -exec cp -t "$out" {} +
cp "$src/SOURCE.env" "$out/"
