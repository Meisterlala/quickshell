pragma ComponentBehavior: Bound

import "../components"
import ".."
import "../components/ModuleData.js" as ModuleData
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Widgets

ClippingRectangle {
    id: root

    required property var barWindow
    property var ipc: null
    property bool moduleVisible: true
    property int interval: 900000
    property string moduleName: "updates"
    property string updateCommand: "ghostty -e bash -lc 'topgrade; echo; read -rp \"Press Enter to close...\"'"
    property bool readingCache: false
    property bool forceAfterCache: false
    readonly property int updateRowHeight: 16
    property int count: 0
    property bool offlineQueued: false
    property int offlineCount: -1
    property var offlinePackages: ({})
    property string state: "updated"
    property var counts: ({})
    property var items: []
    property int truncated: 0
    property string errorText: ""
    property bool stale: false
    property string status: "ok"
    readonly property bool hasUpdates: count > 0
    readonly property bool hasError: errorText.length > 0 || state === "error"
    readonly property string accent: hasError ? theme.red : state === "critical" ? theme.red : state === "warning" ? theme.yellow : theme.sky
    readonly property bool tooltipVisible: mouse.containsMouse

    function sourceColor(source) {
        if (source === "core")
            return theme.red;
        if (source === "extra")
            return theme.sky;
        if (source === "multilib")
            return theme.rosewater;
        if (source === "aur")
            return theme.yellow;
        if (source === "devel")
            return "#fab387";
        if (source === "flatpak" || source === "flatpak-runtime")
            return theme.sky;
        return theme.subtext0;
    }

    function sourceLabel(source) {
        if (source === "flatpak")
            return "Flatpak apps";
        if (source === "flatpak-runtime")
            return "Flatpak runtimes";
        return source;
    }

    function sourceCount(source) {
        return Number((counts || {})[source] || 0);
    }

    function visibleSources() {
        const order = ["core", "extra", "multilib", "aur", "devel", "flatpak", "flatpak-runtime"];
        const result = [];
        for (const source of order) {
            if (sourceCount(source) > 0)
                result.push(source);
        }
        for (const source of Object.keys(counts || {}).sort()) {
            if (order.indexOf(source) < 0 && sourceCount(source) > 0)
                result.push(source);
        }
        return result;
    }

    function loadUpdates() {
        if (!moduleVisible || refreshRunner.running)
            return;
        readingCache = true;
        refreshRunner.run(["--cached"]);
    }

    function refresh(force) {
        if (!moduleVisible)
            return;
        if (readingCache) {
            forceAfterCache = forceAfterCache || Boolean(force);
            return;
        }
        if (!refreshRunner.running)
            refreshRunner.run(force ? ["--force"] : []);
    }

    function runUpdate() {
        Quickshell.execDetached(["/usr/bin/sh", "-lc", updateCommand]);
    }

    function applyOutput(output) {
        const trimmed = output.trim();
        if (trimmed.length === 0) {
            errorText = "No update output";
            state = "error";
            return;
        }

        try {
            const parsed = ModuleData.parseObject(trimmed);
            count = Number(parsed.count || 0);
            offlineQueued = Boolean(parsed.offlineQueued || false);
            offlineCount = parsed.offlineCount === undefined ? -1 : Number(parsed.offlineCount);
            offlinePackages = parsed.offlinePackages || ({});
            state = String(parsed.state || "normal");
            counts = parsed.counts || ({});
            items = parsed.items || [];
            truncated = Number(parsed.truncated || 0);
            stale = Boolean(parsed.stale || false);
            status = String(parsed.status || "ok");
            errorText = String(parsed.error || "").trim();
        } catch (error) {
            errorText = trimmed;
            state = "error";
        }
    }

    function scrollList(delta) {
        if (!tooltipVisible)
            return;

        const list = listLoader.item;
        if (!list)
            return;
        const minY = list.originY;
        const maxY = minY + Math.max(0, list.contentHeight - list.height);
        list.contentY = Math.max(minY, Math.min(maxY, list.contentY - delta));
    }

    implicitWidth: compactContent.implicitWidth + 20
    implicitHeight: 34
    radius: 8
    color: mouse.containsMouse ? theme.surface2 : theme.alpha(theme.surface0, 0.28)
    border.color: hasError ? theme.alpha(theme.red, 0.72) : theme.alpha(theme.text, 0.1)
    border.width: 1
    contentUnderBorder: true
    visible: moduleVisible && (hasUpdates || offlineQueued || hasError)

    Theme {
        id: theme
    }

    Row {
        id: compactContent

        anchors.centerIn: parent
        spacing: 6

        Text {
            anchors.verticalCenter: parent.verticalCenter
            color: theme.text
            font.family: theme.fontFamily
            font.pixelSize: theme.barFontPixelSize
            visible: root.hasError || !root.offlineQueued
            text: root.hasError && !root.hasUpdates ? "err" : String(root.count)
            textFormat: Text.PlainText
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            color: theme.text
            font.family: theme.fontFamily
            font.pixelSize: theme.barFontPixelSize
            text: root.hasError ? "" : "󱍷"
            textFormat: Text.PlainText
        }
    }

    BarPopup {
        id: tooltipWindow

        readonly property int maxTooltipHeight: root.barWindow && root.barWindow.screen ? Math.max(180, Math.round((root.barWindow.screen.height - root.barWindow.height - margin * 2) * 0.75)) : 520

        barWindow: root.barWindow
        anchorItem: root
        shown: root.tooltipVisible
        implicitWidth: 720
        implicitHeight: Math.min(maxTooltipHeight, headerColumn.implicitHeight + (listLoader.height > 0 ? listLoader.height + 10 : 0) + 28)

        PopupSurface {
            anchors.fill: parent
            clip: true

            Column {
                id: detailsColumn

                anchors.fill: parent
                anchors.margins: 14
                spacing: 10

                Column {
                    id: headerColumn

                    width: parent.width
                    spacing: 10

                    Row {
                        width: parent.width
                        spacing: 8

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            color: theme.text
                            font.family: theme.fontFamily
                            font.pixelSize: theme.barFontPixelSize + 3
                            text: root.hasError ? "" : "󱍷"
                        }

                        Column {
                            width: parent.width - 30
                            spacing: 2

                            Text {
                                width: parent.width
                                color: theme.text
                                font.family: theme.fontFamily
                                font.pixelSize: theme.tooltipFontPixelSize + 1
                                font.bold: true
                                text: root.hasError && !root.hasUpdates ? "Update check incomplete" : `${root.count} package update${root.count === 1 ? "" : "s"}`
                            }

                            Text {
                                width: parent.width
                                color: theme.subtext0
                                font.family: theme.fontFamily
                                font.pixelSize: theme.tooltipFontPixelSize
                                text: root.offlineQueued ? (root.offlineCount >= 0 ? `Offline update scheduled — ${root.offlineCount} package${root.offlineCount === 1 ? "" : "s"} to install on the next reboot` : "Offline update scheduled — will install on the next reboot") : root.stale ? "Includes cached results · right-click to refresh" : root.hasError ? "Some update sources could not be checked" : "Left-click to run Topgrade · right-click to refresh"
                                wrapMode: Text.Wrap
                            }
                        }
                    }

                    Text {
                        visible: root.hasError
                        width: parent.width
                        color: theme.red
                        font.family: theme.fontFamily
                        font.pixelSize: theme.tooltipFontPixelSize
                        text: root.errorText
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        maximumLineCount: 6
                        elide: Text.ElideRight
                    }

                    Flow {
                        visible: root.hasUpdates
                        width: parent.width
                        spacing: 10

                        Repeater {
                            model: root.visibleSources()

                            SourceChip {
                                required property string modelData

                                label: root.sourceLabel(modelData)
                                count: root.sourceCount(modelData)
                                accent: root.sourceColor(modelData)
                            }
                        }
                    }

                    Rectangle {
                        visible: root.hasUpdates
                        width: parent.width
                        height: 1
                        color: theme.alpha(theme.text, 0.1)
                    }
                }

                Loader {
                    id: listLoader

                    active: tooltipWindow.visible && height > 0
                    width: parent.width
                    height: {
                        const rows = root.items.length * (root.updateRowHeight + 1);
                        const footer = root.truncated > 0 ? root.updateRowHeight : 0;
                        return Math.max(0, Math.min(rows + footer, tooltipWindow.maxTooltipHeight - headerColumn.implicitHeight - 38));
                    }

                    sourceComponent: ListView {
                        id: updateList

                        clip: true
                        model: root.items
                        spacing: 1
                        reuseItems: true
                        boundsBehavior: Flickable.StopAtBounds

                        delegate: UpdateRow {
                            required property var modelData

                            width: updateList.width
                            source: String(modelData.source || "repo")
                            packageName: String(modelData.name || "")
                            versionText: modelData.scope ? `${modelData.scope} · ${modelData.branch}/${modelData.arch} · ${modelData.new}` : `${modelData.old || ""} → ${modelData.new || ""}`
                            scheduled: root.offlineQueued && !modelData.scope && root.offlinePackages[packageName] === modelData.new
                        }

                        footer: Text {
                            visible: root.truncated > 0
                            height: visible ? root.updateRowHeight : 0
                            width: updateList.width
                            color: theme.subtext0
                            font.family: theme.fontFamily
                            font.pixelSize: theme.tooltipFontPixelSize
                            text: `… and ${root.truncated} more`
                        }
                    }
                }
            }
        }
    }

    component SourceChip: Rectangle {
        id: chipRoot

        required property string label
        required property int count
        required property string accent

        implicitWidth: chipText.implicitWidth + 14
        implicitHeight: 22
        radius: 7
        color: theme.alpha(String(accent), 0.16)
        border.color: theme.alpha(String(accent), 0.35)
        border.width: 1

        Text {
            id: chipText

            anchors.centerIn: parent
            color: chipRoot.accent
            font.family: theme.fontFamily
            font.pixelSize: 11
            text: `${chipRoot.label}: ${chipRoot.count}`
        }
    }

    component UpdateRow: Item {
        id: rowRoot

        required property string source
        required property string packageName
        required property string versionText
        required property bool scheduled

        height: root.updateRowHeight

        Text {
            id: sourceLabel

            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: 102
            color: root.sourceColor(rowRoot.source)
            font.family: theme.fontFamily
            font.pixelSize: 11
            text: root.sourceLabel(rowRoot.source)
            textFormat: Text.PlainText
        }

        Text {
            id: packageLabel

            anchors.left: sourceLabel.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Math.max(80, parent.width - sourceLabel.width - 280))
            color: theme.text
            elide: Text.ElideRight
            font.family: theme.fontFamily
            font.pixelSize: 11
            font.bold: true
            text: rowRoot.packageName
            textFormat: Text.PlainText
        }

        Text {
            id: versionLabel

            anchors.left: packageLabel.right
            anchors.leftMargin: 14
            anchors.right: scheduledLabel.left
            anchors.rightMargin: root.offlineQueued ? 14 : 0
            anchors.verticalCenter: parent.verticalCenter
            color: theme.subtext0
            elide: Text.ElideLeft
            font.family: theme.fontFamily
            font.pixelSize: 11
            horizontalAlignment: Text.AlignRight
            text: rowRoot.versionText
            textFormat: Text.PlainText
        }

        Text {
            id: scheduledLabel

            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: root.offlineQueued ? 92 : 0
            visible: root.offlineQueued
            color: rowRoot.scheduled ? theme.sky : theme.subtext0
            font.family: theme.fontFamily
            font.pixelSize: 11
            horizontalAlignment: Text.AlignRight
            text: rowRoot.scheduled ? "Scheduled" : ""
            textFormat: Text.PlainText
        }
    }

    MouseArea {
        id: mouse

        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        hoverEnabled: true
        z: 10
        onClicked: event => {
            if (event.button === Qt.LeftButton)
                root.runUpdate();
            else if (event.button === Qt.RightButton)
                root.refresh(true);
        }
        onWheel: wheel => {
            root.scrollList(wheel.angleDelta.y);
            wheel.accepted = true;
        }
    }

    Timer {
        interval: root.interval
        running: root.moduleVisible && root.interval > 0
        repeat: true
        onTriggered: root.refresh(false)
    }

    HelperProcess {
        id: refreshRunner
        helper: "updates"
        onOutput: text => {
            if (root.moduleVisible)
                root.applyOutput(text);
        }
        onExited: code => {
            if (root.readingCache) {
                root.readingCache = false;
                const force = root.forceAfterCache;
                root.forceAfterCache = false;
                Qt.callLater(() => root.refresh(force));
            } else if (code !== 0 && root.moduleVisible && refreshRunner.outputText.trim().length === 0) {
                root.stale = root.hasUpdates;
                root.errorText = refreshRunner.errorText.trim() || `Update helper failed (exit ${code})`;
            }
        }
    }

    Connections {
        function onRefreshRequested(name) {
            if (name === root.moduleName || name === "all")
                root.refresh(true);
        }

        target: root.ipc
    }

    Component.onCompleted: loadUpdates()
    onModuleVisibleChanged: {
        if (moduleVisible)
            loadUpdates();
    }
}
