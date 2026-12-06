import qs
import qs.services
import qs.modules.common
import QtQuick
import Quickshell.Io
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root
    property int sidebarWidth: Appearance.sizes.sidebarWidth
    property list<HyprlandWorkspace> workspacesForMonitor: Hyprland.workspaces.values.filter(workspace => workspace.monitor && workspace.monitor.name == Hyprland.focusedMonitor?.name)
    property var activeWorkspaceWithFullscreen: workspacesForMonitor.filter(workspace => ((workspace.toplevels.values.filter(window => window.wayland?.fullscreen)[0] != undefined) && workspace.active))[0]
    property bool fullscreen: activeWorkspaceWithFullscreen != undefined
    property var specialSeed: Hyprland.monitors.values.reduce((seed, monitor) => Object.assign(seed, {[monitor.name]: (monitor.lastIpcObject.specialWorkspace?.address ?? "") !== ""}), {})
    property var specialOpen: ({})
    property var specialNames: ({})
    property string specialName: root.specialNames[Hyprland.focusedMonitor?.name] ?? Hyprland.focusedMonitor?.lastIpcObject.specialWorkspace?.name ?? ""
    property bool special: (root.specialOpen[Hyprland.focusedMonitor?.name] ?? root.specialSeed[Hyprland.focusedMonitor?.name]) === true
    property bool specialFullscreen: root.special && root.workspacesForMonitor.some(workspace => workspace.name === root.specialName && workspace.toplevels.values.some(window => window.wayland?.fullscreen))
    property bool covered: root.fullscreen || root.special || GlobalStates.shellCovered
    property bool held: false
    property bool aboveFullscreen: false

    Component.onCompleted: {
        Hyprland.refreshMonitors();
        root.placeLayer();
    }

    function placeLayer() {
        if (!panelWindow.visible)
            root.aboveFullscreen = root.fullscreen || root.specialFullscreen;
    }

    function closeHeld() {
        if (!GlobalStates.sidebarRightOpen)
            return;
        GlobalStates.sidebarRightOpen = false;
        root.held = BluetoothAgent.prompts.length > 0;
    }

    function reopenHeld() {
        if (root.held && !root.covered && BluetoothAgent.prompts.length > 0)
            GlobalStates.sidebarRightOpen = true;
    }

    onFullscreenChanged: {
        if (root.fullscreen)
            root.closeHeld();
        root.placeLayer();
    }

    onSpecialFullscreenChanged: root.placeLayer()

    Binding {
        target: GlobalStates
        property: "sidebarRightCovered"
        value: root.covered
    }

    onCoveredChanged: {
        if (!root.covered)
            Qt.callLater(root.reopenHeld);
        else if (BluetoothAgent.prompts.length > 0)
            root.closeHeld();
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            const scene = ["workspacev2", "activespecialv2", "fullscreen", "movewindowv2"];
            if (!scene.includes(event.name))
                return;
            const ended = (event.name === "fullscreen" && event.data === "0") || (event.name === "activespecialv2" && event.data.startsWith(","));
            if (!ended && root.covered && BluetoothAgent.prompts.length > 0)
                root.closeHeld();
            if (event.name === "activespecialv2") {
                const monitor = event.data.slice(event.data.lastIndexOf(",") + 1);
                root.specialOpen = Object.assign({}, root.specialOpen, {[monitor]: !event.data.startsWith(",")});
                root.specialNames = Object.assign({}, root.specialNames, {[monitor]: event.data.slice(event.data.indexOf(",") + 1, event.data.lastIndexOf(","))});
            }
            Qt.callLater(root.reopenHeld);
        }
    }

    Connections {
        target: GlobalStates
        function onSidebarRightOpenChanged() {
            root.held = false;
        }
    }

    Connections {
        target: BluetoothAgent
        function onPrompted() {
            if (root.covered)
                root.held = true;
            else
                GlobalStates.sidebarRightOpen = true;
        }
        function onPromptsChanged() {
            if (BluetoothAgent.prompts.length === 0)
                root.held = false;
        }
    }

    PanelWindow {
        id: panelWindow
        visible: GlobalStates.sidebarRightOpen

        function hide() {
            GlobalStates.sidebarRightOpen = false;
        }

        exclusiveZone: 0
        implicitWidth: sidebarWidth
        WlrLayershell.namespace: "quickshell:sidebarRight"
        WlrLayershell.layer: root.aboveFullscreen ? WlrLayer.Overlay : WlrLayer.Top
        WlrLayershell.keyboardFocus: GlobalStates.sidebarRightOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        color: "transparent"

        anchors {
            top: true
            right: true
            bottom: true
        }

        onVisibleChanged: {
            if (visible) {
                GlobalFocusGrab.addDismissable(panelWindow);
            } else {
                GlobalFocusGrab.removeDismissable(panelWindow);
                root.placeLayer();
            }
        }
        Connections {
            target: GlobalFocusGrab
            function onDismissed() {
                if (root.covered)
                    root.closeHeld();
                else
                    panelWindow.hide();
            }
        }

        Loader {
            id: sidebarContentLoader
            active: GlobalStates.sidebarRightOpen || Config?.options.sidebar.keepRightSidebarLoaded
            anchors {
                fill: parent
                margins: Appearance.sizes.hyprlandGapsOut
                leftMargin: Appearance.sizes.elevationMargin
            }
            width: sidebarWidth - Appearance.sizes.hyprlandGapsOut - Appearance.sizes.elevationMargin
            height: parent.height - Appearance.sizes.hyprlandGapsOut * 2

            focus: GlobalStates.sidebarRightOpen
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Escape) {
                    panelWindow.hide();
                }
            }

            sourceComponent: SidebarRightContent {}
        }
    }

    IpcHandler {
        target: "sidebarRight"

        function toggle(): void {
            GlobalStates.sidebarRightOpen = !GlobalStates.sidebarRightOpen;
        }

        function close(): void {
            GlobalStates.sidebarRightOpen = false;
        }

        function open(): void {
            GlobalStates.sidebarRightOpen = true;
        }
    }

    GlobalShortcut {
        name: "sidebarRightToggle"
        description: "Toggles right sidebar on press"

        onPressed: {
            GlobalStates.sidebarRightOpen = !GlobalStates.sidebarRightOpen;
        }
    }
    GlobalShortcut {
        name: "sidebarRightOpen"
        description: "Opens right sidebar on press"

        onPressed: {
            GlobalStates.sidebarRightOpen = true;
        }
    }
    GlobalShortcut {
        name: "sidebarRightClose"
        description: "Closes right sidebar on press"

        onPressed: {
            GlobalStates.sidebarRightOpen = false;
        }
    }
}
