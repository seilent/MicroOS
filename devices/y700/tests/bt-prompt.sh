#!/usr/bin/env bash
set -euo pipefail

fail() { echo "bt-prompt: $*" >&2; exit 1; }
[[ -v BT_PROMPT_NS ]] || exec env BT_PROMPT_NS=1 unshare --user --map-root-user --mount sh -c 'mount -t tmpfs tmpfs /tmp && exec "$@"' sh "$BASH" "$0" "$@"
echo "bt-prompt: the probes load Config and through it Directories, which clears /tmp/quickshell/media, so the script runs in its own user and mount namespace with a tmpfs /tmp; offscreen software frames with wall time timers, and Idle's inhibitor window cut since offscreen has no PanelWindow backend; the Timer remainder wait is proven by code review, not by this test or the device round; the sidebar case loads SidebarRightContent with a stub BluetoothAgent, a stub Bluetooth adapter and no system bus, emits the quick panel signals, and sends Tab and Shift+Tab as QtTest key events; the probe's own focus moves use forceActiveFocus; the press path is the device round's; the Bluetooth dialog over a closing card is checked by z order, and its frames are the device round's; SidebarRight's cover logic (the close, hold and reopen on a fullscreen or special workspace, and the Overlay layer) is the device round's since it needs Hyprland's toplevels and socket2, except the fullscreen close and its hold with a prompt pending, which are checked here with PanelWindow and everything below it cut and fullscreen set by hand; whether keys reach a fullscreen app is the device round's"
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT

ii=/usr/share/microos/quickshell/ii
[[ -f $ii/modules/ii/sidebarRight/bluetoothDevices/BluetoothPrompt.qml ]] || fail "no BluetoothPrompt.qml in $ii"
cp -r "$ii" "$tmp/cfg"
idle=$tmp/cfg/services/Idle.qml
grep -qx '        window: PanelWindow {' "$idle" || fail "no inhibitor PanelWindow to cut in services/Idle.qml"
sed -i '/^        window: PanelWindow {$/,/^        }$/d' "$idle"
! grep -q PanelWindow "$idle" || fail "services/Idle.qml still has a PanelWindow after the cut"
mkdir -m 700 "$tmp/run"
cat > "$tmp/cfg/probe.qml" <<'QML'
import qs.modules.ii.sidebarRight.bluetoothDevices
import QtQuick
import Quickshell

ShellRoot {
    FloatingWindow {
        visible: true
        implicitWidth: 460
        implicitHeight: 400

        BluetoothPrompt {
            id: prompt
            width: 400
            prompt: ({"prompt": 1, "kind": "confirm", "device": "/probe", "name": "Probe", "passkey": "012345"})
        }
    }

    property real started: Date.now()
    property var swaps: []
    property var early: []
    property int arms: 0
    property int armSwaps: -1
    property real armTime: -1

    function restart() {
        arms += 1;
        swaps = [];
        early = [];
        armSwaps = -1;
        armTime = -1;
    }

    function report() {
        console.info("probe: " + JSON.stringify({
            "arms": arms,
            "swaps": swaps.length,
            "armSwaps": armSwaps,
            "armStartSinceFourth": swaps.length > 3 && prompt.armStart > 0 ? prompt.armStart - swaps[3] : null,
            "armSinceFourth": swaps.length > 3 && armTime >= 0 ? armTime - swaps[3] : null,
            "early": early,
            "armed": prompt.armed
        }));
        Qt.quit();
    }

    Connections {
        target: prompt.Window.window
        function onFrameSwapped() {
            swaps = [...swaps, Date.now()];
        }
    }

    Connections {
        target: prompt
        function onUnpaintedFramesChanged() {
            if (prompt.unpaintedFrames === 4)
                restart();
        }
        function onArmStartChanged() {
            if (prompt.armStart > 0)
                Qt.callLater(() => armSwaps = swaps.length);
        }
        function onArmedChanged() {
            if (prompt.armed && armTime < 0)
                armTime = Date.now();
        }
    }

    Timer {
        interval: 10
        running: true
        repeat: true
        onTriggered: {
            if (Date.now() - started > 10000) {
                report();
                return;
            }
            if (prompt.armStart === 0)
                return;
            if (armTime >= 0) {
                report();
                return;
            }
            const since = Date.now() - prompt.armStart;
            if (early.length === 0 || (early.length === 1 && since >= 250)) {
                const taken = since < 450;
                if (taken)
                    prompt.settleArm();
                early = [...early, {"at": since, "taken": taken, "armed": prompt.armed}];
            }
        }
    }
}
QML
env -i HOME="$tmp" XDG_RUNTIME_DIR="$tmp/run" PATH=/usr/bin:/bin QT_QPA_PLATFORM=offscreen \
  timeout 60 qs -p "$tmp/cfg/probe.qml" > "$tmp/qs.log" 2>&1 || fail "qs probe: $(cat "$tmp/qs.log")"
out=$(sed -n 's/.*probe: //p' "$tmp/qs.log")
[[ -n $out ]] || fail "no probe line: $(cat "$tmp/qs.log")"
python3 - "$out" <<'PY' || fail "arm: $out"
import json, sys
r = json.loads(sys.argv[1])
assert r["armSwaps"] == 4, r
assert 0 <= r["armStartSinceFourth"] <= 20, r
assert 499 <= r["armSinceFourth"] < 1500, ("499 is Date.now() millisecond rounding of 500", r)
assert any(e["taken"] for e in r["early"]), r
assert not any(e["armed"] for e in r["early"] if e["taken"]), r
PY
side=$tmp/side
cp -r "$tmp/cfg" "$side"
cat > "$side/services/BluetoothAgent.qml" <<'QML'
pragma Singleton

import QtQuick
import Quickshell

Singleton {
    property bool ready: false
    property list<var> prompts: []
    property string pairing: ""
    property bool screenOn: false
    property var failures: ({})
    property var calls: []
    signal prompted()

    function cancel(path) {
        calls = [...calls, ["cancel", path]];
    }
}
QML
mkdir "$side/stub"
cat > "$side/stub/Bluetooth.qml" <<'QML'
pragma Singleton

import QtQuick
import Quickshell

Singleton {
    property QtObject defaultAdapter: QtObject {
        property bool enabled: false
        property bool discovering: false
    }
}
QML
content=$side/modules/ii/sidebarRight/SidebarRightContent.qml
grep -qx 'import Quickshell.Bluetooth' "$content" || fail "no Quickshell.Bluetooth import to swap in SidebarRightContent.qml"
sed -i 's/^import Quickshell\.Bluetooth$/import qs.stub/' "$content"
cat > "$side/sidebar.qml" <<'QML'
import qs
import qs.modules.ii.sidebarRight
import qs.modules.ii.sidebarRight.bluetoothDevices
import qs.modules.common
import qs.services
import qs.stub
import QtQuick
import QtTest
import Quickshell

ShellRoot {
    FloatingWindow {
        visible: true
        implicitWidth: content.implicitWidth
        implicitHeight: 1000

        SidebarRightContent {
            id: content
            anchors.fill: parent
        }

        BluetoothDeviceItem {
            id: deviceItem
            visible: false
            width: 400
            expanded: true
            device: ({"dbusPath": "/probe/dev", "name": "Probe", "paired": false, "connected": false})
        }

        TestEvent {
            id: keys
        }
    }

    readonly property string style: Quickshell.env("PROBE_STYLE")
    readonly property var steps: ["openNightLightDialog", "prompt", "openWifiDialog", "openAudioOutputDialog", "openAudioInputDialog", "openNightLightDialog", "dismiss", "reshow", "dismiss", "settle", "reshow", "dismiss", "openBluetoothDialog", "clear", "openWifiDialog", "openAudioOutputDialog", "openAudioInputDialog", "openNightLightDialog", "dismissTop", "away", "openNightLightDialog", "dismissTop", "close", "open", "opener", "openWifiDialog", "dismissTop", "openBluetoothDialog", "item"]
    property real started: Date.now()
    property Item panel: null
    property var dialogs: []
    property Item bluetooth: null
    property Item nightLight: null
    property Item prompt: null
    property Item opener: null
    property int step: -1
    property var seen: []
    property real promptAt: 0
    property real shownAt: 0
    property var overlap: null
    property var reshow: null
    property var swaps: []
    property int armSwaps: -1
    property real armAt: 0
    property real armTime: -1
    property bool pressing: false

    function find(item, match) {
        for (let i = 0; i < item.children.length; i++) {
            const child = item.children[i];
            if (match(child))
                return child;
            const found = find(child, match);
            if (found)
                return found;
        }
        return null;
    }

    function holds(item, ancestor) {
        for (let it = item; it; it = it.parent) {
            if (it === ancestor)
                return true;
        }
        return false;
    }

    function trap() {
        pressing = true;
        const items = [];
        const stops = [];
        for (const back of [false, true]) {
            for (let i = 0; i < 12; i++) {
                keys.keyClick(back ? Qt.Key_Backtab : Qt.Key_Tab, back ? Qt.ShiftModifier : Qt.NoModifier, -1);
                const item = content.Window.activeFocusItem;
                if (!items.includes(item))
                    items.push(item);
                stops.push({"back": back, "stop": items.indexOf(item), "name": item === prompt ? "card" : item?.buttonText ?? "", "inside": holds(item, bluetooth.item)});
            }
        }
        pressing = false;
        return stops;
    }

    function deviceCases() {
        const path = deviceItem.device.dbusPath;
        const status = find(deviceItem, child => child.elide === Text.ElideRight && child.font.pixelSize === Appearance.font.pixelSize.smaller);
        const cancel = find(deviceItem, child => child.buttonText === "Cancel");
        const always = find(deviceItem, child => child.buttonText === "Always connect");
        const connect = find(deviceItem, child => child.buttonText === "Connect");
        const cases = [];
        const look = name => cases.push({"case": name, "status": status.text, "cancel": cancel.visible, "always": always.visible, "alwaysText": always.buttonText, "alwaysEnabled": always.enabled, "connect": connect.visible});
        BluetoothAgent.ready = false;
        look("unready");
        BluetoothAgent.ready = true;
        look("ready");
        BluetoothAgent.pairing = "/other";
        look("other");
        BluetoothAgent.pairing = path;
        look("pairing");
        cancel.clicked();
        BluetoothAgent.pairing = "";
        BluetoothAgent.failures = {[path]: {"step": "Pair", "error": "AuthenticationFailed"}};
        look("pair failed");
        BluetoothAgent.failures = {[path]: {"step": "Connect", "error": "ConnectionRefused"}};
        look("connect failed unpaired");
        deviceItem.device = Object.assign({}, deviceItem.device, {"paired": true});
        look("connect failed");
        deviceItem.device = Object.assign({}, deviceItem.device, {"connected": true});
        look("connected");
        BluetoothAgent.ready = false;
        look("paired unready");
        return {"cases": cases, "calls": BluetoothAgent.calls};
    }

    function focused() {
        const item = content.Window.activeFocusItem;
        const dialog = dialogs.find(dialog => dialog.item !== null && holds(item, dialog.item));
        if (dialog)
            return dialog.shownPropertyString;
        if (opener !== null && item === opener)
            return "opener";
        return item === content ? "root" : "other";
    }

    function zs() {
        const z = {};
        for (const dialog of dialogs)
            z[dialog.shownPropertyString] = dialog.z;
        return z;
    }

    function restart() {
        swaps = [];
        armSwaps = -1;
        armAt = 0;
        armTime = -1;
    }

    function report() {
        console.info("probe: " + JSON.stringify({"style": style, "panel": panel !== null, "seen": seen}));
        Qt.quit();
    }

    Connections {
        target: content.Window.window
        function onFrameSwapped() {
            swaps = [...swaps, Date.now()];
            if (overlap === null && steps[step] === "prompt" && swaps.length === 1 && prompt !== null && prompt.unpaintedFrames === 4)
                overlap = {"nightLight": nightLight.item !== null && nightLight.item.visible, "z": zs(), "since": Date.now() - promptAt};
        }
    }

    Connections {
        target: bluetooth
        function onItemChanged() {
            prompt = find(bluetooth, child => child.unpaintedFrames !== undefined);
        }
    }

    Connections {
        target: prompt
        function onUnpaintedFramesChanged() {
            if (prompt.unpaintedFrames === 4)
                restart();
        }
        function onArmStartChanged() {
            if (prompt.armStart === 0)
                return;
            armAt = prompt.armStart;
            Qt.callLater(() => armSwaps = swaps.length);
        }
        function onArmedChanged() {
            if (prompt.armed && armTime < 0)
                armTime = Date.now();
        }
    }

    Timer {
        interval: 50
        running: true
        repeat: true
        onTriggered: {
            if (pressing)
                return;
            if (Date.now() - started > 20000) {
                report();
                return;
            }
            if (step < 0) {
                panel = Config.ready ? find(content, child => child.styleName === style).item : null;
                if (panel === null)
                    return;
                for (let i = 0; i < content.children.length; i++) {
                    if (content.children[i].shownPropertyString !== undefined)
                        dialogs = [...dialogs, content.children[i]];
                }
                bluetooth = dialogs.find(dialog => dialog.shownPropertyString === "showBluetoothDialog");
                nightLight = dialogs.find(dialog => dialog.shownPropertyString === "showNightLightDialog");
                GlobalStates.sidebarRightOpen = true;
                BluetoothAgent.screenOn = true;
            } else {
                if (steps[step] === "prompt")
                    prompt = find(bluetooth, child => child.unpaintedFrames !== undefined);
                if (steps[step] === "settle" && bluetooth.item !== null)
                    return;
                const arming = steps[step] === "prompt" || steps[step] === "reshow";
                if (arming && armTime < 0 && Date.now() - shownAt < 5000)
                    return;
                const state = {
                    "after": steps[step],
                    "wifi": content.showWifiDialog,
                    "audioOutput": content.showAudioOutputDialog,
                    "audioInput": content.showAudioInputDialog,
                    "nightLight": content.showNightLightDialog,
                    "bluetooth": content.showBluetoothDialog,
                    "z": zs(),
                    "adapter": {"enabled": Bluetooth.defaultAdapter.enabled, "discovering": Bluetooth.defaultAdapter.discovering},
                    "focus": focused()
                };
                if (steps[step] === "prompt")
                    state.overlap = overlap;
                if (steps[step] === "item")
                    state.item = deviceCases();
                if (steps[step] === "reshow")
                    state.reshow = reshow;
                if (arming) {
                    state.rearm = {
                        "at": shownAt,
                        "swaps": swaps.length,
                        "armSwaps": armSwaps,
                        "armStart": armAt,
                        "armStartSinceFourth": swaps.length > 3 && armAt > 0 ? armAt - swaps[3] : null,
                        "armSinceFourth": swaps.length > 3 && armTime >= 0 ? armTime - swaps[3] : null
                    };
                }
                if (steps[step] === "prompt")
                    state.trap = trap();
                seen = [...seen, state];
            }
            step += 1;
            if (step === steps.length) {
                report();
                return;
            }
            if (steps[step] === "prompt") {
                promptAt = Date.now();
                BluetoothAgent.prompts = [{"prompt": 1, "kind": "confirm", "device": "/probe", "name": "Probe", "passkey": "012345"}];
                BluetoothAgent.prompted();
                shownAt = Date.now();
            } else if (steps[step] === "dismiss") {
                bluetooth.item.dismiss();
            } else if (steps[step] === "dismissTop") {
                content.focusDialog.item.dismiss();
            } else if (steps[step] === "away") {
                content.forceActiveFocus();
            } else if (steps[step] === "reshow") {
                const closing = bluetooth.active;
                panel.openWifiDialog();
                shownAt = Date.now();
                reshow = {"closing": closing, "prompt": prompt.prompt.prompt, "shown": prompt.shown, "armed": prompt.armed, "armStart": prompt.armStart};
            } else if (steps[step] === "clear") {
                BluetoothAgent.prompts = [];
            } else if (steps[step] === "close") {
                GlobalStates.sidebarRightOpen = false;
            } else if (steps[step] === "open") {
                GlobalStates.sidebarRightOpen = true;
            } else if (steps[step] === "item") {
                deviceItem.visible = true;
            } else if (steps[step] === "opener") {
                opener = find(panel, child => child.activeFocusOnTab && child.visible && child.enabled);
                opener.forceActiveFocus();
            } else {
                panel[steps[step]]();
            }
        }
    }
}
QML
mkdir -p "$tmp/.config/illogical-impulse"
for style in classic android; do
  printf '{"sidebar":{"quickToggles":{"style":"%s"}}}\n' "$style" > "$tmp/.config/illogical-impulse/config.json"
  env -i HOME="$tmp" XDG_RUNTIME_DIR="$tmp/run" PATH=/usr/bin:/bin QT_QPA_PLATFORM=offscreen DBUS_SYSTEM_BUS_ADDRESS="unix:path=$tmp/run/none" \
    PROBE_STYLE="$style" timeout 60 qs -p "$side/sidebar.qml" > "$tmp/side.log" 2>&1 || fail "qs sidebar probe $style: $(cat "$tmp/side.log")"
  seen=$(sed -n 's/.*probe: //p' "$tmp/side.log")
  [[ -n $seen ]] || fail "no sidebar probe line for $style: $(cat "$tmp/side.log")"
  python3 - "$seen" <<'PY' || fail "sidebar $style: $seen"
import json, sys
r = json.loads(sys.argv[1])
four = ("wifi", "audioOutput", "audioInput", "nightLight")
s = r["seen"]
assert [x["after"] for x in s] == ["openNightLightDialog", "prompt", "openWifiDialog", "openAudioOutputDialog", "openAudioInputDialog", "openNightLightDialog", "dismiss", "reshow", "dismiss", "settle", "reshow", "dismiss", "openBluetoothDialog", "clear", "openWifiDialog", "openAudioOutputDialog", "openAudioInputDialog", "openNightLightDialog", "dismissTop", "away", "openNightLightDialog", "dismissTop", "close", "open", "opener", "openWifiDialog", "dismissTop", "openBluetoothDialog", "item"], r
assert s[0]["nightLight"] and not s[0]["bluetooth"], r
assert len(s[0]["z"]) == 5, r
def top(z):
    return all(z["showBluetoothDialog"] > v for k, v in z.items() if k != "showBluetoothDialog")
o = s[1]["overlap"]
assert o["nightLight"] and top(o["z"]), ("the Bluetooth dialog under a closing Night Light card", r)
for i in range(1, 13):
    assert top(s[i]["z"]), (i, s[i]["after"], r)
for i in (0, *range(13, 24)):
    assert not top(s[i]["z"]), (i, s[i]["after"], r)
for i in (1, 2, 3, 4, 5, 7, 10, 12, 13):
    assert s[i]["bluetooth"] and not any(s[i][k] for k in four), (i, s[i]["after"], r)
for i in (6, 8, 9, 11, 22, 23):
    assert not s[i]["bluetooth"] and not any(s[i][k] for k in four), (i, s[i]["after"], r)
for i, closing in ((7, True), (10, False)):
    w = s[i]["reshow"]
    assert w["closing"] is closing and w["prompt"] == 1 and w["shown"] and not w["armed"] and w["armStart"] == 0, (i, r)
for i in (1, 7, 10):
    a = s[i]["rearm"]
    assert a["armSwaps"] == 4 and a["armStart"] > a["at"], (i, r)
    assert 0 <= a["armStartSinceFourth"] <= 20, (i, r)
    assert 499 <= a["armSinceFourth"] < 1500, ("499 is Date.now() millisecond rounding of 500", i, r)
for x, k in zip(s[14:], four):
    assert x[k], (x["after"], r)
for i in (1, 7, 10, 12):
    assert s[i]["adapter"] == {"enabled": True, "discovering": False}, ("discovery on a prompt driven show", i, r)
assert s[27]["bluetooth"] and s[27]["adapter"] == {"enabled": True, "discovering": True}, r
assert [x["focus"] for x in s[22:]] == ["root", "root", "opener", "showWifiDialog", "opener", "showBluetoothDialog", "showBluetoothDialog"], r
assert [x["focus"] for x in s[:22]] == ["showNightLightDialog", *["showBluetoothDialog"] * 5, "root", "showBluetoothDialog", "root", "root", "showBluetoothDialog", "root", "showBluetoothDialog", "showBluetoothDialog", "showWifiDialog", "showAudioOutputDialog", "showAudioInputDialog", "showNightLightDialog", "showAudioInputDialog", "root", "showNightLightDialog", "showAudioInputDialog"], r
t = s[1]["trap"]
assert all(x["inside"] for x in t), ("a Tab stop behind the scrim", r)
f = [x["stop"] for x in t if not x["back"]]
b = [x["stop"] for x in t if x["back"]]
n = len(set(f))
c = f[:n]
assert f == [c[i % n] for i in range(len(f))], r
assert 2 * n <= len(f) and [x["name"] for x in t[:n]] == ["card", "Reject", "Confirm", "Details", "Done"], r
assert b == [c[(len(f) - 2 - j) % n] for j in range(len(b))], ("Shift+Tab against the Tab order", r)
d = s[28]["item"]
assert [(x["case"], x["status"], x["cancel"], x["always"], x["alwaysText"], x["alwaysEnabled"], x["connect"]) for x in d["cases"]] == [
    ("unready", "Pairing unavailable", False, True, "Always connect", False, True),
    ("ready", "", False, True, "Always connect", True, True),
    ("other", "", False, True, "Always connect", False, True),
    ("pairing", "Pairing", True, False, "Always connect", False, False),
    ("pair failed", "Pairing failed: AuthenticationFailed", False, True, "Always connect", True, True),
    ("connect failed unpaired", "", False, True, "Always connect", True, True),
    ("connect failed", "Connect failed: ConnectionRefused", False, True, "Forget", True, True),
    ("connected", "Connected", False, True, "Forget", True, True),
    ("paired unready", "Connected", False, True, "Forget", True, True),
], r
assert d["calls"] == [["cancel", "/probe/dev"]], r
PY
done
right=$side/modules/ii/sidebarRight/SidebarRight.qml
grep -qx '    PanelWindow {' "$right" || fail "no PanelWindow to cut in SidebarRight.qml"
sed -i '/^    PanelWindow {$/,$d' "$right"
cat >> "$right" <<'QML'
    QtObject {
        id: panelWindow
        property bool visible: GlobalStates.sidebarRightOpen
    }
}
QML
cat > "$side/cover.qml" <<'QML'
import qs
import qs.modules.ii.sidebarRight
import qs.services
import QtQuick
import Quickshell

ShellRoot {
    SidebarRight {
        id: sidebar
    }

    property var seen: []

    function cover(prompts) {
        sidebar.fullscreen = false;
        BluetoothAgent.prompts = prompts;
        GlobalStates.sidebarRightOpen = true;
        sidebar.fullscreen = true;
        seen = [...seen, {"prompts": prompts.length, "open": GlobalStates.sidebarRightOpen, "held": sidebar.held}];
    }

    Timer {
        interval: 50
        running: true
        onTriggered: {
            cover([]);
            cover([{"prompt": 1, "kind": "confirm", "device": "/probe", "name": "Probe", "passkey": "012345"}]);
            console.info("probe: " + JSON.stringify(seen));
            Qt.quit();
        }
    }
}
QML
env -i HOME="$tmp" XDG_RUNTIME_DIR="$tmp/run" PATH=/usr/bin:/bin QT_QPA_PLATFORM=offscreen DBUS_SYSTEM_BUS_ADDRESS="unix:path=$tmp/run/none" \
  timeout 60 qs -p "$side/cover.qml" > "$tmp/cover.log" 2>&1 || fail "qs cover probe: $(cat "$tmp/cover.log")"
cover=$(sed -n 's/.*probe: //p' "$tmp/cover.log")
[[ $cover == '[{"prompts":0,"open":false,"held":false},{"prompts":1,"open":false,"held":true}]' ]] || fail "fullscreen close: $cover $(cat "$tmp/cover.log")"
echo "bt-prompt: ok $out"
