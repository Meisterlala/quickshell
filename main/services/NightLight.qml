import "../components"
import QtQuick
import Quickshell
import Quickshell.Hyprland

// Keep in-flight mode changes alive when the center closes or moves outputs.
Scope {
    id: root

    required property bool shown
    readonly property bool available: Hyprland.requestSocketPath.length > 0 && !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
    readonly property bool busy: pending.length > 0 || (reader.running && task !== "status")
    readonly property bool switching: requestedMode !== ""
    readonly property string selectedMode: requestedMode || result?.mode || ""
    property var result: null
    property string error: ""
    property string requestedMode: ""
    property string task: "status"
    property var pending: []

    function isModeAction(action) {
        return action === "auto" || action === "manual" || action === "off";
    }

    function refresh() {
        if (shown && available && HelperBuild.ready && !reader.running && !pending.length)
            run(["status"]);
    }

    function change(args) {
        if (!available || !HelperBuild.ready)
            return;

        const action = args[0];
        if (isModeAction(action)) {
            // Reflect the selection immediately. The service restart can finish
            // in the background. Discard edits superseded by a new mode choice.
            requestedMode = action;
            error = "";
            pending = [];
        } else if (selectedMode !== "manual") {
            return;
        }

        if (reader.running || pending.length) {
            // Keep the latest edit to each slider and preserve mode/edit order.
            const key = action === "neutral" ? "temperature" : action;
            pending = pending.filter(entry => entry[0] !== key && !(key === "temperature" && entry[0] === "neutral")).concat([args]);
        } else {
            run(args);
        }
    }

    function drain() {
        if (pending.length && !reader.running) {
            const args = pending[0];
            pending = pending.slice(1);
            run(args);
        }
    }

    function run(args) {
        task = args[0];
        reader.run(args);
    }

    onShownChanged: refresh()
    onAvailableChanged: refresh()
    Component.onCompleted: refresh()

    Connections {
        target: HelperBuild
        function onReadyChanged() {
            root.refresh();
        }
    }

    Timer {
        interval: 5000
        repeat: true
        running: root.available && root.shown && HelperBuild.ready
        onTriggered: root.refresh()
    }

    HelperProcess {
        id: reader
        helper: "hyprsunset"
        onExited: exitCode => {
            try {
                const next = JSON.parse(outputText);
                root.error = next.error || "";
                if (!root.error)
                    root.result = next;
            } catch (_) {
                root.error = "Could not read Hyprsunset state";
            }
            if (root.isModeAction(root.task) && !root.pending.some(args => root.isModeAction(args[0]))) {
                // On failure, return to the last confirmed mode rather than
                // letting edits made during the switch target the wrong mode.
                if (root.error)
                    root.pending = [];
                root.requestedMode = "";
            }
            if (root.error && root.result)
                root.result = Object.assign({}, root.result); // reset slider previews
            if (root.pending.length)
                Qt.callLater(root.drain);
        }
    }
}
