import QtQuick
import qs.config
import qs.services

// A cup while the screen is kept on, with the time left if it ends by itself; a click turns it
// off.
Item {
    id: root

    implicitWidth: row.implicitWidth
    implicitHeight: row.implicitHeight
    visible: KeepAwake.on

    Row {
        id: row

        spacing: 4

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "\u{F0176}"
            color: area.containsMouse ? Config.colours.text : Config.colours.subtext
            font.family: Config.font.family
            font.pointSize: Config.font.size
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: KeepAwake.until > 0
            text: KeepAwake.on && KeepAwake.until ? KeepAwake.left() : ""
            color: area.containsMouse ? Config.colours.text : Config.colours.subtext
            font.family: Config.font.family
            font.pointSize: Config.font.small
        }
    }

    MouseArea {
        id: area

        anchors.fill: parent
        anchors.margins: -6
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: KeepAwake.stop()
    }
}
