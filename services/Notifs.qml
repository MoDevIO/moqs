pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import qs.config

// The notifications, for the popups and the centre. With do not disturb on, new ones go straight
// to the centre, except urgent ones and questions that won't wait (an AirDrop to accept). It
// stays on over a restart, in $XDG_STATE_HOME/moqs/dnd, and can be set over IPC:
//   qs ipc call notifs toggleDnd     (or setDnd true; dnd says whether it's on)
Singleton {
    id: root

    property bool dnd
    // How many came and went without the centre having been opened since.
    readonly property int unseen: list.filter(n => !n.seen && !n.popup).length

    // The notification centre is asked for (or away again) on this screen, by the bar's bell.
    signal centreWanted(screen: string)

    readonly property string statePath: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/moqs/dnd`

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

    function toggleGroup(key: string): void {
        expanded = expanded.includes(key) ? expanded.filter(k => k !== key) : [...expanded, key];
    }

    function dismiss(notifs: var): void {
        for (const n of notifs.slice())
            n.notification.dismiss();
    }

    // Pops up even with do not disturb on.
    function pressing(n: Notification): bool {
        return n.urgency === NotificationUrgency.Critical || n.transient && n.actions.length > 0;
    }

    function markSeen(): void {
        for (const n of list)
            n.seen = true;
    }

    Component.onCompleted: Quickshell.execDetached(["mkdir", "-p", statePath.replace(/\/[^\/]*$/, "")])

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

        required property Notification notification
        readonly property date time: new Date()
        property bool popup: true
        // Clicked, or there when the centre was open.
        property bool seen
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
                notif.destroy();
            }
        }
    }
}
