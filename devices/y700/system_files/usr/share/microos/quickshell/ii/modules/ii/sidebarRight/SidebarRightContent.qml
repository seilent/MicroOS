import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland

import qs.modules.ii.sidebarRight.quickToggles
import qs.modules.ii.sidebarRight.quickToggles.classicStyle

import qs.modules.ii.sidebarRight.bluetoothDevices
import qs.modules.ii.sidebarRight.nightLight
import qs.modules.ii.sidebarRight.volumeMixer
import qs.modules.ii.sidebarRight.wifiNetworks

Item {
    id: root
    property int sidebarWidth: Appearance.sizes.sidebarWidth
    property int sidebarPadding: 10
    property string settingsQmlPath: Quickshell.shellPath("settings.qml")
    property bool showAudioOutputDialog: false
    property bool showAudioInputDialog: false
    property bool showBluetoothDialog: false
    property bool bluetoothDiscovery: true
    property bool showNightLightDialog: false
    property bool showWifiDialog: false
    property bool editMode: false
    property Item focusDialog: null

    function showBluetoothPrompt() {
        root.showWifiDialog = false;
        root.showNightLightDialog = false;
        root.showAudioOutputDialog = false;
        root.showAudioInputDialog = false;
        if (root.showBluetoothDialog)
            return;
        root.bluetoothDiscovery = false;
        root.showBluetoothDialog = true;
    }

    function showDialog(shownPropertyString) {
        if (BluetoothAgent.prompts.length > 0)
            root.showBluetoothPrompt();
        else
            root[shownPropertyString] = true;
    }

    Component.onCompleted: {
        if (BluetoothAgent.prompts.length > 0)
            root.showBluetoothPrompt();
    }

    Connections {
        target: BluetoothAgent
        function onPrompted() {
            root.showBluetoothPrompt();
        }
    }

    Connections {
        target: GlobalStates
        function onSidebarRightOpenChanged() {
            if (!GlobalStates.sidebarRightOpen) {
                root.showWifiDialog = false;
                root.showBluetoothDialog = false;
                root.showAudioOutputDialog = false;
                root.showAudioInputDialog = false;
                root.showNightLightDialog = false;
            } else if (BluetoothAgent.prompts.length > 0) {
                root.showBluetoothPrompt();
            }
        }
    }

    implicitHeight: sidebarRightBackground.implicitHeight
    implicitWidth: sidebarRightBackground.implicitWidth

    StyledRectangularShadow {
        target: sidebarRightBackground
    }
    Rectangle {
        id: sidebarRightBackground

        anchors.fill: parent
        implicitHeight: parent.height - Appearance.sizes.hyprlandGapsOut * 2
        implicitWidth: sidebarWidth - Appearance.sizes.hyprlandGapsOut * 2
        color: Appearance.colors.colLayer0
        border.width: 1
        border.color: Appearance.colors.colLayer0Border
        radius: Appearance.rounding.screenRounding - Appearance.sizes.hyprlandGapsOut + 1

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: sidebarPadding
            spacing: sidebarPadding

            SystemButtonRow {
                Layout.fillHeight: false
                Layout.fillWidth: true
                // Layout.margins: 10
                Layout.topMargin: 5
                Layout.bottomMargin: 0
            }

            Loader {
                id: slidersLoader
                Layout.fillWidth: true
                visible: active
                active: {
                    const configQuickSliders = Config.options.sidebar.quickSliders
                    if (!configQuickSliders.enable) return false
                    if (!configQuickSliders.showMic && !configQuickSliders.showVolume && !configQuickSliders.showBrightness) return false;
                    return true;
                }
                sourceComponent: QuickSliders {}
            }

            LoaderedQuickPanelImplementation {
                styleName: "classic"
                sourceComponent: ClassicQuickPanel {}
            }

            LoaderedQuickPanelImplementation {
                styleName: "android"
                sourceComponent: AndroidQuickPanel {
                    editMode: root.editMode
                }
            }

            CenterWidgetGroup {
                Layout.alignment: Qt.AlignHCenter
                Layout.fillHeight: true
                Layout.fillWidth: true
            }

            BottomWidgetGroup {
                Layout.alignment: Qt.AlignHCenter
                Layout.fillHeight: false
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
            }
        }
    }

    ToggleDialog {
        shownPropertyString: "showAudioOutputDialog"
        dialog: VolumeDialog {
            isSink: true
        }
    }

    ToggleDialog {
        shownPropertyString: "showAudioInputDialog"
        dialog: VolumeDialog {
            isSink: false
        }
    }

    ToggleDialog {
        shownPropertyString: "showBluetoothDialog"
        z: BluetoothAgent.prompts.length > 0 ? 1 : 0
        dialog: BluetoothDialog {
            covered: root.showAudioOutputDialog || root.showAudioInputDialog || root.showNightLightDialog
                || root.showWifiDialog
        }
        onShownChanged: {
            if (!shown) {
                Bluetooth.defaultAdapter.discovering = false;
                root.bluetoothDiscovery = true;
            } else {
                Bluetooth.defaultAdapter.enabled = true;
                if (root.bluetoothDiscovery)
                    Bluetooth.defaultAdapter.discovering = true;
            }
        }
    }

    ToggleDialog {
        shownPropertyString: "showNightLightDialog"
        dialog: NightLightDialog {}
    }

    ToggleDialog {
        shownPropertyString: "showWifiDialog"
        dialog: WifiDialog {}
        onShownChanged: {
            if (!shown) return;
            Network.enableWifi();
            Network.rescanWifi();
        }
    }

    component ToggleDialog: Loader {
        id: toggleDialogLoader
        required property string shownPropertyString
        property alias dialog: toggleDialogLoader.sourceComponent
        readonly property bool shown: root[shownPropertyString]
        property Item focusBefore: null
        property Item dialogBefore: null
        anchors.fill: parent

        function holds(item, ancestor) {
            for (let it = item; it; it = it.parent) {
                if (it === ancestor)
                    return true;
            }
            return false;
        }

        function takeFocus() {
            if (root.focusDialog !== toggleDialogLoader) {
                const previous = toggleDialogLoader.Window.activeFocusItem;
                toggleDialogLoader.focusBefore = toggleDialogLoader.holds(previous, root) ? previous : null;
                toggleDialogLoader.dialogBefore = root.focusDialog;
                root.focusDialog = toggleDialogLoader;
            }
            toggleDialogLoader.item.forceActiveFocus();
        }

        function returnFocus() {
            if (root.focusDialog === toggleDialogLoader)
                root.focusDialog = toggleDialogLoader.dialogBefore?.shown ? toggleDialogLoader.dialogBefore : null;
            const current = toggleDialogLoader.Window.activeFocusItem;
            if (current && !toggleDialogLoader.holds(current, toggleDialogLoader.item))
                return;
            const before = toggleDialogLoader.focusBefore;
            const lower = root.focusDialog;
            if (before && before.visible && before.enabled && toggleDialogLoader.holds(before, lower ? lower.item : sidebarRightBackground))
                before.forceActiveFocus();
            else if (lower)
                lower.item.forceActiveFocus();
            else
                root.forceActiveFocus();
        }

        function cycleFocus(forward) {
            let next = toggleDialogLoader.Window.activeFocusItem?.nextItemInFocusChain(forward);
            const visited = new Set();
            while (next && !toggleDialogLoader.holds(next, toggleDialogLoader.item)) {
                if (visited.has(next)) {
                    next = null;
                    break;
                }
                visited.add(next);
                next = next.nextItemInFocusChain(forward);
            }
            if (next)
                next.forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason);
            else
                toggleDialogLoader.item.forceActiveFocus();
        }

        Shortcut {
            sequences: ["Tab"]
            enabled: root.focusDialog === toggleDialogLoader
            onActivated: toggleDialogLoader.cycleFocus(true)
        }

        Shortcut {
            sequences: ["Shift+Tab"]
            enabled: root.focusDialog === toggleDialogLoader
            onActivated: toggleDialogLoader.cycleFocus(false)
        }

        onShownChanged: {
            if (!shown) {
                if (toggleDialogLoader.item) {
                    toggleDialogLoader.item.show = false;
                    toggleDialogLoader.returnFocus();
                }
                return;
            }
            const wasActive = toggleDialogLoader.active;
            toggleDialogLoader.active = true;
            if (!wasActive)
                return;
            toggleDialogLoader.item.show = true;
            toggleDialogLoader.takeFocus();
        }
        active: shown
        onActiveChanged: {
            if (active) {
                item.show = true;
                toggleDialogLoader.takeFocus();
            }
        }
        Connections {
            target: toggleDialogLoader.item
            function onDismiss() {
                toggleDialogLoader.item.show = false
                root[toggleDialogLoader.shownPropertyString] = false;
            }
            function onVisibleChanged() {
                if (!toggleDialogLoader.item.visible && !root[toggleDialogLoader.shownPropertyString]) toggleDialogLoader.active = false;
            }
        }
    }

    component LoaderedQuickPanelImplementation: Loader {
        id: quickPanelImplLoader
        required property string styleName
        Layout.alignment: item?.Layout.alignment ?? Qt.AlignHCenter
        Layout.fillWidth: item?.Layout.fillWidth ?? false
        visible: active
        active: Config.options.sidebar.quickToggles.style === styleName
        Connections {
            target: quickPanelImplLoader.item
            function onOpenAudioOutputDialog() {
                root.showDialog("showAudioOutputDialog");
            }
            function onOpenAudioInputDialog() {
                root.showDialog("showAudioInputDialog");
            }
            function onOpenBluetoothDialog() {
                root.showDialog("showBluetoothDialog");
            }
            function onOpenNightLightDialog() {
                root.showDialog("showNightLightDialog");
            }
            function onOpenWifiDialog() {
                root.showDialog("showWifiDialog");
            }
        }
    }

    component SystemButtonRow: Item {
        implicitHeight: Math.max(uptimeContainer.implicitHeight, systemButtonsRow.implicitHeight)

        Rectangle {
            id: uptimeContainer
            anchors {
                top: parent.top
                bottom: parent.bottom
                left: parent.left
            }
            color: Appearance.colors.colLayer1
            radius: height / 2
            implicitWidth: uptimeRow.implicitWidth + 24
            implicitHeight: uptimeRow.implicitHeight + 8
            
            Row {
                id: uptimeRow
                anchors.centerIn: parent
                spacing: 8
                CustomIcon {
                    id: distroIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: 25
                    height: 25
                    source: SystemInfo.distroIcon
                    colorize: true
                    color: Appearance.colors.colOnLayer0
                }
                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnLayer0
                    text: Translation.tr("Up %1").arg(DateTime.uptime)
                    textFormat: Text.MarkdownText
                }
            }
        }

        ButtonGroup {
            id: systemButtonsRow
            anchors {
                top: parent.top
                bottom: parent.bottom
                right: parent.right
            }
            color: Appearance.colors.colLayer1
            padding: 4

            QuickToggleButton {
                toggled: root.editMode
                visible: Config.options.sidebar.quickToggles.style === "android"
                buttonIcon: "edit"
                onClicked: root.editMode = !root.editMode
                StyledToolTip {
                    text: Translation.tr("Edit quick toggles") + (root.editMode ? Translation.tr("\nLMB to enable/disable\nRMB to toggle size\nScroll to swap position") : "")
                }
            }
            QuickToggleButton {
                toggled: false
                buttonIcon: "restart_alt"
                onClicked: {
                    Quickshell.execDetached(["hyprctl", "reload"])
                    Quickshell.reload(true);
                }
                StyledToolTip {
                    text: Translation.tr("Reload Hyprland & Quickshell")
                }
            }
            QuickToggleButton {
                toggled: false
                buttonIcon: "settings"
                onClicked: {
                    GlobalStates.sidebarRightOpen = false;
                    Quickshell.execDetached(["qs", "-p", root.settingsQmlPath]);
                }
                StyledToolTip {
                    text: Translation.tr("Settings")
                }
            }
            QuickToggleButton {
                toggled: false
                buttonIcon: "power_settings_new"
                onClicked: {
                    GlobalStates.sessionOpen = true;
                }
                StyledToolTip {
                    text: Translation.tr("Session")
                }
            }
        }
    }
}
