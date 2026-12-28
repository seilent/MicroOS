#!/usr/bin/env bash
set -euo pipefail

dir=${1:?usage: pkg-networkmanager.sh <rpmdir>}
rc=0
fail() { echo "FAIL: $*" >&2; rc=1; }
. "$dir/SOURCE.env"

declare -A rpm
for n in NetworkManager NetworkManager-libnm NetworkManager-wifi NetworkManager-tui NetworkManager-cloud-setup; do
  mapfile -t found < <(find "$dir" -maxdepth 1 -name "$n-[0-9]*.rpm" ! -name '*.src.rpm')
  [[ ${#found[@]} == 1 ]] || { echo "FAIL: expected one $n RPM in $dir, found ${#found[@]}" >&2; exit 1; }
  rpm[$n]=${found[0]}
  got=$(rpm -qp --qf '%{VERSION}-%{RELEASE} %{VENDOR}' "${found[0]}")
  [[ $got == "$NETWORKMANAGER_EVR.microos MicroOS" ]] || fail "$n is $got"
done

srpm=$dir/NetworkManager-$NETWORKMANAGER_EVR.microos.src.rpm
if [[ ! -f $srpm ]]; then
  fail "SRPM missing"
else
  patches=$(rpm -qp --qf '[%{PATCH}\n]' "$srpm")
  for p in 0101-device-add-private-getter-for-property-auth-retries.patch \
    0102-device-add-public-method-nm_device_auth_retries_has_next.patch \
    0103-wifi-use-authentication-retry-mechanism.patch; do
    grep -qxF "$p" <<< "$patches" || fail "SRPM spec lacks $p"
  done
fi

root=$(mktemp -d)
trap 'rm -rf "${root:?}"' EXIT
for n in NetworkManager NetworkManager-wifi; do
  rpm2cpio "${rpm[$n]}" > "$root/$n.cpio"
  (cd "$root" && cpio -idm --quiet < "$n.cpio")
done
plugin=$(find "$root" -name libnm-device-plugin-wifi.so)
if [[ -z $plugin ]]; then
  fail "the Wi-Fi plugin is missing"
elif ! grep -qaF 'disconnected during association, reauthenticating connection' "$plugin"; then
  fail "the Wi-Fi plugin asks for a new key after one failed handshake"
fi
daemon=$(find "$root" -path '*bin/NetworkManager' -type f)
if [[ -z $daemon ]]; then
  fail "the daemon is missing"
elif ! grep -qaF nm_device_auth_retries_has_next "$daemon"; then
  fail "the daemon does not export nm_device_auth_retries_has_next"
fi

exit "$rc"
