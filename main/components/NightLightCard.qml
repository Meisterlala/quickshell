pragma ComponentBehavior: Bound

import ".."
import "../services"
import QtQuick
import QtQuick.Controls.Basic as Controls
import QtQuick.Layouts

Rectangle {
    id: root
    required property NightLight service
    readonly property var settings: service.result?.settings
    readonly property string mode: service.selectedMode
    readonly property bool manual: mode === "manual"
    readonly property bool adjustable: manual && !!settings && !service.error && HelperBuild.ready
    // Reserve room in the layer surface so only the contents animate.
    readonly property real expandedHeight: header.implicitHeight + sliderPanel.fullHeight + (alert.visible ? alert.implicitHeight + 10 : 0)
    readonly property color accent: mode === "off" ? theme.subtext0 : theme.yellow
    readonly property string temperature: settings ? (settings.neutral ? "Neutral" : settings.temperature + " K") : "—"
    readonly property string gamma: settings ? Math.round(settings.gamma) + "%" : "—"

    implicitHeight: content.implicitHeight
    radius: 11
    color: theme.alpha(theme.text, 0.045)
    border.width: 1
    border.color: theme.alpha(accent, manual ? 0.22 : 0.13)

    Theme {
        id: theme
    }

    component Label: Text {
        color: theme.text
        font.family: theme.fontFamily
        font.pixelSize: 12
    }

    ColumnLayout {
        id: content
        width: parent.width
        spacing: 0

        Item {
            id: header
            Layout.fillWidth: true
            implicitHeight: 50

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 10
                spacing: 9

                Rectangle {
                    implicitWidth: 32
                    implicitHeight: 32
                    radius: 8
                    color: theme.alpha(root.accent, 0.13)
                    Label {
                        anchors.centerIn: parent
                        text: root.mode === "off" ? "󰖨" : "󰖔"
                        color: root.accent
                        font.pixelSize: 17
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 1
                    Label {
                        Layout.fillWidth: true
                        text: "Night Light"
                        font.weight: Font.DemiBold
                        font.pixelSize: 13
                        elide: Text.ElideRight
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: !root.manual || root.service.switching
                        text: root.service.switching ? "Switching…" : root.settings ? root.temperature + "  ·  " + root.gamma : root.service.error ? "Unavailable" : "Loading…"
                        color: theme.subtext0
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    implicitWidth: 198
                    implicitHeight: 34
                    radius: 8
                    color: theme.base
                    border.width: 1
                    border.color: theme.alpha(theme.text, 0.06)

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 3
                        spacing: 3
                        Repeater {
                            model: ["Auto", "Manual", "Off"]
                            Controls.Button {
                                id: modeButton
                                required property string modelData
                                readonly property string choice: modelData.toLowerCase()
                                readonly property bool selected: root.mode === choice
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 1
                                text: modelData
                                enabled: HelperBuild.ready && (choice !== "manual" || (!!root.settings && !root.service.error))
                                Accessible.role: Accessible.RadioButton
                                Accessible.checked: selected
                                Accessible.checkable: true
                                onClicked: {
                                    if (!selected || root.service.error)
                                        root.service.change([choice]);
                                }
                                background: Rectangle {
                                    radius: 6
                                    color: modeButton.selected ? theme.alpha(root.accent, 0.16) : modeButton.down ? theme.surface1 : modeButton.hovered ? theme.surface0 : "transparent"
                                    border.color: modeButton.visualFocus ? root.accent : "transparent"
                                }
                                contentItem: Label {
                                    text: modeButton.text
                                    color: modeButton.selected ? root.accent : modeButton.enabled ? theme.subtext0 : theme.overlay1
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                }
                            }
                        }
                    }
                }
            }
        }

        Item {
            id: sliderPanel
            readonly property real fullHeight: sliders.implicitHeight + 14
            Layout.fillWidth: true
            implicitHeight: root.manual ? fullHeight : 0
            clip: true
            visible: implicitHeight > 0

            Behavior on implicitHeight {
                NumberAnimation {
                    duration: 160
                    easing.type: Easing.OutCubic
                }
            }

            Rectangle {
                x: 12
                width: parent.width - 24
                height: 1
                color: theme.alpha(theme.text, 0.08)
            }

            ColumnLayout {
                id: sliders
                x: 12
                y: 8
                width: parent.width - 24
                spacing: 8
                Adjustment {
                    title: "Temperature"
                    current: root.settings && !root.settings.neutral ? root.settings.temperature : neutralValue
                    reading: root.temperature
                    minimum: 1000
                    maximum: Math.max(10000, Math.ceil((root.settings?.temperature ?? 0) / step) * step)
                    step: 100
                    unit: " K"
                    neutralValue: 6500
                    tint: positionValue > neutralValue ? theme.sky : theme.yellow
                    onEdited: value => root.service.change(value === neutralValue ? ["neutral"] : ["temperature", String(value)])
                }
                Adjustment {
                    title: "Gamma"
                    current: root.settings?.gamma ?? 100
                    reading: root.gamma
                    minimum: 5
                    maximum: Math.floor((root.service.result?.maxGamma ?? 100) / step) * step
                    step: 5
                    unit: "%"
                    resetValue: 100
                    tint: theme.sky
                    onEdited: value => root.service.change(["gamma", String(value)])
                }
            }
        }

        Label {
            id: alert
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            Layout.bottomMargin: 10
            visible: text.length > 0
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: root.service.error
            color: theme.red
            font.pixelSize: 11
        }
    }

    component Adjustment: ColumnLayout {
        id: adjustment
        required property string title
        required property string reading
        required property string unit
        required property real current
        required property int minimum
        required property int maximum
        required property int step
        required property color tint
        property real neutralValue: NaN
        property real resetValue: NaN
        property real queuedValue: NaN
        readonly property real referenceValue: isNaN(resetValue) ? neutralValue : resetValue
        readonly property real positionValue: slider.valueAt(slider.position)
        readonly property string displayedValue: !slider.pressed && isNaN(queuedValue) ? reading : positionValue === neutralValue ? "Neutral" : positionValue + unit
        signal edited(real value)
        Layout.fillWidth: true
        spacing: 1

        function reset() {
            if (!root.adjustable)
                return;
            applyDelay.stop();
            queuedValue = NaN;
            edited(referenceValue);
        }

        // Throttle display updates, but keep the last position in each batch.
        Timer {
            id: applyDelay
            interval: 80
            onTriggered: {
                if (root.adjustable)
                    adjustment.edited(adjustment.queuedValue);
                adjustment.queuedValue = NaN;
            }
        }

        Connections {
            target: root
            function onManualChanged() {
                if (!root.manual) {
                    applyDelay.stop();
                    adjustment.queuedValue = NaN;
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: adjustment.title
                color: theme.subtext0
                elide: Text.ElideRight
            }
            Label {
                id: valueLabel
                enabled: root.adjustable
                activeFocusOnTab: enabled
                text: adjustment.displayedValue
                color: adjustment.tint
                font.underline: resetHover.hovered || activeFocus
                Accessible.role: Accessible.Button
                Accessible.name: "Reset " + adjustment.title.toLowerCase() + " to " + (isNaN(adjustment.resetValue) ? "neutral" : adjustment.resetValue + adjustment.unit)
                Accessible.onPressAction: adjustment.reset()
                Keys.onReturnPressed: adjustment.reset()
                Keys.onSpacePressed: adjustment.reset()
                Controls.ToolTip.visible: resetHover.hovered
                Controls.ToolTip.delay: 450
                Controls.ToolTip.text: valueLabel.Accessible.name
                HoverHandler {
                    id: resetHover
                    cursorShape: Qt.PointingHandCursor
                }
                TapHandler {
                    onTapped: adjustment.reset()
                }
            }
        }
        Controls.Slider {
            id: slider
            Layout.fillWidth: true
            implicitHeight: 26
            enabled: root.adjustable
            Accessible.name: adjustment.title
            from: adjustment.minimum
            to: adjustment.maximum
            stepSize: adjustment.step
            snapMode: Controls.Slider.SnapAlways
            Binding on value {
                value: adjustment.current
                // Don't pull the thumb back to an older IPC reading mid-drag.
                when: !slider.pressed && isNaN(adjustment.queuedValue) && !root.service.busy
                restoreMode: Binding.RestoreNone
            }
            onMoved: {
                adjustment.queuedValue = Math.min(to, Math.round(value));
                if (!applyDelay.running)
                    applyDelay.start();
            }
            background: Rectangle {
                x: slider.leftPadding
                y: (slider.height - height) / 2
                width: slider.availableWidth
                height: 5
                radius: 2.5
                color: theme.surface1
                Rectangle {
                    width: slider.visualPosition * parent.width
                    height: parent.height
                    radius: parent.radius
                    color: theme.alpha(adjustment.tint, slider.enabled ? 0.55 : 0.23)
                }
                Rectangle {
                    visible: adjustment.referenceValue > slider.from && adjustment.referenceValue < slider.to
                    x: visible ? (slider.availableWidth - slider.handle.width) * (adjustment.referenceValue - slider.from) / (slider.to - slider.from) + (slider.handle.width - width) / 2 : 0
                    width: 2
                    height: parent.height
                    color: theme.alpha(theme.text, 0.38)
                }
            }
            handle: Rectangle {
                x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
                y: (slider.height - height) / 2
                implicitWidth: 14
                implicitHeight: 14
                radius: 7
                color: slider.enabled ? adjustment.tint : theme.overlay1
                border.width: slider.visualFocus ? 2 : 0
                border.color: theme.crust
            }
        }
    }
}
