pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: root

    property bool flipHorizontal: false
    property bool touched: false

    function toggleFlip() {
        touched = true;
        flipHorizontal = !flipHorizontal;
        if (!HelperBuild.ready)
            return;
        writer.running = false;
        Qt.callLater(() => {
            if (HelperBuild.ready)
                writer.running = true;
        });
    }

    Process {
        id: loader
        command: HelperBuild.command("obs", ["settings"])
        running: HelperBuild.ready
        stdout: SplitParser {
            onRead: line => {
                try {
                    const data = JSON.parse(line);
                    if (!root.touched)
                        root.flipHorizontal = !!data.flipHorizontal;
                } catch (error) {}
            }
        }
    }

    Process {
        id: writer
        command: HelperBuild.command("obs", ["flip", root.flipHorizontal ? "true" : "false"])
        running: false
    }
}
