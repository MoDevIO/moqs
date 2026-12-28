import QtQuick
import Quickshell
import qs.config
import qs.services

// On school days: how long the lesson running now still takes, or, shortly before one, which
// comes next, where and when. A click opens the dashboard with the timetable.
Item {
    id: root

    readonly property string label: School.configured ? School.nowOrNext(clock.date) : ""

    implicitWidth: text.implicitWidth
    implicitHeight: text.implicitHeight
    visible: label !== ""

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    Text {
        id: text

        textFormat: Text.PlainText
        text: root.label
        color: area.containsMouse ? Config.colours.text : Config.colours.subtext
        font.family: Config.font.family
        font.pointSize: Config.font.small
    }

    MouseArea {
        id: area

        anchors.fill: parent
        anchors.margins: -6
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: School.timetableWanted(root.QsWindow.window?.screen?.name ?? "", true)
    }
}
