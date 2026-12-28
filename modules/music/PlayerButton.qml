import QtQuick
import qs.config

// A round button of the players: previous, play or pause (primary, white), next.
Rectangle {
    id: control

    property string icon
    property bool primary

    signal clicked

    width: 32
    height: 32
    radius: Config.radius(height / 2)
    color: primary ? Config.colours.active : area.containsMouse ? Config.colours.buttonHover : "transparent"

    Text {
        anchors.centerIn: parent
        text: control.icon
        color: control.primary ? Config.colours.activeText : Config.colours.text
        font.family: Config.font.family
        font.pointSize: Config.font.icon
    }

    MouseArea {
        id: area

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: control.clicked()
    }
}
