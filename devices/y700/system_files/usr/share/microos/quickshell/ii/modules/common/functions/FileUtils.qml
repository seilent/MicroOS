pragma Singleton
import Quickshell

Singleton {
    id: root

    /**
     * Trims the File protocol off the input string
     * @param {string} str
     * @returns {string}
     */
    function trimFileProtocol(str) {
        let s = str;
        if (typeof s !== "string") s = str.toString(); // Convert to string if it's an url or whatever
        return s.startsWith("file://") ? s.slice(7) : s;
    }

    /**
     * Extracts the file name from a file path
     * @param {string} str
     * @returns {string}
     */
    function fileNameForPath(str) {
        if (typeof str !== "string") return "";
        const trimmed = trimFileProtocol(str);
        return trimmed.split(/[\\/]/).pop();
    }

    /**
     * Extracts the folder name from a directory path
     * @param {string} str
     * @returns {string}
     */
    function folderNameForPath(str) {
        if (typeof str !== "string") return "";
        const trimmed = trimFileProtocol(str);
        // Remove trailing slash if present
        const noTrailing = trimmed.endsWith("/") ? trimmed.slice(0, -1) : trimmed;
        if (!noTrailing) return "";
        return noTrailing.split(/[\\/]/).pop();
    }

    /**
     * Removes the file extension from a file path or name
     * @param {string} str
     * @returns {string}
     */
    function trimFileExt(str) {
        if (typeof str !== "string") return "";
        const trimmed = trimFileProtocol(str);
        const lastDot = trimmed.lastIndexOf(".");
        if (lastDot > -1 && lastDot > trimmed.lastIndexOf("/")) {
            return trimmed.slice(0, lastDot);
        }
        return trimmed;
    }

    function parentDirectory(str) {
        if (typeof str !== "string") return "";
        const trimmed = trimFileProtocol(str);
        const parts = trimmed.split("/");
        if (parts.length <= 1) return "";
        parts.pop();
        return parts.join("/") || "/";
    }

    function cleanPath(path) {
        const parts = [];
        for (const part of path.split("/")) {
            if (part === "..") parts.pop();
            else if (part.length > 0 && part !== ".") parts.push(part);
        }
        return "/" + parts.join("/");
    }

    function fileUrl(path) {
        if (path.length === 0) return "";
        return "file://" + path.split("/").map(part => encodeURIComponent(part).replace(/%(24|26|2B|2C|3A|3D|40)/g, c => decodeURIComponent(c))).join("/");
    }

    function localPath(value) {
        const s = value.toString();
        return s.startsWith("file://") ? decodeURIComponent(trimFileProtocol(s)) : s;
    }
}
