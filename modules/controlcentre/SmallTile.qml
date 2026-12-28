import QtQuick
import qs.config
import qs.modules

// A quick switch or tool: an icon over one or two words, white when on. With a list behind it
// (expandable), a chevron in the corner or a right-click opens that.
Rectangle {
    id: root

    property bool checked
    property string icon
    // Its name, or what it's doing in a word or two.
    property string label
    property bool available: true
    property bool expanded
    property bool expandable

    signal clicked
    signal expandClicked

    implicitHeight: 60
    radius: Config.radius(Config.border.rounding - Config.controlCentre.padding / 2)
    color: checked ? Config.colours.active : area.containsMouse && available ? Config.colours.buttonHover : Config.colours.card
    opacity: available ? 1 : 0.5

    Behavior on color {
        ColorAnimation {
            duration: 150
        }
    }

    Surface {}

    MouseArea {
        id: area

        anchors.fill: parent
        hoverEnabled: true
        enabled: root.available
        acceptedButtons: root.expandable ? Qt.LeftButton | Qt.RightButton : Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton)
                root.expandClicked();
            else
                root.clicked();
        }
    }

    Column {
        anchors.centerIn: parent
        width: parent.width - 8
        spacing: 4

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: root.icon
            color: root.checked ? Config.colours.activeText : Config.colours.text
            font.family: Config.font.family
            font.pointSize: Config.font.icon
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: root.label
            elide: Text.ElideRight
            color: root.checked ? Config.colours.activeText : Config.colours.subtext
            font.family: Config.font.family
            font.pointSize: Config.font.small
        }
    }

    ExpandButton {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: 3
        width: 24
        height: 24
        visible: root.expandable
        expanded: root.expanded
        inverted: root.checked
        enabled: root.available
        onClicked: root.expandClicked()
    }
}
