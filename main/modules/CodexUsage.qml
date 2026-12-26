pragma ComponentBehavior: Bound

import "../components"
import ".."
import "../components/ModuleData.js" as ModuleData
import QtQuick
import Quickshell.Widgets

ClippingRectangle {
    id: root

    required property var barWindow
    property var ipc: null
    property bool moduleVisible: true
    property int interval: 300000
    readonly property int compactHorizontalPadding: 20
    readonly property int compactHeight: 34
    readonly property int cornerRadius: 8
    property var primary: ({
            "label": "5h",
            "available": false,
            "usedPercent": 0,
            "resetIn": "",
            "resetAt": ""
        })
    property var secondary: ({
            "label": "7d",
            "available": false,
            "usedPercent": 0,
            "resetIn": "",
            "resetAt": ""
        })
    property var bankedResets: []
    property int bankedResetCount: 0
    property double lastFetch: 0
    readonly property bool hasBankedResets: bankedResets.length > 0 || bankedResetCount > 0
    property var credits: ({
            "hasCredits": false,
            "unlimited": false,
            "balance": null
        })
    property string moduleState: "normal"
    property string errorText: ""
    readonly property bool hasData: errorText.length === 0
    readonly property real primaryPercent: ModuleData.clampPercent(primary.usedPercent)
    readonly property real secondaryPercent: ModuleData.clampPercent(secondary.usedPercent)
    readonly property bool hasCredits: Boolean(credits.hasCredits || credits.unlimited || (credits.balance && String(credits.balance) !== "0"))
    readonly property string accent: moduleState === "critical" || errorText.length > 0 ? theme.red : moduleState === "warning" ? theme.yellow : theme.sky
    readonly property string accentSoft: theme.alpha(String(accent), moduleState === "normal" ? 0.3 : 0.42)
    readonly property bool tooltipVisible: mouse.containsMouse
    readonly property string creditsText: credits.unlimited ? "credits: unlimited" : `credits balance: ${credits.balance ?? "n/a"}`

    function plainTooltip(value) {
        return String(value ?? "").replace(/\r/g, "\n").replace(/<[^>]*>/g, "").trim();
    }

    function resetText(windowData) {
        if (!windowData.available)
            return "not reported by Codex";

        return `resets in ${windowData.resetIn || "?"} at ${windowData.resetAt || "?"}`;
    }

    function bankedLabel(credit) {
        const title = String(credit.title || "").trim();
        if (title.length > 0)
            return title;

        const type = String(credit.resetType || "");
        if (type === "codexRateLimits")
            return "Codex rate limits";
        if (type.length > 0 && type !== "unknown")
            return type;
        return "Rate limit reset";
    }

    function resetColor(seconds) {
        const remaining = Number(seconds);
        if (!Number.isFinite(remaining) || remaining < 0)
            return theme.overlay1;
        if (remaining <= 15 * 60)
            return theme.red;
        if (remaining <= 60 * 60)
            return theme.yellow;
        if (remaining <= 24 * 3600)
            return theme.green;
        return theme.sky;
    }

    function refresh() {
        if (!moduleVisible || refreshRunner.running)
            return;

        refreshRunner.run();
    }

    function refreshIfStale() {
        if (Date.now() - lastFetch > 30000)
            refresh();
    }

    function applyOutput(output) {
        const trimmed = output.trim();
        if (trimmed.length === 0) {
            errorText = "No Codex usage output";
            return;
        }

        try {
            const parsed = ModuleData.parseObject(trimmed);
            if (parsed.error) {
                errorText = plainTooltip(parsed.error);
                return;
            }

            primary = parsed.primary || primary;
            secondary = parsed.secondary || secondary;
            bankedResets = (Array.isArray(parsed.bankedResets) ? parsed.bankedResets : []).slice().sort((a, b) => {
                const ea = Number(a.expiresAt);
                const eb = Number(b.expiresAt);
                if (ea < 0 && eb < 0)
                    return 0;
                if (ea < 0)
                    return 1;
                if (eb < 0)
                    return -1;
                return ea - eb;
            });
            bankedResetCount = Number(parsed.bankedResetCount ?? bankedResets.length);
            credits = parsed.credits || credits;
            moduleState = String(parsed.state || "normal");
            errorText = "";
            lastFetch = Date.now();
        } catch (error) {
            errorText = plainTooltip(trimmed);
        }
    }

    implicitWidth: errorText.length > 0 ? errorLabel.implicitWidth + 24 : compactContent.implicitWidth + compactHorizontalPadding
    implicitHeight: compactHeight
    radius: cornerRadius
    color: mouse.containsMouse ? theme.surface2 : theme.alpha(theme.surface0, 0.28)
    border.color: theme.alpha(theme.text, 0.1)
    border.width: 1
    contentUnderBorder: true
    visible: moduleVisible

    Theme {
        id: theme
    }

    Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        visible: root.hasData
        width: parent.width * root.secondaryPercent / 100
        radius: 0
        color: root.accentSoft
    }

    Row {
        id: compactContent

        anchors.centerIn: parent
        visible: root.hasData
        spacing: 6

        Text {
            anchors.verticalCenter: parent.verticalCenter
            color: root.accent
            font.family: theme.fontFamily
            font.pixelSize: theme.barFontPixelSize
            text: "󱙺"
        }

        Text {
            id: usageLabel

            anchors.verticalCenter: parent.verticalCenter
            visible: Boolean(root.primary.available)
            color: theme.text
            font.family: theme.fontFamily
            font.pixelSize: theme.barFontPixelSize
            font.bold: false
            text: `${Math.round(root.primaryPercent)}%`
        }
    }

    Text {
        id: errorLabel

        anchors.centerIn: parent
        visible: !root.hasData
        color: theme.red
        font.family: theme.fontFamily
        font.pixelSize: theme.barFontPixelSize
        text: "Codex: err"
    }

    BarPopup {
        id: tooltipWindow

        barWindow: root.barWindow
        anchorItem: root
        shown: root.tooltipVisible
        implicitWidth: 300
        implicitHeight: root.errorText.length > 0 ? errorPopupLabel.implicitHeight + 24 : detailsColumn.implicitHeight + 28

        PopupSurface {
            anchors.fill: parent
            color: theme.alpha(theme.surface1, 0.97)

            Text {
                id: errorPopupLabel

                anchors.fill: parent
                anchors.margins: 12
                visible: root.errorText.length > 0
                text: root.errorText
                color: theme.red
                font.family: theme.fontFamily
                font.pixelSize: theme.tooltipFontPixelSize
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
            }

            Column {
                id: detailsColumn

                anchors.fill: parent
                anchors.margins: 14
                visible: root.errorText.length === 0
                spacing: 10

                Row {
                    width: parent.width
                    spacing: 8

                    Text {
                        color: root.accent
                        font.family: theme.fontFamily
                        font.pixelSize: theme.barFontPixelSize + 2
                        text: "󱙺"
                    }

                    Text {
                        width: parent.width - 28
                        color: theme.text
                        font.family: theme.fontFamily
                        font.pixelSize: theme.tooltipFontPixelSize + 1
                        font.bold: true
                        text: "Codex usage"
                    }
                }

                UsageDetail {
                    width: parent.width
                    usage: root.primary
                    percent: root.primaryPercent
                    accent: root.accent
                    fillColor: root.accentSoft
                }

                UsageDetail {
                    width: parent.width
                    usage: root.secondary
                    percent: root.secondaryPercent
                    accent: root.accent
                    fillColor: root.accentSoft
                }

                Rectangle {
                    visible: root.hasBankedResets
                    width: parent.width
                    height: 1
                    color: theme.alpha(theme.text, 0.1)
                }

                Column {
                    id: resetsColumn

                    visible: root.hasBankedResets
                    width: parent.width
                    spacing: 5

                    Text {
                        width: parent.width
                        color: theme.overlay1
                        font.family: theme.fontFamily
                        font.pixelSize: theme.tooltipFontPixelSize - 1
                        text: root.bankedResetCount > 0 ? `Banked resets · ${root.bankedResetCount}` : "Banked resets"
                    }

                    Text {
                        visible: root.bankedResets.length === 0
                        width: parent.width
                        color: theme.subtext0
                        font.family: theme.fontFamily
                        font.pixelSize: theme.tooltipFontPixelSize
                        text: `${root.bankedResetCount} available (details unavailable)`
                    }

                    Repeater {
                        model: root.bankedResets

                        delegate: Rectangle {
                            id: resetRow

                            required property var modelData
                            readonly property string urgencyColor: root.resetColor(modelData.remainingSeconds)
                            readonly property string label: root.bankedLabel(modelData)
                            readonly property string description: String(modelData.description || "").trim()
                            width: resetsColumn.width
                            height: description.length > 0 ? 46 : 34
                            radius: 8
                            color: theme.alpha(urgencyColor, 0.16)
                            border.color: theme.alpha(urgencyColor, 0.45)
                            border.width: 1

                            Column {
                                anchors.left: parent.left
                                anchors.leftMargin: 9
                                anchors.right: resetInText.left
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 1

                                Text {
                                    width: parent.width
                                    color: resetRow.urgencyColor
                                    font.family: theme.fontFamily
                                    font.pixelSize: theme.tooltipFontPixelSize
                                    font.bold: true
                                    elide: Text.ElideRight
                                    text: resetRow.label
                                }

                                Text {
                                    visible: resetRow.description.length > 0
                                    width: parent.width
                                    color: theme.subtext0
                                    font.family: theme.fontFamily
                                    font.pixelSize: theme.tooltipFontPixelSize - 1
                                    elide: Text.ElideRight
                                    text: resetRow.description
                                }
                            }

                            Column {
                                id: resetInText

                                anchors.right: parent.right
                                anchors.rightMargin: 9
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 1

                                Text {
                                    anchors.right: parent.right
                                    color: resetRow.urgencyColor
                                    font.family: theme.fontFamily
                                    font.pixelSize: theme.tooltipFontPixelSize
                                    font.bold: true
                                    text: resetRow.modelData.resetInShort || "no expiry"
                                }

                                Text {
                                    anchors.right: parent.right
                                    visible: Boolean(resetRow.modelData.resetAt)
                                    color: theme.subtext0
                                    font.family: theme.fontFamily
                                    font.pixelSize: theme.tooltipFontPixelSize - 2
                                    text: `at ${resetRow.modelData.resetAt}`
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    visible: root.hasCredits
                    width: parent.width
                    height: 1
                    color: theme.alpha(theme.text, 0.1)
                }

                Text {
                    visible: root.hasCredits
                    width: parent.width
                    color: theme.subtext0
                    font.family: theme.fontFamily
                    font.pixelSize: theme.tooltipFontPixelSize
                    text: root.creditsText
                }
            }
        }
    }

    component UsageDetail: Column {
        id: detailRoot

        required property var usage
        required property real percent
        required property string accent
        required property string fillColor

        spacing: 3

        UsageBar {
            width: parent.width
            label: String(detailRoot.usage.label || "")
            percent: detailRoot.percent
            available: Boolean(detailRoot.usage.available)
            accent: detailRoot.accent
            fillColor: detailRoot.fillColor
        }

        Text {
            width: parent.width
            color: theme.subtext0
            font.family: theme.fontFamily
            font.pixelSize: theme.tooltipFontPixelSize
            text: root.resetText(detailRoot.usage)
        }
    }

    component UsageBar: Item {
        id: rowRoot

        required property string label
        required property real percent
        required property bool available
        required property string accent
        required property string fillColor
        property int barHeight: 22
        property int fontPixelSize: 11
        property int labelWidth: 34

        height: barHeight

        ClippingRectangle {
            anchors.fill: parent
            radius: 4
            color: theme.alpha(theme.crust, 0.28)
            border.color: theme.alpha(String(rowRoot.accent), 0.22)
            border.width: 1
            contentUnderBorder: true

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: rowRoot.available ? Math.max(3, parent.width * rowRoot.percent / 100) : 0
                radius: 0
                color: rowRoot.fillColor
            }
        }

        Row {
            anchors.fill: parent
            anchors.leftMargin: 5
            anchors.rightMargin: 5

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: rowRoot.labelWidth
                color: theme.text
                font.family: theme.fontFamily
                font.pixelSize: rowRoot.fontPixelSize
                text: rowRoot.label
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - rowRoot.labelWidth
                color: theme.text
                font.family: theme.fontFamily
                font.pixelSize: rowRoot.fontPixelSize
                horizontalAlignment: Text.AlignRight
                text: rowRoot.available ? `${Math.round(rowRoot.percent)}%` : "--"
            }
        }
    }

    MouseArea {
        id: mouse

        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        hoverEnabled: true
        z: 10
        onClicked: root.refresh()
        onEntered: root.refreshIfStale()
    }

    Timer {
        interval: root.interval
        running: root.moduleVisible && root.interval > 0
        repeat: true
        onTriggered: root.refresh()
    }

    HelperProcess {
        id: refreshRunner
        helper: "codex-usage"
        onOutput: text => root.applyOutput(text)
    }

    Connections {
        target: root.ipc
        function onRefreshRequested(name) {
            if (name === "codex-usage" || name === "all")
                root.refresh();
        }
    }

    Component.onCompleted: refresh()
    onTooltipVisibleChanged: {
        if (tooltipVisible)
            refreshIfStale();
    }
    onModuleVisibleChanged: {
        if (moduleVisible)
            refresh();
    }
}
