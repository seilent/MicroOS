#!/usr/bin/env bash
set -euo pipefail

work=${1:?usage: fetch.sh <workdir>}
src=$(cd "$(dirname "$0")" && pwd)
. "$src/SOURCE.env"

fetch() {
  curl -fsSL --retry 3 -o "$work/$3" "$1"
  echo "$2  $work/$3" | sha256sum -c -
}

fetch "$MATERIALYOUCOLOR_URL" "$MATERIALYOUCOLOR_SHA256" "${MATERIALYOUCOLOR_URL##*/}"
fetch "$CLICK_URL" "$CLICK_SHA256" "${CLICK_URL##*/}"
fetch "$LOGURU_URL" "$LOGURU_SHA256" "${LOGURU_URL##*/}"
fetch "$TQDM_URL" "$TQDM_SHA256" "${TQDM_URL##*/}"
fetch "$LOGURU_LICENSE_URL" "$LOGURU_LICENSE_SHA256" "loguru-LICENSE"
fetch "$MCU_LICENSE_URL" "$MCU_LICENSE_SHA256" "material-color-utilities-LICENSE"
fetch "$PYBIND11_LICENSE_URL" "$PYBIND11_LICENSE_SHA256" "pybind11-LICENSE"
