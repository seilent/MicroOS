#!/usr/bin/env bash
set -euo pipefail

usage="usage: qt-pair.sh <qt6-qtdeclarative EVR> <qt6-qtbase version> [updates-testing]"
qd=${1:?$usage}
qb=${2:?$usage}
repos=()
case ${3:-} in
  '') ;;
  updates-testing) repos=(--enablerepo=updates-testing) ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
die() { echo "qt-pair: $*" >&2; exit 1; }

offer=$(dnf -q "${repos[@]}" repoquery --latest-limit 1 --arch "$(rpm --eval '%{_arch}')" \
  --qf '%{name} %{evr} %{version}\n' qt6-qtbase qt6-qtdeclarative) || die "dnf repoquery failed"
offer=$(LC_ALL=C sort -u <<<"$offer")
qdline=$(awk '$1 == "qt6-qtdeclarative"' <<<"$offer")
qbline=$(awk '$1 == "qt6-qtbase"' <<<"$offer")
[[ -n $qdline && -n $qbline && $(wc -l <<<"$qdline") == 1 && $(wc -l <<<"$qbline") == 1 ]] \
  || die "Fedora 44 offers no single qt6-qtdeclarative and qt6-qtbase: ${offer:-nothing}"
read -r _ theirqd _ <<<"$qdline"
read -r _ theirqbevr theirqb <<<"$qbline"
echo "qt pair qt6-qtdeclarative $qd qt6-qtbase $qb, Fedora 44 offers qt6-qtdeclarative $theirqd qt6-qtbase $theirqbevr" >&2
[[ $theirqd == "$qd" && $theirqb == "$qb" ]] \
  || die "qt6-qtdeclarative $qd and qt6-qtbase $qb are the pair, Fedora 44 offers $theirqd and $theirqb; run packages/qt6-qtdeclarative/bump.sh $theirqd"

ids=$(dnf -q "${repos[@]}" repoquery --qf '%{repoid}\n' 'qt6-qtdeclarative*') || die "dnf repoquery failed"
ids=$(grep -v '^@' <<<"$ids" | sort -u || true)
[[ -n $ids ]] || die "no repo offers qt6-qtdeclarative"
for id in $ids; do
  printf '%s\n' "--setopt=$id.excludepkgs=qt6-qtdeclarative*"
done
