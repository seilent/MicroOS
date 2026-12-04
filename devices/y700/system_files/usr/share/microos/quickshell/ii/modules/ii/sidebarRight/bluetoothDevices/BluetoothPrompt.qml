import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.ii.lock
import qs.services
import QtQuick
import QtQuick.Layouts
import Quickshell.Bluetooth

DialogListItem {
    id: root
    required property var prompt
    readonly property string kind: root.prompt.kind
    readonly property var device: Bluetooth.devices.values.find(d => d.dbusPath === root.prompt.device) ?? null
    readonly property bool typed: root.kind === "passkey" || root.kind === "pin"
    readonly property string code: root.prompt.passkey ?? root.prompt.pin ?? ""
    readonly property string service: {
        const uuid = root.prompt.uuid ?? "";
        const base = /^0000([0-9a-f]{4})-0000-1000-8000-00805f9b34fb$/i.exec(uuid);
        return base ? `0x${base[1].toUpperCase()}` : uuid;
    }
    property bool armed: false
    property bool shown: true
    property real dialogHeight: 0
    property int unpaintedFrames: 0
    property real armStart: 0
    active: true
    rippleEnabled: false

    function accept() {
        if (!confirmButton.enabled)
            return;
        if (!root.typed)
            BluetoothAgent.answer(root.prompt.prompt, true);
        else
            BluetoothAgent.answer(root.prompt.prompt, true, field.text);
    }

    function arm() {
        root.armed = false;
        armTimer.stop();
        root.armStart = 0;
        root.unpaintedFrames = root.shown ? 4 : 0;
        if (root.shown)
            root.Window.window?.update();
    }

    function waitArm(duration) {
        armTimer.interval = duration;
        armTimer.restart();
    }

    onShownChanged: root.arm()
    onDialogHeightChanged: root.arm()
    Component.onCompleted: root.arm()

    function settleArm() {
        if (root.armStart === 0)
            return;
        const left = Appearance.animation.elementMove.duration - (Date.now() - root.armStart);
        if (left > 0)
            root.waitArm(left);
        else
            root.armed = true;
    }

    Timer {
        id: armTimer
        onTriggered: root.settleArm()
    }

    Connections {
        target: root.unpaintedFrames > 0 ? root.Window.window : null
        function onFrameSwapped() {
            root.unpaintedFrames -= 1;
            if (root.unpaintedFrames > 0) {
                root.Window.window.update();
                return;
            }
            root.armStart = Date.now();
            root.waitArm(Appearance.animation.elementMove.duration);
        }
    }

    Connections {
        target: BluetoothAgent
        function onPromptsChanged() {
            root.arm();
        }
    }

    Connections {
        target: GlobalStates
        function onOskPinnedChanged() {
            root.arm();
        }
    }

    contentItem: ColumnLayout {
        anchors {
            fill: parent
            topMargin: root.verticalPadding
            bottomMargin: root.verticalPadding
            leftMargin: root.horizontalPadding
            rightMargin: root.horizontalPadding
        }
        spacing: 0

        RowLayout {
            spacing: 10

            MaterialSymbol {
                iconSize: Appearance.font.pixelSize.larger
                text: Icons.getBluetoothDeviceMaterialSymbol(root.device?.icon || "")
                color: Appearance.colors.colOnSurfaceVariant
            }

            ColumnLayout {
                spacing: 2
                Layout.fillWidth: true
                StyledText {
                    Layout.fillWidth: true
                    color: Appearance.colors.colOnSurfaceVariant
                    elide: Text.ElideRight
                    text: root.prompt.name || Translation.tr("Unknown device")
                    textFormat: Text.PlainText
                }
                StyledText {
                    Layout.fillWidth: true
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    textFormat: Text.PlainText
                    text: {
                        switch (root.kind) {
                        case "confirm":
                            return Translation.tr("Check that the device shows this code");
                        case "authorize":
                            return Translation.tr("Allow this device to pair");
                        case "service":
                            return Translation.tr("Allow service %1").arg(root.service);
                        case "passkey":
                            return Translation.tr("Type the passkey the device shows");
                        case "pin":
                            return Translation.tr("Type the PIN for this device");
                        case "show-passkey":
                            return Translation.tr("Type this code on the device");
                        case "show-pin":
                            return Translation.tr("Type this PIN on the device");
                        }
                        return "";
                    }
                }
            }
        }

        StyledText {
            visible: root.code.length > 0
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 8
            text: root.code
            textFormat: Text.PlainText
            font.pixelSize: 40
            color: Appearance.m3colors.m3onSurface
        }

        PasswordChars {
            visible: root.kind === "show-passkey"
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: charSize * 6
            Layout.preferredHeight: charSize
            length: root.prompt.entered ?? 0
            cursorPosition: root.prompt.entered ?? 0
        }

        MaterialTextField {
            id: field
            visible: root.typed
            Layout.fillWidth: true
            Layout.topMargin: 8
            placeholderText: root.kind === "passkey" ? Translation.tr("Passkey") : Translation.tr("PIN")
            inputMethodHints: root.kind === "passkey" ? Qt.ImhDigitsOnly : Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
            validator: root.kind === "passkey" ? passkeyDigits : pinCharacters
            onAccepted: root.accept()

            RegularExpressionValidator {
                id: passkeyDigits
                regularExpression: /[0-9]{1,6}/
            }

            RegularExpressionValidator {
                id: pinCharacters
                regularExpression: /[\x20-\x7e]{1,16}/
            }
        }

        RowLayout {
            visible: !root.kind.startsWith("show-")
            Layout.topMargin: 8
            Item {
                Layout.fillWidth: true
            }
            DialogButton {
                buttonText: Translation.tr("Reject")
                onClicked: BluetoothAgent.answer(root.prompt.prompt, false)
            }
            DialogButton {
                id: confirmButton
                enabled: root.armed && (!root.typed || field.acceptableInput)
                colBackground: Appearance.colors.colPrimary
                colBackgroundHover: Appearance.colors.colPrimaryHover
                colRipple: Appearance.colors.colPrimaryActive
                colText: enabled ? Appearance.colors.colOnPrimary : colDisabled
                buttonText: root.kind === "confirm" ? Translation.tr("Confirm") : root.typed ? Translation.tr("Pair") : Translation.tr("Accept")
                onClicked: root.accept()
            }
        }

        Item {
            Layout.fillHeight: true
        }
    }
}
