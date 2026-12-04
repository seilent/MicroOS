import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root
    property string pendingPreview: ""

    Loader {
        id: wallpaperSelectorLoader
        active: GlobalStates.wallpaperSelectorOpen

        sourceComponent: PanelWindow {
            id: panelWindow
            readonly property HyprlandMonitor monitor: Hyprland.monitorFor(panelWindow.screen)
            property bool monitorIsFocused: (Hyprland.focusedMonitor?.id == monitor?.id)

            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "quickshell:wallpaperSelector"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
            color: "transparent"

            anchors.top: true
            margins {
                top: Config?.options.bar.vertical ? Appearance.sizes.hyprlandGapsOut : Appearance.sizes.barHeight + Appearance.sizes.hyprlandGapsOut
            }

            mask: Region {
                item: content
            }

            implicitHeight: Appearance.sizes.wallpaperSelectorHeight
            implicitWidth: Appearance.sizes.wallpaperSelectorWidth

            Component.onCompleted: {
                GlobalFocusGrab.addDismissable(panelWindow);
                if (root.pendingPreview.length > 0) {
                    content.openPreview(root.pendingPreview);
                    root.pendingPreview = "";
                }
            }
            Component.onDestruction: {
                GlobalFocusGrab.removeDismissable(panelWindow);
            }
            Connections {
                target: GlobalFocusGrab
                function onDismissed() {
                    GlobalStates.wallpaperSelectorOpen = false;
                }
            }

            WallpaperSelectorContent {
                id: content
                previewScreen: panelWindow.screen
                anchors {
                    fill: parent
                }
            }
        }
    }

    function toggleWallpaperSelector() {
        if (Config.options.wallpaperSelector.useSystemFileDialog) {
            Wallpapers.openFallbackPicker(Appearance.m3colors.darkmode);
            return;
        }
        GlobalStates.wallpaperSelectorOpen = !GlobalStates.wallpaperSelectorOpen
    }

    IpcHandler {
        target: "wallpaperSelector"

        function toggle(): void {
            root.toggleWallpaperSelector();
        }

        function random(): void {
            Wallpapers.randomFromCurrentFolder();
        }

        function preview(path: string): void {
            if (GlobalStates.wallpaperSelectorOpen) {
                GlobalStates.wallpaperSelectorOpen = false;
            }
            root.pendingPreview = path;
            GlobalStates.wallpaperSelectorOpen = true;
        }

        function close(): void {
            GlobalStates.wallpaperSelectorOpen = false;
        }
    }

    GlobalShortcut {
        name: "wallpaperSelectorToggle"
        description: "Toggle wallpaper selector"
        onPressed: {
            root.toggleWallpaperSelector();
        }
    }

    GlobalShortcut {
        name: "wallpaperSelectorRandom"
        description: "Select random wallpaper in current folder"
        onPressed: {
            Wallpapers.randomFromCurrentFolder();
        }
    }

    IpcHandler {
        target: "wallpaperFocus"

        function nudge(dx: real, dy: real): void {
            WallpaperFocus.nudge(dx, dy);
        }

        function set(x: real, y: real): void {
            WallpaperFocus.set(WallpaperFocus.current, x, y);
        }

        function reset(): void {
            WallpaperFocus.reset(WallpaperFocus.current);
        }
    }

    GlobalShortcut {
        name: "wallpaperFocusUp"
        description: "Move the wallpaper crop up"
        onPressed: WallpaperFocus.nudge(0, -WallpaperFocus.step)
    }

    GlobalShortcut {
        name: "wallpaperFocusDown"
        description: "Move the wallpaper crop down"
        onPressed: WallpaperFocus.nudge(0, WallpaperFocus.step)
    }

    GlobalShortcut {
        name: "wallpaperFocusLeft"
        description: "Move the wallpaper crop left"
        onPressed: WallpaperFocus.nudge(-WallpaperFocus.step, 0)
    }

    GlobalShortcut {
        name: "wallpaperFocusRight"
        description: "Move the wallpaper crop right"
        onPressed: WallpaperFocus.nudge(WallpaperFocus.step, 0)
    }
}
