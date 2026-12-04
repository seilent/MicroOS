#!/usr/bin/env bash
set -euo pipefail

fail() { echo "wallpaper-colors: $*" >&2; exit 1; }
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
    "$wc/.config/quickshell/ii/scripts/colors/switchwall.sh" --image "$wc/walls/wall.png" --mode dark > "$tmp/$1.log" 2>&1 || true
  ! grep -Eq 'unexpected argument|ModuleNotFoundError|Traceback|Could not auto-detect|kde-material-you-colors' "$tmp/$1.log" \
    || fail "switchwall.sh $1: $(cat "$tmp/$1.log")"
}
gen=$wc/.local/state/quickshell/user/generated
switch single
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
switch multi
grep -q '^applied:' "$tmp/multi.log" || fail "multiseed_colors.py did not run: $(cat "$tmp/multi.log")"
jq -e 'length == 49 and all(.[]; test("^#[0-9a-fA-F]{6}$"))' "$gen/colors.json" > /dev/null || fail "multiseed colors.json"
pics="$wc/Pictures/Qr st, Uv wx./Yz ab! 9%"
names=(試験画像.png 'Cd 50%.png' 'Ef%20gh.png' 'Ij {kl}.png' 'Mn #op.png' 'Qr $s&t+u=v@w:x.png')
files=()
mkdir -p "$pics"
for n in "${names[@]}"; do
  cp "$wc/walls/wall.png" "$pics/$n"
  files+=("$pics/$n")
done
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
        property url directory: Qt.resolvedUrl(Quickshell.env("PROBE_DIR"))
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
python3 - "${files[@]}" > "$tmp/glib.txt" <<'PY'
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
env -i "${penv[@]}" PROBE_DIR="$tmp/none" timeout 60 qs -p "$tp/ii/probe.qml" > "$tp/none.log" 2>&1 \
  || fail "qs thumbnail probe on a missing folder: $(cat "$tp/none.log")"
for w in 'thumbgen exited with code 1' 'thumbgen: .* \| ERROR +\| ' "thumbgen: ValueError: $tmp/none doesn't exist"; do
  grep -qE "WARN.*\[Wallpapers\] $w" "$tp/none.log" || fail "no warning $w on a missing folder: $(cat "$tp/none.log")"
done
