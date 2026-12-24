import ".."
import QtQuick
import QtQuick.Controls.Basic as Basic

Basic.ToolTip {
    id: root

    delay: 450
    padding: 10
    font.family: theme.fontFamily
    font.pixelSize: theme.tooltipFontPixelSize

    contentItem: Text {
        text: root.text
        color: theme.text
        font: root.font
        textFormat: Text.PlainText
    }
    background: Rectangle {
        color: theme.alpha(theme.surface1, 0.95)
        border.width: 1
        border.color: theme.alpha(theme.text, 0.12)
        radius: 8
    }

    Theme { id: theme }
}
