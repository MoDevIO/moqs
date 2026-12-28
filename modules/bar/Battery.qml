import QtQuick
import Quickshell.Services.UPower
import qs.config
import qs.services

// Battery level icon; click to show or hide the percentage beside it, with the time left
// (to empty, or to full while charging). Hidden on machines without a laptop battery. The
// low battery warnings are BatteryAlerts'.
Item {
    id: root

    readonly property UPowerDevice device: UPower.displayDevice
    readonly property real level: device?.percentage ?? 0
    readonly property bool charging: !UPower.onBattery
    readonly property bool low: !charging && level <= 0.15
    readonly property color colour: low ? Config.colours.red : Config.colours.text

    property bool showPercentage: Config.bar.showBatteryPercentage

    visible: device?.isLaptopBattery ?? false
    implicitWidth: icon.implicitWidth + label.width
    implicitHeight: icon.implicitHeight

    Text {
        id: icon

        anchors.verticalCenter: parent.verticalCenter
        text: BatteryAlerts.icon
        color: root.colour
        font.family: Config.font.family
        font.pointSize: Config.font.icon
    }

    // Grows out from the icon: the width opens while the text fades in.
    Item {
        id: label

        anchors.left: icon.right
        anchors.verticalCenter: parent.verticalCenter
        width: root.showPercentage ? percent.implicitWidth + 4 : 0
        height: percent.implicitHeight
        clip: true

        Behavior on width {
            NumberAnimation {
                duration: Config.motion.panel
                easing.type: Easing.OutCubic
            }
        }

        Text {
            id: percent

            x: 4
            anchors.verticalCenter: parent.verticalCenter
            text: `${Math.round(root.level * 100)}%${BatteryAlerts.timeLeft ? ` · ${BatteryAlerts.timeLeft}` : ""}`
            color: root.colour
            opacity: root.showPercentage ? 1 : 0
            font.family: Config.font.sans
            font.pointSize: Config.font.small
            font.weight: Font.Medium
            // Tabular digits keep the width steady as the value changes.
            font.features: { "tnum": 1 }

            Behavior on opacity {
                NumberAnimation {
                    duration: Config.motion.panel
                    easing.type: Easing.OutCubic
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.showPercentage = !root.showPercentage
    }
}
