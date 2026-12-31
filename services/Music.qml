pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Music Assistant: its sources (Navidrome, Tidal, Spotify, …), searching and browsing them.
// What plays where is Player's. Settings come from music.json next to shell.qml:
//   { "url": "https://mass.example.com", "token": "…" }
// or, instead of "token", "tokenCommand": "pass show mass"; the token is made in Music
// Assistant's own settings. "name" is this device's name there, the host name without it.
//
// scripts/music.py holds the connection, and is this device's player. It needs its Python
// libraries in music-python/ next to shell.qml: the Home Manager module links them there; in a
// checkout run `nix build .#music-python -o music-python`.
Singleton {
    id: root

    readonly property string url: {
        const u = settings.url.replace(/\/+$/, "");
        return !u || u.includes("://") ? u : `https://${u}`;
    }
    readonly property string token: settings.token || commandToken
    readonly property bool configured: url !== "" && token !== ""
    property string commandToken
    // Why the token command failed (say, the secret isn't readable by this user), or "".
    property bool secretFailed
    property string secretMessage
    readonly property string secretError: secretFailed ? `Can't read the Music Assistant token${secretMessage ? ": " + secretMessage : ""}` : ""

    property bool connected
    // This device's player on the server, or "" while it isn't there, and why.
    property string localPlayer
    property string localError
    // The server's clock minus ours, in seconds.
    property real clock: 0

    // Why there's no connection, or what the last request failed with.
    property string connectionError
    property string requestError
    readonly property string error: connectionError || requestError

    // Something changed on the server: players, queues.
    signal serverEvent(name: string, object: string, data: var)
    // A media key.
    signal media(action: string, value: real)

    // Where music comes from: [{ id, name, local }], your own first, then Tidal, Spotify and
    // the others. That's also the order of everything listed, and of the copies of a song: one
    // that's on several plays from the first.
    property var sources: []
    // The source shown, or "" for all.
    property string filter
    readonly property var shownSources: filter ? sources.filter(s => s.id === filter) : sources

    // Browsing state. Songs, albums and artists are as normalised by item().
    property var albums: [] // [{ source, albums }]
    property string albumOrder: "newest"
    property var album: null // an album with its songs
    property var artist: null // an artist with { groups: [{ source, albums }], songs }
    property var results: null // { artists, albums, songs }
    property int loadingCount: 0
    readonly property bool loading: loadingCount > 0 || (!connected && !connectionError)

    // --- Requests

    property int lastCall: 0
    property var calls: ({})

    // Runs an API command; done gets its result, failed (or requestError) the message.
    function api(command: string, args: var, done: var, failed: var): void {
        const id = ++lastCall;
        calls[id] = { done, failed };
        loadingCount++;
        tell({ cmd: "call", id, command, args });
    }

    function tell(message: var): void {
        if (helper.running)
            helper.write(JSON.stringify(message) + "\n");
        else if (message.cmd === "call")
            finish(message.id, null, "Not connected to Music Assistant");
    }

    function finish(id: int, result: var, message: string): void {
        const call = calls[id];
        if (!call)
            return;
        delete calls[id];
        loadingCount--;
        if (message) {
            if (call.failed)
                call.failed(message);
            else
                requestError = message;
            return;
        }
        call.done?.(result);
    }

    // --- Sources

    // Your own music first, then these, then whatever else.
    readonly property var order: ["opensubsonic", "", "tidal", "spotify"]

    function rank(provider: var): int {
        const own = order.indexOf(provider.domain);
        return own >= 0 ? own : provider.is_streaming_provider === false ? 1 : order.length;
    }

    function loadSources(): void {
        api("providers", { provider_type: "music" }, list => {
            const has = (p, f) => (p.supported_features ?? []).includes(f);
            // Radio stations, podcasts and Music Assistant's own playlists aren't sources of albums.
            const usable = (list ?? []).filter(p => p.available && p.domain !== "builtin" && ["library_albums", "library_artists", "artist_albums"].some(f => has(p, f)));
            // Names like "Filesystem (local disk) [music]": the part in brackets only matters
            // when there are two.
            const short = p => p.domain === "opensubsonic" && /subsonic/i.test(p.name) ? "Navidrome" : p.name.replace(/ *\[.*\]$/, "");
            const twice = p => usable.filter(o => short(o) === short(p)).length > 1;
            const detail = p => p.name.match(/\[(.*)\]$/)?.[1] ?? p.name;
            const found = usable.map(p => ({ id: p.instance_id, name: twice(p) ? detail(p) : short(p), local: p.is_streaming_provider === false, rank: rank(p) }));
            found.sort((a, b) => a.rank - b.rank || a.name.localeCompare(b.name));
            if (JSON.stringify(found) === JSON.stringify(sources))
                return;
            sources = found;
            if (filter && !found.some(s => s.id === filter))
                filter = "";
            reload();
        });
    }

    // Shows only one source ("": all), in whatever is open.
    function setFilter(id: string): void {
        if (filter === id)
            return;
        filter = id;
        reload();
    }

    function reload(): void {
        loadAlbums(albumOrder);
        if (artist)
            openArtist(artist);
        if (lastSearch)
            search(lastSearch);
    }

    // --- Items

    // The copies of a server item, the one to play first: [{ source, id }].
    function copies(data: var): var {
        const at = id => sources.findIndex(s => s.id === id);
        return (data.provider_mappings ?? []).filter(m => m.available !== false && at(m.provider_instance) >= 0).map(m => ({ source: m.provider_instance, id: m.item_id })).sort((a, b) => at(a.source) - at(b.source));
    }

    function image(data: var): var {
        const thumb = d => d?.image ?? (d?.metadata?.images ?? []).find(i => i.type === "thumb") ?? null;
        return thumb(data?.album) ?? thumb(data);
    }

    // What the panel shows of a server item. type is "track", "album" or "artist".
    function item(data: var, type: string): var {
        const all = copies(data);
        return {
            type,
            // Its own ID, in the library or else at its source.
            provider: data.provider,
            itemId: data.item_id,
            uri: data.uri || `${data.provider}://${type}/${data.item_id}`,
            copies: all,
            name: data.name + (data.version ? ` (${data.version})` : ""),
            title: data.name + (data.version ? ` (${data.version})` : ""),
            artist: (data.artists ?? []).map(a => a.name).join(", "),
            album: data.album?.name ?? "",
            image: image(data),
            year: data.year || 0,
            track: data.track_number || 0,
            duration: data.duration || 0
        };
    }

    // The copy of an item to use: the filter's, or else the first.
    function copy(it: var): var {
        return it.copies.find(c => c.source === filter) ?? it.copies[0] ?? null;
    }

    // Played by this, an item comes from that copy, not from whichever sounds best.
    function playUri(it: var): string {
        const c = copy(it);
        return c ? `${c.source}://${it.type}/${c.id}` : it.uri;
    }

    // Where an item comes from, as a word: only for others' music, while all sources show.
    function origin(it: var): string {
        const source = filter ? null : sources.find(s => s.id === copy(it)?.source);
        return source && !source.local ? source.name : "";
    }

    // Sizes the server makes: 80, 160, 256, 512, 1024.
    function coverUrl(image: var, size: int): string {
        if (!image)
            return "";
        if (image.proxy_id)
            return `${url}/imageproxy/${image.proxy_id}?size=${size}`;
        return image.remotely_accessible ? image.path : "";
    }

    function fold(s: string): string {
        return s.toLowerCase().normalize("NFKD").replace(/[\u0300-\u036f]/g, "").replace(/[^\p{L}\p{N}]+/gu, " ").trim();
    }

    // Without what an earlier source already has.
    function distinct(list: var): var {
        const seen = new Set();
        return list.filter(it => {
            const key = fold(it.name) + "|" + fold(it.artist) + "|" + (it.type === "track" ? fold(it.album) : "");
            return !seen.has(key) && seen.add(key);
        });
    }

    // Asks every shown source at once and hands over what came so far each time one answers,
    // in the sources' order: update([{ source, value }]). ask(source, done, failed).
    function eachSource(list: var, ask: var, update: var): void {
        const got = list.map(() => undefined);
        requestError = "";
        if (!list.length)
            update([]);
        list.forEach((source, i) => {
            const show = () => update(list.map((s, j) => ({ source: s, value: got[j] })).filter(g => g.value !== undefined));
            ask(source, value => {
                got[i] = value;
                show();
            }, message => {
                // One source down leaves the others usable, so say which.
                requestError = `${source.name}: ${message}`;
                show();
            });
        });
    }

    // --- Browsing

    property int albumSeq: 0

    // order: newest, random or frequent
    function loadAlbums(order: string): void {
        albumOrder = order;
        const seq = ++albumSeq;
        const sort = ({ newest: { sort_field: "timestamp_added", sort_direction: "desc" }, random: { sort_field: "random" }, frequent: { sort_field: "play_count", sort_direction: "desc", played_only: true } })[order];
        eachSource(shownSources, (source, done, failed) => {
            api("music/albums/library_items", Object.assign({ provider: source.id, limit: 60 }, sort), list => done((list ?? []).map(a => item(a, "album"))), failed);
        }, groups => {
            if (seq === albumSeq)
                albums = distinctGroups(groups);
        });
    }

    // [{ source, albums }] with each album only under its first source, without empty ones.
    function distinctGroups(groups: var): var {
        const kept = new Set(distinct([].concat(...groups.map(g => g.value))));
        return groups.map(g => ({ source: g.source, albums: g.value.filter(a => kept.has(a)) })).filter(g => g.albums.length);
    }

    property int openSeq: 0

    function openAlbum(it: var): void {
        const seq = ++openSeq;
        // Without a filter the library's own list, which has the songs of every copy.
        const c = filter ? copy(it) : null;
        requestError = "";
        api("music/albums/album_tracks", { item_id: c?.id ?? it.itemId, provider_instance_id_or_domain: c?.source ?? it.provider }, list => {
            if (seq === openSeq)
                album = Object.assign({}, it, { songs: distinct((list ?? []).map(s => Object.assign(item(s, "track"), { album: it.name, image: image(s) ?? it.image }))) });
        });
    }

    // An artist's albums or songs at one source: command is "artist_albums" or "artist_tracks".
    // The library knows all of your own music, and other services list more than was added
    // from them; whichever has nothing leaves it to the other.
    function ofArtist(it: var, source: var, command: string, args: var, done: var, failed: var): void {
        const there = Object.assign({ item_id: it.copies.find(c => c.source === source.id).id, provider_instance_id_or_domain: source.id }, args);
        const ways = [there];
        if (it.provider === "library")
            ways.splice(source.local ? 0 : 1, 0, Object.assign({ item_id: it.itemId, provider_instance_id_or_domain: "library", provider_filter: source.id }, args));
        const ask = i => api(`music/artists/${command}`, ways[i], list => {
            if (!list?.length && i + 1 < ways.length)
                ask(i + 1);
            else
                done(list ?? []);
        }, failed);
        ask(0);
    }

    function openArtist(it: var): void {
        const seq = ++openSeq;
        const places = shownSources.filter(s => it.copies.some(c => c.source === s.id));
        const show = change => {
            if (seq === openSeq)
                artist = Object.assign({ groups: [], songs: [] }, it, change);
        };
        show({ groups: [], songs: [] });
        eachSource(places, (source, done, failed) => {
            ofArtist(it, source, "artist_albums", {}, list => done(list.map(a => item(a, "album")).sort((a, b) => b.year - a.year)), failed);
        }, groups => {
            const found = distinctGroups(groups);
            if (found.length || groups.length < places.length) {
                show({ groups: found });
                return;
            }
            // Artists who only appear on other people's albums have none of their own; list
            // their songs instead.
            eachSource(places, (source, done, failed) => {
                ofArtist(it, source, "artist_tracks", { limit: 200 }, list => done(list.map(s => item(s, "track"))), failed);
            }, tracks => show({ songs: distinct([].concat(...tracks.map(t => t.value))) }));
        });
    }

    // Leaves the open album, or with it the artist.
    function close(both: bool): void {
        openSeq++;
        album = null;
        if (both)
            artist = null;
    }

    property int searchSeq: 0
    property string lastSearch

    function search(text: string): void {
        // Answers to older searches are dropped, including ones still under way when the
        // search is cleared.
        const seq = ++searchSeq;
        lastSearch = text.trim();
        if (!lastSearch) {
            results = null;
            return;
        }
        eachSource(shownSources, (source, done, failed) => {
            api("music/search", { search_query: lastSearch, media_types: ["artist", "album", "track"], limit: 20, providers: [source.id] }, done, failed);
        }, groups => {
            if (seq !== searchSeq)
                return;
            const all = (key, type, most) => distinct([].concat(...groups.map(g => (g.value?.[key] ?? []).slice(0, most).map(d => item(d, type)))));
            results = { artists: all("artists", "artist", 5), albums: all("albums", "album", 10), songs: all("tracks", "track", 20) };
        });
    }

    // --- Connection

    onConnectedChanged: if (connected)
        loadSources()
    onServerEvent: name => {
        if (name === "providers_updated")
            loadSources();
        else if (name === "music_sync_completed" && !album && !artist)
            loadAlbums(albumOrder);
    }

    function drop(message: string): void {
        connected = false;
        localPlayer = "";
        connectionError = message;
        for (const id of Object.keys(calls))
            finish(Number(id), null, "Not connected to Music Assistant");
    }

    Process {
        id: helper

        // A new address or token needs a new login.
        readonly property string login: root.configured ? JSON.stringify({ cmd: "login", url: root.url, token: root.token, name: settings.name }) : ""
        property string lastError
        // Being stopped for new settings, so it's no failure.
        property bool stopping

        command: [Quickshell.shellPath("music-python/bin/python3"), Quickshell.shellPath("scripts/music.py"), `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/moqs/music`]
        stdinEnabled: true

        onLoginChanged: {
            stopping = running;
            running = false;
            if (login && !stopping)
                restart.restart();
        }

        onStarted: write(login + "\n")

        onExited: {
            root.drop(stopping ? "" : lastError || "The music player stopped");
            stopping = false;
            if (login)
                restart.restart();
        }

        stdout: SplitParser {
            onRead: line => {
                let m;
                try {
                    m = JSON.parse(line);
                } catch (e) {
                    return;
                }
                switch (m.event) {
                case "connected":
                    root.clock = m.clock;
                    root.connectionError = "";
                    root.connected = true;
                    break;
                case "disconnected":
                    root.drop(m.message);
                    break;
                case "local":
                    root.localPlayer = m.id;
                    root.localError = "";
                    break;
                case "local-error":
                    root.localPlayer = "";
                    root.localError = m.message;
                    break;
                case "result":
                    root.finish(m.id, m.result ?? null, m.error ?? "");
                    break;
                case "server":
                    root.serverEvent(m.name, m.object ?? "", m.data ?? null);
                    break;
                case "media":
                    root.media(m.action, m.value ?? 0);
                    break;
                }
            }
        }

        stderr: SplitParser {
            onRead: line => {
                if (line.trim())
                    helper.lastError = line.trim();
                console.warn("music:", line);
            }
        }
    }

    Timer {
        id: restart

        // Long enough not to spin when it can't start at all.
        interval: root.connectionError ? 10000 : 100
        onTriggered: {
            helper.lastError = "";
            helper.running = helper.login !== "";
            if (helper.login && !helper.running)
                root.connectionError = "Can't start the music player: music-python is missing next to shell.qml";
        }
    }

    FileView {
        path: Quickshell.shellPath("music.json")
        watchChanges: true
        printErrors: false
        onFileChanged: reload()

        JsonAdapter {
            id: settings

            property string url
            property string token
            property string tokenCommand
            property string name

            // Set the command here: a binding on it would update only after this handler runs.
            onTokenCommandChanged: {
                if (!tokenCommand)
                    return;
                tokenProc.command = ["sh", "-c", tokenCommand];
                tokenProc.running = true;
            }
        }
    }

    Process {
        id: tokenProc

        stdout: StdioCollector {
            onStreamFinished: root.commandToken = text.split("\n")[0].trim()
        }

        stderr: StdioCollector {
            onStreamFinished: root.secretMessage = text.trim().split("\n")[0].replace(/^(cat|sh): /, "")
        }

        onStarted: root.secretFailed = false
        onExited: code => root.secretFailed = code !== 0
    }
}
