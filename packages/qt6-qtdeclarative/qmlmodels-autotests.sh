#!/usr/bin/env bash
set -euo pipefail

usage="usage: qmlmodels-autotests.sh listcompositor|delegatemodel <qtdeclarative source> <libdir> <qmldir> <moc> <mkspec dir> <include root>..."
(( $# >= 7 )) || { echo "$usage" >&2; exit 2; }
test=$1
src=$(cd "$2" && pwd)
libdir=$3
qmldir=$4
moc=$5
mkspec=$6
shift 6
roots=("$@")

die() { echo "qmlmodels-autotests.sh: $*" >&2; exit 1; }

version=$(sed -n 's/^set(QT_REPO_MODULE_VERSION "\([0-9.]*\)")$/\1/p' "$src/.cmake.conf")
[[ -n $version ]] || die "no QT_REPO_MODULE_VERSION in $src/.cmake.conf"

case $test in
  listcompositor)
    name=tst_qqmllistcompositor
    dir=$src/tests/auto/qml/qqmllistcompositor
    sources=("$dir/$name.cpp" "$src/src/qmlmodels/qqmllistcompositor.cpp")
    modules=(QtCore QtTest QtQml QtQmlIntegration QtQmlModels)
    defines=()
    libs=(-lQt6Test -lQt6Core)
    ;;
  delegatemodel)
    name=tst_qqmldelegatemodel
    dir=$src/tests/auto/qml/qqmldelegatemodel
    sources=("$dir/$name.cpp")
    modules=(QtCore QtGui QtNetwork QtTest QtQml QtQmlIntegration QtQmlModels QtQuick QtQuickTest QtQuickTestUtils)
    defines=(-DQT_GUI_LIB "-DQT_QMLTEST_DATADIR=\"$dir/data\"")
    libs=("$libdir/libQt6QuickTestUtils.a" -lQt6QuickTest -lQt6Quick -lQt6QmlModels -lQt6Qml -lQt6Network -lQt6Gui
          -lQt6Test -lQt6Core)
    ;;
  *)
    echo "$usage" >&2
    exit 2
    ;;
esac

[[ -f $mkspec/qplatformdefs.h ]] || die "no qplatformdefs.h in $mkspec"
inc=("-I$mkspec")
for root in "${roots[@]}"; do
  inc+=("-I$root")
  for m in "${modules[@]}"; do
    for d in "$root/$m" "$root/$m/$version" "$root/$m/$version/$m"; do
      [[ ! -d $d ]] || inc+=("-I$d")
    done
  done
done

t=$(mktemp -d)
trap 'rm -rf "${t:?}"' EXIT
g++ -std=c++17 -dM -E -x c++ /dev/null > "$t/moc_predefs.h"
"$moc" --include "$t/moc_predefs.h" "${defines[@]}" "${inc[@]}" -o "$t/$name.moc" "$dir/$name.cpp"
g++ -std=c++17 -fPIC "${defines[@]}" "${inc[@]}" "-I$t" "${sources[@]}" -o "$t/$name" \
  "-L$libdir" "-Wl,-rpath-link,$libdir" "${libs[@]}"

rc=0
LD_LIBRARY_PATH=$libdir QML_IMPORT_PATH=$qmldir QT_QPA_PLATFORM=offscreen QT_FORCE_STDERR_LOGGING=1 \
  QT_LOGGING_RULES=default.debug=true timeout 600 "$t/$name" || rc=$?
(( rc == 0 )) || echo "qmlmodels-autotests.sh: $name exited $rc" >&2
exit "$rc"
