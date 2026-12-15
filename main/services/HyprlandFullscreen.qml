pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland

Scope {
    // Bind to this with the destination screen's name, not the focused monitor.
    function activeOn(screenName: string): bool {
        const monitor = Hyprland.monitors.values.find(candidate => candidate.name === screenName);
        if (!monitor)
            return false;

        const special = monitor.lastIpcObject.specialWorkspace?.name;
        const workspace = special
            ? Hyprland.workspaces.values.find(candidate => candidate.monitor === monitor && candidate.name === special)
            : monitor.activeWorkspace;
        if (!workspace)
            return false;

        // The workspace's hasFullscreen also counts maximized clients. Check
        // Hyprland's internal fullscreen bit (2), not the client-reported mode.
        return workspace.toplevels.values.some(window => {
            if (window.workspace !== workspace)
                return false;
            const client = window.lastIpcObject;
            return !client.hidden && (client.fullscreen & 2) !== 0;
        });
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            switch (event.name) {
            case "workspacev2":
            case "moveworkspacev2":
            case "activespecialv2":
                // The normal workspace can change on an unfocused output, and
                // the visible special workspace is only exposed in monitor JSON.
                refreshMonitors.start();
                break;
            case "fullscreen":
            case "openwindow":
            case "closewindow":
            case "movewindowv2":
            case "togglegroup":
            case "moveintogroup":
            case "moveoutofgroup":
                refreshClients.start();
                break;
            }
        }
    }

    // Coalesce event bursts without polling or starting a process per screen.
    Timer {
        id: refreshMonitors
        interval: 50
        onTriggered: Hyprland.refreshMonitors()
    }

    Timer {
        id: refreshClients
        interval: 50
        onTriggered: Hyprland.refreshToplevels()
    }
}
