pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Themes from settings.json's themeFolder: each folder in it is a theme, whose files are laid
// over the shell's (see launch.sh). "default" is no theme. Picking one in the control centre
// keeps it in $XDG_STATE_HOME/moqs/theme and restarts the shell in it: the systemd service
// if that's what runs this shell, otherwise a new copy through launch.sh, which replaces
// this one (see shell.qml). A theme's background.png/.jpg becomes the wallpaper (see
// Wallpaper); without a wallpaper in settings.json, the one from before, kept in
// $XDG_STATE_HOME/moqs/wallpaper on leaving the default, comes back on returning to it.
Singleton {
    id: root

    readonly property string folder: Settings.themeFolder.replace(/^~(?=\/|$)/, Quickshell.env("HOME")).replace(/\/+$/, "")
    readonly property bool configured: folder !== ""
    // Theme names (folder names), sorted; "default" not among them.
    property var themes: []
    // The theme this shell runs in.
    readonly property string current: running.text().trim() || "default"
    // The shell's own files, without a theme.
    readonly property string base: baseFile.text().trim() || Quickshell.shellDir

    readonly property string statePath: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/moqs/theme`

    function name(t: string): string {
        return t === "default" ? "Default" : t;
    }

    // Lists the themes again (the folder may have changed since).
    function refresh(): void {
        if (folder !== "")
            lister.running = true;
    }

    // The theme being switched to.
    property string target

    function apply(t: string): void {
        if (t === current)
            return;
        target = t;
        stateFile.setText(t === "default" ? "" : `${folder}/${t}\n`);
        restart.running = true;
    }

    // A tick later, once the lister's command has the new folder.
    onFolderChanged: Qt.callLater(refresh)
    Component.onCompleted: refresh()

    // Theme folders: ones with a theme/, config/, modules/ or assets/ folder.
    Process {
        id: lister

        command: ["sh", "-c", `for d in "$1"/*/; do
            [ -d "$d/theme" ] || [ -d "$d/config" ] || [ -d "$d/modules" ] || [ -d "$d/assets" ] || continue
            basename "$d"
        done`, "sh", root.folder]
        stdout: StdioCollector {
            onStreamFinished: root.themes = text.split("\n").filter(t => t !== "" && t !== "default").sort()
        }
    }

    Process {
        id: restart

        command: ["sh", "-c", `
            state=\${XDG_STATE_HOME:-$HOME/.local/state}/moqs
            mkdir -p "$state"
            # With a wallpaper set in settings.json, the new shell sets it (see Wallpaper).
            if [ -z "$5" ] && command -v awww >/dev/null; then
                # Leaving the default: remember its wallpaper. Back to it: put that back.
                if [ "$3" = default ]; then
                    awww query 2>/dev/null | sed -n 's/.*currently displaying: image: //p' | head -n 1 > "$state/wallpaper.new" &&
                        [ -s "$state/wallpaper.new" ] && mv "$state/wallpaper.new" "$state/wallpaper"
                    rm -f "$state/wallpaper.new"
                elif [ "$4" = default ] && [ -s "$state/wallpaper" ]; then
                    awww img "$(cat "$state/wallpaper")"
                fi
            fi
            if [ "$(systemctl --user show quickshell -p MainPID --value 2>/dev/null)" = "$1" ]; then
                systemctl --user --no-block restart quickshell
            else
                qs=$(command -v qs || command -v quickshell)
                setsid sh "$2/launch.sh" "$qs" "$2" >/dev/null 2>&1 < /dev/null &
                # A side-by-side copy (MOQS_ALLOW_DUPLICATE=1) isn't replaced by the new one:
                # make way for it.
                if [ "$MOQS_ALLOW_DUPLICATE" = 1 ]; then
                    sleep 2
                    kill "$1"
                fi
            fi`, "sh", String(Quickshell.processId), root.base, root.current, root.target, Settings.wallpaper]
    }

    FileView {
        id: stateFile

        path: root.statePath
        printErrors: false
    }

    FileView {
        id: running

        path: Quickshell.shellPath(".moqs-theme")
        printErrors: false
    }

    FileView {
        id: baseFile

        path: Quickshell.shellPath(".moqs-base")
        printErrors: false
    }
}
