pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Sets the wallpaper with awww when the shell starts: the theme's background (launch.sh
// writes its path to .moqs-background in the theme's copy), or else settings.json's
// wallpaper, or else the shell's own background.jpg. Starts awww-daemon if it isn't running.
// A display added later (plugged in, or a virtual one) gets it too: only the outputs not
// already showing it are set, so the others don't play the transition again.
Singleton {
    id: root

    // Empty until the theme's background has been looked for, so settings.json's doesn't
    // flash up first.
    readonly property string path: !looked ? "" : (themeBackground.text().trim() || Settings.wallpaper || Quickshell.shellPath("background.jpg")).replace(/^~(?=\/|$)/, Quickshell.env("HOME"))
    property bool looked: false

    // A tick later, so the command has the new path.
    onPathChanged: Qt.callLater(apply)
    Component.onCompleted: Qt.callLater(apply)

    // The image last set, so the same one isn't set twice.
    property string applied

    function apply(): void {
        if (path === "" || path === applied)
            return;
        applied = path;
        run("start");
    }

    // A display came or went: set the image on any output that isn't showing it.
    Connections {
        target: Quickshell

        function onScreensChanged(): void {
            if (root.applied !== "")
                root.run("added");
        }
    }

    // "start" waits for the daemon; "added" waits a little for awww to see the new output.
    // A run asked for while one is going is done after it.
    property string pending

    function run(mode: string): void {
        if (setter.running) {
            if (pending !== "start")
                pending = mode;
            return;
        }
        setter.command = ["sh", "-c", setter.script, "sh", applied, mode];
        setter.running = true;
    }

    FileView {
        id: themeBackground

        path: Quickshell.shellPath(".moqs-background")
        printErrors: false
        onLoaded: root.looked = true
        onLoadFailed: root.looked = true
    }

    Process {
        id: setter

        onExited: {
            if (root.pending !== "") {
                const mode = root.pending;
                root.pending = "";
                root.run(mode);
            }
        }

        readonly property string script: `
            command -v awww >/dev/null || exit 0
            if [ "$2" = start ]; then
                # The daemon may still be starting (Hyprland's autostart); start it if it doesn't come.
                for _ in 1 2 3 4 5 6 7 8; do
                    awww query >/dev/null 2>&1 && break
                    sleep 0.25
                done
                if ! awww query >/dev/null 2>&1 && command -v awww-daemon >/dev/null; then
                    setsid awww-daemon >/dev/null 2>&1 < /dev/null &
                fi
                tries=40
            else
                tries=12
            fi
            want=$(realpath "$1" 2>/dev/null || printf '%s' "$1")
            # The outputs not showing the image, comma separated. Lines look like
            # ": eDP-1: 1600x1000, scale: 1.2, currently displaying: image: /path".
            missing() {
                awww query 2>/dev/null | while IFS= read -r line; do
                    out=\${line#: }
                    out=\${out%%: *}
                    now=$(printf '%s\\n' "$line" | sed -n 's/.*currently displaying: image: //p')
                    [ -n "$now" ] && [ "$(realpath "$now" 2>/dev/null)" = "$want" ] || printf '%s,' "$out"
                done
            }
            for _ in $(seq $tries); do
                if awww query >/dev/null 2>&1; then
                    outputs=$(missing)
                    [ -n "$outputs" ] && exec awww img -o "\${outputs%,}" "$1"
                    # Everything shows it already (set before a theme switch): nothing to do.
                    [ "$2" = start ] && exit 0
                fi
                sleep 0.25
            done`
    }
}
