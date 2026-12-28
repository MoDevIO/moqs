import QtQuick
import Quickshell
import qs.config
import qs.services

// Notifications that came and went unseen, counted, and whether do not disturb is on; gone when
// neither. A click opens the notification centre, a right-click turns do not disturb on or off.
Item {
    id: root

    implicitWidth: row.implicitWidth
    implicitHeight: row.implicitHeight
    visible: Notifs.dnd || Notifs.unseen > 0

    Row {
        id: row

        spacing: 4

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Notifs.dnd ? "\u{F009B}" : "\u{F009A}"
            color: area.containsMouse ? Config.colours.text : Config.colours.subtext
            font.family: Config.font.family
            font.pointSize: Config.font.size
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: Notifs.unseen > 0
            text: Notifs.unseen > 99 ? "99+" : Notifs.unseen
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
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton)
                Notifs.setDnd(!Notifs.dnd);
            else
                Notifs.centreWanted(root.QsWindow.window?.screen?.name ?? "");
        }
    }
}
