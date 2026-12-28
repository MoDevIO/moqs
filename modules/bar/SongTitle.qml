import QtQuick
import Quickshell.Services.Mpris
import qs.config
import qs.services

// What's playing, for a few seconds when a song starts (longer while the pointer is on it); a
// click pauses it, another goes on.
Item {
    id: root

    // The shell's own player, or any other (not playerctld, which mirrors one, nor our own mpv).
    readonly property var player: Player.playing ? null : Mpris.players.values.find(p => p.isPlaying && !p.dbusName.endsWith(".playerctld") && !p.dbusName.startsWith("org.mpris.MediaPlayer2.mpv.Navidrome.")) ?? null
    readonly property string song: {
        const own = Player.playing;
        const title = own ? Player.current?.title : player?.trackTitle;
        const artist = own ? Player.current?.artist : player?.trackArtist;
        return title ? [title, artist].filter(x => x).join(" · ") : "";
    }
    // The song shown, and what plays it (null: the shell's own player).
    property string label
    property var source: null
    readonly property bool playing: source ? source.isPlaying : Player.playing
    property bool shown

    onSongChanged: if (song)
        settle.restart()

    implicitWidth: row.implicitWidth
    implicitHeight: row.implicitHeight
    opacity: shown ? 1 : 0
    visible: opacity > 0

    Behavior on opacity {
        NumberAnimation {
            duration: Config.motion.panel
        }
    }

    // Players change title and artist one after the other; what played when the shell started
    // isn't news, nor is going on with the same song.
    Timer {
        id: settle

        interval: 400
        onTriggered: {
            if (!root.song || root.song === root.label)
                return;
            root.label = root.song;
            root.source = root.player;
            if (starting.running)
                return;
            root.shown = true;
            hide.restart();
        }
    }

    Timer {
        id: starting

        running: true
        interval: 3000
    }

    Timer {
        id: hide

        interval: Config.bar.songTime
        onTriggered: {
            if (area.containsMouse)
                restart();
            else
                root.shown = false;
        }
    }

    Row {
        id: row

        spacing: 6

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: area.containsMouse ? (root.playing ? "\u{F03E4}" : "\u{F040A}") : "\u{F075A}"
            color: area.containsMouse ? Config.colours.text : Config.colours.subtext
            font.family: Config.font.family
            font.pointSize: Config.font.size
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Config.bar.songWidth)
            textFormat: Text.PlainText
            text: root.label
            elide: Text.ElideRight
            color: area.containsMouse ? Config.colours.text : Config.colours.subtext
            font.family: Config.font.family
            font.pointSize: Config.font.small
        }
    }

    MouseArea {
        id: area

        anchors.fill: parent
        anchors.margins: -6
        enabled: root.shown
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (!root.source)
                Player.toggle();
            else if (root.source.canTogglePlaying)
                root.source.togglePlaying();
            hide.restart();
        }
    }
}
