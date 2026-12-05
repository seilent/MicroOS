#!/usr/bin/env bash
set -euo pipefail

usage="usage: folderlistmodel-decoys.sh <qml> <libdir> <qmldir>"
qml=${1:?$usage}
libdir=${2:?$usage}
qmldir=${3:?$usage}

t=$(mktemp -d)
trap 'rm -rf "${t:?}"' EXIT
real=('Ab%20cd' 'Ef#gh' 'Ij?kl')
decoy=('Ab cd' Ef Ij)
for d in "${real[@]}"; do
  mkdir "$t/$d"
  : > "$t/$d/in.txt"
done
for d in "${decoy[@]}"; do
  mkdir "$t/$d"
  : > "$t/$d/decoy.txt"
done
mkdir "$t/Plain"
: > "$t/Plain/plain.txt"

cat > "$t/decoys.qml" <<'EOF'
import QtQml
import Qt.labs.folderlistmodel

QtObject {
    id: root

    property string base: Qt.application.arguments[Qt.application.arguments.length - 1]
    property var names: ["Ab%20cd", "Ef#gh", "Ij?kl"]
    property var models: []
    property var marks: []
    property string stage: "l1"
    property real start: 0
    property bool red: false

    property Component folderModel: Component {
        FolderListModel {
            property int loads: 0
            showDirs: false
            onStatusChanged: if (status === FolderListModel.Loading) loads++
        }
    }

    property Timer tick: Timer {
        interval: 100
        repeat: true
        onTriggered: root.step()
    }

    function url(name) {
        return "file://" + base + "/" + encodeURIComponent(name)
    }

    function say(line) {
        console.info("folderlistmodel-decoys: " + line)
    }

    function files(m) {
        const f = []
        for (let i = 0; i < m.count; i++)
            f.push(m.get(i, "fileName"))
        return f.join(" ")
    }

    function settled() {
        for (const m of models) {
            if (m.status !== FolderListModel.Ready)
                return false
        }
        return true
    }

    function wrong(want) {
        const bad = []
        for (let i = 0; i < models.length; i++) {
            const m = models[i]
            if (m.status !== FolderListModel.Ready || files(m) !== want)
                bad.push(names[i] + (m.status === FolderListModel.Ready ? "" : " still loading") + " lists "
                         + (files(m) || "nothing"))
        }
        return bad
    }

    function reloaded() {
        const bad = []
        for (let i = 0; i < models.length; i++) {
            if (models[i].loads !== marks[i])
                bad.push(names[i] + " went from " + marks[i] + " to " + models[i].loads + " loads")
        }
        return bad
    }

    function report(name, bad) {
        if (bad.length === 0) {
            say(name + " pass")
        } else {
            red = true
            say(name + " red: " + bad.join(", "))
        }
    }

    function begin(next) {
        stage = next
        start = Date.now()
        marks = models.map(m => m.loads)
        say("cue " + next)
    }

    function finish() {
        stage = "done"
        tick.stop()
        Qt.exit(red ? 1 : 0)
    }

    function step() {
        const t = Date.now() - start
        if (stage === "l1") {
            if (!settled() && t < 20000)
                return
            report("l1", wrong("in.txt"))
            begin("w1")
        } else if (stage === "w1") {
            if (wrong("in.txt later.txt").length > 0 && t < 5000)
                return
            report("w1", wrong("in.txt later.txt"))
            begin("w2")
        } else if (stage === "w2") {
            if (t < 2000)
                return
            report("w2", reloaded())
            models[0].folder = url("Plain")
            stage = "plain"
            start = Date.now()
        } else if (stage === "plain") {
            const m = models[0]
            const moved = m.status === FolderListModel.Ready && files(m) === "plain.txt"
            if (!moved && t < 5000)
                return
            if (moved) {
                begin("w3")
            } else {
                report("w3", [names[0] + " did not move to Plain, lists " + (files(m) || "nothing")])
                finish()
            }
        } else if (stage === "w3") {
            if (t < 2000)
                return
            report("w3", models[0].loads === marks[0] ? []
                   : [names[0] + " moved to Plain, then w3.txt written into " + names[0] + " and its decoy took Plain from "
                      + marks[0] + " to " + models[0].loads + " loads"])
            finish()
        }
    }

    Component.onCompleted: {
        const list = []
        for (let i = 0; i < names.length; i++)
            list.push(folderModel.createObject(root, { folder: url(names[i]) + (i === 0 ? "/" : "") }))
        models = list
        start = Date.now()
        tick.start()
    }
}
EOF

mkfifo "$t/log"
LD_LIBRARY_PATH=$libdir QML_IMPORT_PATH=$qmldir QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen \
  timeout 60 "$qml" "$t/decoys.qml" -- "$t" > "$t/log" 2>&1 &
pid=$!
while IFS= read -r line; do
  printf '%s\n' "$line"
  case $line in
    *'folderlistmodel-decoys: cue w1')
      for d in "${real[@]}"; do
        : > "$t/$d/later.txt"
      done
      ;;
    *'folderlistmodel-decoys: cue w2')
      for d in "${decoy[@]}"; do
        : > "$t/$d/w2.txt"
      done
      ;;
    *'folderlistmodel-decoys: cue w3')
      : > "$t/${real[0]}/w3.txt"
      : > "$t/${decoy[0]}/w3.txt"
      ;;
  esac
done < "$t/log"
rc=0
wait "$pid" || rc=$?
(( rc == 0 )) || echo "folderlistmodel-decoys: $qml exited $rc" >&2
exit "$rc"
