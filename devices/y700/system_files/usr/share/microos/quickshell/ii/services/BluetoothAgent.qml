pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import QtQml.Models
import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io

Singleton {
    id: root

    readonly property string path: `${Quickshell.env("XDG_RUNTIME_DIR")}/microos-bt-agent.sock`
    readonly property bool wanted: Config.ready && Config.options.panelFamily === "ii"
    readonly property var socketErrors: ({
        "-1": "UnknownSocketError",
        "0": "ConnectionRefusedError",
        "1": "PeerClosedError",
        "2": "ServerNotFoundError",
        "3": "SocketAccessError",
        "4": "SocketResourceError",
        "5": "SocketTimeoutError",
        "6": "DatagramTooLargeError",
        "7": "ConnectionError",
        "10": "UnsupportedSocketOperationError",
        "19": "OperationError"
    })
    property var current: null
    property bool failing: false
    property bool ready: false
    property list<var> prompts: []
    property string pairing: ""
    property string cancelled: ""
    property bool screenOn: false
    property var failures: ({})
    signal prompted()

    function load() {
    }

    onWantedChanged: {
        if (root.wanted)
            root.attempt();
        else
            root.leave();
    }

    Component.onCompleted: root.attempt()

    function attempt() {
        if (!root.wanted || root.current !== null)
            return;
        retry.stop();
        const socket = socketComponent.createObject(root, {"path": root.path});
        root.current = socket;
        socket.connected = true;
    }

    function discard() {
        const socket = root.current;
        root.current = null;
        root.reset();
        socket.destroy();
    }

    function dropped() {
        root.discard();
        Qt.callLater(root.attempt);
    }

    function unreachable(error) {
        root.discard();
        if (!root.failing) {
            console.warn(`microos-bt-agent: ${root.path}: ${root.socketErrors[error]}, trying every 2 s`);
            root.failing = true;
        }
        retry.restart();
    }

    function leave() {
        retry.stop();
        if (root.current !== null)
            root.discard();
    }

    function send(message) {
        if (!root.current)
            return;
        root.current.write(JSON.stringify(message) + "\n");
        root.current.flush();
    }

    function pair(path) {
        root.send({"pair": path});
    }

    function cancel(path) {
        root.cancelled = path;
        root.send({"cancel": path});
    }

    function answer(id, accept, value) {
        const message = {"answer": id, "accept": accept};
        if (value !== undefined)
            message.value = value;
        root.send(message);
    }

    function setFailure(path, failure) {
        if (!failure && !(path in root.failures))
            return;
        const failures = Object.assign({}, root.failures);
        if (failure)
            failures[path] = failure;
        else
            delete failures[path];
        root.failures = failures;
    }

    function reset() {
        root.ready = false;
        root.prompts = [];
        root.pairing = "";
        root.cancelled = "";
        root.failures = {};
        root.screenOn = false;
    }

    function receive(line) {
        let message;
        try {
            message = JSON.parse(line);
        } catch (error) {
            console.warn(`microos-bt-agent sent a line that is not JSON: ${error}`);
            return;
        }
        if (message.front !== undefined) {
            if (message.front === true)
                root.ready = true;
            else
                root.reset();
        } else if (message.prompt !== undefined) {
            const others = root.prompts.filter(prompt => prompt.prompt !== message.prompt);
            const fresh = others.length === root.prompts.length;
            root.prompts = [...others, message].sort((a, b) => a.prompt - b.prompt);
            if (fresh)
                root.prompted();
        } else if (message.screen !== undefined) {
            root.screenOn = message.screen === true;
        } else if (message.closed !== undefined) {
            root.prompts = root.prompts.filter(prompt => prompt.prompt !== message.closed);
        } else if (message.pairing !== undefined) {
            root.pairing = message.pairing;
            root.cancelled = "";
            root.setFailure(message.pairing, null);
        } else if (message.paired !== undefined && message.error !== "unknown device" && message.error !== "busy") {
            const failed = !message.ok && (root.cancelled !== message.paired || message.step === "Connect");
            if (root.pairing === message.paired)
                root.pairing = "";
            if (root.cancelled === message.paired)
                root.cancelled = "";
            root.setFailure(message.paired, failed ? {"error": message.error, "step": message.step ?? ""} : null);
        }
    }

    Instantiator {
        model: Bluetooth.devices

        Connections {
            required property BluetoothDevice modelData
            readonly property string path: modelData.dbusPath
            target: modelData

            function onConnectedChanged() {
                if (modelData.connected)
                    root.setFailure(modelData.dbusPath, null);
            }

            function onPairedChanged() {
                root.setFailure(modelData.dbusPath, null);
            }

            Component.onDestruction: root.setFailure(path, null)
        }
    }

    Timer {
        id: retry
        interval: 2000
        onTriggered: root.attempt()
    }

    Component {
        id: socketComponent

        Socket {
            id: socket

            onConnectedChanged: {
                if (root.current !== socket)
                    return;
                if (socket.connected) {
                    root.failing = false;
                    root.send({"hello": 1});
                } else {
                    root.dropped();
                }
            }

            onError: error => {
                if (root.current !== socket)
                    return;
                if (socket.connected)
                    root.dropped();
                else
                    root.unreachable(error);
            }

            parser: SplitParser {
                onRead: data => {
                    if (root.current === socket)
                        root.receive(data);
                }
            }
        }
    }
}
