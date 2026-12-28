import QtQuick
import QtQuick.Layouts
import qs.config
import qs.services

// Nearby AirDrop receivers and LocalSend devices. Click one to open the send panel for it.
Rectangle {
    id: root

    property bool active

    signal picked(var device)

    // Look for receivers only while the list is shown.
    onActiveChanged: Owly.browse = active
    // The popover just drops the list when it closes.
    Component.onDestruction: Owly.browse = false

    implicitHeight: layout.implicitHeight + 12
    radius: Config.radius(Config.border.rounding - Config.controlCentre.padding / 2)
    color: Config.colours.card

    Surface {
        sunken: true
    }

    ColumnLayout {
        id: layout

        anchors.fill: parent
        anchors.margins: 6
        spacing: 2

        Text {
            Layout.margins: 8
            visible: Owly.nearby.length === 0
            text: !Owly.available ? "Radio unavailable" : Owly.browsing ? "Searching…" : "No devices found"
            color: Config.colours.subtext
            font.family: Config.font.family
            font.pointSize: Config.font.small
        }

        Repeater {
            model: Owly.nearby

            ListRow {
                required property var modelData

                Layout.fillWidth: true
                // A phone, or a computer for LocalSend's others.
                icon: modelData.via === "localsend" && modelData.type !== "mobile" ? "\u{F0322}" : "\u{F011C}"
                title: modelData.name
                subtitle: modelData.via === "localsend" ? "LocalSend" : ""
                trailing: "\u{F0142}"
                onClicked: root.picked(modelData)
            }
        }
    }
}
