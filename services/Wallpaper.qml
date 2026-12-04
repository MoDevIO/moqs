pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Sets the wallpaper with awww when the shell starts: the theme's background (launch.sh
// writes its path to .moqs-background in the theme's copy), or else settings.json's
// wallpaper, or else the shell's own background.jpg. Starts awww-daemon if it isn't running.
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

        command: ["sh", "-c", `
            command -v awww >/dev/null || exit 0
            # The daemon may still be starting (Hyprland's autostart); start it if it doesn't come.
            for _ in 1 2 3 4 5 6 7 8; do
                awww query >/dev/null 2>&1 && break
                sleep 0.25
            done
            if ! awww query >/dev/null 2>&1 && command -v awww-daemon >/dev/null; then
                setsid awww-daemon >/dev/null 2>&1 < /dev/null &
            fi
            for _ in $(seq 40); do
                if awww query >/dev/null 2>&1; then
                    # Already showing (set before a theme switch): don't play the transition again.
                    now=$(awww query | sed -n 's/.*currently displaying: image: //p' | head -n 1)
                    [ -n "$now" ] && [ "$(realpath "$now" 2>/dev/null)" = "$(realpath "$1")" ] && exit 0
                    exec awww img "$1"
                fi
                sleep 0.25
            done`, "sh", root.path]
    }
}
