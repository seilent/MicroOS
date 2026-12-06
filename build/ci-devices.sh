#!/usr/bin/env bash
set -euo pipefail

base=${1:?usage: ci-devices.sh <base ref>}
cd "$(dirname "$0")/.."

all=()
for e in devices/*/device.env; do
  all+=("$(basename "$(dirname "$e")")")
done
declare -A hit=()
every() {
  local d
  for d in "${all[@]}"; do hit[$d]=1; done
}
uses() {
  local d=$1 name=$2 p dependents
  [[ $(sed -n 's/^KERNEL=//p' "devices/$d/device.env") != "$name" ]] || return 0
  mapfile -t dependents < <(grep -lxF -- "$name" packages/*/DEPS | cut -d/ -f2)
  for p in "$name" "${dependents[@]}"; do
    if grep -qxF -- "$p" "devices/$d/packages"; then return 0; fi
  done
  return 1
}
named() {
  local e dirs=(build)
  for e in "${all[@]}"; do
    [[ $e == "$1" ]] || dirs+=("devices/$e")
  done
  git grep -qF -e "$2" -- "${dirs[@]}" && return 0
  (( $? == 1 )) || exit 1
  return 1
}

mb=$(git merge-base "$base" HEAD)
changed=$(git -c core.quotePath=false diff --name-status --no-renames "$mb" HEAD)
lines=()
[[ -z $changed ]] || mapfile -t lines <<< "$changed"
(( ${#lines[@]} )) || every
for line in "${lines[@]}"; do
  status=${line%%$'\t'*}
  f=${line#*$'\t'}
  case $f in
    devices/*/*)
      d=${f#devices/}
      d=${d%%/*}
      if [[ $f == "devices/$d/device.env" || ! -f devices/$d/device.env ]]; then
        every
      elif [[ $status == A && $f == "devices/$d/system_files/"* ]] && named "$d" "/${f#"devices/$d/system_files/"}"; then
        every
      else
        hit[$d]=1
      fi
      ;;
    packages/*/*)
      name=${f#packages/}
      name=${name%%/*}
      users=()
      for d in "${all[@]}"; do
        if uses "$d" "$name"; then users+=("$d"); fi
      done
      (( ${#users[@]} )) || users=("${all[@]}")
      for d in "${users[@]}"; do hit[$d]=1; done
      ;;
    *)
      every
      ;;
  esac
done
printf '%s\n' "${!hit[@]}" | LC_ALL=C sort
