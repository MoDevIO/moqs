pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Keeps the screen on and the session unlocked (an idle inhibitor on the frame's windows, which
// hypridle and the like go by), for a while or until turned off. Off again after a restart.
//   qs ipc call awake toggle
//   qs ipc call awake start 90     (minutes; 0: until turned off)
//   qs ipc call awake stop
Singleton {
    id: root

    property bool on
    // When it ends (ms), or 0 for not by itself.
    property real until: 0
    property real now: Date.now()

    // Minutes to pick from; 0 is until turned off.
    readonly property var choices: [30, 60, 120, 0]
    // The choice that's on, or -1.
    property int minutes: -1

    readonly property string status: !on ? "Off" : until ? left() : "Until turned off"

    function start(min: int): void {
        now = Date.now();
        minutes = Math.max(0, min);
        until = minutes ? now + minutes * 60000 : 0;
        on = true;
    }

    function stop(): void {
        on = false;
        until = 0;
        minutes = -1;
    }

    function toggle(): void {
        if (on)
            stop();
        else
            start(0);
    }

    // "45 min", "2 h", "1 h 20 min"
    function duration(min: int): string {
        const h = Math.floor(min / 60), m = min % 60;
        return [h ? `${h} h` : "", m || !h ? `${m} min` : ""].filter(x => x).join(" ");
    }

    function left(): string {
        return duration(Math.max(1, Math.ceil((until - now) / 60000)));
    }

    Timer {
        running: root.on && root.until > 0
        repeat: true
        interval: 5000
        onTriggered: {
            root.now = Date.now();
            if (root.now >= root.until)
                root.stop();
        }
    }

    IpcHandler {
        target: "awake"

        function toggle(): void {
            root.toggle();
        }
        function start(minutes: int): void {
            root.start(minutes);
        }
        function stop(): void {
            root.stop();
        }
        function status(): string {
            return root.status;
        }
    }
}
