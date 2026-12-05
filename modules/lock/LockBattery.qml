import QtQuick
import QtQuick.Layouts
import qs.config
import qs.services

// The battery level for the lock screen's corner: icon, percentage, and the time left (to
// empty, or to full while charging). Hidden on machines without a laptop battery.
RowLayout {
    readonly property bool low: BatteryAlerts.onBattery && BatteryAlerts.level <= 0.15
    readonly property color colour: low ? Config.colours.red : Config.colours.text

    visible: BatteryAlerts.laptop
    spacing: 6

    Text {
        text: BatteryAlerts.icon
        color: parent.colour
        font.family: Config.font.family
        font.pointSize: Config.font.icon + 2
    }

    Text {
        text: `${Math.round(BatteryAlerts.level * 100)}%`
        color: parent.colour
        font.family: Config.font.sans
        font.pointSize: Config.font.size
        font.weight: Font.Medium
        font.features: { "tnum": 1 }
    }

    Text {
        visible: BatteryAlerts.timeLeft !== ""
        text: `· ${BatteryAlerts.timeLeft}`
        color: Config.colours.subtext
        font.family: Config.font.sans
        font.pointSize: Config.font.size
        font.features: { "tnum": 1 }
    }
}
