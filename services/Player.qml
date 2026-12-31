pragma Singleton

import QtQuick
import Quickshell

// What plays, on one of Music Assistant's players: this device (scripts/music.py plays what the
// server sends) or any other, picked with pick(). The server keeps each player's queue; this
// follows it. Over MPRIS the song shows as "Music Assistant" wherever it plays, so playerctl
// and media keys control it.
Singleton {
    id: root

    // As the server reports them, by ID.
    property var players: ({})
    property var queues: ({})

    // The player picked, or "" for this device.
    property string picked
    readonly property string activeId: picked && players[picked]?.available ? picked : Music.localPlayer
    readonly property var active: players[activeId] ?? null
    readonly property bool local: activeId === Music.localPlayer

    // Players to pick from: [{ id, name, local, playing, song }], this device first.
    readonly property var devices: Object.values(players).filter(p => p.player_id === Music.localPlayer || (p.available && p.enabled !== false && !p.hide_in_ui && !p.needs_setup && !p.synced_to && ["player", "group", "stereo_pair", "multi_channel"].includes(p.type))).map(p => {
        const q = queueOf(p);
        return { id: p.player_id, name: p.player_id === Music.localPlayer ? "This device" : p.name, local: p.player_id === Music.localPlayer, playing: p.playback_state === "playing", song: q?.current_item?.name ?? p.current_media?.title ?? "" };
    }).sort((a, b) => b.local - a.local || a.name.localeCompare(b.name))

    readonly property var queue: active ? queueOf(active) : null
    // The song: { uris, title, artist, album, image, art, duration }, or null.
    readonly property var current: {
        const now = queue?.current_item;
        if (now?.media_item) {
            const it = Music.item(now.media_item, "track");
            return { uris: [it.uri, ...it.copies.map(c => `${c.source}://track/${c.id}`)], title: it.title, artist: it.artist, album: it.album, image: now.image ?? it.image, art: "", duration: now.duration || it.duration };
        }
        // Something else on that player, say a radio or an app casting to it.
        const media = active?.current_media;
        if (media?.title && active.playback_state !== "idle")
            return { uris: [], title: media.title, artist: media.artist ?? "", album: media.album ?? "", image: null, art: media.image_url ?? "", duration: media.duration ?? 0 };
        return null;
    }

    readonly property bool playing: current !== null && active?.playback_state === "playing"
    readonly property bool paused: !playing
    readonly property real duration: current?.duration ?? 0
    property real position: 0

    // Whether others play along; only then does the server keep the group's volume up to date.
    readonly property bool grouped: typeof active?.group_volume === "number" && (active.group_members ?? []).length > 1
    // Volume of the active player, 0 to 1, or -1 if it has none.
    readonly property real volume: {
        const v = grouped ? active.group_volume : active?.volume_level;
        return pendingVolume >= 0 ? pendingVolume : typeof v === "number" ? v / 100 : -1;
    }
    readonly property bool muted: active?.volume_muted ?? false
    property real pendingVolume: -1

    // Its own queue, or that of the group it plays in.
    function queueOf(player: var): var {
        const id = [player.active_source, player.active_group, player.synced_to].find(x => x && queues[x]);
        return queues[id ?? player.player_id] ?? null;
    }

    function coverUrl(size: int): string {
        return current ? current.art || Music.coverUrl(current.image, size) : "";
    }

    function isCurrent(song: var): bool {
        return !!current && (current.uris.includes(song.uri) || song.copies.some(c => current.uris.includes(`${c.source}://track/${c.id}`)));
    }

    // failed gets the message instead of the panel showing it.
    function command(name: string, args: var, failed: var): void {
        Music.requestError = "";
        if (activeId)
            Music.api(name, args, null, failed);
        else
            Music.requestError = Music.localError ? `This device can't play: ${Music.localError}` : "This device isn't ready to play yet";
    }

    // Plays songs from `start` on; `from`: the album they're all from, if so.
    function play(songs: var, start: int, from: var): void {
        const rest = songs.slice(start);
        if (!rest.length)
            return;
        // The whole of one source's album goes as that album, which the server looks up in
        // one go instead of song by song.
        const source = from ? Music.copy(from)?.source : "";
        const inSource = source && songs.every(s => Music.copy(s)?.source === source);
        const play = (args, failed) => command("player_queues/play_media", Object.assign({ queue_id: activeId, option: "replace" }, args), failed);
        const single = () => play({ media: rest.map(s => Music.playUri(s)) }, undefined);
        if (!inSource)
            single();
        else if (start === 0)
            play({ media: Music.playUri(from) }, single);
        else
            // The server finds the song by the ID it listed it with.
            play({ media: Music.playUri(from), start_item: rest[0].uri }, single);
    }

    // Plays whole albums one after the other.
    function playAlbums(albums: var): void {
        if (albums.length)
            command("player_queues/play_media", { queue_id: activeId, option: "replace", media: albums.map(a => Music.playUri(a)) });
    }

    function toggle(): void {
        if (playing)
            command("players/cmd/pause", { player_id: activeId });
        else if (current)
            resume();
    }

    function resume(): void {
        if (queue?.current_item)
            command("player_queues/resume", { queue_id: queue.queue_id });
        else
            command("players/cmd/play", { player_id: activeId });
    }

    function next(): void {
        command("players/cmd/next", { player_id: activeId });
    }

    // Restarts the song unless it has only just begun.
    function previous(): void {
        if (position > 3)
            seek(0);
        else
            command("players/cmd/previous", { player_id: activeId });
    }

    function seek(seconds: real): void {
        command("players/cmd/seek", { player_id: activeId, position: Math.max(0, Math.round(seconds)) });
    }

    function setVolume(value: real): void {
        pendingVolume = value;
        volumeDelay.restart();
    }

    function toggleMute(): void {
        command("players/cmd/volume_mute", { player_id: activeId, muted: !muted });
    }

    // Goes on with another player. What plays here moves there, unless something already
    // plays there: then that's what it controls from now on, and this one is left alone.
    function pick(id: string): void {
        if (id === activeId)
            return;
        const from = queue;
        const moves = playing && !!from?.current_item && players[id]?.playback_state !== "playing";
        const go = () => picked = id === Music.localPlayer ? "" : id;
        if (moves)
            Music.api("player_queues/transfer", { source_queue_id: from.queue_id, target_queue_id: id, auto_play: true }, go, undefined);
        else
            go();
    }

    // --- Following the server

    function byId(list: var, key: string): var {
        const out = {};
        for (const x of list ?? [])
            out[x[key]] = x;
        return out;
    }

    function load(): void {
        Music.api("players/all", {}, list => players = byId(list, "player_id"), undefined);
        Music.api("player_queues/all", {}, list => queues = byId(list, "queue_id"), undefined);
    }

    // The server says where a song was at which time; the rest is the clock.
    function updatePosition(): void {
        let at = 0;
        const now = Date.now() / 1000 + Music.clock;
        const from = queue?.current_item ? queue : active?.current_media;
        if (from) {
            at = from.elapsed_time ?? 0;
            if (playing && from.elapsed_time_last_updated)
                at += Math.max(0, now - from.elapsed_time_last_updated);
        }
        position = duration > 0 ? Math.min(at, duration) : at;
    }

    onQueueChanged: updatePosition()
    onPlayingChanged: updatePosition()
    onActiveIdChanged: pendingVolume = -1

    Timer {
        running: root.playing
        repeat: true
        interval: 500
        onTriggered: root.updatePosition()
    }

    // Dragging the slider sends a few steps, not every pixel.
    Timer {
        id: volumeDelay

        interval: 120
        onTriggered: {
            const value = root.pendingVolume;
            root.command(root.grouped ? "players/cmd/group_volume" : "players/cmd/volume_set", { player_id: root.activeId, volume_level: Math.round(value * 100) });
            settle.restart();
        }
    }

    // By then the server has said what the volume is.
    Timer {
        id: settle

        interval: 1500
        onTriggered: if (!volumeDelay.running)
            root.pendingVolume = -1
    }

    Connections {
        target: Music

        function onConnectedChanged(): void {
            if (Music.connected) {
                root.load();
            } else {
                root.players = {};
                root.queues = {};
            }
        }

        function onLocalPlayerChanged(): void {
            if (Music.localPlayer)
                root.load();
        }

        function onServerEvent(name: string, object: string, data: var): void {
            switch (name) {
            case "player_added":
            case "player_updated":
                if (data?.player_id)
                    root.players = Object.assign({}, root.players, { [data.player_id]: data });
                break;
            case "player_removed": {
                const rest = Object.assign({}, root.players);
                delete rest[object];
                root.players = rest;
                break;
            }
            case "queue_added":
            case "queue_updated":
                if (data?.queue_id)
                    root.queues = Object.assign({}, root.queues, { [data.queue_id]: data });
                break;
            case "queue_time_updated":
                if (root.queues[object] && typeof data === "number")
                    root.queues = Object.assign({}, root.queues, { [object]: Object.assign({}, root.queues[object], { elapsed_time: data, elapsed_time_last_updated: Date.now() / 1000 + Music.clock }) });
                break;
            }
        }

        function onMedia(action: string, value: real): void {
            switch (action) {
            case "toggle":
                root.toggle();
                break;
            case "play":
                if (!root.playing)
                    root.toggle();
                break;
            case "pause":
            case "stop":
                if (root.playing)
                    root.toggle();
                break;
            case "next":
                root.next();
                break;
            case "previous":
                root.previous();
                break;
            case "seek":
                root.seek(value);
                break;
            }
        }
    }

    // --- MPRIS

    readonly property string mprisSong: current ? JSON.stringify([current.title, current.artist, current.album, coverUrl(512), duration, playing]) : ""
    // Where MPRIS thinks the song is: { position, at }.
    property var mprisAt: null

    function tellMpris(): void {
        mprisAt = { position, at: Date.now() / 1000 };
        Music.tell({ cmd: "mpris", song: current ? { title: current.title, artist: current.artist, album: current.album, art: coverUrl(512), length: duration, position, playing } : null });
    }

    onMprisSongChanged: Qt.callLater(tellMpris)
    // A jump, not just time passing.
    onPositionChanged: if (current && mprisAt && Math.abs(position - mprisAt.position - (playing ? Date.now() / 1000 - mprisAt.at : 0)) > 2)
        Qt.callLater(tellMpris)
}
