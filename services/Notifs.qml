pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Notifications
import qs.config

// The notifications, for the popups and the centre. With do not disturb on, new ones go straight
// to the centre, except urgent ones and questions that won't wait (an AirDrop to accept). It
// stays on over a restart, in $XDG_STATE_HOME/moqs/dnd, and can be set over IPC (below).
// What's in the centre outlasts a restart too, in notifications.json there, readable only by
// you as it holds message texts. The app behind a restored one no longer listens for its
// buttons, so it has none, but for the shell's own that still make sense (savedActions).
//   qs ipc call notifs toggleDnd     (or setDnd true; dnd says whether it's on)
Singleton {
    id: root

    property bool dnd
    // How many came and went without the centre having been opened since.
    readonly property int unseen: list.filter(n => !n.seen && !n.popup).length

    // The notification centre is asked for (or away again) on this screen, by the bar's bell.
    signal centreWanted(screen: string)

    readonly property string statePath: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/moqs/dnd`

    readonly property string savePath: statePath.replace(/[^\/]*$/, "notifications.json")
    // The file has been read (or there is none), so it may be written.
    property bool loaded

    onListChanged: save()

    function save(): void {
        if (loaded)
            saveDelay.restart();
    }

    // Pictures that are still there after a restart: files and theme icons. Not those sent as
    // data, nor web links, which can hold a token (Matrix's do).
    function lastingImage(image: string): string {
        const name = image.replace(/^image:\/\/icon\//, "").replace(/^file:\/\//, "");
        return name.startsWith("/") || image.startsWith("image://icon/") && !name.includes(":") ? `image://icon/${name}` : "";
    }

    Timer {
        id: saveDelay

        interval: 300
        onTriggered: saveFile.setText(JSON.stringify(root.list.filter(n => !n.notification.transient).slice(0, Config.notifs.kept).map(n => ({
                        time: n.time.getTime(),
                        seen: n.seen,
                        appName: n.notification.appName,
                        appIcon: n.notification.appIcon,
                        summary: n.notification.summary,
                        body: n.notification.body,
                        image: root.lastingImage(n.notification.image),
                        critical: n.notification.urgency === NotificationUrgency.Critical,
                        group: String(n.notification.hints["x-moqs-group"] ?? "")
                    }))) + "\n")
    }

    function restore(text: string): void {
        if (loaded)
            return;
        let saved = [];
        try {
            saved = JSON.parse(text);
        } catch (e) {}
        const old = (Array.isArray(saved) ? saved : []).filter(s => s && s.time).map((s, i) => {
            const n = savedComp.createObject(root, {
                id: `saved${i}`,
                appName: String(s.appName ?? ""),
                appIcon: String(s.appIcon ?? ""),
                summary: String(s.summary ?? ""),
                body: String(s.body ?? ""),
                image: String(s.image ?? ""),
                urgency: s.critical ? NotificationUrgency.Critical : NotificationUrgency.Normal,
                hints: s.group ? { "x-moqs-group": String(s.group) } : {}
            });
            return notifComp.createObject(root, { notification: n, restored: true, popup: false, seen: !!s.seen, time: new Date(s.time) });
        });
        loaded = true;
        // Behind what came in the meantime.
        list = [...list, ...old];
    }

    // What a restored notification can still do: open its Matrix room, or the homework.
    function savedActions(n: var): var {
        const act = (identifier, text, run) => ({ identifier, text, invoke: () => {
                run();
                n.dismiss();
            } });
        const room = n.hints["x-moqs-group"];
        if (n.appName === "Matrix" && room)
            return [act("default", "Open", () => Matrix.replyRequested(room)), act("reply", "Reply", () => Matrix.replyRequested(room))];
        if (n.appName === "Homework")
            return [act("default", "Open", () => School.timetableWanted(Hyprland.focusedMonitor?.name ?? "", false))];
        return [];
    }

    FileView {
        id: saveFile

        path: root.savePath
        printErrors: false
        onLoaded: root.restore(text())
        onLoadFailed: root.restore("[]")
    }

    // Stands in for the Notification of one from before a restart.
    component Saved: QtObject {
        id: savedNotif

        property string id
        property string appName
        property string appIcon
        property string summary
        property string body
        property string image
        property var urgency
        property var hints: ({})
        readonly property real expireTimeout: 0
        readonly property var actions: root.savedActions(savedNotif)

        signal closed

        function dismiss(): void {
            closed();
        }
        function expire(): void {
            closed();
        }
    }

    Component {
        id: savedComp

        Saved {}
    }

    function setDnd(on: bool): void {
        dnd = on;
        // What's up already goes too.
        if (on)
            for (const n of list)
                if (!n.pressing)
                    n.popup = false;
        stateFile.setText(on ? "on\n" : "off\n");
    }

    // In groups, newest first: [{ key, items }]. One app's go together, or one chat's where the
    // sender names one in the hint "x-moqs-group" (Matrix's do). What's urgent or a question
    // stands alone, so it's never behind another.
    function grouped(notifs: var): var {
        const groups = [];
        for (const n of notifs) {
            const key = n.pressing ? `#${n.notification.id}` : `${n.notification.appName} ${n.notification.hints["x-moqs-group"] ?? ""}`;
            const g = groups.find(x => x.key === key);
            if (g)
                g.items.push(n);
            else
                groups.push({ key, items: [n] });
        }
        return groups;
    }

    // Keys of the groups unfolded in the centre.
    property var expanded: []
    // One is folding out or back.
    property bool folding

    function toggleGroup(key: string): void {
        expanded = expanded.includes(key) ? expanded.filter(k => k !== key) : [...expanded, key];
    }

    function dismiss(notifs: var): void {
        for (const n of notifs.slice())
            n.notification.dismiss();
    }

    // Pops up even with do not disturb on.
    function pressing(n: var): bool {
        return n.urgency === NotificationUrgency.Critical || n.transient && n.actions.length > 0;
    }

    function markSeen(): void {
        for (const n of list)
            n.seen = true;
    }

    // The file is made first, private, and keeps that when it's written.
    Component.onCompleted: Quickshell.execDetached(["sh", "-c", 'umask 077; mkdir -p "$(dirname "$1")"; [ -e "$1" ] || echo "[]" > "$1"; chmod 600 "$1"', "sh", savePath])

    FileView {
        id: stateFile

        path: root.statePath
        printErrors: false
        onLoaded: root.dnd = text().trim() === "on"
    }

    IpcHandler {
        target: "notifs"

        function toggleDnd(): void {
            root.setDnd(!root.dnd);
        }
        function setDnd(on: bool): void {
            root.setDnd(on);
        }
        function dnd(): bool {
            return root.dnd;
        }
    }

    // Newest first.
    property list<Notif> list: []
    readonly property list<Notif> popups: list.filter(n => n.popup)

    // Popup timers pause while the pointer is over them.
    property bool paused: false

    function clear(): void {
        dismiss(list);
    }

    function hidePopups(): void {
        for (const n of list)
            n.popup = false;
    }

    NotificationServer {
        keepOnReload: false
        actionsSupported: true
        bodyMarkupSupported: true
        bodyHyperlinksSupported: true
        imageSupported: true
        persistenceSupported: true

        onNotification: notif => {
            // One that's only worth a popup has nowhere to go while there are none.
            if (root.dnd && notif.transient && !root.pressing(notif))
                return;
            notif.tracked = true;
            root.list = [notifComp.createObject(root, {
                    notification: notif,
                    popup: !root.dnd || root.pressing(notif)
                }), ...root.list];
        }
    }

    Component {
        id: notifComp

        Notif {}
    }

    component Notif: QtObject {
        id: notif

        // A Notification, or a Saved one.
        required property var notification
        property date time: new Date()
        // From before a restart.
        property bool restored
        property bool popup: true
        // Clicked, or there when the centre was open.
        property bool seen

        onSeenChanged: root.save()
        readonly property bool pressing: root.pressing(notification)

        readonly property Timer timer: Timer {
            running: notif.popup && !root.paused && notif.notification.urgency !== NotificationUrgency.Critical
            interval: notif.notification.expireTimeout > 0 ? notif.notification.expireTimeout : Config.notifs.timeout
            onTriggered: {
                notif.popup = false;
                // Transient notifications don't stay in the centre.
                if (notif.notification.transient)
                    notif.notification.expire();
            }
        }

        readonly property Connections conn: Connections {
            target: notif.notification

            function onClosed(): void {
                root.list = root.list.filter(n => n !== notif);
                if (notif.restored)
                    notif.notification.destroy();
                notif.destroy();
            }

            // Updated by its app.
            function onSummaryChanged(): void {
                root.save();
            }
            function onBodyChanged(): void {
                root.save();
            }
        }
    }
}
