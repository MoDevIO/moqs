import QtQuick
import QtQuick.Layouts
import qs.config
import qs.services

// The themes in services.moqs.themeFolder, and Default (no theme); the running one is white.
// Picking another restarts the shell in it.
Rectangle {
    id: root

    signal picked

    implicitHeight: layout.implicitHeight + 12
    radius: Config.radius(Config.border.rounding - Config.controlCentre.padding / 2)
    color: Config.colours.card

    Component.onCompleted: Themes.refresh()

    ColumnLayout {
        id: layout

        anchors.fill: parent
        anchors.margins: 6
        spacing: 2

        Repeater {
            model: ["default", ...Themes.themes]

            ListRow {
                required property string modelData

                Layout.fillWidth: true
                active: Themes.current === modelData
                icon: modelData === "default" ? "\u{F0766}" : "\u{F03D8}"
                title: Themes.name(modelData)
                onClicked: {
                    Themes.apply(modelData);
                    root.picked();
                }
            }
        }
    }
}
