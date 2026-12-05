# qt6-qtdeclarative patches

The RPM is Fedora's `qt6-qtdeclarative.spec` from the signed SRPM `qt6-qtdeclarative-6.11.2-3.fc44.src.rpm`, with
Fedora's two patches as Fedora ships them and one of mine. `derive-spec.sh` makes `qt6-qtdeclarative.spec` from Fedora's
spec: `spec.patch` (no debuginfo, no examples, Vendor MicroOS, `Source100` and `Patch100`, `%check` runs
`folderlistmodel-decoys.sh`), then the literal Name and Release `<n>%{?dist}.microos` and the `changelog` entry for this
build after Fedora's `%changelog` line. It stops unless `changelog` holds one entry, for the spec's
`<version>-<n>.microos`, dated no earlier than Fedora's top entry.

| Patch | Origin | Author |
|---|---|---|
| `qtdeclarative-qml-engine-correctly-compare-composites-with-multi-engines.patch` | Fedora, the 6.11 pick `8b8c30429419` of `94a76ed58629` (dev, 6.12 `8c23f65ec488`), QTBUG-149607 | Fabian Kosmale |
| `qtdeclarative-fix-teardown-hang-with-quickpixmapreader.patch` | Fedora, `7214a32024be` (dev, change 777121) | David Edmundson |
| `0001-FolderListModel-resolve-a-file-URL-to-its-local-path.patch` | mine, for QTBUG-150838 and QTBUG-96019 | seilent |

`0001`: `resolvePath()` took the local path of a folder URL and parsed it as a URL again, so `Ab%20cd` listed `Ab cd`,
`Ef#gh` listed `Ef` and `Ij?kl` listed `Ij`, and the model watched that other folder. A `file:` URL now resolves to its
local path, and `setFolder()` stops watching the old folder by the same resolved path. Other schemes resolve as before.
QTBUG-150838 affects 6.12, open with no fix version on 2026-12-06; QTBUG-96019 is the `%` case. The package goes once
Fedora's qtdeclarative has the fix.

`folderlistmodel-decoys.sh` runs the built `qml` in `%check` on `Ab%20cd`, `Ef#gh` and `Ij?kl` beside the decoys
`Ab cd`, `Ef` and `Ij`: each lists its own file, sees a file written into it, ignores a file written into its decoy,
and stops watching a folder it left.
