import QtQuick
import Quickshell
import qs.config
import qs.services

// One app's (or one chat's) notifications: the newest as a card, the others behind "3 more".
Column {
    id: root

    // { key, items }, from Notifs.grouped.
    required property var modelData
    // Among the popups "3 more" opens the notification centre instead, on this screen.
    property string popupOn
    readonly property var items: modelData.items
    readonly property bool expanded: !popupOn && Notifs.expanded.includes(modelData.key)

    spacing: 4

    Repeater {
        model: ScriptModel {
            values: root.expanded ? root.items : root.items.slice(0, 1)
        }

        // Themes' cards take only live notifications.
        Loader {
            id: card

            required property var modelData

            width: root.width
            sourceComponent: modelData.restored ? stock : themed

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

    Item {
        width: root.width
        height: 22
        visible: root.items.length > 1

        TextLink {
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            text: root.expanded ? "Show less" : `${root.items.length - 1} more`
            onClicked: {
                if (root.popupOn)
                    Notifs.centreWanted(root.popupOn);
                else
                    Notifs.toggleGroup(root.modelData.key);
            }
        }

        TextLink {
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            visible: !root.popupOn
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
