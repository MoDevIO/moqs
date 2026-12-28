import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets
import qs.config
import qs.services
import qs.modules

// Matrix client in the bottom-right corner: rooms, then a conversation with a message field.
Item {
    id: root

    required property ShellScreen screen
    property bool open: false
    property string roomId
    // Opened by a notification's Reply: the frame then takes the keyboard so the message field
    // gets typing straight away, until the panel closes.
    property bool replying
    // Keeps the panel open after a Reply or a pull until the pointer has arrived on it: on the
    // way the pointer leaves the frame, which would otherwise close it.
    property bool holdOpen
    // Height while being pulled out of the border, or -1 when not.
    property real dragHeight: -1
    readonly property bool dragging: dragHeight >= 0

    // Room list search: filters rooms by name and searches messages.
    property string query
    // The room whose name is being edited (right click), or "".
    property string renaming
    // Network the room list is narrowed to: "discord", "signal", "telegram", "whatsapp",
    // "matrix" (rooms that aren't bridged), or "" for all.
    property string network

    // The networks among the rooms, in a fixed order, each with whether it has unread rooms.
    readonly property var networks: {
        Matrix.version;
        const seen = {};
        for (const r of Matrix.findRooms("")) {
            const b = Matrix.bridge(r) || "matrix";
            seen[b] = (seen[b] ?? false) || (r.meta.unread_messages ?? 0) > 0;
        }
        const order = ["discord", "signal", "telegram", "whatsapp", "matrix"];
        // Only worth showing when there's more than one kind of room.
        const found = order.filter(n => n in seen);
        return found.length > 1 ? found.map(n => ({ id: n, unread: seen[n] })) : [];
    }

    readonly property real targetWidth: open ? Config.matrix.width : 0
    readonly property real targetHeight: open ? Config.matrix.height : 0

    function dragTo(h: real): void {
        dragHeight = Math.max(0, Math.min(Config.matrix.height, h));
    }

    // Opens if pulled far enough, and stays open until the pointer has been on it: a pull
    // past its full size leaves the pointer outside the frame.
    function release(): void {
        open = dragHeight >= Config.matrix.height * Config.dashboard.openAt;
        holdOpen = open;
        dragHeight = -1;
    }

    readonly property var room: {
        Matrix.version;
        return roomId ? Matrix.rooms[roomId] ?? null : null;
    }

    // Shown messages of the open room, newest last: [{ key, evt, text, image, own, first }].
    // first starts a run of messages from one person, which shows the name and time.
    readonly property var messages: {
        Matrix.version;
        const out = [];
        let prev = null;
        // gomuks's timeline, then messages just sent that it doesn't have yet.
        const pending = (room?.pending ?? []).filter(rowid => !(room?.timeline ?? []).includes(rowid));
        for (const rowid of [...(room?.timeline ?? []), ...pending]) {
            const evt = Matrix.events[rowid];
            if (!evt)
                continue;
            const image = Matrix.image(evt);
            const text = image ? Matrix.caption(evt) : Matrix.text(evt);
            if (!text && !image)
                continue;
            const first = evt.sender !== prev?.sender || evt.timestamp - prev.timestamp > 10 * 60000;
            // The row ID stays when a message being sent gets its event ID.
            out.push({ key: evt.rowid, evt, text, image, own: evt.sender === Matrix.userId, first });
            prev = evt;
        }
        return out;
    }

    // The message (event) being replied to or edited in the message field, or null.
    property var replyTo: null
    property var editing: null
    // What was in the field before editing, put back afterwards.
    property string draft
    // The message that was jumped to from a reply, marked for a moment.
    property string marked
    // The message whose text was just copied, whose button says so for a moment.
    property string copiedFrom

    function startReply(evt: var): void {
        stopComposing();
        replyTo = evt;
        input.forceActiveFocus();
    }

    function startEdit(evt: var): void {
        stopComposing();
        draft = input.text;
        editing = evt;
        input.text = Matrix.editSource(evt);
        input.cursorPosition = input.length;
        input.forceActiveFocus();
    }

    // Why the last message wasn't sent, for a while, or "".
    property string sendError

    // Sends what's in the field. If gomuks doesn't take it, it goes back in the field, or into a
    // notification if something else is going on there by then.
    function submit(): void {
        // Emptying a message doesn't delete it.
        if (!input.text.trim())
            return;
        const id = roomId;
        const text = input.text;
        const reply = replyTo;
        const edited = editing;
        const name = Matrix.roomName(room);
        sendError = "";
        Matrix.send(id, text, reply, edited, () => {
            if (roomId !== id || input.text || replyTo || editing) {
                Quickshell.execDetached(["notify-send", "-a", "Matrix", "-u", "critical", "-i", "dialog-error", "--", `Couldn't send to ${name}`, Markup.plain(text)]);
                return;
            }
            replyTo = reply;
            editing = edited;
            input.text = text;
            input.cursorPosition = input.length;
            sendError = "Couldn't send. Is gomuks running?";
            sendErrorTimer.restart();
        });
        if (!edited)
            timeline.toNewest();
        input.text = "";
        stopComposing();
    }

    Timer {
        id: sendErrorTimer

        interval: 8000
        onTriggered: root.sendError = ""
    }

    // Back to writing a plain message.
    function stopComposing(): void {
        if (editing) {
            input.text = draft;
            input.cursorPosition = input.length;
        }
        draft = "";
        editing = null;
        replyTo = null;
    }

    // A message in a few words, for quotes.
    function snippet(evt: var): string {
        if (!evt)
            return "Message not loaded";
        return (Matrix.image(evt) ? Matrix.caption(evt) || "Image" : Matrix.text(evt)) || "Message";
    }

    // Scrolls to a message, if it's among the loaded ones.
    function jumpTo(id: string): void {
        const i = messages.findIndex(m => m.evt.event_id === id);
        if (i < 0)
            return;
        // The view has the newest first.
        timeline.positionViewAtIndex(messages.length - 1 - i, ListView.Center);
        marked = id;
        unmark.restart();
    }

    // A message found by the search, looked for in the open room by loading older pages until
    // it's there: { id, timestamp, pages }, or null.
    property var seeking: null

    function seek(evt: var): void {
        seeking = { id: evt.event_id, timestamp: evt.timestamp, pages: 0 };
        seekDelay.restart();
    }

    function seekOn(): void {
        // The newest page isn't there yet, or an older one is on its way: again once it is.
        if (!seeking || !room || messages.length === 0 || room.paginating)
            return;
        if (messages.some(m => m.evt.event_id === seeking.id)) {
            const id = seeking.id;
            seeking = null;
            timeline.following = false;
            jumpTo(id);
            return;
        }
        // Loaded past it without finding it (it isn't shown), or too far back.
        const oldest = Matrix.events[room.timeline[0]];
        if (room.noMore || seeking.pages >= 30 || oldest?.timestamp < seeking.timestamp) {
            seeking = null;
            return;
        }
        seeking.pages++;
        Matrix.paginate(roomId);
    }

    Connections {
        target: Matrix

        function onPageFailed(roomId: string): void {
            if (roomId === root.roomId)
                root.seeking = null;
        }
    }

    Timer {
        id: seekDelay

        interval: 60
        onTriggered: root.seekOn()
    }

    Timer {
        id: unmark

        interval: 1500
        onTriggered: root.marked = ""
    }

    Timer {
        id: uncopy

        interval: 1200
        onTriggered: root.copiedFrom = ""
    }

    function showCopied(id: string): void {
        copiedFrom = id;
        uncopy.restart();
    }

    // Text as HTML with its links clickable; "" if it has none.
    function linked(text: string): string {
        if (!/https?:\/\//.test(text))
            return "";
        const esc = t => t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
        // Punctuation after a link isn't part of it, nor is a bracket it didn't open.
        const out = text.split(/(https?:\/\/[^\s<>"]+)/).map((part, i) => {
            if (i % 2 === 0)
                return esc(part);
            let url = part.replace(/[.,;:!?'*_]+$/, "");
            while (/[)\]]$/.test(url) && !(url.endsWith(")") ? url.includes("(") : url.includes("[")))
                url = url.slice(0, -1).replace(/[.,;:!?'*_]+$/, "");
            return `<a href="${esc(url)}">${esc(url)}</a>${esc(part.slice(url.length))}`;
        }).join("");
        return `<span style="white-space: pre-wrap">${out.replace(/\n/g, "<br>")}</span>`;
    }

    readonly property string statusText: {
        if (!Matrix.configured)
            return "";
        if (!Matrix.loggedIn)
            return `Log in at ${Matrix.url} first`;
        if (Matrix.status === "error")
            return Matrix.error || "Can't reach gomuks";
        if (Matrix.status !== "ready")
            return "Syncing…";
        return "";
    }

    function clearSearch(): void {
        search.text = "";
    }

    // Back to the room list: clears search and closes the open room.
    function goHome(): void {
        clearSearch();
        menu.close();
        roomId = "";
        renaming = "";
    }

    function openRoom(id: string): void {
        roomId = id;
        menu.close();
        Matrix.markRead(id);
        Matrix.loadMembers(id);
        input.forceActiveFocus();
    }

    function time(ts: real): string {
        const d = new Date(ts);
        return new Date().toDateString() === d.toDateString() ? Qt.formatTime(d, "HH:mm") : Qt.formatDate(d, "d MMM");
    }

    // With the time on other days as well.
    function fullTime(ts: real): string {
        const d = new Date(ts);
        return new Date().toDateString() === d.toDateString() ? Qt.formatTime(d, "HH:mm") : Qt.formatDateTime(d, "d MMM, HH:mm");
    }

    onOpenChanged: {
        Matrix.panelOpen = open;
        // What came into the open room meanwhile.
        if (open)
            readDelay.restart();
        if (!open) {
            replying = false;
            holdOpen = false;
            renaming = "";
            menu.close();
        }
    }

    HoverHandler {
        onHoveredChanged: if (hovered) root.holdOpen = false
    }

    // Reply from a message notification, on the screen that has focus: move the pointer into the
    // panel (it stays open while the pointer is over it), open the chat and focus the field.
    Connections {
        target: Matrix

        function onReplyRequested(id: string): void {
            if (Hyprland.focusedMonitor?.name !== root.screen.name)
                return;
            root.holdOpen = true;
            root.replying = true;
            root.open = true;
            root.clearSearch();
            root.openRoom(id);
            // Move the pointer once the panel has grown, so it lands on the panel.
            pointerDelay.restart();
            holdLimit.restart();
        }
    }

    Timer {
        id: pointerDelay

        interval: 300
        onTriggered: {
            const side = Config.border.thickness;
            const x = Math.round(root.screen.x + root.screen.width - side - Config.matrix.width / 2);
            const y = Math.round(root.screen.y + root.screen.height - side - 60);
            Hyprland.dispatch(`hl.dsp.cursor.move({x = ${x}, y = ${y}})`);
            focusDelay.restart();
        }
    }

    // Once the frame has the keyboard.
    Timer {
        id: focusDelay

        interval: 200
        onTriggered: input.forceActiveFocus()
    }

    // In case the pointer never arrives, normal closing takes over again.
    Timer {
        id: holdLimit

        interval: 3000
        onTriggered: root.holdOpen = false
    }

    // The service mirrors gomuks's timeline for whichever room is open here.
    onRoomIdChanged: {
        stopComposing();
        seeking = null;
        sendError = "";
        menu.close();
        timeline.toNewest();
        Matrix.openTimeline(roomId);
        // Not left in the message field, which is out of sight now.
        if (!roomId)
            search.forceActiveFocus();
    }

    // Keep the open room marked as read while new messages arrive, once they've been in view.
    onMessagesChanged: {
        readDelay.restart();
        if (seeking)
            seekDelay.restart();
    }

    width: dragging ? Config.matrix.width : targetWidth
    height: dragging ? dragHeight : targetHeight
    visible: width > 0 && height > 0

    Behavior on width {
        Anim {}
    }

    Behavior on height {
        enabled: !root.dragging

        Anim {}
    }

    Timer {
        id: readDelay

        interval: 500
        onTriggered: if (root.open && root.roomId && timeline.following) Matrix.markRead(root.roomId)
    }

    Background {
        anchors.fill: parent
    }

    // Content keeps its full size while the panel animates, so it doesn't reflow.
    Item {
        anchors.fill: parent
        clip: true

        ColumnLayout {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            width: Config.matrix.width
            height: Config.matrix.height
            spacing: Config.controlCentre.spacing
            opacity: root.open || root.dragging ? 1 : 0

            Behavior on opacity {
                Anim {}
            }

            // Header
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Config.controlCentre.padding + 4
                Layout.leftMargin: Config.controlCentre.padding + 6
                Layout.rightMargin: Config.controlCentre.padding + 6
                spacing: 10

                Text {
                    visible: root.roomId !== ""
                    text: "\u{F0141}"
                    color: back.containsMouse ? Config.colours.text : Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.font.size

                    MouseArea {
                        id: back

                        anchors.fill: parent
                        anchors.margins: -6
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.roomId = ""
                    }
                }

                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: root.room ? Matrix.roomName(root.room) : "Matrix"
                    elide: Text.ElideRight
                    color: Config.colours.text
                    font.family: Config.font.title
                    font.pointSize: Config.heading
                    font.bold: true
                }

                Text {
                    visible: text !== ""
                    text: root.room?.meta?.encryption_event ? "\u{F033E}" : ""
                    color: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.font.small
                }
            }

            // Setup hint
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: !Matrix.configured

                EmptyState {
                    anchors.centerIn: parent
                    width: parent.width - 64
                    icon: "\u{F0B79}"
                    title: "Your chats go here"
                    detail: Matrix.secretError || "Log in to gomuks-web at localhost:29325, then put its address and login in matrix.json, next to shell.qml. The README has an example."
                }
            }

            // Connection problems
            Text {
                Layout.fillWidth: true
                Layout.leftMargin: 20
                Layout.rightMargin: 20
                visible: Matrix.configured && text !== ""
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: Matrix.secretError || root.statusText
                color: Matrix.status === "error" ? Config.colours.red : Config.colours.subtext
                font.family: Config.font.family
                font.pointSize: Config.font.small
            }

            // Search
            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                visible: Matrix.configured && Matrix.loggedIn && !root.roomId
                implicitHeight: 36
                radius: Config.radius(height / 2)
                color: Config.colours.card

                Surface {
                    sunken: true
                }

                Text {
                    id: searchIcon

                    anchors.left: parent.left
                    anchors.leftMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\u{F0349}"
                    color: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.font.size
                }

                TextInput {
                    id: search

                    // A pointing hand over the field, as over everything clickable.
                    HoverHandler {
                        cursorShape: Qt.PointingHandCursor
                    }

                    anchors.left: searchIcon.right
                    anchors.right: parent.right
                    anchors.leftMargin: 10
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    color: Config.colours.text
                    selectionColor: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.body
                    clip: true

                    onTextChanged: {
                        root.query = text.trim();
                        Qt.callLater(rooms.positionViewAtBeginning);
                        searchDelay.restart();
                    }
                    Keys.onEscapePressed: text = ""

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !search.text
                        text: "Search rooms and messages"
                        color: Config.hint
                        font: search.font
                    }

                    // Rooms filter as you type; messages wait for a pause.
                    Timer {
                        id: searchDelay

                        interval: 300
                        onTriggered: Matrix.searchMessages(search.text)
                    }
                }
            }

            // Narrows the rooms to one network; the chosen one again shows all. Icons only,
            // with the name on the chosen one (and while pointed at); a dot marks networks
            // with unread rooms.
            Flow {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                visible: Matrix.configured && !root.roomId && root.networks.length > 0
                spacing: 6

                Repeater {
                    model: root.networks

                    Rectangle {
                        id: chip

                        required property var modelData
                        readonly property bool active: root.network === modelData.id
                        readonly property bool labelled: active || chipArea.containsMouse

                        implicitWidth: chipRow.implicitWidth + (labelled ? 20 : 16)
                        implicitHeight: 26
                        radius: Config.radius(height / 2)
                        color: chipArea.containsMouse ? Config.colours.buttonHover : Config.colours.button

                        Surface {}
                        border.width: active ? 1.5 : 0
                        border.color: Config.colours.text

                        Row {
                            id: chipRow

                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: chip.modelData.id === "matrix"
                                text: "\u{F0628}"
                                color: chip.active ? Config.colours.text : Config.colours.subtext
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: chip.modelData.id !== "matrix"
                                width: 12
                                height: 12
                                source: visible ? Quickshell.shellPath(`assets/bridges/${chip.modelData.id}.svg`) : ""
                                sourceSize: Qt.size(24, 24)
                                opacity: chip.active ? 1 : 0.7
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: chip.labelled
                                text: ({ discord: "Discord", signal: "Signal", telegram: "Telegram", whatsapp: "WhatsApp", matrix: "Matrix" })[chip.modelData.id]
                                color: chip.active ? Config.colours.text : Config.colours.subtext
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                                font.bold: chip.active
                            }

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: chip.modelData.unread
                                width: 6
                                height: 6
                                radius: Config.radius(3)
                                color: Config.colours.text
                            }
                        }

                        MouseArea {
                            id: chipArea

                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.network = chip.active ? "" : chip.modelData.id;
                                rooms.positionViewAtBeginning();
                            }
                        }
                    }
                }
            }

            // Invites, above the rooms, each with Accept and Deny.
            Column {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                visible: Matrix.configured && !root.roomId && !root.query && invites.count > 0
                spacing: 2

                Repeater {
                    id: invites

                    model: Matrix.inviteList

                    Rectangle {
                        id: invite

                        required property var modelData

                        width: parent.width
                        implicitHeight: 48
                        radius: Config.corner.card
                        color: Config.colours.card

                        Surface {
                            sunken: true
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 10

                            RoomAvatar {
                                name: invite.modelData.name
                                source: Matrix.mediaUrl(invite.modelData.avatar, false)
                                bridge: invite.modelData.bridge
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: invite.modelData.name
                                    elide: Text.ElideRight
                                    color: Config.colours.text
                                    font.family: Config.font.title
                                    font.pointSize: Config.body
                                    font.bold: true
                                }

                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: invite.modelData.direct ? "Wants to chat" : `Invited by ${invite.modelData.inviterName}`
                                    elide: Text.ElideRight
                                    color: Config.colours.subtext
                                    font.family: Config.font.family
                                    font.pointSize: Config.font.small
                                }
                            }

                            PillButton {
                                implicitHeight: 26
                                padding: 20
                                text: "Accept"
                                primary: true
                                enabled: !invite.modelData.busy
                                onClicked: Matrix.answerInvite(invite.modelData.room_id, true)
                            }

                            PillButton {
                                implicitHeight: 26
                                padding: 20
                                text: "Deny"
                                enabled: !invite.modelData.busy
                                onClicked: Matrix.answerInvite(invite.modelData.room_id, false)
                            }
                        }
                    }
                }
            }

            // Rooms
            ListView {
                id: rooms

                SmoothScroll {
                    flickable: rooms
                }

                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                Layout.bottomMargin: Config.controlCentre.padding
                visible: Matrix.configured && !root.roomId
                clip: true
                spacing: 2
                boundsBehavior: Flickable.StopAtBounds
                // Rows are kept while their room is there, so the view (and a name being typed)
                // stays when something changes in any room.
                currentIndex: -1
                model: KeyedModel {
                    rows: {
                        Matrix.version;
                        const found = !root.network ? (root.query ? Matrix.findRooms(root.query) : Matrix.roomList) : Matrix.findRooms(root.query).filter(r => (Matrix.bridge(r) || "matrix") === root.network).slice(0, 80);
                        return found.map(r => ({ key: r.meta.room_id, meta: r.meta }));
                    }
                }

                header: Text {
                    width: rooms.width
                    height: visible ? implicitHeight : 0
                    visible: root.query !== "" && rooms.count > 0
                    leftPadding: 8
                    bottomPadding: 4
                    text: "Rooms"
                    color: Config.hint
                    font.family: Config.font.family
                    font.pointSize: Config.font.small
                }

                // Message results under the matching rooms.
                footer: Column {
                    width: rooms.width
                    visible: root.query !== ""
                    height: visible ? implicitHeight : 0
                    topPadding: 8
                    spacing: 2

                    Text {
                        leftPadding: 8
                        bottomPadding: 4
                        text: "Messages"
                        color: Config.hint
                        font.family: Config.font.family
                        font.pointSize: Config.font.small
                    }

                    Text {
                        visible: !Matrix.searchResults?.length
                        leftPadding: 8
                        text: Matrix.searchFailed ? "Couldn't search the messages" : Matrix.searching || !Matrix.searchResults ? "Searching…" : "No messages found"
                        color: Matrix.searchFailed ? Config.colours.red : Config.colours.subtext
                        font.family: Config.font.family
                        font.pointSize: Config.body
                    }

                    Repeater {
                        model: Matrix.searchResults ?? []

                        Rectangle {
                            id: hit

                            required property var modelData
                            readonly property var room: Matrix.rooms[modelData.room_id]

                            width: rooms.width
                            implicitHeight: hitLayout.implicitHeight + 16
                            radius: Config.corner.card
                            color: hitArea.containsMouse ? Config.colours.buttonHover : "transparent"

                            Surface {}

                            MouseArea {
                                id: hitArea

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    // Clearing the search takes this row away.
                                    const evt = hit.modelData;
                                    root.clearSearch();
                                    root.openRoom(evt.room_id);
                                    root.seek(evt);
                                }
                            }

                            RowLayout {
                                id: hitLayout

                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 12
                                anchors.topMargin: 8
                                anchors.bottomMargin: 8
                                spacing: 10

                                Avatar {
                                    Layout.alignment: Qt.AlignTop
                                    Layout.preferredWidth: 32
                                    Layout.preferredHeight: 32
                                    name: Matrix.senderName(hit.modelData.room_id, hit.modelData.sender)
                                    source: Matrix.senderAvatar(hit.modelData.room_id, hit.modelData.sender)
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    RowLayout {
                                        Layout.fillWidth: true

                                        Text {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: `${Matrix.senderName(hit.modelData.room_id, hit.modelData.sender)} · ${Matrix.roomName(hit.room)}`
                                            elide: Text.ElideRight
                                            color: Config.colours.text
                                            font.family: Config.font.title
                                            font.pointSize: Config.body
                                            font.bold: true
                                        }

                                        Text {
                                            text: root.time(hit.modelData.timestamp)
                                            color: Config.hint
                                            font.family: Config.font.family
                                            font.pointSize: Config.font.small
                                        }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: Matrix.text(hit.modelData) || Matrix.caption(hit.modelData) || "Image"
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                        color: Config.colours.subtext
                                        font.family: Config.font.family
                                        font.pointSize: Config.font.small
                                    }
                                }
                            }
                        }
                    }
                }

                delegate: Rectangle {
                    id: roomRow

                    required property var modelData
                    readonly property var meta: modelData.meta
                    readonly property int unread: meta.unread_messages ?? 0
                    readonly property bool highlight: (meta.unread_highlights ?? 0) > 0
                    readonly property var preview: {
                        Matrix.version;
                        return Matrix.events[meta.preview_event_rowid];
                    }

                    width: rooms.width
                    implicitHeight: 48
                    radius: Config.corner.card
                    color: roomArea.containsMouse ? Config.colours.buttonHover : "transparent"

                    readonly property bool renaming: root.renaming === meta.room_id

                    // Right click renames the room, here only.
                    MouseArea {
                        id: roomArea

                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) {
                                root.renaming = roomRow.meta.room_id;
                                nameInput.text = Matrix.roomName(roomRow.modelData);
                                nameInput.selectAll();
                                nameInput.forceActiveFocus();
                            } else if (!roomRow.renaming) {
                                root.renaming = "";
                                root.openRoom(roomRow.meta.room_id);
                            }
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 12
                        spacing: 10

                        RoomAvatar {
                            name: Matrix.roomName(roomRow.modelData)
                            source: Matrix.mediaUrl(roomRow.meta.avatar ?? "", false)
                            bridge: {
                                Matrix.version;
                                return Matrix.bridge(roomRow.modelData);
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Text {
                                Layout.fillWidth: true
                                visible: !roomRow.renaming
                                textFormat: Text.PlainText
                                text: Matrix.roomName(roomRow.modelData)
                                elide: Text.ElideRight
                                color: Config.colours.text
                                font.family: Config.font.family
                                font.pointSize: Config.body
                                font.bold: roomRow.unread > 0
                            }

                            // Enter saves, Escape or clicking elsewhere cancels; empty goes back
                            // to the room's own name.
                            TextInput {
                                id: nameInput

                                // A pointing hand over the field, as over everything clickable.
                                HoverHandler {
                                    cursorShape: Qt.PointingHandCursor
                                }

                                Layout.fillWidth: true
                                visible: roomRow.renaming
                                color: Config.colours.text
                                selectionColor: Config.colours.subtext
                                font.family: Config.font.family
                                font.pointSize: Config.body
                                font.bold: true
                                clip: true

                                onAccepted: {
                                    Matrix.rename(roomRow.meta.room_id, text);
                                    root.renaming = "";
                                }
                                Keys.onEscapePressed: root.renaming = ""
                                onActiveFocusChanged: if (!activeFocus && roomRow.renaming) root.renaming = ""
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: text !== ""
                                text: {
                                    if (roomRow.renaming)
                                        return nameInput.text.trim() ? "Enter to save · Esc to cancel" : `Enter to go back to "${Matrix.serverName(roomRow.modelData)}"`;
                                    const p = roomRow.preview;
                                    const t = Matrix.text(p);
                                    return t ? `${Matrix.senderName(roomRow.meta.room_id, p.sender)}: ${t.split("\n")[0]}` : "";
                                }
                                elide: Text.ElideRight
                                color: Config.colours.subtext
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }
                        }

                        // Unread badge; white when you're mentioned
                        Rectangle {
                            visible: roomRow.unread > 0
                            implicitWidth: Math.max(20, count.implicitWidth + 10)
                            implicitHeight: 20
                            radius: Config.radius(height / 2)
                            color: roomRow.highlight ? Config.colours.active : Config.colours.button

                            Surface {}

                            Text {
                                id: count

                                anchors.centerIn: parent
                                text: roomRow.unread > 99 ? "99+" : roomRow.unread
                                color: roomRow.highlight ? Config.colours.activeText : Config.colours.text
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }
                        }
                    }
                }
            }

            // Conversation, newest at the bottom
            ListView {
                id: timeline

                SmoothScroll {
                    flickable: timeline
                }

                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                visible: !!root.room
                clip: true
                spacing: 2
                verticalLayoutDirection: ListView.BottomToTop
                boundsBehavior: Flickable.StopAtBounds
                // Rows are kept while their message is there, so what the pointer or a selection
                // is on stays the same when something in the room changes.
                model: KeyedModel {
                    rows: [...root.messages].reverse()
                }

                // Older messages when scrolled to the top, and while what's loaded doesn't fill
                // the view yet (a page can be mostly reactions and other hidden events).
                onAtYEndChanged: if (atYEnd && root.roomId) Matrix.paginate(root.roomId)
                onContentHeightChanged: {
                    fillDelay.restart();
                    keep();
                }
                onCountChanged: {
                    fillDelay.restart();
                    keep();
                }
                onHeightChanged: keep()
                onContentYChanged: if (!keeping) following = distance() < 4

                // At the newest message, new ones scroll into view; further up the view stays
                // where it is and a button leads back down.
                property bool following: true
                property bool keeping
                // The newest message when the view was last down there.
                property var lastSeen: null
                readonly property int unseen: following ? 0 : Math.max(0, root.messages.length - 1 - root.messages.findIndex(m => m.key === lastSeen))
                onFollowingChanged: {
                    if (following)
                        readDelay.restart();
                    else
                        lastSeen = root.messages[root.messages.length - 1]?.key ?? null;
                }

                // From the bottom end.
                function distance(): real {
                    return originY + contentHeight - height - contentY;
                }

                function keep(): void {
                    if (following)
                        Qt.callLater(toNewest);
                }

                function toNewest(): void {
                    keeping = true;
                    positionViewAtBeginning();
                    keeping = false;
                    following = true;
                }

                Timer {
                    id: fillDelay

                    interval: 100
                    onTriggered: if (root.roomId && timeline.visible && timeline.contentHeight < timeline.height) Matrix.paginate(root.roomId)
                }

                // Back down to the newest message.
                Rectangle {
                    parent: timeline
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 6
                    z: 2
                    visible: !timeline.following && !menu.open && timeline.originY + timeline.contentHeight - timeline.height - timeline.contentY > 60
                    width: downText.implicitWidth + 28
                    height: 30
                    radius: Config.radius(height / 2)
                    color: downArea.containsMouse ? Config.colours.buttonHover : Config.colours.button

                    Surface {}

                    Text {
                        id: downText

                        anchors.centerIn: parent
                        text: timeline.unseen > 0 ? `\u{F0045}  ${timeline.unseen} new` : "\u{F0045}"
                        color: Config.colours.text
                        font.family: Config.font.family
                        font.pointSize: Config.font.small
                    }

                    MouseArea {
                        id: downArea

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: timeline.toNewest()
                    }
                }

                delegate: Column {
                    id: msg

                    required property var modelData
                    required property int index
                    readonly property var evt: modelData.evt
                    readonly property bool own: modelData.own
                    // Room for the avatar beside others' messages.
                    readonly property int indent: own ? 0 : 32
                    readonly property bool actionable: Matrix.actionable(evt)
                    readonly property string replyId: Matrix.replyId(evt)
                    readonly property bool menuOpen: actionable && menu.eventId === evt.event_id
                    readonly property var reactions: Object.entries(evt.reactions ?? {}).filter(([, n]) => n > 0)

                    // Opens the menu at (x, y) of item: at the pointer, or below a button of
                    // the given height.
                    function openMenu(item: Item, x: real, y: real, button: real, left: bool, emoji: bool): void {
                        if (!actionable)
                            return;
                        const p = item.mapToItem(menu, x, y);
                        menu.openAt(evt.event_id, p.x, p.y, button, left, emoji, body.selectedText.replace(/\u2029/g, "\n"));
                    }

                    onMenuOpenChanged: if (!menuOpen) body.deselect()

                    width: timeline.width
                    topPadding: modelData.first ? 8 : 0
                    spacing: 4

                    HoverHandler {
                        id: hover

                        // The buttons come up where the pointer enters, and stay there.
                        onHoveredChanged: if (hovered) tools.pointerY = point.position.y - line.y
                    }

                    Row {
                        x: msg.own ? parent.width - width - 10 : msg.indent + 10
                        visible: msg.modelData.first
                        spacing: 8

                        Text {
                            visible: !msg.own
                            text: Matrix.senderName(root.roomId, msg.evt.sender)
                            textFormat: Text.PlainText
                            color: Config.colours.subtext
                            font.family: Config.font.title
                            font.pointSize: Config.font.small
                            font.bold: true
                        }

                        Text {
                            text: root.fullTime(msg.evt.timestamp)
                            color: Config.hint
                            font.family: Config.font.family
                            font.pointSize: Config.font.small
                        }
                    }

                    Item {
                        id: line

                        width: parent.width
                        height: bubble.height

                        // Right click opens the menu at the pointer, beside the bubble too.
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.RightButton
                            enabled: msg.actionable
                            onClicked: mouse => msg.openMenu(this, mouse.x, mouse.y, 0, false, false)
                        }

                        Rectangle {
                            id: bubble

                            // Of what's inside; the buttons always fit beside it.
                            readonly property real maxWidth: timeline.width - msg.indent - 24 - tools.width - 12

                            x: msg.own ? parent.width - width : msg.indent
                            // Dimmed until gomuks confirms it was sent.
                            opacity: Matrix.pending(msg.evt) ? 0.55 : 1
                            width: Math.max(picture.visible ? picture.width + 8 : 0, body.visible ? Math.min(body.implicitWidth, maxWidth) + 24 : 0, quote.visible ? quote.width + 24 : 0)
                            height: content.implicitHeight + (body.visible ? 14 : 8)
                            radius: Config.corner.card
                            color: msg.own ? Config.colours.active : Config.colours.card
                            border.width: root.marked && root.marked === msg.evt.event_id ? 2 : 0
                            border.color: Config.colours.subtext

                            Surface {}

                            Column {
                                id: content

                                anchors.centerIn: parent
                                spacing: 6

                                // The message this one replies to; click to go there.
                                Quote {
                                    id: quote

                                    readonly property var target: {
                                        Matrix.version;
                                        return msg.replyId ? Matrix.eventById(msg.replyId) : null;
                                    }

                                    visible: msg.replyId !== ""
                                    maxWidth: bubble.maxWidth
                                    title: target ? Matrix.senderName(root.roomId, target.sender) : "Reply"
                                    text: visible ? root.snippet(target) : ""
                                    colour: msg.own ? Config.colours.activeText : Config.colours.text
                                    onClicked: root.jumpTo(msg.replyId)
                                    Component.onCompleted: if (msg.replyId) Matrix.loadEvent(root.roomId, msg.replyId)
                                }

                                // Image or sticker, scaled to fit; click for the full size.
                                ClippingRectangle {
                                    id: picture

                                    readonly property real ratio: msg.modelData.image && msg.modelData.image.w > 0 ? msg.modelData.image.h / msg.modelData.image.w : 0.75
                                    readonly property real fitWidth: Math.min(240, bubble.maxWidth, msg.modelData.image?.w || 240)

                                    visible: !!msg.modelData.image
                                    width: fitWidth * ratio > 280 ? 280 / ratio : fitWidth
                                    height: width * ratio
                                    radius: Config.corner.inner
                                    color: Config.colours.button

                                    Text {
                                        anchors.centerIn: parent
                                        visible: pic.status !== Image.Ready
                                        text: pic.status === Image.Error ? "Can't show image" : "\u{F02E9}"
                                        color: Config.colours.subtext
                                        font.family: Config.font.family
                                        font.pointSize: pic.status === Image.Error ? Config.font.small : 18
                                    }

                                    Image {
                                        id: pic

                                        anchors.fill: parent
                                        source: msg.modelData.image?.thumb ?? ""
                                        sourceSize: Qt.size(parent.width * 2, parent.height * 2)
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        cache: true
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Qt.openUrlExternally(msg.modelData.image.full)
                                    }
                                }

                                // Can be selected with the mouse, in part too, and has its links
                                // clickable.
                                TextEdit {
                                    id: body

                                    readonly property string html: root.linked(msg.modelData.text)

                                    visible: msg.modelData.text !== ""
                                    width: Math.min(implicitWidth, bubble.maxWidth)
                                    textFormat: html ? TextEdit.RichText : TextEdit.PlainText
                                    text: html ? `<style>a { color: ${color}; }</style>${html}` : msg.modelData.text
                                    readOnly: true
                                    selectByMouse: true
                                    // The menu takes the focus, but not the selection.
                                    persistentSelection: msg.menuOpen
                                    wrapMode: TextEdit.Wrap
                                    color: msg.own ? Config.colours.activeText : Config.colours.text
                                    selectionColor: Config.colours.blue
                                    selectedTextColor: "#000000"
                                    font.family: Config.font.family
                                    font.pointSize: Config.body
                                    font.italic: msg.evt.type === "m.room.encrypted" && !msg.evt.decrypted_type
                                    onLinkActivated: link => Qt.openUrlExternally(link)

                                    // Typing goes to the message field.
                                    Keys.onPressed: event => {
                                        if (event.key === Qt.Key_Escape) {
                                            deselect();
                                            input.forceActiveFocus();
                                            event.accepted = true;
                                        } else if (event.text >= " " && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                                            input.forceActiveFocus();
                                            input.insert(input.cursorPosition, event.text);
                                            event.accepted = true;
                                        }
                                    }

                                    HoverHandler {
                                        cursorShape: body.hoveredLink ? Qt.PointingHandCursor : Qt.IBeamCursor
                                    }
                                }
                            }
                        }

                        // Sender's avatar beside the first message of a run.
                        Avatar {
                            anchors.right: bubble.left
                            anchors.rightMargin: 8
                            anchors.top: bubble.top
                            width: 24
                            height: 24
                            visible: msg.modelData.first && !msg.own
                            name: Matrix.senderName(root.roomId, msg.evt.sender)
                            source: visible ? Matrix.senderAvatar(root.roomId, msg.evt.sender) : ""
                        }

                        // What's done most, on the free side of the bubble while pointed at.
                        Rectangle {
                            id: tools

                            // Where the pointer came in, on the bubble.
                            property real pointerY

                            x: msg.own ? bubble.x - width - 6 : bubble.x + bubble.width + 6
                            y: Math.round(bubble.height <= height + 12 ? (bubble.height - height) / 2 : Math.max(0, Math.min(bubble.height - height, pointerY - height / 2)))
                            width: buttons.width + 4
                            height: 30
                            radius: Config.corner.card
                            color: Config.colours.card
                            visible: msg.actionable && (menu.open ? msg.menuOpen : hover.hovered && !timeline.moving)

                            Surface {}

                            Row {
                                id: buttons

                                anchors.centerIn: parent

                                MessageButton {
                                    icon: "\u{F01F5}"
                                    active: msg.menuOpen && menu.picking
                                    onClicked: msg.openMenu(this, msg.own ? width : 0, 0, height, msg.own, true)
                                }

                                MessageButton {
                                    icon: "\u{F045A}"
                                    onClicked: root.startReply(msg.evt)
                                }

                                MessageButton {
                                    readonly property bool done: root.copiedFrom !== "" && root.copiedFrom === msg.evt.event_id

                                    icon: done ? "\u{F012C}" : "\u{F018F}"
                                    active: done
                                    onClicked: {
                                        Matrix.copy(msg.evt, body.selectedText.replace(/\u2029/g, "\n"));
                                        root.showCopied(msg.evt.event_id);
                                    }
                                }

                                MessageButton {
                                    icon: "\u{F01D8}"
                                    active: msg.menuOpen && !menu.picking
                                    onClicked: msg.openMenu(this, width, 0, height, true, false)
                                }
                            }
                        }
                    }

                    Text {
                        x: msg.own ? parent.width - width : msg.indent
                        visible: Matrix.failed(msg.evt)
                        rightPadding: 6
                        leftPadding: 6
                        text: "Failed to send · Try again"
                        color: Config.colours.red
                        font.family: Config.font.family
                        font.pointSize: Config.body
                        font.underline: retryArea.containsMouse

                        MouseArea {
                            id: retryArea

                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Matrix.resend(msg.evt)
                        }
                    }

                    // Reactions; yours are white. Click one to add or take back yours.
                    Flow {
                        x: msg.own ? parent.width - width : msg.indent
                        width: Math.min(implicitWidth, parent.width - msg.indent)
                        visible: msg.reactions.length > 0
                        spacing: 4
                        layoutDirection: msg.own ? Qt.RightToLeft : Qt.LeftToRight

                        Repeater {
                            model: msg.reactions

                            Rectangle {
                                id: chip

                                required property var modelData
                                readonly property bool mine: (msg.evt.own_reactions?.[modelData[0]]?.length ?? 0) > 0

                                // Custom emoji reactions use an image (mxc://) as their key.
                                readonly property bool custom: modelData[0].startsWith("mxc://")

                                width: chipRow.implicitWidth + 16
                                height: 24
                                radius: Config.corner.card
                                color: mine ? Config.colours.active : chipArea.containsMouse ? Config.colours.buttonHover : Config.colours.card

                                Surface {}

                                Row {
                                    id: chipRow

                                    anchors.centerIn: parent
                                    spacing: 4

                                    Image {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: chip.custom
                                        width: 16
                                        height: 16
                                        sourceSize: Qt.size(32, 32)
                                        fillMode: Image.PreserveAspectFit
                                        asynchronous: true
                                        source: chip.custom ? Matrix.mediaUrl(chip.modelData[0], false) : ""
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        textFormat: Text.PlainText
                                        text: chip.custom ? `${chip.modelData[1]}` : `${chip.modelData[0]} ${chip.modelData[1]}`
                                        color: chip.mine ? Config.colours.activeText : Config.colours.text
                                        font.family: Config.font.family
                                        font.pointSize: Config.font.small
                                    }
                                }

                                MouseArea {
                                    id: chipArea

                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Matrix.react(root.roomId, msg.evt, chip.modelData[0])
                                }
                            }
                        }
                    }
                }
            }

            // What the message field is replying to or editing
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding + 14
                Layout.rightMargin: Config.controlCentre.padding + 6
                visible: !!root.room && (!!root.replyTo || !!root.editing)
                spacing: 10

                Text {
                    text: root.editing ? "\u{F03EB}" : "\u{F045A}"
                    color: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.font.size
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        text: root.editing ? "Edit message" : root.replyTo ? `Reply to ${root.replyTo.sender === Matrix.userId ? "yourself" : Matrix.senderName(root.roomId, root.replyTo.sender)}` : ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Config.colours.text
                        font.family: Config.font.title
                        font.pointSize: Config.body
                        font.bold: true
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.editing || root.replyTo ? root.snippet(root.editing ?? root.replyTo).replace(/\s+/g, " ") : ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Config.colours.subtext
                        font.family: Config.font.family
                        font.pointSize: Config.font.small
                    }
                }

                MessageButton {
                    icon: "\u{F0156}"
                    onClicked: root.stopComposing()
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding + 14
                Layout.rightMargin: Config.controlCentre.padding + 14
                visible: !!root.room && (root.sendError !== "" || !!root.seeking)
                text: root.sendError || "Looking for the message…"
                color: root.sendError ? Config.colours.red : Config.colours.subtext
                font.family: Config.font.family
                font.pointSize: Config.font.small
            }

            // Message field
            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                Layout.bottomMargin: Config.controlCentre.padding
                visible: !!root.room
                implicitHeight: Math.max(38, input.implicitHeight + 20)
                radius: Config.radius(19)
                color: Config.colours.card

                Surface {
                    sunken: true
                }

                TextEdit {
                    id: input

                    // A pointing hand over the field, as over everything clickable.
                    HoverHandler {
                        cursorShape: Qt.PointingHandCursor
                    }

                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 10
                    anchors.bottomMargin: 10
                    wrapMode: TextEdit.Wrap
                    color: Config.colours.text
                    selectionColor: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.body

                    // Enter sends, Shift+Enter adds a line. Escape first gives up replying or
                    // editing, then closes the room.
                    function enter(event: var): void {
                        if (event.modifiers & Qt.ShiftModifier)
                            event.accepted = false;
                        else
                            root.submit();
                    }
                    Keys.onReturnPressed: event => enter(event)
                    Keys.onEnterPressed: event => enter(event)
                    // Up in an empty field edits your last message.
                    Keys.onUpPressed: event => {
                        const last = text || root.editing ? null : [...root.messages].reverse().find(m => Matrix.canEdit(m.evt));
                        if (last)
                            root.startEdit(last.evt);
                        else
                            event.accepted = false;
                    }
                    Keys.onEscapePressed: {
                        if (root.replyTo || root.editing)
                            root.stopComposing();
                        else
                            root.roomId = "";
                    }

                    Text {
                        visible: !input.text
                        text: root.replyTo ? "Reply" : "Message"
                        color: Config.hint
                        font: input.font
                    }
                }
            }
        }

        MessageMenu {
            id: menu

            anchors.right: parent.right
            anchors.bottom: parent.bottom
            width: Config.matrix.width
            height: Config.matrix.height
            roomId: root.roomId
            onReply: evt => root.startReply(evt)
            onEdit: evt => root.startEdit(evt)
            onCopied: id => root.showCopied(id)
            onClosed: input.forceActiveFocus()
        }
    }

    // A room's avatar, with a badge for the network a bridged room comes from.
    component RoomAvatar: Item {
        id: roomAvatar

        property alias name: avatar.name
        property alias source: avatar.source
        property string bridge

        Layout.preferredWidth: 32
        Layout.preferredHeight: 32

        Avatar {
            id: avatar

            anchors.fill: parent
        }

        Rectangle {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: -3
            anchors.bottomMargin: -3
            width: 16
            height: 16
            radius: Config.radius(height / 2)
            visible: roomAvatar.bridge !== ""
            color: Config.border.colour

            Image {
                anchors.centerIn: parent
                width: 10
                height: 10
                source: roomAvatar.bridge ? Quickshell.shellPath(`assets/bridges/${roomAvatar.bridge}.svg`) : ""
                sourceSize: Qt.size(20, 20)
                smooth: true
            }
        }
    }

    // A message quoted in its reply: a bar, who wrote it and the start of it.
    component Quote: Item {
        id: quoted

        property real maxWidth
        property alias title: quoteTitle.text
        property alias text: quoteText.text
        property color colour
        signal clicked

        width: Math.min(maxWidth, Math.max(quoteTitle.implicitWidth, quoteText.implicitWidth) + 10)
        height: quoteTitle.height + quoteText.height

        Rectangle {
            width: 2
            height: parent.height
            radius: Config.radius(1)
            color: Qt.alpha(quoted.colour, 0.5)
        }

        Text {
            id: quoteTitle

            x: 10
            width: parent.width - 10
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: quoted.colour
            font.family: Config.font.title
            font.pointSize: Config.font.small
            font.bold: true
        }

        Text {
            id: quoteText

            x: 10
            anchors.top: quoteTitle.bottom
            width: parent.width - 10
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: Qt.alpha(quoted.colour, 0.65)
            font.family: Config.font.family
            font.pointSize: Config.font.small
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: quoted.clicked()
        }
    }

    // A small round icon button.
    component MessageButton: Rectangle {
        id: messageButton

        property alias icon: messageIcon.text
        property bool active
        signal clicked

        implicitWidth: 28
        implicitHeight: 28
        radius: Config.corner.card
        color: messageArea.containsMouse || active ? Config.colours.buttonHover : "transparent"

        Surface {}

        Text {
            id: messageIcon

            anchors.centerIn: parent
            color: messageArea.containsMouse || messageButton.active ? Config.colours.text : Config.colours.subtext
            font.family: Config.font.family
            font.pointSize: Config.font.size
        }

        MouseArea {
            id: messageArea

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: messageButton.clicked()
        }
    }

    component Anim: NumberAnimation {
        duration: Config.motion.panel
        easing.type: Easing.OutCubic
    }
}
