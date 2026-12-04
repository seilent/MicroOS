import QtQuick
import Quickshell
import qs.modules.common
import qs.modules.common.widgets

StyledImage {
    id: root

    required property string sourcePath
    property string thumbnailSizeName: Images.thumbnailSizeNameForDimensions(sourceSize.width, sourceSize.height)
    property string thumbnailPath: {
        if (sourcePath.length == 0) return;
        const encodedPath = sourcePath.split("/").map(part => encodeURIComponent(part).replace(/%(24|26|2B|2C|3A|3D|40)/g, c => decodeURIComponent(c))).join("/");
        const md5Hash = Qt.md5(`file://${encodedPath}`);
        return `${Directories.genericCache}/thumbnails/${thumbnailSizeName}/${md5Hash}.png`;
    }
    source: thumbnailPath

    asynchronous: true
    smooth: true
    mipmap: false

    opacity: status === Image.Ready ? 1 : 0
    Behavior on opacity {
        animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
    }
}
