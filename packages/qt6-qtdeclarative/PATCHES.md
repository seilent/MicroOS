# qt6-qtdeclarative patches

The RPM is Fedora's `qt6-qtdeclarative.spec` from the signed SRPM `qt6-qtdeclarative-6.11.2-3.fc44.src.rpm`, with
Fedora's two patches as Fedora ships them and two of mine. `derive-spec.sh` makes `qt6-qtdeclarative.spec` from
Fedora's spec: `spec.patch` (no debuginfo, no examples, Vendor MicroOS, `Source100`, `Source101`, `Patch100` and
`Patch101`, `%check` runs `folderlistmodel-decoys.sh` and `qmlmodels-autotests.sh`), then the literal Name and Release
`<n>%{?dist}.microos`. The package goes once Fedora's qtdeclarative has both fixes.

| Patch | Origin | Author |
|---|---|---|
| `0001-FolderListModel-resolve-a-file-URL-to-its-local-path.patch` | mine, for QTBUG-150838 and QTBUG-96019 | seilent |
| `0002-QQmlListCompositor-count-joined-rows-by-their-own-flags.patch` | mine, no QTBUG found | seilent |

`0001`: `resolvePath()` took the local path of a folder URL and parsed it as a URL again, so `Ab%20cd` listed
`Ab cd`, `Ef#gh` listed `Ef` and `Ij?kl` listed `Ij`, and the model watched that other folder. A `file:` URL now
resolves to its local path, and `setFolder()` stops watching the old folder by the same resolved path. Other schemes
resolve as before. QTBUG-150838 carries fix version 6.12; QTBUG-96019 is the `%` case.

`0002`: when `listItemsInserted()` joined inserted rows to the range before the insert position, it stepped past them
by the flags of the range at that position. A move that put rows that are not cached at the start of a cached range
raised the Cache index of its later inserts, and `QQmlDelegateModel` read past the end of its cache: the shell crashed
when the Wi-Fi list re-sorted. The joined rows now count by their own flags. The patch adds the crash's ranges and move
as a `tst_qqmllistcompositor` `listItemsMoved` row. Qt's Jira had no issue for it on 2026-12-06 (searched for
`QQmlListCompositor`, `incrementIndexes` and `listItemsInserted`).

Not carried, by a reading of the 6.11.2 source with no row run: two more flaws of the same class, the non prepend split
in `listItemsInserted()` (`qqmllistcompositor.cpp:992-996`, no `incrementIndexes(offset)`) and the non prepend move in
`listItemsRemoved()` (`:1127-1134`, not stepped past the moved range), and a possible one in `listItemsChanged()`
(`:1266-1267`). Only a `DelegateModelGroup` move makes those ranges. The shell has no `DelegateModel`,
`DelegateModelGroup` or `persistedItems` (grep of `ii/` and Quickshell's QML modules, 2026-12-06), and Quickshell moves
rows only through `QAbstractItemModel::beginMoveRows()`, so no path of ours reaches them.

`folderlistmodel-decoys.sh` runs the built `qml` in `%check` on `Ab%20cd`, `Ef#gh` and `Ij?kl` beside the decoys
`Ab cd`, `Ef` and `Ij`: each lists its own file, sees a file written into it, ignores a file written into its decoy,
and stops watching a folder it left.

`qmlmodels-autotests.sh` builds and runs two of Qt's autotests in `%check` under the `offscreen` platform:
`tst_qqmllistcompositor` with the patched `qqmllistcompositor.cpp` compiled in, and `tst_qqmldelegatemodel` against
the built libraries. Qt's test tree builds neither here: both sit under `QT_FEATURE_private_tests`, which Fedora's
qtbase has off, and `libQt6QmlModels` exports no `QQmlListCompositor` symbol without a developer build. The tests
include the `linux-g++` mkspec dir, as Qt's `Qt6::Platform` target does, and run with
`QT_LOGGING_RULES=default.debug=true`: Fedora's `/usr/share/qt6/qtlogging.ini` sets `*.debug=false`, which drops the
`qDebug()` output the compositor's debug tests expect, and environment rules override it. Three `tst_qqmldelegatemodel`
rows skip by Qt's own `QSKIP` (`delegateModelAccess` with untyped arrays, `tst_qqmldelegatemodel.cpp:1046`).
