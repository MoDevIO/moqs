import QtQuick
import QtQuick.Shapes
import qs.config
import qs.modules.controlcentre as CC
import qs.services

// A small pane out of the bar under the clock while a controller's Xbox button is held (see
// Games): a ring closes around the controller as the hold goes on, and it says so once the
// controller is disconnected. It also comes out for a moment when a controller connects.
Item {
    id: root

    readonly property bool open: Games.holdShown || Games.connectedShown
    // The hold wins over a controller connecting.
    readonly property string mode: Games.holdShown ? (Games.disconnected ? "disconnected" : "holding") : "connected"

    readonly property real fullWidth: row.implicitWidth + 28
    readonly property real fullHeight: 44

    width: open ? fullWidth : fullWidth * 0.6
    height: open ? fullHeight : 0
    visible: height > 0

    Behavior on width {
        Anim {}
    }

    Behavior on height {
        Anim {}
    }

    CC.Background {
        anchors.fill: parent
    }

    Item {
        anchors.fill: parent
        clip: true

        Row {
            id: row

            anchors.centerIn: parent
            spacing: 10
            opacity: root.open ? 1 : 0

            Behavior on opacity {
                Anim {}
            }

            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: 26
                height: 26

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    visible: root.mode === "holding"

                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: Config.colours.button
                        strokeWidth: 2

                        PathAngleArc {
                            centerX: 13
                            centerY: 13
                            radiusX: 12
                            radiusY: 12
                            startAngle: 0
                            sweepAngle: 360
                        }
                    }

                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: Config.colours.text
                        strokeWidth: 2
                        capStyle: ShapePath.RoundCap

                        PathAngleArc {
                            centerX: 13
                            centerY: 13
                            radiusX: 12
                            radiusY: 12
                            startAngle: -90
                            sweepAngle: 360 * Games.hold
                        }
                    }
                }

                // Fades as the hold goes on.
                Text {
                    anchors.centerIn: parent
                    text: root.mode === "disconnected" ? "\u{F0B83}" : "\u{F0B82}"
                    color: root.mode === "disconnected" ? Config.colours.subtext : Config.colours.text
                    opacity: root.mode === "holding" ? 1 - Games.hold * 0.6 : 1
                    font.family: Config.font.family
                    font.pointSize: Config.font.size
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.mode === "disconnected" ? "Controller disconnected" : root.mode === "holding" ? "Disconnecting controller…" : `${Games.connectedName} connected`
                color: root.mode === "disconnected" ? Config.colours.subtext : Config.colours.text
                font.family: Config.font.family
                font.pointSize: Config.font.size
            }
        }
    }

    component Anim: NumberAnimation {
        duration: Config.motion.normal
        easing.type: Easing.OutCubic
    }
}
