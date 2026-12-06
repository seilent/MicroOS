#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
g() { git -C "$tmp" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

device() {
  local d=$1
  shift
  mkdir -p "$tmp/devices/$d/system_files/etc"
  echo "KERNEL=kernel-$d" > "$tmp/devices/$d/device.env"
  printf '%s\n' "$@" > "$tmp/devices/$d/packages"
  echo "$d" > "$tmp/devices/$d/system_files/etc/$d.conf"
}

mkdir -p "$tmp/build/steps" "$tmp/system_files/etc" "$tmp/.github/workflows"
cp "$root/build/ci-devices.sh" "$tmp/build/"
device pm2 shared pm2-only dep-user
device y700 shared y700-only
device third third-only
mkdir -p "$tmp/devices/pm2/steps"
cat > "$tmp/devices/pm2/steps/30-packages.sh" <<'EOF'
printf '[main]\nexcludepkgs=pipewire*,wireplumber*\n' > /etc/dnf/libdnf5.conf.d/20-microos-pipewire.conf
echo pm2 > /etc/pm2-step.conf
EOF
echo 'echo release > /etc/microos-release' > "$tmp/build/steps/20-release.sh"
echo y700 > "$tmp/devices/y700/system_files/etc/pm2-step.conf"
for p in shared pm2-only y700-only third-only unlisted kernel-y700 dep dep-user; do
  mkdir -p "$tmp/packages/$p"
  echo "$p" > "$tmp/packages/$p/build.sh"
done
echo dep > "$tmp/packages/dep-user/DEPS"
echo root > "$tmp/system_files/etc/root.conf"
echo ci > "$tmp/.github/workflows/image.yml"
echo recipes > "$tmp/Justfile"
g init -q -b main
g add -A
g commit -qm base

all='pm2 third y700'
run() {
  local got
  got=$("$tmp/build/ci-devices.sh" main) || got="exit $?"
  got=${got//$'\n'/ }
  [[ $got == "$2" ]] || fail "$1: got '$got', want '$2'"
}
change() {
  local name=$1 want=$2 f
  shift 2
  g checkout -q -b "$name" main
  for f in "$@"; do
    mkdir -p "$(dirname "$tmp/$f")"
    echo "$name" >> "$tmp/$f"
  done
  g add -A
  g commit -qm "$name" --allow-empty
  run "$name" "$want"
  g checkout -q main
}

change y700-file y700 devices/y700/system_files/etc/y700.conf
change y700-unicode y700 devices/y700/system_files/usr/share/fonts/日本.ttf
change pm2-file pm2 devices/pm2/system_files/etc/pm2.conf
change device-env "$all" devices/y700/device.env
change outside-device "$all" devices/old/notes
change listed-by-one y700 packages/y700-only/build.sh
change listed-by-both 'pm2 y700' packages/shared/build.sh
change listed-by-none "$all" packages/unlisted/build.sh
change kernel y700 packages/kernel-y700/build.sh
change deps pm2 packages/dep/build.sh
change root-file "$all" system_files/etc/root.conf
change workflow "$all" .github/workflows/image.yml
change mixed 'pm2 y700' devices/y700/system_files/etc/y700.conf packages/pm2-only/build.sh
change empty "$all"
change added-named-other "$all" devices/y700/system_files/etc/dnf/libdnf5.conf.d/20-microos-pipewire.conf
change added-named-build "$all" devices/y700/system_files/etc/microos-release
change added-new y700 devices/y700/system_files/usr/share/microos/new.qml
change modified-named y700 devices/y700/system_files/etc/pm2-step.conf

g checkout -q -b move main
g mv devices/y700/system_files/etc/y700.conf system_files/etc/y700.conf
g commit -qm move
run move "$all"

g checkout -q -b behind main
echo behind >> "$tmp/devices/y700/system_files/etc/y700.conf"
g commit -qam behind
g checkout -q main
echo main >> "$tmp/devices/pm2/system_files/etc/pm2.conf"
g commit -qam main
g checkout -q behind
run behind y700

exit "$rc"
