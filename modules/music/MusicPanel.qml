import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.config
import qs.services
import qs.modules
import qs.modules.controlcentre as CC

// Music Assistant in the bottom-left corner: now playing and where, then search and browsing,
// of all sources or one.
Item {
    id: root

    property bool open: false
    // Keeps it open after a pull until the pointer has been on it.
    property bool holdOpen
    // Height while being pulled out of the border, or -1 when not.
    property real dragHeight: -1
    readonly property bool dragging: dragHeight >= 0

    readonly property real targetWidth: open ? Config.music.width : 0
    readonly property real targetHeight: open ? Config.music.height : 0

    function dragTo(h: real): void {
        dragHeight = Math.max(0, Math.min(Config.music.height, h));
    }

    // Opens if pulled far enough, and stays open until the pointer has been on it: a pull
    // past its full size leaves the pointer outside the frame.
    function release(): void {
        open = dragHeight >= Config.music.height * Config.dashboard.openAt;
        holdOpen = open;
        dragHeight = -1;
    }

    // The players to choose from show in place of the music.
    property bool choosing

    // Leaving the search swaps the list out and destroys the row that was clicked, so these
    // take the item up front and run here, not in the row.
    function openAlbum(album: var): void {
        // From search results, back should lead to the album list, not an artist page left
        // open earlier.
        if (Music.results)
            Music.close(true);
        leaveSearch();
        Music.openAlbum(album);
    }

    function openArtist(artist: var): void {
        leaveSearch();
        Music.close(true);
        Music.openArtist(artist);
    }

    // Back to the album list: clears search and any open album or artist.
    function goHome(): void {
        choosing = false;
        leaveSearch();
        Music.close(true);
    }

    function leaveSearch(): void {
        searchDelay.stop();
        search.text = "";
        Music.search("");
        list.positionViewAtBeginning();
    }

    function time(seconds: real): string {
        const s = Math.max(0, Math.floor(seconds));
        return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
    }

    // Entries for the list below the search field: { kind: header|artist|album|song, data, list, index }
    readonly property var entries: {
        const out = [];
        const r = Music.results;
        const header = text => out.push({ kind: "header", data: text });
        const albums = groups => groups.forEach(g => {
            // Whose albums these are, unless there's nobody else.
            if (!Music.filter && Music.sources.length > 1)
                header(g.source.name);
            g.albums.forEach(a => out.push({ kind: "album", data: a }));
        });
        if (r) {
            // Bigger matches first: artists, then albums, then single songs.
            if (r.artists.length)
                header("Artists");
            r.artists.forEach(a => out.push({ kind: "artist", data: a }));
            if (r.albums.length)
                header("Albums");
            r.albums.forEach(a => out.push({ kind: "album", data: a, origin: Music.origin(a) }));
            if (r.songs.length)
                header("Songs");
            r.songs.forEach((s, i) => out.push({ kind: "song", data: s, list: r.songs, index: i }));
        } else if (Music.album) {
            Music.album.songs.forEach((s, i) => out.push({ kind: "song", data: s, list: Music.album.songs, index: i }));
        } else if (Music.artist) {
            const a = Music.artist;
            albums(a.groups);
            if (a.songs.length)
                header("Songs");
            a.songs.forEach((so, i) => out.push({ kind: "song", data: so, list: a.songs, index: i }));
        } else {
            albums(Music.albums);
        }
        return out;
    }

    onOpenChanged: {
        if (!open) {
            holdOpen = false;
            choosing = false;
        }
    }

    width: dragging ? Config.music.width : targetWidth
    height: dragging ? dragHeight : targetHeight
    visible: width > 0 && height > 0

    Behavior on width {
        Anim {}
    }

    Behavior on height {
        enabled: !root.dragging

        Anim {}
    }

    HoverHandler {
        onHoveredChanged: if (hovered) root.holdOpen = false
    }

    Background {
        anchors.fill: parent
    }

    // Content keeps its full size while the panel animates, so it doesn't reflow.
    Item {
        anchors.fill: parent
        clip: true

        ColumnLayout {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            width: Config.music.width
            height: Config.music.height
            spacing: Config.controlCentre.spacing
            opacity: root.open || root.dragging ? 1 : 0

            Behavior on opacity {
                Anim {}
            }

            // Setup hint
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: !Music.configured

                EmptyState {
                    anchors.centerIn: parent
                    width: parent.width - 64
                    icon: "\u{F075A}"
                    title: "Your music goes here"
                    detail: Music.secretError || "Put your Music Assistant address and token in music.json, next to shell.qml. The README has an example."
                }
            }

            // Now playing
            Rectangle {
                Layout.fillWidth: true
                Layout.topMargin: Config.controlCentre.padding
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                visible: Music.configured
                implicitHeight: nowPlaying.implicitHeight + 24
                radius: Config.corner.card
                color: Config.colours.card

                Surface {
                    sunken: true
                }

                ColumnLayout {
                    id: nowPlaying

                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Cover {
                            Layout.preferredWidth: 56
                            Layout.preferredHeight: 56
                            source: Player.coverUrl(160)
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: Player.current?.title ?? "Nothing playing"
                                elide: Text.ElideRight
                                color: Player.current ? Config.colours.text : Config.colours.subtext
                                font.family: Config.font.title
                                font.pointSize: Config.font.size
                                font.bold: true
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: !!Player.current
                                textFormat: Text.PlainText
                                text: [Player.current?.artist, Player.current?.album].filter(x => x).join(" · ")
                                elide: Text.ElideRight
                                color: Config.colours.subtext
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }
                        }

                        Row {
                            spacing: 2

                            PlayerButton {
                                icon: "\u{F04AE}"
                                onClicked: Player.previous()
                            }

                            PlayerButton {
                                icon: Player.playing ? "\u{F03E4}" : "\u{F040A}"
                                primary: true
                                onClicked: Player.toggle()
                            }

                            PlayerButton {
                                icon: "\u{F04AD}"
                                onClicked: Player.next()
                            }
                        }
                    }

                    // Seek bar
                    RowLayout {
                        Layout.fillWidth: true
                        visible: !!Player.current
                        spacing: 8

                        Text {
                            text: root.time(Player.position)
                            color: Config.colours.subtext
                            font.family: Config.font.family
                            font.pointSize: Config.font.small
                        }

                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 14

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                height: 4
                                radius: Config.corner.bar
                                color: Config.colours.button

                                Rectangle {
                                    width: parent.width * (Player.duration > 0 ? Math.min(1, Player.position / Player.duration) : 0)
                                    height: parent.height
                                    radius: Config.corner.bar
                                    color: Config.colours.active
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => Player.seek(Player.duration * mouse.x / width)
                            }
                        }

                        Text {
                            text: root.time(Player.duration)
                            color: Config.colours.subtext
                            font.family: Config.font.family
                            font.pointSize: Config.font.small
                        }
                    }

                    // Where it plays; a click shows the others.
                    Item {
                        Layout.fillWidth: true
                        implicitHeight: where.implicitHeight

                        Row {
                            id: where

                            readonly property color colour: whereArea.containsMouse || root.choosing ? Config.colours.text : Config.colours.subtext

                            spacing: 6

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Player.local ? "\u{F0322}" : "\u{F04C3}"
                                color: where.colour
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                textFormat: Text.PlainText
                                text: Player.local ? "This device" : Player.active?.name ?? ""
                                color: where.colour
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.choosing ? "\u{F0143}" : "\u{F0140}"
                                color: where.colour
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }
                        }

                        MouseArea {
                            id: whereArea

                            width: where.width + 12
                            height: parent.height + 8
                            x: -6
                            y: -4
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.choosing = !root.choosing
                        }
                    }
                }
            }

            // Search
            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                visible: Music.configured && !root.choosing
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

                    onTextChanged: searchDelay.restart()
                    Keys.onEscapePressed: text = ""

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !search.text
                        text: "Search artists, albums and songs"
                        color: Config.hint
                        font: search.font
                    }

                    Timer {
                        id: searchDelay

                        interval: 300
                        onTriggered: Music.search(search.text)
                    }
                }
            }

            // Sources: all, or one of them. Your own come first.
            Flow {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                visible: Music.configured && !root.choosing && Music.sources.length > 1
                spacing: 6

                Repeater {
                    model: [{ id: "", name: "All" }, ...Music.sources]

                    Rectangle {
                        id: chip

                        required property var modelData
                        readonly property bool active: Music.filter === modelData.id

                        implicitWidth: chipLabel.implicitWidth + 20
                        implicitHeight: 26
                        radius: Config.radius(height / 2)
                        color: chipArea.containsMouse ? Config.colours.buttonHover : Config.colours.button

                        Surface {}
                        border.width: active ? 1.5 : 0
                        border.color: Config.colours.text

                        Text {
                            id: chipLabel

                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: chip.modelData.name
                            color: chip.active ? Config.colours.text : Config.colours.subtext
                            font.family: Config.font.family
                            font.pointSize: Config.font.small
                            font.bold: chip.active
                        }

                        MouseArea {
                            id: chipArea

                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Music.setFilter(chip.modelData.id);
                                list.positionViewAtBeginning();
                            }
                        }
                    }
                }
            }

            // Players: the volume of the one in use, then all of them.
            CC.Slider {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                visible: root.choosing && Player.volume >= 0
                value: Math.max(0, Player.volume)
                dimmed: Player.muted
                icon: Player.muted ? "\u{F075F}" : "\u{F057E}"
                onMoved: value => Player.setVolume(value)
                onIconClicked: Player.toggleMute()
            }

            ListView {
                id: devices

                SmoothScroll {
                    flickable: devices
                }

                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                Layout.bottomMargin: Config.controlCentre.padding
                visible: root.choosing
                clip: true
                spacing: 2
                boundsBehavior: Flickable.StopAtBounds
                model: root.choosing ? Player.devices : []

                delegate: CC.ListRow {
                    required property var modelData

                    width: devices.width
                    active: Player.activeId === modelData.id
                    icon: modelData.local ? "\u{F0322}" : "\u{F04C3}"
                    title: modelData.name
                    trailing: modelData.playing ? modelData.song : ""
                    onClicked: Player.pick(modelData.id)
                }

                // Only there while this device can't play.
                footer: Text {
                    width: devices.width
                    visible: text !== ""
                    padding: 8
                    text: Music.connected && Music.localError ? `This device can't play: ${Music.localError}` : ""
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Config.colours.red
                    font.family: Config.font.family
                    font.pointSize: Config.font.small
                }
            }

            // List header: back from an album or artist (with play-all), or the album list mode.
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding + 6
                Layout.rightMargin: Config.controlCentre.padding + 6
                visible: Music.configured && !root.choosing && !Music.results

                Text {
                    visible: !!Music.album || !!Music.artist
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
                        // From an album opened on an artist's page, back to that artist.
                        onClicked: Music.close(!Music.album)
                    }
                }

                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: Music.album ? `${Music.album.name} · ${Music.album.artist}` : Music.artist ? Music.artist.name : "Albums"
                    elide: Text.ElideRight
                    color: Config.colours.text
                    font.family: Config.font.title
                    font.pointSize: Config.body
                    font.bold: true
                }

                Row {
                    id: mode

                    visible: !Music.album && !Music.artist
                    spacing: 12

                    Repeater {
                        model: [["newest", "New"], ["random", "Random"], ["frequent", "Most played"]]

                        Text {
                            required property var modelData

                            text: modelData[1]
                            color: Music.albumOrder === modelData[0] ? Config.colours.text : modeArea.containsMouse ? Config.colours.subtext : Config.hint
                            font.family: Config.font.family
                            font.pointSize: Config.body

                            MouseArea {
                                id: modeArea

                                anchors.fill: parent
                                anchors.margins: -4
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Music.loadAlbums(parent.modelData[0])
                            }
                        }
                    }
                }

                // Play the whole album, or everything by the artist.
                PlayerButton {
                    visible: !!Music.album || !!Music.artist
                    icon: "\u{F040A}"
                    primary: true
                    onClicked: {
                        if (Music.album)
                            Player.play(Music.album.songs, 0, Music.album);
                        else if (Music.artist.groups.length)
                            Player.playAlbums([].concat(...Music.artist.groups.map(g => g.albums)));
                        else
                            Player.play(Music.artist.songs, 0, null);
                    }
                }
            }

            // Errors and empty states, in place of the list.
            Text {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: 24
                visible: Music.configured && !root.choosing && root.entries.length === 0
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
                text: Music.error || (Music.loading ? "Loading…" : Music.results ? "No results" : Music.artist ? "Nothing by this artist" : "No albums")
                color: Music.error ? Config.colours.red : Config.colours.subtext
                font.family: Config.font.family
                font.pointSize: Config.body
            }

            // What went wrong while there's still a list to show.
            Text {
                Layout.fillWidth: true
                Layout.leftMargin: Config.controlCentre.padding + 6
                Layout.rightMargin: Config.controlCentre.padding + 6
                visible: Music.configured && Music.error !== "" && (root.choosing || root.entries.length > 0)
                text: Music.error
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Config.colours.red
                font.family: Config.font.family
                font.pointSize: Config.font.small
            }

            ListView {
                id: list

                SmoothScroll {
                    flickable: list
                }

                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: Config.controlCentre.padding
                Layout.rightMargin: Config.controlCentre.padding
                Layout.bottomMargin: Config.controlCentre.padding
                visible: Music.configured && !root.choosing && root.entries.length > 0
                clip: true
                spacing: 2
                boundsBehavior: Flickable.StopAtBounds
                model: root.entries

                delegate: Loader {
                    id: entry

                    required property var modelData

                    width: list.width
                    sourceComponent: ({ header, artist: artistRow, album: albumRow, song: songRow })[modelData.kind]

                    Component {
                        id: header

                        Text {
                            topPadding: 8
                            bottomPadding: 4
                            leftPadding: 6
                            text: entry.modelData.data
                            color: Config.hint
                            font.family: Config.font.family
                            font.pointSize: Config.font.small
                        }
                    }

                    Component {
                        id: artistRow

                        MusicRow {
                            cover: Music.coverUrl(entry.modelData.data.image, 80)
                            title: entry.modelData.data.name
                            showCover: true
                            subtitle: "Artist"
                            trailing: Music.origin(entry.modelData.data)
                            onClicked: root.openArtist(entry.modelData.data)
                        }
                    }

                    Component {
                        id: albumRow

                        MusicRow {
                            cover: Music.coverUrl(entry.modelData.data.image, 80)
                            title: entry.modelData.data.name
                            showCover: true
                            subtitle: entry.modelData.data.artist ?? ""
                            trailing: [entry.modelData.origin, entry.modelData.data.year].filter(x => x).join(" · ")
                            onClicked: root.openAlbum(entry.modelData.data)
                        }
                    }

                    Component {
                        id: songRow

                        MusicRow {
                            readonly property var song: entry.modelData.data

                            // Album tracks get numbers instead of covers.
                            // Outside an album (search, artist pages) songs show cover and album.
                            readonly property bool loose: !Music.album || !!Music.results

                            cover: loose ? Music.coverUrl(song.image, 80) : ""
                            showCover: loose
                            title: loose ? song.title : `${song.track || entry.modelData.index + 1}. ${song.title}`
                            subtitle: loose ? [song.artist, song.album].filter(x => x).join(" · ") : (song.artist !== Music.album?.artist ? song.artist ?? "" : "")
                            trailing: [loose ? Music.origin(song) : "", root.time(song.duration)].filter(x => x).join(" · ")
                            active: Player.isCurrent(song)
                            onClicked: Player.play(entry.modelData.list, entry.modelData.index, loose ? null : Music.album)
                        }
                    }
                }
            }
        }
    }

    component Anim: NumberAnimation {
        duration: Config.motion.panel
        easing.type: Easing.OutCubic
    }
}
