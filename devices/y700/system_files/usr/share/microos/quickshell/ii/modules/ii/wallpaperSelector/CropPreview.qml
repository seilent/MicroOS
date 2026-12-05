import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import Qt5Compat.GraphicalEffects
import Quickshell

Rectangle {
    id: root

    property string path: ""
    property real focusX: 0.5
    property real focusY: 0.5
    property var activeScreen: null
    property real bottomInset: 0
    signal moved(real x, real y)

    readonly property real zoom: Config.options.background.parallax.workspaceZoom
    readonly property real imageAspect: (image.status === Image.Ready && image.implicitHeight > 0) ? image.implicitWidth / image.implicitHeight : 0
    readonly property bool ready: imageAspect > 0
    readonly property var primaryScreen: activeScreen ?? Quickshell.screens[0] ?? null
    readonly property real primaryAspect: primaryScreen?.height > 0 ? primaryScreen.width / primaryScreen.height : 0
    readonly property var activeFraction: fractionFor(primaryAspect)
    readonly property bool roomX: ready && activeFraction.w < 1
    readonly property bool roomY: ready && activeFraction.h < 1
    readonly property var activeFrame: frameFor(primaryAspect)
    readonly property var screenGroups: {
        const groups = [];
        for (let i = 0; i < Quickshell.screens.length; ++i) {
            const screen = Quickshell.screens[i];
            const label = `${screen.name}  ${screen.width} x ${screen.height}`;
            const group = groups.find(g => g.width * screen.height === screen.width * g.height);
            if (group) {
                group.names.push(screen.name);
                group.label = `${group.label}, ${label}`;
            } else {
                groups.push({
                    width: screen.width,
                    height: screen.height,
                    names: [screen.name],
                    label: label
                });
            }
        }
        return groups;
    }

    property color overlayColor: ColorUtils.transparentize("#000000", 0.4)
    property color brightText: Appearance.m3colors.darkmode ? Appearance.colors.colOnLayer0 : Appearance.colors.colLayer0
    property color brightSecondary: Appearance.m3colors.darkmode ? Appearance.colors.colSecondary : Appearance.colors.colOnSecondary
    property color selectionBorderColor: ColorUtils.mix(brightText, brightSecondary, 0.5)

    function fractionFor(aspect) {
        if (!root.ready || !(aspect > 0))
            return {
                w: 1,
                h: 1
            };
        return WallpaperFocus.frameFraction(root.imageAspect, aspect, root.zoom);
    }

    function frameFor(aspect) {
        const fraction = root.fractionFor(aspect);
        const w = fraction.w * image.width;
        const h = fraction.h * image.height;
        return {
            x: (image.width - w) * root.focusX,
            y: (image.height - h) * root.focusY,
            w: w,
            h: h
        };
    }

    color: Appearance.colors.colLayer1

    StyledText {
        id: hint
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            margins: 12
        }
        elide: Text.ElideRight
        color: Appearance.colors.colSubtext
        text: Translation.tr("Drag or use the arrow keys to move the crop")
    }

    Item {
        id: area
        clip: true
        anchors {
            top: hint.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            margins: 12
            bottomMargin: root.bottomInset + area.anchors.margins
        }
        layer.enabled: true
        layer.effect: OpacityMask {
            maskSource: Rectangle {
                width: area.width
                height: area.height
                radius: root.radius
            }
        }

        Item {
            id: imageBox
            anchors {
                fill: parent
                bottomMargin: hint.implicitHeight + 8
            }
        }

        MaterialLoadingIndicator {
            anchors.centerIn: imageBox
            loading: image.status === Image.Loading
            visible: loading
        }

        PagePlaceholder {
            shown: image.status === Image.Error
            icon: "broken_image"
            title: Translation.tr("Couldn't load the image")
        }

        Image {
            id: image
            visible: root.ready
            source: FileUtils.fileUrl(root.path)
            asynchronous: true
            cache: false
            sourceSize.width: imageBox.width * ((QsWindow.window as QsWindow)?.devicePixelRatio ?? 1)
            fillMode: Image.Stretch
            width: root.ready ? Math.min(imageBox.width, imageBox.height * root.imageAspect) : 0
            height: root.ready ? width / root.imageAspect : 0
            x: imageBox.x + (imageBox.width - width) / 2
            y: imageBox.y + (imageBox.height - height) / 2

            Rectangle {
                id: darkenOverlay
                z: 1
                x: root.activeFrame.x - border.width
                y: root.activeFrame.y - border.width
                width: root.activeFrame.w + border.width * 2
                height: root.activeFrame.h + border.width * 2
                color: "transparent"
                border.color: root.overlayColor
                border.width: Math.max(area.width, area.height)
            }

            Repeater {
                model: root.screenGroups
                delegate: Item {
                    id: screenFrame
                    required property var modelData
                    readonly property bool isActive: modelData.names.includes(root.primaryScreen?.name)
                    readonly property var frame: root.frameFor(modelData.width / modelData.height)
                    anchors.fill: parent
                    z: isActive ? 3 : 2
                    opacity: isActive ? 1 : Config.options.regionSelector.targetRegions.opacity

                    DashedBorder {
                        id: frameBorder
                        x: Math.round(screenFrame.frame.x) - borderWidth
                        y: Math.round(screenFrame.frame.y) - borderWidth
                        width: Math.round(screenFrame.frame.w) + borderWidth * 2
                        height: Math.round(screenFrame.frame.h) + borderWidth * 2
                        opacity: 0.9
                        color: root.selectionBorderColor
                        dashLength: 8
                        gapLength: 4
                        borderWidth: 1
                    }

                    StyledText {
                        anchors {
                            top: frameBorder.bottom
                            right: frameBorder.right
                            margins: 8
                        }
                        width: Math.min(implicitWidth, frameBorder.width)
                        elide: Text.ElideRight
                        color: root.selectionBorderColor
                        text: screenFrame.modelData.label
                    }
                }
            }

            MouseArea {
                id: dragArea
                z: 4
                anchors.fill: parent
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                property real grabX: 0
                property real grabY: 0

                function moveCenterTo(cx, cy) {
                    const f = root.activeFrame;
                    const nx = root.roomX ? (cx - f.w / 2) / (image.width - f.w) : 0.5;
                    const ny = root.roomY ? (cy - f.h / 2) / (image.height - f.h) : 0.5;
                    root.moved(WallpaperFocus.clamp(nx), WallpaperFocus.clamp(ny));
                }

                onPressed: mouse => {
                    const f = root.activeFrame;
                    const inside = mouse.x >= f.x && mouse.x <= f.x + f.w && mouse.y >= f.y && mouse.y <= f.y + f.h;
                    grabX = inside ? mouse.x - (f.x + f.w / 2) : 0;
                    grabY = inside ? mouse.y - (f.y + f.h / 2) : 0;
                    moveCenterTo(mouse.x - grabX, mouse.y - grabY);
                }
                onPositionChanged: mouse => {
                    if (pressed)
                        moveCenterTo(mouse.x - grabX, mouse.y - grabY);
                }
            }
        }
    }
}
