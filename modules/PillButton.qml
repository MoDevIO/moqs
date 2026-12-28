import QtQuick
import qs.config

// A rounded button with a label; primary is white. Its height, padding and font size suit a
// list row unless given.
Rectangle {
    id: button

    property alias text: label.text
    property alias pointSize: label.font.pointSize
    property bool primary
    // Space left and right of the label, together.
    property int padding: 24

    signal clicked

    implicitWidth: label.implicitWidth + padding
    implicitHeight: 30
    radius: Config.radius(height / 2)
    opacity: enabled ? 1 : 0.5
    color: primary ? (area.containsMouse ? Qt.darker(Config.colours.active, 1.1) : Config.colours.active) : area.containsMouse ? Config.colours.buttonHover : Config.colours.button

    Surface {}

    Text {
        id: label

        anchors.centerIn: parent
        textFormat: Text.PlainText
        color: button.primary ? Config.colours.activeText : Config.colours.text
        font.family: Config.font.family
        font.pointSize: Config.font.small
        font.bold: button.primary
    }

    MouseArea {
        id: area

        anchors.fill: parent
        hoverEnabled: true
        enabled: button.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: button.clicked()
    }
}
