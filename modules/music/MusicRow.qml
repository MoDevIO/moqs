import QtQuick
import QtQuick.Layouts
import qs.config

// A song or album in the music lists.
Rectangle {
    id: root

    property string cover
    // The cover's place, with a placeholder when there's no cover, so rows line up.
    property bool showCover: cover !== ""
    property string title
    property string subtitle
    property string trailing
    property bool active

    signal clicked

    implicitHeight: 44
    radius: Config.corner.card
    color: active ? Config.colours.active : area.containsMouse ? Config.colours.buttonHover : "transparent"

    Surface {}

    Behavior on color {
        ColorAnimation {
            duration: Config.motion.quick
        }
    }

    MouseArea {
        id: area

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 6
        anchors.rightMargin: 12
        spacing: 10

        Cover {
            Layout.preferredWidth: 32
            Layout.preferredHeight: 32
            visible: root.showCover
            source: root.cover
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.title
                elide: Text.ElideRight
                color: root.active ? Config.colours.activeText : Config.colours.text
                font.family: Config.font.title
                font.pointSize: Config.body
                font.bold: true
            }

            Text {
                Layout.fillWidth: true
                visible: text !== ""
                textFormat: Text.PlainText
                text: root.subtitle
                elide: Text.ElideRight
                color: root.active ? Qt.alpha(Config.colours.activeText, 0.6) : Config.colours.subtext
                font.family: Config.font.family
                font.pointSize: Config.font.small
            }
        }

        Text {
            visible: text !== ""
            textFormat: Text.PlainText
            text: root.trailing
            color: root.active ? Qt.alpha(Config.colours.activeText, 0.6) : Config.colours.subtext
            font.family: Config.font.family
            font.pointSize: Config.font.small
        }
    }
}
