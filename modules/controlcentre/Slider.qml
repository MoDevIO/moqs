import QtQuick
import qs.config

// Thick slider with its icon inside the track. Clicking the icon calls iconClicked; pressed
// there, it only slides once the pointer has clearly moved.
Item {
    id: root

    property real value
    property string icon
    property bool dimmed
    property color trackColour: Config.colours.card
    // Shown at the right end.
    property string valueText: `${Math.round(value * 100)}`

    signal moved(real value)
    signal iconClicked

    implicitHeight: 36

    Rectangle {
        id: track

        anchors.fill: parent
        radius: Config.radius(height / 2)
        color: root.trackColour
        clip: true

        Rectangle {
            // Never narrower than the icon area, so the handle stays round.
            width: Math.max(track.height, track.width * Math.min(1, root.value))
            height: parent.height
            radius: Config.radius(height / 2)
            color: root.dimmed ? Config.colours.subtext : Config.colours.active

            Behavior on width {
                enabled: !drag.pressed

                NumberAnimation {
                    duration: 120
                }
            }
        }
    }

    MouseArea {
        id: drag

        // Where the icon was pressed, or -1 once it's a drag.
        property real iconX: -1

        function update(x: real): void {
            root.moved(Math.max(0, Math.min(1, x / width)));
        }

        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            iconX = mouse.x <= track.height ? mouse.x : -1;
            if (iconX < 0)
                update(mouse.x);
        }
        onPositionChanged: mouse => {
            if (iconX >= 0 && Math.abs(mouse.x - iconX) < 10)
                return;
            iconX = -1;
            update(mouse.x);
        }
        onClicked: {
            if (iconX >= 0)
                root.iconClicked();
        }
        onWheel: wheel => root.moved(Math.max(0, Math.min(1, root.value + (wheel.angleDelta.y > 0 ? 0.05 : -0.05))))
    }

    Text {
        x: (track.height - width) / 2
        anchors.verticalCenter: parent.verticalCenter
        text: root.icon
        color: Config.colours.activeText
        font.family: Config.font.family
        font.pointSize: Config.font.icon
    }

    Text {
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        text: root.valueText
        color: root.value > 0.88 ? Config.colours.activeText : Config.colours.subtext
        font.family: Config.font.family
        font.pointSize: Config.font.small
    }
}
