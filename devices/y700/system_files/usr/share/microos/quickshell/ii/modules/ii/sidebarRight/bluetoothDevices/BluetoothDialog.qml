import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

WindowDialog {
    id: root
    backgroundHeight: 600
    property bool covered: false
    readonly property bool uncovered: GlobalStates.sidebarRightOpen && !GlobalStates.sidebarRightCovered
        && GlobalStates.shellCovered === false && BluetoothAgent.screenOn && !root.covered

    WindowDialogTitle {
        Layout.minimumHeight: implicitHeight
        text: Translation.tr("Bluetooth devices")
    }
    WindowDialogSeparator {
        visible: !(Bluetooth.defaultAdapter?.discovering ?? false)
    }
    StyledIndeterminateProgressBar {
        visible: Bluetooth.defaultAdapter?.discovering ?? false
        Layout.fillWidth: true
        Layout.topMargin: -8
        Layout.bottomMargin: -8
        Layout.leftMargin: -Appearance.rounding.large
        Layout.rightMargin: -Appearance.rounding.large
    }
    StyledFlickable {
        id: promptFlickable
        visible: BluetoothAgent.prompts.length > 0
        Layout.fillWidth: true
        Layout.topMargin: -15
        Layout.leftMargin: -Appearance.rounding.large
        Layout.rightMargin: -Appearance.rounding.large
        Layout.preferredHeight: contentHeight
        contentHeight: promptColumn.implicitHeight
        contentWidth: width
        clip: true
        property real followTarget: 0
        signal followed()
        function follow() {
            if (!followTimer.running || promptFlickable.moving)
                return;
            contentY = Math.max(0, contentHeight - height);
            Qt.callLater(promptFlickable.settle);
        }
        function settle() {
            const target = Math.max(0, contentHeight - height);
            if (target === promptFlickable.followTarget)
                return;
            promptFlickable.followTarget = target;
            promptFlickable.followed();
        }
        onContentHeightChanged: promptFlickable.follow()
        onHeightChanged: promptFlickable.follow()

        Timer {
            id: followTimer
            interval: Appearance.animation.elementMove.duration + Appearance.animation.scroll.duration
            running: true
        }

        Connections {
            target: BluetoothAgent
            function onPrompted() {
                followTimer.restart();
            }
        }

        ColumnLayout {
            id: promptColumn
            width: promptFlickable.width
            spacing: 0

            Repeater {
                model: ScriptModel {
                    values: BluetoothAgent.prompts
                    objectProp: "prompt"
                }
                delegate: BluetoothPrompt {
                    id: promptItem
                    required property var modelData
                    prompt: modelData
                    shown: root.show && root.uncovered
                    dialogHeight: root.height
                    Layout.fillWidth: true

                    Connections {
                        target: promptFlickable
                        function onFollowed() {
                            promptItem.arm();
                        }
                    }
                }
            }
        }
    }
    StyledListView {
        Layout.fillHeight: true
        Layout.fillWidth: true
        Layout.minimumHeight: BluetoothStatus.friendlyDeviceList.length > 0 ? collapsedRow.implicitHeight : 0
        Layout.topMargin: -15
        Layout.bottomMargin: -16
        Layout.leftMargin: -Appearance.rounding.large
        Layout.rightMargin: -Appearance.rounding.large

        clip: true
        spacing: 0
        animateAppearance: false

        model: ScriptModel {
            values: BluetoothStatus.friendlyDeviceList
        }
        delegate: BluetoothDeviceItem {
            required property BluetoothDevice modelData
            device: modelData
            anchors {
                left: parent?.left
                right: parent?.right
            }
        }
    }
    BluetoothDeviceItem {
        id: collapsedRow
        visible: false
        device: ({"paired": true})
    }
    WindowDialogSeparator {}
    WindowDialogButtonRow {
        Layout.minimumHeight: implicitHeight
        DialogButton {
            buttonText: Translation.tr("Details")
            onClicked: {
                Quickshell.execDetached(["bash", "-c", `${Config.options.apps.bluetooth}`]);
                GlobalStates.sidebarRightOpen = false;
            }
        }

        Item {
            Layout.fillWidth: true
        }

        DialogButton {
            buttonText: Translation.tr("Done")
            onClicked: root.dismiss()
        }
    }
}
