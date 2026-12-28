import QtQuick
import qs.config

// A setting at the bottom of the vocabulary pane: white when on or under the pointer.
Text {
    id: root

    property bool on

    signal clicked

    color: on || area.containsMouse ? Config.colours.text : Config.hint
    font.family: Config.font.family
    font.pointSize: Config.font.small

    MouseArea {
        id: area

        anchors.fill: parent
        anchors.margins: -4
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
