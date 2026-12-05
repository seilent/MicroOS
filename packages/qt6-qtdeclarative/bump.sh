#!/usr/bin/env bash
set -euo pipefail
shopt -s inherit_errexit

fedora=registry.fedoraproject.org/fedora:44@sha256:1ff9eb02e4e2d7fb1175becac7139b2960c4fdcccedce81c86ec25b98ef3124d

(( $# == 1 )) || { echo "usage: bump.sh <qt6-qtdeclarative EVR>" >&2; exit 2; }
evr=$1
[[ $evr =~ ^[0-9][0-9.]*-[0-9][A-Za-z0-9._]*$ ]] || { echo "bump.sh: $evr is not <version>-<release>" >&2; exit 2; }
src=$(cd "$(dirname "$0")" && pwd)
if [[ -z ${BUMP_IN_FEDORA:-} ]]; then
  exec podman run --rm -e BUMP_IN_FEDORA=1 -v "$src:/src:Z" "$fedora" /src/bump.sh "$evr"
fi
env=$src/SOURCE.env
. "$src/SOURCE.env"

dnf -y -q --setopt=install_weak_deps=False install cpio patch

tmp=$(mktemp -d)
out='' specout=''
trap 'rm -rf "${tmp:?}"; rm -f ${out:+"$out"} ${specout:+"$specout"}' EXIT
rpmkeys --dbpath "$tmp/db" --import /etc/pki/rpm-gpg/RPM-GPG-KEY-fedora-44-primary
fpr=$(rpm --dbpath "$tmp/db" -q gpg-pubkey --qf '%{VERSION}\n')
[[ $fpr =~ ^[0-9a-f]{40}$ ]] || { echo "bump.sh: Fedora 44 key fingerprint is '$fpr'" >&2; exit 1; }
key=${fpr: -8}
base=$KOJI_URL/qt6-qtdeclarative/${evr%%-*}/${evr#*-}/data/signed/$key

fetch() {
  local f=$tmp/${1##*/}
  curl -fsSL --retry 3 -o "$f" "$1" || exit 1
  [[ $(rpmkeys --dbpath "$tmp/db" --checksig "$f") == "$f: digests signatures OK" ]] \
    || { echo "bump.sh: ${1##*/} is not signed by the Fedora 44 key $key" >&2; exit 1; }
  sha256sum < "$f" | cut -d' ' -f1
}

srpm=$(fetch "$base/src/qt6-qtdeclarative-$evr.src.rpm")
list=
while read -r name arch _; do
  [[ -n $name ]] || continue
  sum=$(fetch "$base/$arch/$name-$evr.$arch.rpm")
  list+=${list:+$'\n'}"$name $arch $sum"
done <<<"$QTDECLARATIVE_RPMS"

mkdir "$tmp/srpm"
(cd "$tmp/srpm" && rpm2cpio "$tmp/qt6-qtdeclarative-$evr.src.rpm" | cpio -idm --quiet)
"$src/derive-spec.sh" "$tmp/srpm/qt6-qtdeclarative.spec" "$tmp/spec"

out=$(mktemp "$env.XXXXXX")
cat > "$out" <<END
KOJI_URL=$KOJI_URL
KOJI_KEY=$key
QTDECLARATIVE_EVR=$evr
QTDECLARATIVE_SRPM_SHA256=$srpm
QTDECLARATIVE_RPMS="
$list
"
END
chmod 644 "$out"
specout=$(mktemp "$src/qt6-qtdeclarative.spec.XXXXXX")
cp "$tmp/spec" "$specout"
chmod 644 "$specout"
mv "$out" "$env"
mv "$specout" "$src/qt6-qtdeclarative.spec"
echo "qt pair qt6-qtdeclarative $evr qt6-qtbase ${evr%%-*}, signed by $key"
