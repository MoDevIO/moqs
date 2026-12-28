import QtQuick
import QtQuick.Layouts
import qs.config
import qs.modules
import qs.services

// How the shell looks: how the bar shows workspaces, the audio visualizer, and the themes in
// services.moqs.themeFolder (Default is none). Picking a theme restarts the shell in it.
Item {
    id: root

    // A theme was picked.
    signal picked

    implicitHeight: layout.implicitHeight + 12

    Component.onCompleted: if (Themes.configured)
        Themes.refresh()

    ColumnLayout {
        id: layout

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 6
        spacing: 2

        Heading {
            text: "Workspaces"
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 6
            Layout.rightMargin: 6
            Layout.bottomMargin: 6
            spacing: 6
            uniformCellSizes: true

            Repeater {
                model: WorkspaceStyle.styles

                PillButton {
                    required property string modelData

                    Layout.fillWidth: true
                    primary: WorkspaceStyle.style === modelData
                    text: WorkspaceStyle.name(modelData)
                    onClicked: WorkspaceStyle.set(modelData)
                }
            }
        }

        Heading {
            text: "Visualizer"
        }

        ListRow {
            Layout.fillWidth: true
            enabled: Visualizer.available
            active: Visualizer.available && Visualizer.enabled
            icon: "\u{F147D}"
            title: !Visualizer.available ? "cava isn't installed" : Visualizer.enabled ? "On" : "Off"
            trailing: !active ? "" : Visualizer.playing ? "" : "When something plays"
            onClicked: Visualizer.toggle()
        }

        // How high its bars reach; they follow as the slider moves.
        Slider {
            Layout.fillWidth: true
            Layout.margins: 6
            visible: Visualizer.available && Visualizer.enabled
            trackColour: Config.colours.button
            value: (Visualizer.height - Visualizer.minHeight) / (Visualizer.maxHeight - Visualizer.minHeight)
            valueText: `${Visualizer.height} px`
            icon: "\u{F084F}"
            onMoved: v => Visualizer.setHeight(Math.round(Visualizer.minHeight + v * (Visualizer.maxHeight - Visualizer.minHeight)))
        }

        Heading {
            visible: Themes.configured
            text: "Theme"
        }

        Repeater {
            model: Themes.configured ? ["default", ...Themes.themes] : []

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

    component Heading: Text {
        Layout.fillWidth: true
        Layout.leftMargin: 8
        Layout.topMargin: 6
        Layout.bottomMargin: 2
        color: Config.colours.subtext
        font.family: Config.font.family
        font.pointSize: Config.font.small
    }
}
