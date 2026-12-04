import qs.modules.common
import QtQuick
import Quickshell
import Quickshell.Io
pragma Singleton
pragma ComponentBehavior: Bound

Singleton {
    id: root

    property string filePath: `${Directories.shellConfig}/wallpaper-focus.json`
    property var entries: ({})
    property bool writable: false
    readonly property string current: Config.options.background.wallpaperPath
    readonly property real step: 0.02
    readonly property real fineStep: 0.005

    function clamp(value) {
        return Math.max(0, Math.min(1, value));
    }

    function keyFor(path) {
        const slash = path.lastIndexOf("/");
        const dot = path.lastIndexOf(".");
        const end = dot > slash ? dot : path.length;
        return path.slice(0, end).replace(/-dark$/, "").replace(/-light$/, "") + path.slice(end);
    }

    function fraction(value) {
        return (typeof value === "number" && value >= 0 && value <= 1) ? value : 0.5;
    }

    function focusFor(path) {
        const entry = path ? root.entries[root.keyFor(path)] : undefined;
        return {
            x: root.fraction(entry?.x),
            y: root.fraction(entry?.y)
        };
    }

    function set(path, x, y) {
        if (!path || path.length === 0)
            return;
        const key = root.keyFor(path);
        const nx = Math.round(root.clamp(x) * 1000) / 1000;
        const ny = Math.round(root.clamp(y) * 1000) / 1000;
        const old = root.focusFor(path);
        if (old.x === nx && old.y === ny)
            return;
        const next = Object.assign({}, root.entries);
        if (nx === 0.5 && ny === 0.5)
            delete next[key];
        else
            next[key] = {
                x: nx,
                y: ny
            };
        root.entries = next;
        writeTimer.restart();
    }

    function nudge(dx, dy) {
        const focus = root.focusFor(root.current);
        root.set(root.current, focus.x + dx, focus.y + dy);
    }

    function reset(path) {
        root.set(path, 0.5, 0.5);
    }

    function frameFraction(imageAspect, screenAspect, zoom) {
        let w = 1;
        let h = 1;
        if (imageAspect > screenAspect)
            w = screenAspect / imageAspect;
        else
            h = imageAspect / screenAspect;
        return {
            w: Math.min(1, w / zoom),
            h: Math.min(1, h / zoom)
        };
    }

    Timer {
        id: writeTimer
        interval: Config.readWriteDelay
        repeat: false
        onTriggered: {
            if (root.writable)
                fileView.setText(JSON.stringify(root.entries, null, 2));
        }
    }

    Timer {
        id: reloadTimer
        interval: Config.readWriteDelay
        repeat: false
        onTriggered: fileView.reload()
    }

    FileView {
        id: fileView
        path: Qt.resolvedUrl(root.filePath)
        watchChanges: true
        onFileChanged: reloadTimer.restart()
        onLoaded: {
            try {
                const parsed = JSON.parse(fileView.text());
                if (!parsed || typeof parsed !== "object" || Array.isArray(parsed))
                    throw new Error("not a JSON object");
                root.writable = true;
                if (!writeTimer.running)
                    root.entries = parsed;
            } catch (e) {
                root.writable = false;
                console.error(`[WallpaperFocus] Keeping ${root.filePath} unchanged: ${e.message}`);
            }
        }
        onLoadFailed: error => {
            root.writable = error == FileViewError.FileNotFound;
            if (root.writable)
                fileView.setText(JSON.stringify(root.entries, null, 2));
            else
                console.error(`[WallpaperFocus] Could not read ${root.filePath}: ${error}`);
        }
    }
}
