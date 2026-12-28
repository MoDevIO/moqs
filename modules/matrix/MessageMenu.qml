import QtQuick
import qs.config
import qs.services
import qs.modules

// The menu of a message: reactions on top, then what can be done with it. Floats over the
// chat, at the pointer or below the button that opened it, and turns into a list of every
// emoji for the reactions that aren't among the quick ones. A click elsewhere, scrolling or
// Escape closes it.
Item {
    id: root

    property string roomId
    // The message's event ID while open, or "".
    property string eventId
    // Text selected in the message when the menu opened: Copy takes only that.
    property string selection
    property bool picking
    readonly property bool open: eventId !== ""
    readonly property var evt: {
        Matrix.version;
        return open ? Matrix.eventById(eventId) : null;
    }
    // Gone, or deleted while the menu was up.
    readonly property bool lost: open && !Matrix.actionable(evt)
    onLostChanged: if (lost) close()

    // Where it was asked for, the pointer or the top of a button with that height: the card
    // goes below, or above if there's no room.
    property point at
    property real button
    property bool toLeft
    // Delete was clicked once and asks again.
    property bool deleting

    readonly property list<string> quick: ["👍", "❤️", "😂", "😮", "😢", "🎉"]

    signal reply(evt: var)
    signal edit(evt: var)
    signal copied(id: string)
    signal closed

    // At (x, y) in this item, growing to the left with left.
    function openAt(id: string, x: real, y: real, height: real, left: bool, emoji: bool, selected: string): void {
        at = Qt.point(x, y);
        button = height;
        toLeft = left;
        selection = selected;
        deleting = false;
        search.text = "";
        search.query = "";
        eventId = id;
        if (emoji)
            pick();
        else {
            picking = false;
            forceActiveFocus();
        }
    }

    function pick(): void {
        picking = true;
        grid.positionViewAtBeginning();
        search.forceActiveFocus();
    }

    function close(): void {
        if (!open)
            return;
        eventId = "";
        closed();
    }

    function react(key: string): void {
        Matrix.react(roomId, evt, key);
        close();
    }

    visible: open
    Keys.onEscapePressed: close()

    // Everything outside the card.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        onPressed: root.close()
        onWheel: root.close()
    }

    Rectangle {
        id: card

        readonly property int pad: 6

        width: (root.picking ? 8 * 36 : 7 * 36) + pad * 2
        height: (root.picking ? picker.height : menu.height) + pad * 2
        x: Math.max(8, Math.min(root.width - width - 8, root.toLeft ? root.at.x - width : root.at.x))
        readonly property real gap: root.button ? 4 : 0
        readonly property real below: root.at.y + root.button + gap
        y: below + height <= root.height - 8 ? below : Math.max(8, root.at.y - gap - height)
        radius: Config.radius(Config.border.rounding)
        color: Config.colours.button
        border.width: 1
        border.color: Config.colours.buttonHover

        Surface {}

        // Clicks between the entries stay in the menu.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            onWheel: wheel => wheel.accepted = true
        }

        Column {
            id: menu

            x: card.pad
            y: card.pad
            width: parent.width - card.pad * 2
            visible: !root.picking

            Row {
                Repeater {
                    model: root.quick

                    EmojiButton {
                        required property string modelData

                        emoji: modelData
                    }
                }

                // Every other emoji.
                Rectangle {
                    width: 36
                    height: 36
                    radius: Config.radius(height / 2)
                    color: moreArea.containsMouse ? Config.colours.buttonHover : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "\u{F0415}"
                        color: Config.colours.subtext
                        font.family: Config.font.family
                        font.pointSize: Config.font.size
                    }

                    MouseArea {
                        id: moreArea

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.pick()
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Config.colours.buttonHover
            }

            Item {
                width: 1
                height: 4
            }

            Entry {
                icon: "\u{F045A}"
                text: "Reply"
                onClicked: {
                    const evt = root.evt;
                    root.close();
                    root.reply(evt);
                }
            }

            Entry {
                // Not what stands in for a message that can't be read.
                visible: !!root.evt && (root.evt.type !== "m.room.encrypted" || !!root.evt.decrypted_type)
                icon: "\u{F018F}"
                text: root.selection ? "Copy selection" : Matrix.image(root.evt) && !Matrix.caption(root.evt) ? "Copy picture" : "Copy text"
                onClicked: {
                    Matrix.copy(root.evt, root.selection);
                    root.copied(root.eventId);
                    root.close();
                }
            }

            Entry {
                visible: !!root.evt && Matrix.canEdit(root.evt)
                icon: "\u{F0CB6}"
                text: "Edit"
                onClicked: {
                    const evt = root.evt;
                    root.close();
                    root.edit(evt);
                }
            }

            // For everyone, so it takes a second click; not one that's part of a double click.
            Entry {
                visible: !!root.evt && Matrix.canDelete(root.evt)
                icon: "\u{F09E7}"
                text: root.deleting ? "Click again to delete" : "Delete for everyone"
                danger: true
                filled: root.deleting
                onClicked: {
                    if (!root.deleting) {
                        root.deleting = true;
                        sure.restart();
                    } else if (!sure.running) {
                        Matrix.remove(root.roomId, root.evt);
                        root.close();
                    }
                }

                Timer {
                    id: sure

                    interval: 400
                }
            }
        }

        Column {
            id: picker

            x: card.pad
            y: card.pad
            width: parent.width - card.pad * 2
            visible: root.picking
            spacing: 6

            Rectangle {
                width: parent.width
                height: 34
                radius: Config.radius(17)
                color: Config.colours.card

                TextInput {
                    id: search

                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    verticalAlignment: TextInput.AlignVCenter
                    color: Config.colours.text
                    selectionColor: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.body
                    clip: true

                    // What's searched for, a moment after the typing stops.
                    property string query

                    onTextChanged: pause.restart()

                    Timer {
                        id: pause

                        interval: 80
                        onTriggered: search.query = search.text
                    }

                    // Enter takes the first one found.
                    onAccepted: {
                        const found = text.trim() ? Launcher.findEmoji(text, 1) : [];
                        if (found.length > 0)
                            root.react(found[0][0]);
                    }
                    Keys.onEscapePressed: root.close()

                    // A pointing hand over the field, as over everything clickable.
                    HoverHandler {
                        cursorShape: Qt.PointingHandCursor
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !search.text
                        text: "Search emoji"
                        color: Config.hint
                        font: search.font
                    }
                }
            }

            GridView {
                id: grid

                SmoothScroll {
                    flickable: grid
                }

                width: parent.width
                height: 6 * 36
                clip: true
                cellWidth: 36
                cellHeight: 36
                boundsBehavior: Flickable.StopAtBounds
                model: root.picking ? Launcher.findEmoji(search.query, 2000) : []

                delegate: EmojiButton {
                    required property var modelData

                    emoji: modelData[0]
                }

                Text {
                    anchors.centerIn: parent
                    visible: grid.count === 0
                    text: "No emoji found"
                    color: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.body
                }
            }
        }
    }

    // One reaction; filled if it's already yours, and a click takes it back.
    component EmojiButton: Rectangle {
        id: emojiButton

        property string emoji
        readonly property bool mine: (root.evt?.own_reactions?.[emoji]?.length ?? 0) > 0

        width: 36
        height: 36
        radius: Config.radius(height / 2)
        color: mine ? Config.colours.active : emojiArea.containsMouse ? Config.colours.buttonHover : "transparent"

        Text {
            anchors.centerIn: parent
            text: emojiButton.emoji
            font.family: "Noto Color Emoji"
            font.pointSize: 15
        }

        MouseArea {
            id: emojiArea

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.react(emojiButton.emoji)
        }
    }

    component Entry: Rectangle {
        id: entry

        property alias icon: entryIcon.text
        property alias text: entryText.text
        property bool danger
        property bool filled
        signal clicked

        width: parent.width
        height: 34
        radius: Config.corner.card
        color: filled ? Config.colours.red : entryArea.containsMouse ? Config.colours.buttonHover : "transparent"

        readonly property color ink: filled ? "#000000" : danger ? Config.colours.red : Config.colours.text

        Text {
            id: entryIcon

            x: 10
            width: 20
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignHCenter
            color: entry.ink
            font.family: Config.font.family
            font.pointSize: Config.font.size
        }

        Text {
            id: entryText

            x: 42
            anchors.verticalCenter: parent.verticalCenter
            color: entry.ink
            font.family: Config.font.family
            font.pointSize: Config.body
        }

        MouseArea {
            id: entryArea

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: entry.clicked()
        }
    }
}
