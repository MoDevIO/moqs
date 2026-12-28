import QtQuick
import Quickshell
import qs.config
import qs.services

// One app's (or one chat's) notifications, piled up with the newest on top. A click on that
// one folds them out from under it, "Show less" folds them back.
Item {
    id: root

    // { key, items }, from Notifs.grouped.
    required property var modelData
    // Among the popups; those fold out on their own, not along with the centre's.
    property bool popup
    readonly property var items: modelData.items
    readonly property bool several: items.length > 1
    property bool popupUnfolded
    readonly property bool expanded: several && (popup ? popupUnfolded : Notifs.expanded.includes(modelData.key))

    // From 0, piled up, to 1, all of them below each other.
    property real unfolded: expanded ? 1 : 0

    // The edges of the cards below, showing under the top one.
    readonly property int edges: Math.min(2, items.length - 1)
    readonly property int edge: 8
    // Only the top card is there while they're piled up.
    readonly property real pileHeight: (unfolded > 0 ? cards.itemAt(0)?.height ?? 0 : column.implicitHeight) + edges * edge

    function toggle(): void {
        if (popup)
            popupUnfolded = !popupUnfolded;
        else
            Notifs.toggleGroup(modelData.key);
    }

    implicitHeight: stack.height + (several ? links.height : 0)

    Behavior on unfolded {
        NumberAnimation {
            id: folding

            duration: Config.motion.panel
            easing.type: Easing.OutCubic
            // The panel follows along meanwhile, rather than trailing behind.
            onRunningChanged: Notifs.folding = running
        }
    }

    Component.onDestruction: if (folding.running) Notifs.folding = false

    Item {
        id: stack

        width: parent.width
        height: root.pileHeight + (column.implicitHeight - root.pileHeight) * root.unfolded

        Repeater {
            model: root.edges

            Rectangle {
                required property int index
                readonly property int depth: index + 1

                x: depth * 10
                y: root.pileHeight - root.edges * root.edge + depth * root.edge - height
                z: -1000 - depth
                width: parent.width - x * 2
                height: 40
                radius: Config.corner.card
                // Further back, closer to the frame's colour.
                color: Qt.tint(Config.colours.buttonHover, Qt.alpha(Config.border.colour, index * 0.4))
                opacity: 1 - root.unfolded
                visible: opacity > 0

                Surface {
                    sunken: true
                }
            }
        }

        Column {
            id: column

            width: parent.width
            spacing: 4

            Repeater {
                id: cards

                model: ScriptModel {
                    values: root.expanded || root.unfolded > 0 ? root.items : root.items.slice(0, 1)
                }

                // Themes' cards take only live notifications.
                Loader {
                    id: card

                    required property var modelData
                    required property int index

                    width: root.width
                    z: -index
                    opacity: index === 0 ? 1 : Math.min(1, root.unfolded * 5)
                    sourceComponent: modelData.restored ? stock : themed

                    // Out from under the top one.
                    transform: Translate {
                        y: -card.y * (1 - root.unfolded)
                    }

                    // A theme's card may not know it.
                    Binding {
                        target: card.item
                        when: card.item?.pile !== undefined
                        property: "pile"
                        value: root.several && !root.expanded && card.index === 0 ? root : null
                    }

                    Component {
                        id: stock

                        StockCard {
                            modelData: card.modelData
                        }
                    }

                    Component {
                        id: themed

                        NotifCard {
                            modelData: card.modelData
                        }
                    }
                }
            }
        }
    }

    Item {
        id: links

        anchors.top: stack.bottom
        width: root.width
        height: 26
        visible: root.several

        TextLink {
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            text: root.expanded ? "Show less" : `${root.items.length - 1} more`
            onClicked: root.toggle()
        }

        TextLink {
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            visible: !root.popup
            text: `Clear these ${root.items.length}`
            onClicked: Notifs.dismiss(root.items)
        }
    }

    component TextLink: Text {
        id: link

        signal clicked

        color: linkArea.containsMouse ? Config.colours.text : Config.colours.subtext
        font.family: Config.font.family
        font.pointSize: Config.font.small

        MouseArea {
            id: linkArea

            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: link.clicked()
        }
    }
}
