#!/usr/bin/env bash
set -euo pipefail

fail() { echo "wallpaper-colors: $*" >&2; exit 1; }
[[ -v WALLPAPER_COLORS_NS ]] || exec env WALLPAPER_COLORS_NS=1 unshare --user --map-root-user --mount sh -c 'mount -t tmpfs tmpfs /tmp && exec "$@"' sh "$BASH" "$0" "$@"
echo "wallpaper-colors: the picker grid probe loads Directories, which clears /tmp/quickshell/media, so the script runs in its own user and mount namespace with a tmpfs /tmp"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
venv=/usr/lib/microos/ii-venv
scss_names='$darkmode $transparent $primary_paletteKeyColor $secondary_paletteKeyColor $tertiary_paletteKeyColor $neutral_paletteKeyColor $neutral_variant_paletteKeyColor $background $onBackground $surface $surfaceDim $surfaceBright $surfaceContainerLowest $surfaceContainerLow $surfaceContainer $surfaceContainerHigh $surfaceContainerHighest $onSurface $surfaceVariant $onSurfaceVariant $inverseSurface $inverseOnSurface $outline $outlineVariant $shadow $scrim $surfaceTint $primary $onPrimary $primaryContainer $onPrimaryContainer $inversePrimary $secondary $onSecondary $secondaryContainer $onSecondaryContainer $tertiary $onTertiary $tertiaryContainer $onTertiaryContainer $error $onError $errorContainer $onErrorContainer $primaryFixed $primaryFixedDim $onPrimaryFixed $onPrimaryFixedVariant $secondaryFixed $secondaryFixedDim $onSecondaryFixed $onSecondaryFixedVariant $tertiaryFixed $tertiaryFixedDim $onTertiaryFixed $onTertiaryFixedVariant $success $onSuccess $successContainer $onSuccessContainer $term0 $term1 $term2 $term3 $term4 $term5 $term6 $term7 $term8 $term9 $term10 $term11 $term12 $term13 $term14 $term15'
wc=$tmp/home
mkdir -p "$wc/bin" "$wc/walls"
cat > "$wc/bin/hyprctl" <<'SH'
#!/bin/sh
case "$*" in
  "monitors -j") echo '[{"name":"DSI-1","focused":true,"scale":1,"x":0,"y":0,"width":2560,"height":1600}]' ;;
  "cursorpos -j") echo '{"x":0,"y":0}' ;;
esac
SH
cat > "$wc/bin/gsettings" <<'SH'
#!/bin/sh
[ "$1" = get ] && echo "'prefer-dark'"
exit 0
SH
chmod 755 "$wc/bin/hyprctl" "$wc/bin/gsettings"
env -i HOME="$wc" PATH=/usr/bin:/bin /usr/libexec/microos/microos-ii-seed > "$tmp/seed.log" 2>&1
! grep -q incomplete "$tmp/seed.log" || fail "ii seed: $(cat "$tmp/seed.log")"
settings=$wc/.config/illogical-impulse/config.json
[[ $(< "$settings") == '{}' ]] || fail "seeded config.json: $(cat "$settings")"
"$venv/bin/python" - "$wc/walls/wall.png" <<'PY'
import sys
from PIL import Image
im = Image.new("RGB", (2560, 1600), (32, 96, 160))
im.paste((200, 120, 40), (0, 0, 1280, 1600))
im.save(sys.argv[1])
PY
probe=$tmp/probe
mkdir -p "$probe/cfg" "$probe/run"
chmod 700 "$probe/run"
cat > "$probe/config.json" <<'JSON'
{"appearance":{"extraBackgroundTint":false,"palette":{"type":"scheme-fidelity","multiSeed":true},"wallpaperTheming":{"enableAppsAndShell":true,"enableQtApps":true,"enableTerminal":false}},"background":{"wallpaperPath":"/probe/wall.png"}}
JSON
blocks=$(awk '/^            property JsonObject (appearance|background): JsonObject \{$/ { on = 1 } on { print } on && /^            }$/ { on = 0 }' \
  /usr/share/microos/quickshell/ii/modules/common/Config.qml)
[[ $(grep -c '^            property JsonObject' <<< "$blocks") == 2 ]] || fail "Config.qml appearance and background blocks: $blocks"
{
  cat <<'QML'
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
    FileView {
        id: view
        property bool ready: false
        path: Quickshell.env("PROBE_CONFIG")
        onLoaded: ready = true
        onLoadFailed: error => {
            console.info("probe: load failed " + error)
            Qt.quit()
        }

        JsonAdapter {
            id: options
QML
  printf '%s\n' "$blocks"
  cat <<'QML'
        }
    }

    Timer {
        interval: 100
        running: true
        repeat: true
        onTriggered: {
            if (!view.ready)
                return
            const o = options
            console.info("probe: " + JSON.stringify({
                type: o.appearance.palette.type,
                multiSeed: o.appearance.palette.multiSeed,
                enableTerminal: o.appearance.wallpaperTheming.enableTerminal,
                extraBackgroundTint: o.appearance.extraBackgroundTint,
                wallpaperPath: o.background.wallpaperPath
            }))
            Qt.quit()
        }
    }
}
QML
} > "$probe/cfg/probe.qml"
env -i HOME="$probe" XDG_RUNTIME_DIR="$probe/run" PATH=/usr/bin:/bin QT_QPA_PLATFORM=offscreen PROBE_CONFIG="$probe/config.json" \
  timeout 60 qs -p "$probe/cfg/probe.qml" > "$probe/qs.log" 2>&1 || fail "qs config probe: $(cat "$probe/qs.log")"
[[ $(sed -n 's/.*probe: //p' "$probe/qs.log") == '{"type":"scheme-fidelity","multiSeed":true,"enableTerminal":false,"extraBackgroundTint":false,"wallpaperPath":"/probe/wall.png"}' ]] \
  || fail "config.json with enableQtApps lost settings: $(cat "$probe/qs.log")"
! grep -E 'ERROR|WARN' "$probe/qs.log" | grep -qiE 'probe\.qml|JsonAdapter|config\.json' \
  || fail "config.json with enableQtApps: $(cat "$probe/qs.log")"
switch() {
  env -i HOME="$wc" PATH="$wc/bin:/usr/bin:/bin" ILLOGICAL_IMPULSE_VIRTUAL_ENV="$venv" \
    "$wc/.config/quickshell/ii/scripts/colors/switchwall.sh" --image "$2" --mode dark > "$tmp/$1.log" 2>&1 || true
  ! grep -Eq 'unexpected argument|ModuleNotFoundError|Traceback|Could not auto-detect|kde-material-you-colors' "$tmp/$1.log" \
    || fail "switchwall.sh $1: $(cat "$tmp/$1.log")"
}
gen=$wc/.local/state/quickshell/user/generated
switch single "$wc/walls/wall.png"
jq -e 'length == 49 and all(.[]; test("^#[0-9a-fA-F]{6}$"))' "$gen/colors.json" > /dev/null \
  || fail "colors.json: $(head -c 400 "$gen/colors.json" 2>&1)"
[[ $(cut -d: -f1 "$gen/material_colors.scss" | paste -sd' ') == "$scss_names" ]] \
  || fail "material_colors.scss: $(head -c 400 "$gen/material_colors.scss")"
grep -qx '\$darkmode: True;' "$gen/material_colors.scss" || fail "material_colors.scss is not dark"
ov=$(jq -r .outline_variant "$gen/colors.json")
grep -qF "rgba(${ov#\#}77)" "$wc/.config/hypr/hyprland/colors.lua" || fail "colors.lua does not hold outline_variant $ov"
kde=$wc/.local/share/color-schemes/Matugen.colors
win=$(sed -n '/^\[Colors:Window\]$/,/^\[/s/^BackgroundNormal=//p' "$kde")
[[ $win == "$(jq -r .surface_container "$gen/colors.json")" ]] || fail "Matugen.colors Window is $win"
grep -qx 'Name=Matugen' "$kde" || fail "Matugen.colors has no Name"
jq '.appearance.palette.multiSeed = true | .appearance.palette.type = "scheme-fidelity"
  | .appearance.wallpaperTheming.enableQtApps = true' "$settings" > "$tmp/c.json"
mv "$tmp/c.json" "$settings"
switch multi "$wc/walls/wall.png"
grep -q '^applied:' "$tmp/multi.log" || fail "multiseed_colors.py did not run: $(cat "$tmp/multi.log")"
jq -e 'length == 49 and all(.[]; test("^#[0-9a-fA-F]{6}$"))' "$gen/colors.json" > /dev/null || fail "multiseed colors.json"
pics="$wc/Pictures/Qr st, Uv wx./Yz ab! 9%"
names=(試験画像.png 'Cd 50%.png' 'Ef%20gh.png' 'Ij {kl}.png' 'Mn #op.png' 'Qr $s&t+u=v@w:x.png' 'St;uv.png')
files=()
mkdir -p "$pics"
for n in "${names[@]}"; do
  cp "$wc/walls/wall.png" "$pics/$n"
  files+=("$pics/$n")
done
"$venv/bin/python" - "$tmp/small.png" "$tmp/large.png" <<'PY'
import sys
from PIL import Image
Image.new("RGB", (48, 48), (200, 40, 40)).save(sys.argv[1])
Image.new("RGB", (256, 256), (40, 40, 200)).save(sys.argv[2])
PY
fd=$wc/Pictures
real=('Ab%20cd' 'Ef#gh' 'Ij?kl')
decoy=('Ab cd' Ef Ij)
dirs=()
decoys=()
pngs=()
for i in "${!real[@]}"; do
  mkdir "$fd/${real[i]}" "$fd/${decoy[i]}"
  cp "$tmp/small.png" "$fd/${real[i]}/in.png"
  cp "$tmp/large.png" "$fd/${decoy[i]}/in.png"
  cp "$tmp/large.png" "$fd/${decoy[i]}/decoy.png"
  dirs+=("$fd/${real[i]}")
  decoys+=("$fd/${decoy[i]}")
  pngs+=("$fd/${real[i]}/in.png")
done
mv "$gen/colors.json" "$tmp/colors.wall.json"
switch applied "${pngs[1]}"
[[ $(jq -r .background.wallpaperPath "$settings") == "${pngs[1]}" ]] \
  || fail "switchwall.sh on ${real[1]}/in.png: config.json background $(jq -c .background "$settings")"
jq -e 'length == 49 and all(.[]; test("^#[0-9a-fA-F]{6}$"))' "$gen/colors.json" > /dev/null \
  || fail "colors.json from ${real[1]}/in.png: $(head -c 400 "$gen/colors.json" 2>&1)"
thumb=$(awk '/^    property string thumbnailPath: \{$/ { on = 1 } on { print } on && /^    }$/ { on = 0 }' \
  /usr/share/microos/quickshell/ii/modules/common/widgets/ThumbnailImage.qml)
[[ $(grep -c 'Directories\.genericCache' <<< "$thumb") == 1 ]] || fail "ThumbnailImage.qml thumbnailPath block: $thumb"
tg=$(awk '/^    function generateThumbnail\(/ { on = 1 } on { print } on && /^    }$/ && ++n == 2 { on = 0 }' \
  /usr/share/microos/quickshell/ii/services/Wallpapers.qml)
[[ $(grep -c '^    function generateThumbnail(\|^        id: thumbgenProc$' <<< "$tg") == 2 ]] \
  || fail "Wallpapers.qml generateThumbnail and thumbgenProc blocks: $tg"
tp=$tmp/thumbprobe
mkdir -p "$tp/run" "$tp/ii/modules/common/functions"
chmod 700 "$tp/run"
cp /usr/share/microos/quickshell/ii/modules/common/functions/FileUtils.qml "$tp/ii/modules/common/functions/"
{
  cat <<'QML'
import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common.functions

ShellRoot {
    Item {
        id: root
        property url directory: FileUtils.fileUrl(Quickshell.env("PROBE_DIR"))
        property string thumbgenScriptPath: Quickshell.env("PROBE_THUMBGEN")
        property real thumbnailGenerationProgress: 0
        property int files: 0
        signal thumbnailGenerated(directory: string)
        signal thumbnailGeneratedFile(filePath: string)
        onThumbnailGeneratedFile: root.files++
        onThumbnailGenerated: dir => {
            console.info("probe: " + JSON.stringify({ directory: dir, progress: root.thumbnailGenerationProgress, files: root.files }))
            for (let i = 0; i < thumbs.count; i++)
                console.info("probe thumb: " + thumbs.itemAt(i).thumbnailPath)
            Qt.quit()
        }
        Component.onCompleted: root.generateThumbnail("normal")

        Repeater {
            id: thumbs
            model: Quickshell.env("PROBE_IMAGES").split("\n")

            Item {
                required property string modelData
                property string sourcePath: modelData
                property string thumbnailSizeName: "normal"
QML
  sed 's/Directories\.genericCache/Quickshell.env("PROBE_CACHE")/' <<< "$thumb"
  cat <<'QML'
            }
        }

QML
  printf '%s\n' "$tg"
  cat <<'QML'
    }
}
QML
} > "$tp/ii/probe.qml"
penv=(HOME="$wc" XDG_RUNTIME_DIR="$tp/run" PATH=/usr/bin:/bin QT_QPA_PLATFORM=offscreen LANG=C.UTF-8
  QT_LOGGING_RULES=qml.debug=true ILLOGICAL_IMPULSE_VIRTUAL_ENV="$venv" PROBE_THUMBGEN="$wc/.config/quickshell/ii/scripts/thumbnails/thumbgen-venv.sh"
  PROBE_IMAGES="$(printf '%s\n' "${files[@]}")" PROBE_CACHE="$wc/.cache")
env -i "${penv[@]}" PROBE_DIR="$pics" timeout 60 qs -p "$tp/ii/probe.qml" > "$tp/qs.log" 2>&1 \
  || fail "qs thumbnail probe: $(cat "$tp/qs.log")"
jq -e --arg d "$pics" --argjson n "${#names[@]}" '.directory == $d and .progress == 1 and .files == $n' \
  <<< "$(sed -n 's/.*probe: //p' "$tp/qs.log")" > /dev/null || fail "Wallpapers thumbgen run: $(cat "$tp/qs.log")"
! grep -qE '\[Wallpapers\] thumbgen( exited|: Found)' "$tp/qs.log" || fail "Wallpapers warns on a clean run: $(cat "$tp/qs.log")"
made=("$wc"/.cache/thumbnails/normal/*.png)
[[ ${#made[@]} == "${#names[@]}" ]] || fail "thumbnails: ${made[*]}, $(cat "$tp/qs.log" /tmp/thumbgen.log 2>&1)"
python3 - "${files[@]}" "${pngs[0]}" > "$tmp/glib.txt" <<'PY'
import hashlib, sys
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio
for f in sys.argv[1:]:
    print(hashlib.md5(Gio.File.new_for_path(f).get_uri().encode()).hexdigest())
PY
mapfile -t want < "$tmp/glib.txt"
mapfile -t got < <(sed -n 's/.*probe thumb: //p' "$tp/qs.log")
[[ ${#got[@]} == "${#names[@]}" ]] || fail "ThumbnailImage paths: $(cat "$tp/qs.log")"
for i in "${!names[@]}"; do
  t=$wc/.cache/thumbnails/normal/${want[i]}.png
  [[ ${got[i]} == "$t" && -s $t ]] || fail "${names[i]}: ThumbnailImage reads ${got[i]}, GLib names $t: ${made[*]}"
done
env -i "${penv[@]}" PROBE_DIR="${dirs[0]}" PROBE_IMAGES="${pngs[0]}" timeout 60 qs -p "$tp/ii/probe.qml" > "$tp/real.log" 2>&1 \
  || fail "qs thumbnail probe on ${real[0]}: $(cat "$tp/real.log")"
jq -e --arg d "${dirs[0]}" '.directory == $d and .progress == 1 and .files == 1' \
  <<< "$(sed -n 's/.*probe: //p' "$tp/real.log")" > /dev/null || fail "Wallpapers thumbgen run on ${real[0]}: $(cat "$tp/real.log")"
t=$wc/.cache/thumbnails/normal/${want[-1]}.png
rt=$(sed -n 's/.*probe thumb: //p' "$tp/real.log")
[[ $rt == "$t" && -s $t ]] || fail "${real[0]}/in.png: ThumbnailImage reads $rt, GLib names $t: $(cat "$tp/real.log")"
env -i "${penv[@]}" PROBE_DIR="$tmp/none" timeout 60 qs -p "$tp/ii/probe.qml" > "$tp/none.log" 2>&1 \
  || fail "qs thumbnail probe on a missing folder: $(cat "$tp/none.log")"
for w in 'thumbgen exited with code 1' 'thumbgen: .* \| ERROR +\| ' "thumbgen: ValueError: $tmp/none doesn't exist"; do
  grep -qE "WARN.*\[Wallpapers\] $w" "$tp/none.log" || fail "no warning $w on a missing folder: $(cat "$tp/none.log")"
done
di=$(sed -n '/^ *if (\[Directories\.[a-z]*, .*\]\.some(dir => /s/Directories\.[a-z]*/xdg/gp' \
  /usr/share/microos/quickshell/ii/modules/common/widgets/DirectoryIcon.qml)
[[ $(wc -l <<< "$di") == 1 && $di == *'[xdg, xdg, xdg, xdg, xdg].some(dir => '* ]] || fail "DirectoryIcon.qml XDG folder check: $di"
df=$(sed -n '/^    property url defaultFolder: /s/Directories\.pictures/String(root.xdgUrl)/p' /usr/share/microos/quickshell/ii/services/Wallpapers.qml)
[[ $(wc -l <<< "$df") == 1 && $df == *'String(root.xdgUrl)'* ]] || fail "Wallpapers.qml defaultFolder: $df"
{
  cat <<'QML'
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import qs.modules.common.functions

ShellRoot {
    Item {
        id: root
        property url xdgUrl: FileUtils.fileUrl(Quickshell.env("PROBE_XDG"))
QML
  printf '%s\n' "$df"
  cat <<'QML'

        function named(xdg, filePath) {
            const fileModelData = { filePath: filePath }
QML
  printf '%s\n' "$di"
  cat <<'QML'
                return true
            return false
        }

        Repeater {
            id: paths
            model: Quickshell.env("PROBE_PATHS").split("\n")

            Item {
                required property string modelData
                property url value: FileUtils.fileUrl(modelData)
            }
        }

        Repeater {
            id: folders
            model: Quickshell.env("PROBE_FOLDERS").split("\n")

            Item {
                required property string modelData
                property alias list: fm

                FolderListModel {
                    id: fm
                    showDirs: false
                    folder: FileUtils.fileUrl(modelData)
                }
            }
        }

        Timer {
            interval: 100
            running: true
            repeat: true
            onTriggered: {
                for (let i = 0; i < folders.count; i++) {
                    if (folders.itemAt(i).list.status !== FolderListModel.Ready)
                        return
                }
                for (let i = 0; i < paths.count; i++) {
                    const p = paths.itemAt(i)
                    const u = FileUtils.fileUrl(p.modelData)
                    console.info("probe url: " + JSON.stringify({ url: u, back: FileUtils.localPath(u), backUrl: FileUtils.localPath(p.value) }))
                }
                for (let i = 0; i < folders.count; i++) {
                    const m = folders.itemAt(i).list
                    const files = []
                    for (let j = 0; j < m.count; j++)
                        files.push(m.get(j, "fileName"))
                    console.info("probe list: " + JSON.stringify(files))
                }
                console.info("probe parent: " + JSON.stringify(["/x.png", "/Mn op/x.png"].map(p => FileUtils.parentDirectory(p))))
                console.info("probe default: " + FileUtils.localPath(root.defaultFolder))
                console.info("probe named: " + JSON.stringify([root.named(String(root.xdgUrl), Quickshell.env("PROBE_XDG")), root.named(String(root.xdgUrl), Quickshell.env("PROBE_DECOY"))]))
                Qt.quit()
            }
        }
    }
}
QML
} > "$tp/ii/urls.qml"
paths=("${files[@]}" "${dirs[@]}")
env -i "${penv[@]}" PROBE_PATHS="$(printf '%s\n' "${paths[@]}")" PROBE_FOLDERS="$(printf '%s\n' "${dirs[@]}")" \
  PROBE_XDG="${dirs[0]}" PROBE_DECOY="${decoys[0]}" timeout 60 qs -p "$tp/ii/urls.qml" > "$tp/urls.log" 2>&1 || fail "qs FileUtils probe: $(cat "$tp/urls.log")"
python3 - "${paths[@]}" > "$tmp/uris.txt" <<'PY'
import sys
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio
for f in sys.argv[1:]:
    print(Gio.File.new_for_path(f).get_uri())
PY
mapfile -t uris < "$tmp/uris.txt"
mapfile -t got < <(sed -n 's/.*probe url: //p' "$tp/urls.log")
[[ ${#got[@]} == "${#paths[@]}" ]] || fail "FileUtils paths: $(cat "$tp/urls.log")"
for i in "${!paths[@]}"; do
  jq -e --arg p "${paths[i]}" --arg u "${uris[i]}" '.url == $u and .back == $p and .backUrl == $p' <<< "${got[i]}" > /dev/null \
    || fail "${paths[i]}: FileUtils gives ${got[i]}, GLib names ${uris[i]}"
done
[[ $(sed -n 's/.*probe list: //p' "$tp/urls.log") == $'["in.png"]\n["in.png"]\n["in.png"]' ]] \
  || fail "FolderListModel at FileUtils.fileUrl lists another folder: $(cat "$tp/urls.log")"
[[ $(sed -n 's/.*probe parent: //p' "$tp/urls.log") == '["/","/Mn op"]' ]] || fail "FileUtils.parentDirectory: $(cat "$tp/urls.log")"
[[ $(sed -n 's/.*probe named: //p' "$tp/urls.log") == '[true,false]' ]] \
  || fail "DirectoryIcon XDG folder check at ${real[0]}: $(cat "$tp/urls.log")"
[[ $(sed -n 's/.*probe default: //p' "$tp/urls.log") == "${dirs[0]}/Wallpapers" ]] \
  || fail "Wallpapers defaultFolder under ${real[0]}: $(cat "$tp/urls.log")"
ed=$(sed -n '/^    property alias directory: folderModel\.folder$/p; /^    readonly property string effectiveDirectory: /p' \
  /usr/share/microos/quickshell/ii/services/Wallpapers.qml)
vd=$(awk 'prev == "    Process {" && $0 == "        id: validateDirProc" { on = 1; print prev } on { print } on && /^    }$/ && ++n == 2 { on = 0 } { prev = $0 }' \
  /usr/share/microos/quickshell/ii/services/Wallpapers.qml)
[[ $(grep -c '^    property alias directory: \|^    readonly property string effectiveDirectory: \|^        id: validateDirProc$\|^    function setDirectory(path) {$' <<< "$ed"$'\n'"$vd") == 4 ]] \
  || fail "Wallpapers.qml directory, effectiveDirectory, validateDirProc and setDirectory blocks: $ed $vd"
qt=$(sed -n 's/^ *toggled: Wallpapers\./property bool toggled: root./p' \
  /usr/share/microos/quickshell/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml)
[[ $(wc -l <<< "$qt") == 1 && $qt == 'property bool toggled: root.effectiveDirectory === '* ]] \
  || fail "WallpaperSelectorContent.qml quick dir toggle: $qt"
{
  cat <<'QML'
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import qs.modules.common.functions

ShellRoot {
    Item {
        id: root
QML
  printf '%s\n' "$ed"
  cat <<'QML'
        property var folders: Quickshell.env("PROBE_FOLDERS").split("\n")
        property var decoys: Quickshell.env("PROBE_DECOYS").split("\n")
        property int step: -1
        property string sent
        property int readies: 0
        property int exits: 0
        property var marks: []

        function targets() {
            const d = root.effectiveDirectory
            return [root.folders[0], d, FileUtils.fileUrl(root.folders[1]), d, root.folders[2], d, root.folders[0] + "/in.png", Quickshell.env("PROBE_TYPED")]
        }

        FolderListModel {
            id: folderModel
            folder: FileUtils.fileUrl(Quickshell.env("PROBE_DIR"))
            showDirs: false
            onStatusChanged: if (status === FolderListModel.Ready) root.readies++
        }

        Connections {
            target: validateDirProc
            function onExited() {
                root.exits++
            }
        }

        Repeater {
            id: quickDirs
            model: root.folders.concat(root.decoys).map(p => ({ path: FileUtils.fileUrl(p) }))

            Item {
                required property var modelData
QML
  printf '%s\n' "$qt"
  cat <<'QML'
            }
        }

        Timer {
            interval: 100
            running: true
            repeat: true
            onTriggered: {
                if (root.step < 0 && root.readies === 0)
                    return
                if (root.step >= 0) {
                    if (root.exits === root.marks[0] || (String(folderModel.folder) !== root.marks[1] && root.readies === root.marks[2]))
                        return
                    const files = []
                    for (let i = 0; i < folderModel.count; i++)
                        files.push(folderModel.get(i, "fileName"))
                    const toggled = []
                    for (let i = 0; i < quickDirs.count; i++)
                        toggled.push(quickDirs.itemAt(i).toggled)
                    console.info("probe dir: " + JSON.stringify({ set: root.sent, effective: root.effectiveDirectory, files: files, toggled: toggled }))
                }
                if (++root.step === root.targets().length) {
                    Qt.quit()
                    return
                }
                root.marks = [root.exits, String(folderModel.folder), root.readies]
                root.sent = root.targets()[root.step]
                root.setDirectory(root.sent)
            }
        }

QML
  printf '%s\n' "$vd"
  cat <<'QML'
    }
}
QML
} > "$tp/ii/picker.qml"
env -i "${penv[@]}" PROBE_DIR="$wc/walls" PROBE_FOLDERS="$(printf '%s\n' "${dirs[@]}")" PROBE_DECOYS="$(printf '%s\n' "${decoys[@]}")" \
  PROBE_TYPED="${dirs[0]}/../${real[1]}/./" timeout 60 qs -p "$tp/ii/picker.qml" > "$tp/picker.log" 2>&1 || fail "qs picker probe: $(cat "$tp/picker.log")"
want=("${dirs[0]}" "${dirs[0]}" "${dirs[1]}" "${dirs[1]}" "${dirs[2]}" "${dirs[2]}" "${dirs[0]}" "${dirs[1]}")
on=(0 0 1 1 2 2 0 1)
mapfile -t got < <(sed -n 's/.*probe dir: //p' "$tp/picker.log")
[[ ${#got[@]} == "${#want[@]}" ]] || fail "picker steps: $(cat "$tp/picker.log")"
for i in "${!want[@]}"; do
  jq -e --arg d "${want[i]}" '.effective == $d and .files == ["in.png"]' <<< "${got[i]}" > /dev/null \
    || fail "setDirectory to ${want[i]}: ${got[i]}"
  jq -e --argjson on "${on[i]}" '.toggled == [range(6) | . == $on]' <<< "${got[i]}" > /dev/null \
    || fail "quick dir toggle in ${want[i]}: ${got[i]}"
done
drawn=(modules/ii/wallpaperSelector/CropPreview.qml modules/ii/background/Background.qml modules/common/Appearance.qml
  modules/settings/QuickConfig.qml modules/waffle/polkit/WPolkitContent.qml modules/waffle/lock/WaffleLock.qml
  modules/waffle/background/WaffleBackground.qml modules/waffle/taskView/TaskViewWorkspace.qml)
binds=()
for f in "${drawn[@]}"; do
  b=$(sed -n -E '/^ *source: .*(root\.path|wallpaperPath)/p' "/usr/share/microos/quickshell/ii/$f")
  [[ -n $b && $(wc -l <<< "$b") == 1 ]] || fail "$f wallpaper source: $b"
  imp='import qs.modules.common.functions'
  if [[ $b == *CF.FileUtils* ]]; then imp+=' as CF'; fi
  grep -qxF "$imp" "/usr/share/microos/quickshell/ii/$f" || fail "$f has no $imp"
  binds+=("$(sed -e 's/^ *//' -e 's/root\.path/modelData/' -e 's/bgRoot\.wallpaperSafetyTriggered/false/' -e 's/bgRoot\.wallpaperPath/modelData/' \
    -e 's/wallpaperIsVideo/false/' -e 's/Config\.options\.background\.\(wallpaperPath\|thumbnailPath\)/modelData/g' <<< "$b")")
done
{
  cat <<'QML'
import QtQuick
import Quickshell
import qs.modules.common.functions
import qs.modules.common.functions as CF

ShellRoot {
    Item {
        id: shown

QML
  for i in "${!drawn[@]}"; do
    cat <<'QML'
        Repeater {
            model: Quickshell.env("PROBE_IMAGES").split("\n")

            Image {
                required property string modelData
QML
    printf '                property string drawn: "%s"\n                %s\n' "${drawn[i]}" "${binds[i]}"
    cat <<'QML'
            }
        }

QML
  done
  cat <<'QML'
        Timer {
            interval: 100
            running: true
            repeat: true
            onTriggered: {
                const images = []
                for (let i = 0; i < shown.children.length; i++) {
                    if (shown.children[i].drawn !== undefined)
                        images.push(shown.children[i])
                }
                if (images.some(im => im.status === Image.Loading))
                    return
                for (const im of images)
                    console.info("probe draw: " + JSON.stringify({ file: im.drawn, path: im.modelData, source: String(im.source), status: im.status, width: im.implicitWidth }))
                Qt.quit()
            }
        }
    }
}
QML
} > "$tp/ii/draw.qml"
env -i "${penv[@]}" PROBE_IMAGES="$(printf '%s\n' "${pngs[@]}")" timeout 60 qs -p "$tp/ii/draw.qml" > "$tp/draw.log" 2>&1 \
  || fail "qs wallpaper draw probe: $(cat "$tp/draw.log")"
mapfile -t got < <(sed -n 's/.*probe draw: //p' "$tp/draw.log")
[[ ${#got[@]} == $(( ${#drawn[@]} * ${#pngs[@]} )) ]] || fail "wallpaper draws: $(cat "$tp/draw.log")"
for g in "${got[@]}"; do
  jq -e '.status == 1 and .width == 48' <<< "$g" > /dev/null || fail "wallpaper drawn from another file than its own: $g"
done
sel=$tp/sel
cp -r /usr/share/microos/quickshell/ii "$sel"
idle=$sel/services/Idle.qml
grep -qx '        window: PanelWindow {' "$idle" || fail "no inhibitor PanelWindow to cut in services/Idle.qml"
sed -i '/^        window: PanelWindow {$/,/^        }$/d' "$idle"
! grep -q PanelWindow "$idle" || fail "services/Idle.qml still has a PanelWindow after the cut"
mkdir "$wc/Pictures/Wallpapers"
cp "$wc/walls/wall.png" "$wc/Pictures/Wallpapers/wall.png"
cat > "$sel/probe.qml" <<'QML'
import QtQuick
import Quickshell
import qs.modules.common
import qs.services
import qs.modules.ii.wallpaperSelector

ShellRoot {
    id: probe
    property int generated: 0

    function holding(item, key) {
        if (item[key] !== undefined)
            return item
        for (let i = 0; i < item.children.length; i++) {
            const found = probe.holding(item.children[i], key)
            if (found)
                return found
        }
        return null
    }

    Connections {
        target: Wallpapers
        function onThumbnailGenerated() {
            probe.generated++
        }
    }

    Loader {
        id: picker
        active: false
        sourceComponent: FloatingWindow {
            visible: true
            implicitWidth: Appearance.sizes.wallpaperSelectorWidth
            implicitHeight: Appearance.sizes.wallpaperSelectorHeight

            WallpaperSelectorContent {
                anchors.fill: parent
            }
        }
    }

    Timer {
        interval: 100
        running: true
        repeat: true
        onTriggered: {
            if (!picker.active) {
                picker.active = true
                return
            }
            const tile = probe.holding(picker.item.contentItem, "thumbnailPath")
            if (probe.generated === 0 || Wallpapers.thumbnailGenerationRunning || !tile || tile.status === Image.Loading)
                return
            const grid = probe.holding(picker.item.contentItem, "cellWidth")
            console.info("probe grid: " + JSON.stringify({ dpr: picker.item.devicePixelRatio, cell: [grid.cellWidth, grid.cellHeight], sourceSize: [tile.sourceSize.width, tile.sourceSize.height], path: tile.thumbnailPath, status: tile.status }))
            Qt.quit()
        }
    }
}
QML
rm -rf "${wc:?}/.cache/thumbnails"
env -i "${penv[@]}" QT_SCALE_FACTOR=1.6 DBUS_SYSTEM_BUS_ADDRESS="unix:path=$tp/run/none" timeout 60 qs -p "$sel/probe.qml" > "$tp/grid.log" 2>&1 || fail "qs picker grid probe: $(cat "$tp/grid.log")"
grid=$(sed -n 's/.*probe grid: //p' "$tp/grid.log")
jq -e '.dpr == 1.6' <<< "$grid" > /dev/null || fail "picker at QT_SCALE_FACTOR=1.6 runs at another dpr: $(cat "$tp/grid.log")"
wrote=("$wc"/.cache/thumbnails/*/)
tile=$(jq -r '.path | ltrimstr("file://")' <<< "$grid")
[[ ${#wrote[@]} == 1 && -d ${wrote[0]} && $tile == "${wrote[0]}"*.png && -s $tile ]] && jq -e '.status == 1' <<< "$grid" > /dev/null \
  || fail "picker tile reads $tile, thumbgen wrote $(ls "$wc/.cache/thumbnails" 2>&1): $grid"
jq -e '({"normal": 128, "large": 256, "x-large": 512, "xx-large": 1024}[.path | split("/")[-2]]) >= (.sourceSize | max)' <<< "$grid" > /dev/null \
  || fail "picker tile at $tile is smaller than its $(jq -c .sourceSize <<< "$grid") device px"
