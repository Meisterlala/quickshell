pragma ComponentBehavior: Bound

import ".."
import "../components"
import QtQuick

Item {
    id: root

    required property int percentage
    required property var barWindow
    property bool charging: false
    property string controllerName: "Steam Controller"

    visible: percentage >= 0
    implicitWidth: icon.width
    implicitHeight: 34

    Theme {
        id: theme
    }

    Item {
        id: icon

        anchors.centerIn: parent
        width: 36
        height: 26

        Image {
            anchors.fill: parent
            source: "../assets/steam-controller-outline.svg"
            sourceSize.width: icon.width * 2
        }

        Item {
            // Clip the filled copy without scaling it, like a battery gauge.
            width: icon.width * Math.max(0, Math.min(100, root.percentage)) / 100
            height: icon.height
            clip: true
            visible: width > 0

            Image {
                width: icon.width
                height: icon.height
                source: "../assets/steam-controller-filled.svg"
                sourceSize.width: icon.width * 2
            }
        }

        Image {
            // Status colors cover the whole outline, independently of the fill.
            anchors.fill: parent
            source: root.percentage < 0 ? ""
                  : root.charging ? "../assets/steam-controller-charging.svg"
                  : root.percentage < 10 ? "../assets/steam-controller-critical.svg"
                  : root.percentage < 25 ? "../assets/steam-controller-low.svg" : ""
            sourceSize.width: icon.width * 2

        }
    }

    HoverHandler {
        id: hover
    }

    BarPopup {
        barWindow: root.barWindow
        anchorItem: root
        shown: hover.hovered
        implicitWidth: labels.implicitWidth + 24
        implicitHeight: labels.implicitHeight + 14

        PopupSurface {
            anchors.fill: parent

            Column {
                id: labels

                anchors.centerIn: parent
                spacing: 3

                Text {
                    text: root.controllerName
                    textFormat: Text.PlainText
                    color: theme.text
                    font.family: theme.fontFamily
                    font.pixelSize: theme.tooltipFontPixelSize
                    font.bold: true
                }

                Text {
                    text: `Battery: ${root.percentage}%`
                    color: theme.text
                    font.family: theme.fontFamily
                    font.pixelSize: theme.tooltipFontPixelSize
                }

                Text {
                    visible: root.charging
                    text: "Charging"
                    color: theme.green
                    font.family: theme.fontFamily
                    font.pixelSize: theme.tooltipFontPixelSize
                }
            }
        }
    }
}
