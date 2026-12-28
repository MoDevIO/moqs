import QtQuick
import QtQuick.Layouts
import qs.config
import qs.modules.controlcentre
import qs.services
import qs.modules

// Home Assistant: the sections hass.json lists, top to bottom.
Card {
    id: root

    // The height that fits everything in it: its title and margins, then the content.
    readonly property real wanted: flick.parent.y + Config.dashboard.padding * 2 + (flick.visible && HomeAssistant.sections.length ? flick.contentHeight : empty.implicitHeight + 24)

    title: "Home"
    note: HomeAssistant.configured ? HomeAssistant.error : ""

    EmptyState {
        id: empty

        anchors.centerIn: parent
        visible: !HomeAssistant.configured || HomeAssistant.sections.length === 0
        width: parent.width - 16
        icon: "\u{F07D0}"
        title: "Your home goes here"
        detail: HomeAssistant.configured ? "Add sections to hass.json" : HomeAssistant.secretError || "Put your Home Assistant address and token in hass.json"
    }

    Flickable {
        id: flick

        SmoothScroll {
            flickable: flick
        }

        anchors.fill: parent
        visible: HomeAssistant.configured
        clip: true
        contentHeight: sections.implicitHeight
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: sections

            width: parent.width
            spacing: Config.dashboard.spacing

            Repeater {
                model: HomeAssistant.sections

                ColumnLayout {
                    id: section

                    required property var modelData

                    Layout.fillWidth: true
                    spacing: 4

                    Text {
                        Layout.leftMargin: 4
                        visible: text !== ""
                        // A lone slider has no room for its name, so it goes above.
                        textFormat: Text.PlainText
                        text: section.modelData.title || (section.modelData.type === "toggle" && section.modelData.items.length === 1 && HomeAssistant.brightness(section.modelData.items[0].entity) >= 0 ? HomeAssistant.name(section.modelData.items[0]) : "")
                        color: Config.colours.subtext
                        font.family: Config.font.family
                        font.pointSize: Config.font.small
                    }

                    Loader {
                        Layout.fillWidth: true
                        sourceComponent: ({ toggle: toggles, button: buttons, sensor: sensorRows, sensors: sensorBlock })[section.modelData.type] ?? sensorRows

                        property var items: section.modelData.items
                    }
                }
            }
        }
    }

    // Toggles: a brightness slider for lights that dim, else an on/off row.
    Component {
        id: toggles

        ColumnLayout {
            id: toggleList

            readonly property var entries: parent ? parent.items ?? [] : []

            spacing: 4

            Repeater {
                model: toggleList.entries

                Item {
                    id: toggle

                    required property var modelData
                    readonly property string entity: modelData.entity
                    readonly property bool on: HomeAssistant.isOn(entity)
                    readonly property real level: HomeAssistant.brightness(entity)

                    Layout.fillWidth: true
                    implicitHeight: 36

                    Slider {
                        anchors.fill: parent
                        visible: toggle.level >= 0
                        trackColour: Config.colours.button
                        value: toggle.level
                        dimmed: !toggle.on
                        icon: HomeAssistant.icon(toggle.modelData)
                        onMoved: v => HomeAssistant.setBrightness(toggle.entity, v)
                        onIconClicked: HomeAssistant.toggle(toggle.entity)
                    }

                    HassEntry {
                        anchors.fill: parent
                        visible: toggle.level < 0
                        item: toggle.modelData
                        active: toggle.on
                        trailing: HomeAssistant.state(toggle.entity) ? (toggle.on ? "On" : "Off") : ""
                        onClicked: HomeAssistant.toggle(toggle.entity)
                    }
                }
            }
        }
    }

    Component {
        id: buttons

        ColumnLayout {
            id: buttonList

            readonly property var entries: parent ? parent.items ?? [] : []

            spacing: 4

            Repeater {
                model: buttonList.entries

                HassEntry {
                    required property var modelData

                    Layout.fillWidth: true
                    item: modelData
                    onClicked: HomeAssistant.press(modelData.entity)
                }
            }
        }
    }

    Component {
        id: sensorRows

        ColumnLayout {
            id: sensorList

            readonly property var entries: parent ? parent.items ?? [] : []

            spacing: 4

            Repeater {
                model: sensorList.entries

                HassEntry {
                    required property var modelData

                    Layout.fillWidth: true
                    item: modelData
                    clickable: false
                    trailing: HomeAssistant.value(modelData.entity)
                }
            }
        }
    }

    // Several values side by side in one block.
    Component {
        id: sensorBlock

        Item {
            id: block

            readonly property var entries: parent ? parent.items ?? [] : []

            implicitHeight: blockRow.implicitHeight + 16

            // Equal columns, whatever their values' lengths.
            Row {
                id: blockRow

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 8
                anchors.rightMargin: 8

                Repeater {
                    model: block.entries

                    Column {
                        id: value

                        required property var modelData

                        width: blockRow.width / Math.max(1, block.entries.length)
                        spacing: 4

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: HomeAssistant.icon(value.modelData)
                            color: Config.colours.text
                            font.family: Config.font.family
                            font.pointSize: Config.font.icon + 2
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            textFormat: Text.PlainText
                            text: HomeAssistant.value(value.modelData.entity)
                            elide: Text.ElideRight
                            color: Config.colours.text
                            font.family: Config.font.title
                            font.pointSize: Config.font.size
                            font.bold: true
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            textFormat: Text.PlainText
                            text: HomeAssistant.name(value.modelData)
                            elide: Text.ElideRight
                            color: Config.colours.subtext
                            font.family: Config.font.family
                            font.pointSize: Config.font.small
                        }
                    }
                }
            }
        }
    }
}
