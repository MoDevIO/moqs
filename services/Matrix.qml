pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Matrix through a local gomuks-web backend, which does sync and end-to-end encryption.
// Settings come from matrix.json next to shell.qml (the gomuks web login, not the Matrix one):
//   { "url": "http://localhost:29325", "username": "me", "password": "…" }
// or, instead of "password", "passwordCommand": "pass show gomuks".
// Rooms renamed in the panel keep their new names only here, in
// $XDG_STATE_HOME/moqs/matrix-names.json ({ "!room:server": "Name" }).
Singleton {
    id: root

    // A bare "host:port" gets http://, which curl assumes but XMLHttpRequest needs spelled out.
    readonly property string url: {
        const u = (settings.url || urlSecret.value || "http://localhost:29325").replace(/\/+$/, "");
        return u.includes("://") ? u : `http://${u}`;
    }
    readonly property string password: settings.password || commandPassword
    readonly property string username: settings.username || usernameSecret.value
    readonly property bool configured: username !== "" && password !== ""
    property string commandPassword
    // Why the gomuks password command failed (say, the secret isn't readable by this user), or "".
    property bool secretFailed
    property string secretMessage
    readonly property string secretError: (secretFailed ? `Can't read the gomuks password${secretMessage ? ": " + secretMessage : ""}` : "") || urlSecret.failure || usernameSecret.failure

    // connecting, syncing, ready, error
    property string status: "connecting"
    property string error
    property bool loggedIn: true
    property string userId

    // Plain JS data, mutated in place; `version` bumps tell bindings to re-read it.
    property var rooms: ({}) // room_id -> { meta, timeline: [event rowid] }
    property var events: ({}) // rowid -> event
    property var rowids: ({}) // event_id -> rowid
    property var names: ({}) // room_id -> { user_id -> display name }
    property var avatars: ({}) // room_id -> { user_id -> mxc:// avatar }
    // Lets plain image URLs past gomuks's auth; renewed by the backend every 30 minutes.
    property string imageToken
    property int version: 0

    readonly property var roomList: {
        version;
        return Object.values(rooms).filter(r => r.meta).sort((a, b) => (b.meta.sorting_timestamp ?? 0) - (a.meta.sorting_timestamp ?? 0)).slice(0, 80);
    }

    // Rooms renamed here: room_id -> name. Only local; the room keeps its name on the server.
    property var localNames: ({})

    readonly property string namesPath: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/moqs/matrix-names.json`

    // Sets the name this room shows here; an empty one goes back to the room's own.
    function rename(roomId: string, name: string): void {
        const n = Object.assign({}, localNames);
        if (name.trim())
            n[roomId] = name.trim();
        else
            delete n[roomId];
        localNames = n;
        namesFile.setText(JSON.stringify(n, null, 2) + "\n");
    }

    // The room's name from the server, ignoring a local one.
    function serverName(room: var): string {
        return room?.meta?.name || room?.meta?.canonical_alias || room?.meta?.room_id || "";
    }

    // The network a bridged room comes from, "discord", "signal", "telegram" or "whatsapp",
    // going by its members' IDs (@discord_…, @signalbot, …); "" for plain Matrix rooms.
    function bridge(room: var): string {
        const meta = room?.meta;
        if (!meta)
            return "";
        const ids = [...(meta.lazy_load_summary?.["m.heroes"] ?? []), meta.dm_user_id ?? "", ...Object.keys(names[meta.room_id] ?? {})];
        return bridgeOf(ids);
    }

    function bridgeOf(ids: var): string {
        for (const id of ids) {
            const m = String(id).match(/^@(discord|signal|telegram|whatsapp)(?:_|bot:)/);
            if (m && id !== userId)
                return m[1];
        }
        return "";
    }

    function roomName(room: var): string {
        if (localNames[room?.meta?.room_id ?? ""])
            return localNames[room.meta.room_id];
        return room?.meta?.name || room?.meta?.canonical_alias || room?.meta?.room_id || "";
    }

    // An mxc:// URI through gomuks. This asks for the original image: gomuks's avatar
    // thumbnails are WebP, which this Qt can't decode without qtimageformats.
    // Encrypted media needs the flag; gomuks has the keys from the event.
    function mediaUrl(mxc: string, encrypted: bool): string {
        const m = (mxc ?? "").match(/^mxc:\/\/([^/]+)\/(.+)$/);
        if (!m || !imageToken)
            return "";
        return `${url}/_gomuks/media/${m[1]}/${m[2]}?${encrypted ? "encrypted=true&" : ""}image_auth=${encodeURIComponent(imageToken)}`;
    }

    // { thumb, full, mime, w, h } for images and stickers, else null.
    function image(evt: var): var {
        if (!evt || evt.redacted_by)
            return null;
        const type = evt.decrypted_type || evt.type;
        const c = evt.decrypted ?? evt.content ?? {};
        const mime = c.info?.mimetype ?? "";
        if (type !== "m.sticker" && !(type === "m.room.message" && c.msgtype === "m.image"))
            return null;
        const full = mediaUrl(c.file?.url ?? c.url, !!c.file);
        const thumbFile = c.info?.thumbnail_file;
        const thumbUrl = c.info?.thumbnail_url;
        return {
            full,
            // As the sender says; only a plain image type is passed on.
            mime: /^image\/[\w.+-]+$/.test(mime) ? mime : "image/png",
            thumb: thumbFile ? mediaUrl(thumbFile.url, true) : thumbUrl ? mediaUrl(thumbUrl, false) : full,
            w: c.info?.w ?? 0,
            h: c.info?.h ?? 0
        };
    }

    // An image's caption: its body, when that isn't just the file name.
    function caption(evt: var): string {
        const c = evt.decrypted ?? evt.content ?? {};
        return c.filename && c.body && c.body !== c.filename ? c.body : "";
    }

    // Adds the reaction, or takes it back if it's already ours.
    function react(roomId: string, evt: var, key: string): void {
        const own = evt.own_reactions?.[key] ?? [];
        if (own.length > 0) {
            for (const id of own)
                if (!id.startsWith("~"))
                    exec("redact_event", { room_id: roomId, event_id: id }, null);
        } else {
            exec("send_event", {
                room_id: roomId,
                type: "m.reaction",
                content: { "m.relates_to": { rel_type: "m.annotation", event_id: evt.event_id, key } }
            }, null);
        }
    }

    // The event with this ID, if it's been loaded.
    function eventById(id: string): var {
        return events[rowids[id]] ?? null;
    }

    // An event's m.relates_to; encrypted ones keep it outside the encrypted part.
    function relation(evt: var): var {
        return evt?.decrypted?.["m.relates_to"] ?? evt?.content?.["m.relates_to"] ?? null;
    }

    // The ID of the message this one replies to, or "". A thread's messages name the one
    // before as a fallback for clients without threads; those aren't replies.
    function replyId(evt: var): string {
        const rel = relation(evt);
        return !evt?.redacted_by && !rel?.is_falling_back && rel?.["m.in_reply_to"]?.event_id || "";
    }

    // Fetches a message that's quoted but too far back to be loaded; asked for once.
    property var asked: ({})

    function loadEvent(roomId: string, id: string): void {
        if (asked[id] || eventById(id))
            return;
        asked[id] = true;
        exec("get_event", { room_id: roomId, event_id: id }, evt => {
            if (!evt?.rowid)
                return;
            addEvent(evt);
            version++;
        }, () => delete asked[id]);
    }

    // Sent, and not deleted since: can be replied to and reacted to.
    function actionable(evt: var): bool {
        return !!evt?.event_id && !evt.event_id.startsWith("~") && !evt.redacted_by;
    }

    function canDelete(evt: var): bool {
        return actionable(evt) && evt.sender === userId;
    }

    // Only plain text messages; an image's caption isn't.
    function canEdit(evt: var): bool {
        return canDelete(evt) && (evt.decrypted_type || evt.type) === "m.room.message" && content(evt).msgtype === "m.text";
    }

    // What to put in the field to edit a message: its Markdown as typed, if gomuks has it.
    function editSource(evt: var): string {
        return (events[evt.last_edit_rowid] ?? evt).local_content?.edit_source || text(evt);
    }

    // Tries again to send a message that failed.
    function resend(evt: var): void {
        exec("resend_event", { transaction_id: evt.transaction_id }, res => {
            if (res?.rowid)
                addEvent(res);
            version++;
        });
    }

    function remove(roomId: string, evt: var): void {
        exec("redact_event", { room_id: roomId, event_id: evt.event_id }, null);
    }

    // Copies a message's text, or its picture if it has one and no caption; or the part of the
    // text that's given. wl-copy rather than Quickshell.clipboardText: the clipboard needs a
    // focused window, which the panel often isn't.
    function copy(evt: var, part: string): void {
        const img = image(evt);
        const words = part || (img ? caption(evt) : text(evt));
        if (words)
            Quickshell.execDetached(["wl-copy", "--", words]);
        else if (img?.full)
            // Through a file, so a failed download leaves the clipboard alone.
            Quickshell.execDetached(["sh", "-c", 'f=$(mktemp) && curl -sSfg --proto =http,https -o "$f" -- "$1" && wl-copy --type "$2" < "$f"; rm -f "$f"', "sh", img.full, img.mime]);
    }

    function senderAvatar(roomId: string, userId: string): string {
        return mediaUrl(avatars[roomId]?.[userId] ?? "", false);
    }

    // Members (names, avatars) of a room; fetched from the server if gomuks doesn't have them yet.
    function loadMembers(roomId: string): void {
        const meta = rooms[roomId]?.meta;
        exec("get_room_state", { room_id: roomId, fetch_members: !meta?.has_member_list, include_members: true }, res => {
            for (const evt of res ?? [])
                addEvent(evt);
            version++;
        });
    }

    function senderName(roomId: string, userId: string): string {
        return names[roomId]?.[userId] || userId.replace(/^@/, "").split(":")[0];
    }

    // A message's content: the latest edit's, if gomuks has one.
    function content(evt: var): var {
        const edit = events[evt.last_edit_rowid];
        return (edit ? (edit.decrypted ?? edit.content)?.["m.new_content"] : null) ?? evt.decrypted ?? evt.content ?? {};
    }

    // What to show for an event, or "" for events that aren't shown.
    function text(evt: var): string {
        if (!evt)
            return "";
        const type = evt.decrypted_type || evt.type;
        // Reactions and edits belong to another message; gomuks folds them into it.
        if (evt.relation_type === "m.annotation" || evt.relation_type === "m.replace")
            return "";
        if (evt.redacted_by)
            return type === "m.room.message" || type === "m.sticker" || type === "m.room.encrypted" ? "Message deleted" : "";
        if (type === "m.room.encrypted")
            return evt.decryption_error ? "Unable to decrypt" : "Encrypted message";
        if (type === "m.sticker")
            return "Sticker";
        if (type !== "m.room.message")
            return "";
        const c = content(evt);
        switch (c.msgtype) {
        case "m.image":
            return "Image";
        case "m.video":
            return "Video";
        case "m.audio":
            return "Audio";
        case "m.file":
            return `File: ${c.body ?? ""}`;
        default:
            // Older clients start a reply with the message it answers, which is shown anyway.
            return replyId(evt) ? (c.body ?? "").replace(/^> (?:\* )?<@[^\n]*\n(?:>[^\n]*\n)*\n?/, "") : c.body ?? "";
        }
    }

    // Rooms we've been invited to: room_id -> { room_id, created_at, name, avatar, inviter,
    // inviterName, direct, bridge, busy }, from the invite's (untrusted) room state.
    property var invites: ({})
    readonly property var inviteList: {
        version;
        return Object.values(invites).sort((a, b) => b.created_at - a.created_at);
    }

    function addInvite(inv: var): void {
        const state = inv.invite_state ?? [];
        const find = (type, key) => state.find(e => e.type === type && (key === undefined || e.state_key === key));
        const mine = find("m.room.member", userId);
        const inviter = mine?.sender ?? "";
        const inviterEvt = find("m.room.member", inviter);
        const inviterName = inviterEvt?.content?.displayname || inviter.replace(/^@/, "").split(":")[0];
        invites[inv.room_id] = {
            room_id: inv.room_id,
            created_at: inv.created_at ?? 0,
            name: find("m.room.name")?.content?.name || find("m.room.canonical_alias")?.content?.alias || (mine?.content?.is_direct ? inviterName : "") || inv.room_id,
            avatar: find("m.room.avatar")?.content?.url || (mine?.content?.is_direct ? inviterEvt?.content?.avatar_url : "") || "",
            inviter,
            inviterName,
            direct: !!mine?.content?.is_direct,
            bridge: bridgeOf([inviter, ...state.filter(e => e.type === "m.room.member").map(e => e.state_key)]),
            busy: false
        };
    }

    // Accepts (joins) or declines an invite. It leaves the list once gomuks has it as a room,
    // or as left.
    function answerInvite(roomId: string, accept: bool): void {
        const inv = invites[roomId];
        if (!inv || inv.busy)
            return;
        inv.busy = true;
        version++;
        const done = () => {
            delete invites[roomId];
            version++;
        };
        const failed = () => {
            inv.busy = false;
            version++;
        };
        if (accept)
            exec("join_room", { room_id_or_alias: roomId, from_invite: true }, done, failed);
        else
            exec("leave_room", { room_id: roomId, reason: "" }, done, failed);
    }

    function exec(command: string, params: var, done: var, failed: var): void {
        const xhr = new XMLHttpRequest();
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            let res = null;
            try {
                res = JSON.parse(xhr.responseText);
            } catch (e) {}
            if (xhr.status === 200) {
                done?.(res);
            } else {
                error = res?.error ?? `${command} failed (${xhr.status})`;
                failed?.();
            }
        };
        xhr.open("POST", `${url}/_gomuks/exec/${command}`);
        xhr.setRequestHeader("Authorization", `Basic ${Qt.btoa(`${root.username}:${password}`)}`);
        xhr.setRequestHeader("Content-Type", "application/json");
        xhr.send(JSON.stringify(params));
    }

    // Message search over gomuks's local, decrypted copy, so encrypted rooms are included.
    // null while there's no query.
    property var searchResults: null
    property bool searching: false
    property bool searchFailed: false
    property int searchSeq: 0

    function searchMessages(query: string): void {
        const seq = ++searchSeq;
        const words = query.trim().split(/\s+/).filter(w => w);
        if (words.length === 0) {
            searchResults = null;
            searching = false;
            searchFailed = false;
            return;
        }
        // Quote each word so fts5 syntax characters are matched literally; the last word
        // also matches as a prefix, so results show up while typing.
        const term = words.map(w => `"${w.replace(/"/g, '""')}"`).join(" ") + "*";
        searching = true;
        searchFailed = false;
        exec("search_local", { search_term: term, limit: 40, sort_by_time: true }, res => {
            // A newer query has started since; drop this answer.
            if (seq !== searchSeq)
                return;
            searching = false;
            const found = (res?.events ?? []).filter(evt => text(evt) || image(evt));
            for (const evt of found)
                addEvent(evt);
            searchResults = found;
            // Sender names and avatars for rooms whose members we haven't seen yet.
            for (const id of new Set(found.map(evt => evt.room_id)))
                if (!names[id])
                    loadMembers(id);
        }, () => {
            if (seq !== searchSeq)
                return;
            searching = false;
            searchFailed = true;
            searchResults = [];
        });
    }

    // Rooms whose name contains the query, most recent first.
    function findRooms(query: string): var {
        const q = query.trim().toLowerCase();
        return Object.values(rooms).filter(r => r.meta && roomName(r).toLowerCase().includes(q)).sort((a, b) => (b.meta.sorting_timestamp ?? 0) - (a.meta.sorting_timestamp ?? 0));
    }

    // For the launcher's "@room message": rooms the query starts with, each with the rest as
    // the message, best first: [{ room, message }]. A room's whole name wins; otherwise the
    // first word picks rooms whose name (or a word in it) starts with it. Nothing typed: the
    // most recent rooms.
    function replyTargets(query: string): var {
        const q = query.trim();
        const recent = (a, b) => (b.room.meta.sorting_timestamp ?? 0) - (a.room.meta.sorting_timestamp ?? 0);
        const all = Object.values(rooms).filter(r => r.meta);
        if (!q)
            return all.map(room => ({ room, message: "", score: 0 })).sort(recent).slice(0, 8);
        const lower = q.toLowerCase();
        const out = [];
        for (const r of all) {
            const n = roomName(r).toLowerCase();
            if (n && (lower === n || lower.startsWith(n + " ")))
                out.push({ room: r, message: q.slice(n.length).trim(), score: 100 + n.length });
        }
        const word = lower.split(/\s+/)[0];
        const message = q.slice(word.length).trim();
        for (const r of all) {
            if (out.some(o => o.room === r))
                continue;
            const n = roomName(r).toLowerCase();
            const sc = n.startsWith(word) ? 60 : n.split(/[\s\-_.]+/).some(w => w.startsWith(word)) ? 50 : 0;
            if (sc)
                out.push({ room: r, message, score: sc });
        }
        return out.sort((a, b) => b.score - a.score || recent(a, b)).slice(0, 8);
    }

    // Sends from outside the panel (the launcher's "@"), with a notification if it fails.
    function quickSend(roomId: string, message: string): void {
        const room = rooms[roomId];
        exec("send_message", { room_id: roomId, text: message }, evt => {
            if (!evt?.rowid)
                return;
            addEvent(evt);
            ensureRoom(roomId).pending.push(evt.rowid);
            version++;
        }, () => Quickshell.execDetached(["notify-send", "-a", "Matrix", "-i", "dialog-error", "--", `Couldn't send to ${room ? roomName(room) : "the room"}`, Markup.plain(message)]));
    }

    // Message notifications. gomuks decides which messages notify (push rules); none are shown
    // for the chat that's open on screen.
    property bool panelOpen
    signal replyRequested(string roomId)

    function notifyMessage(roomId: string, evt: var): void {
        if (!evt || evt.sender === userId || (panelOpen && activeRoom === roomId))
            return;
        const room = rooms[roomId];
        const sender = senderName(roomId, evt.sender);
        const body = text(evt) || (image(evt) ? "Image" : "");
        if (!body)
            return;
        const avatar = senderAvatar(roomId, evt.sender) || mediaUrl(room?.meta?.avatar ?? "", false);
        // No fallback icon: senders without an avatar get no picture.
        const cmd = ["notify-send", "-a", "Matrix", "-A", "default=Open", "-A", "reply=Reply", "-h", `string:x-moqs-group:${roomId}`];
        if (avatar)
            cmd.push("-h", `string:image-path:${avatar}`);
        cmd.push("--", sender, Markup.plain(body));
        messagePrompt.createObject(root, { roomId, command: cmd });
    }

    // notify-send waits for a click on the notification and prints the chosen action.
    Component {
        id: messagePrompt

        Process {
            id: prompt

            required property string roomId

            running: true
            stdout: StdioCollector {
                onStreamFinished: {
                    const action = text.trim();
                    if (action === "reply" || action === "default")
                        root.replyRequested(prompt.roomId);
                }
            }
            onExited: destroy()
        }
    }

    // The open conversation mirrors gomuks: whenever something in it changes, its latest
    // messages are reloaded from gomuks and shown exactly as gomuks has them. The live stream
    // only drives the room list and tells us when to reload.
    property string activeRoom

    function openTimeline(roomId: string): void {
        activeRoom = roomId;
        if (roomId)
            fetchLatest(roomId);
    }

    // Messages just sent show as pending until gomuks's timeline has them. With replyTo (an
    // event) it's a reply to that, with editing it replaces that one's text. failed() is called
    // if gomuks didn't take it.
    function send(roomId: string, message: string, replyTo: var, editing: var, failed: var): void {
        if (!roomId || !message.trim())
            return;
        const params = { room_id: roomId, text: message };
        if (editing) {
            params.relates_to = { rel_type: "m.replace", event_id: editing.event_id };
        } else if (replyTo) {
            params.relates_to = { "m.in_reply_to": { event_id: replyTo.event_id } };
            // A reply to a message in a thread stays in it.
            const rel = relation(replyTo);
            if (rel?.rel_type === "m.thread")
                Object.assign(params.relates_to, { rel_type: "m.thread", event_id: rel.event_id, is_falling_back: false });
            if (replyTo.sender !== userId)
                params.mentions = { user_ids: [replyTo.sender], room: false };
        }
        exec("send_message", params, evt => {
            if (!evt?.rowid)
                return;
            addEvent(evt);
            // An edit shows in the message it changes, once gomuks has sent it.
            if (editing)
                return;
            ensureRoom(roomId).pending.push(evt.rowid);
            version++;
        }, failed);
    }

    // Not yet confirmed by gomuks; and failed for good.
    function pending(evt: var): bool {
        return (evt?.event_id ?? "").startsWith("~") && (!evt.send_error || evt.send_error === "not sent");
    }

    function failed(evt: var): bool {
        return !!evt?.send_error && evt.send_error !== "not sent";
    }

    // A page of a room's messages couldn't be loaded.
    signal pageFailed(roomId: string)

    // Reloads the newest page of a room and replaces our copy of it with gomuks's. Older pages
    // loaded by scrolling up are kept.
    function fetchLatest(roomId: string): void {
        const r = ensureRoom(roomId);
        const seq = ++r.fetchSeq;
        exec("paginate", { room_id: roomId, limit: 40 }, res => {
            // A newer reload has been started since.
            if (seq !== r.fetchSeq)
                return;
            const fetched = res?.events ?? [];
            for (const evt of [...fetched, ...(res?.related_events ?? [])])
                addEvent(evt);
            const rows = fetched.map(evt => evt.rowid).sort((a, b) => events[a].timeline_rowid - events[b].timeline_rowid);
            const oldest = rows.length ? events[rows[0]].timeline_rowid : Infinity;
            const older = r.timeline.filter(rowid => (events[rowid]?.timeline_rowid ?? Infinity) < oldest);
            r.timeline = [...older, ...rows];
            if (older.length === 0)
                r.noMore = !res?.has_more;
            // Sent messages that gomuks now has in its timeline are no longer pending.
            const txns = new Set(fetched.map(evt => evt.transaction_id).filter(t => t));
            r.pending = r.pending.filter(rowid => !rows.includes(rowid) && !txns.has(events[rowid]?.transaction_id));
            version++;
        }, () => pageFailed(roomId));
    }

    // Reloads the open room shortly after it changed; several changes in a row cost one reload.
    function changed(roomId: string): void {
        if (roomId && roomId === activeRoom)
            refreshDelay.restart();
    }

    function markRead(roomId: string): void {
        const room = rooms[roomId];
        const last = room?.timeline.length ? events[room.timeline[room.timeline.length - 1]] : null;
        if (last?.event_id && !last.event_id.startsWith("~"))
            exec("mark_read", { room_id: roomId, event_id: last.event_id, receipt_type: "m.read" }, null);
    }

    // Loads older messages before the earliest one we have.
    function paginate(roomId: string): void {
        const room = rooms[roomId];
        if (!room || room.paginating || room.noMore || room.timeline.length === 0)
            return;
        room.paginating = true;
        exec("paginate", { room_id: roomId, max_timeline_id: events[room.timeline[0]].timeline_rowid, limit: 40 }, res => {
            room.paginating = false;
            room.noMore = !res?.has_more;
            const fetched = res?.events ?? [];
            for (const evt of [...fetched, ...(res?.related_events ?? [])])
                addEvent(evt);
            const rows = fetched.map(evt => evt.rowid).filter(rowid => !room.timeline.includes(rowid));
            rows.sort((a, b) => events[a].timeline_rowid - events[b].timeline_rowid);
            room.timeline = [...rows, ...room.timeline];
            version++;
        }, () => {
            room.paginating = false;
            pageFailed(roomId);
        });
    }

    function ensureRoom(roomId: string): var {
        if (!rooms[roomId])
            rooms[roomId] = { meta: null, timeline: [], pending: [], fetchSeq: 0 };
        return rooms[roomId];
    }

    // Keeps an event (and member names/avatars) for display; timelines come from fetchLatest.
    function addEvent(evt: var): void {
        // Updated copies (e.g. after a reaction) can lack the timeline position; keep the known one.
        const old = events[evt.rowid];
        if (old?.timeline_rowid && !evt.timeline_rowid)
            evt.timeline_rowid = old.timeline_rowid;
        events[evt.rowid] = evt;
        if (evt.event_id)
            rowids[evt.event_id] = evt.rowid;
        if (evt.type === "m.room.member" && evt.state_key) {
            if (evt.content?.displayname) {
                if (!names[evt.room_id])
                    names[evt.room_id] = {};
                names[evt.room_id][evt.state_key] = evt.content.displayname;
            }
            if (evt.content?.avatar_url) {
                if (!avatars[evt.room_id])
                    avatars[evt.room_id] = {};
                avatars[evt.room_id][evt.state_key] = evt.content.avatar_url;
            }
        }
    }

    // Resuming the event stream: with these, a reconnect replays only what was missed instead of
    // gomuks resending a fresh state.
    property string runId
    property int listenerId
    property real lastReceived
    property real lastServerTs

    function streamUrl(): string {
        const q = runId ? `?run_id=${runId}&last_received_event=${lastReceived}&last_server_ts=${lastServerTs}&prev_listener_id=${listenerId}` : "";
        return `${url}/_gomuks/sse${q}`;
    }

    function handle(msg: var): void {
        const data = msg.data;
        // Buffered events count down from -1; the most negative is the newest.
        if (msg.request_id < 0)
            lastReceived = msg.request_id;
        switch (msg.command) {
        case "run_id":
            runId = data?.run_id ?? "";
            listenerId = data?.listener_id ?? 0;
            break;
        case "client_state":
            loggedIn = data?.is_logged_in ?? false;
            userId = data?.user_id ?? "";
            break;
        case "sync_status":
            status = data?.type === "errored" ? "error" : status;
            break;
        case "image_auth_token":
            imageToken = data ?? "";
            break;
        case "init_complete":
            status = "ready";
            // Whatever happened while we weren't listening.
            changed(activeRoom);
            break;
        case "sync_complete":
            if (data.server_timestamp)
                lastServerTs = data.server_timestamp;
            if (data.clear_state)
                invites = {};
            for (const inv of data.invited_rooms ?? [])
                addInvite(inv);
            for (const [id, sr] of Object.entries(data.rooms ?? {})) {
                // Joined: no longer an invite.
                delete invites[id];
                const r = ensureRoom(id);
                if (sr.meta)
                    r.meta = sr.meta;
                for (const evt of sr.events ?? [])
                    addEvent(evt);
                if (sr.timeline?.length || sr.events?.length || sr.reset)
                    changed(id);
                // Only for live syncs; a fresh state after (re)connecting isn't news.
                if (status === "ready" && !data.clear_state)
                    for (const n of sr.notifications ?? [])
                        notifyMessage(id, events[n.event_rowid]);
            }
            for (const id of data.left_rooms ?? []) {
                delete rooms[id];
                delete invites[id];
            }
            if (status !== "ready")
                status = "syncing";
            version++;
            break;
        case "events_decrypted":
            for (const evt of data.events ?? []) {
                addEvent(evt);
                changed(evt.room_id);
            }
            version++;
            break;
        case "send_complete":
            if (data.event) {
                addEvent(data.event);
                changed(data.event.room_id);
            }
            version++;
            break;
        }
    }

    Timer {
        id: refreshDelay

        interval: 150
        onTriggered: if (root.activeRoom) root.fetchLatest(root.activeRoom)
    }

    onConfiguredChanged: if (configured) stream.running = true
    Component.onCompleted: Quickshell.execDetached(["mkdir", "-p", namesPath.replace(/\/[^\/]*$/, "")])

    FileView {
        id: namesFile

        path: root.namesPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const n = JSON.parse(text());
                root.localNames = n && typeof n === "object" ? n : {};
            } catch (e) {
                root.localNames = {};
            }
        }
    }

    Secret {
        id: urlSecret

        what: "the gomuks URL"
        path: settings.urlFile
    }

    Secret {
        id: usernameSecret

        what: "the gomuks username"
        path: settings.usernameFile
    }

    FileView {
        path: Quickshell.shellPath("matrix.json")
        watchChanges: true
        printErrors: false
        onFileChanged: reload()

        JsonAdapter {
            id: settings

            property string url
            property string urlFile
            property string username
            property string usernameFile
            property string password
            property string passwordCommand

            // Set the command here: a binding on it would update only after this handler runs.
            onPasswordCommandChanged: {
                if (!passwordCommand)
                    return;
                passwordProc.command = ["sh", "-c", passwordCommand];
                passwordProc.running = true;
            }
        }
    }

    Process {
        id: passwordProc

        stdout: StdioCollector {
            onStreamFinished: root.commandPassword = text.split("\n")[0]
        }

        stderr: StdioCollector {
            onStreamFinished: root.secretMessage = text.trim().split("\n")[0].replace(/^(cat|sh): /, "")
        }

        onStarted: root.secretFailed = false
        onExited: code => root.secretFailed = code !== 0
    }

    // Event stream. Credentials go through stdin (curl -K -), so they stay out of the process list.
    Process {
        id: stream

        property real lastData: Date.now()

        command: ["curl", "-sSfN", "--compressed", "-K", "-", "-H", "Accept: application/jsonl", root.streamUrl()]
        stdinEnabled: true

        onStarted: {
            lastData = Date.now();
            root.status = "connecting";
            write(`user = "${root.username.replace(/(["\\])/g, "\\$1")}:${root.password.replace(/(["\\])/g, "\\$1")}"\n`);
            stdinEnabled = false;
        }

        stdout: SplitParser {
            onRead: line => {
                stream.lastData = Date.now();
                if (line === "null")
                    return;
                try {
                    root.handle(JSON.parse(line));
                } catch (e) {
                    console.warn("matrix: bad event line", e);
                }
            }
        }

        stderr: SplitParser {
            onRead: line => root.error = line.replace(/^curl: \(\d+\) /, "")
        }

        onExited: {
            root.status = "error";
            stdinEnabled = true;
            if (root.configured)
                reconnect.start();
        }
    }

    Timer {
        id: reconnect

        interval: 5000
        onTriggered: {
            root.error = "";
            stream.command = ["curl", "-sSfN", "--compressed", "-K", "-", "-H", "Accept: application/jsonl", root.streamUrl()];
            stream.running = true;
        }
    }

    // gomuks pings every 15 s; a stream silent for much longer has hung, so restart it.
    // Also tells gomuks what we've received, so it can drop it from its replay buffer.
    Timer {
        running: stream.running
        interval: 15000
        repeat: true
        onTriggered: {
            if (Date.now() - stream.lastData > 45000) {
                stream.running = false;
                return;
            }
            if (!root.runId || !root.listenerId || !root.lastReceived)
                return;
            const xhr = new XMLHttpRequest();
            xhr.open("POST", `${root.url}/_gomuks/sse/ping?run_id=${root.runId}&listener_id=${root.listenerId}&last_received_event=${root.lastReceived}`);
            xhr.setRequestHeader("Authorization", `Basic ${Qt.btoa(`${root.username}:${root.password}`)}`);
            xhr.send();
        }
    }
}
