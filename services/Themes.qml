pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Themes from settings.json's themeFolder: each folder in it is a theme, whose files are laid
// over the shell's (see launch.sh). "default" is no theme. Picking one in the control centre
// keeps it in $XDG_STATE_HOME/moqs/theme and restarts the shell in it: the systemd service
// if that's what runs this shell, otherwise a new copy through launch.sh, which replaces
// this one (see shell.qml). The new theme's wallpaper (its background.png/.jpg, or the
// default's: see Wallpaper) is set first, so its transition plays while the shell restarts.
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
            # The new wallpaper first, so its transition plays while the shell restarts: the
            # theme's background, or for the default settings.json's wallpaper or the
            # shell's own (see Wallpaper, which then finds it already showing).
            bg=
            if [ "$3" = default ]; then
                bg=\${4:-$2/background.jpg}
            else
                for f in "$5"/background.png "$5"/background.jpg "$5"/background.jpeg "$5"/background.webp; do
                    [ -f "$f" ] && { bg=$f; break; }
                done
                [ -n "$bg" ] || bg=\${4:-$2/background.jpg}
            fi
            if [ -f "$bg" ] && command -v awww >/dev/null && awww query >/dev/null 2>&1; then
                awww img "$bg"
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
            fi`, "sh", String(Quickshell.processId), root.base, root.target, Settings.wallpaper.replace(/^~(?=\/|$)/, Quickshell.env("HOME")), `${root.folder}/${root.target}`]
    }

    // Over IPC, as from the control centre:
    //   qs ipc call themes list        Default and the themes, one a line
    //   qs ipc call themes get         the theme this shell runs in
    //   qs ipc call themes set Portal  switch to it ("default" for none)
    //   qs ipc call themes next        switch to the next one in the list
    IpcHandler {
        target: "themes"

        function list(): string {
            return ["default", ...root.themes].join("\n");
        }

        function get(): string {
            return root.current;
        }

        function set(name: string): string {
            const t = name.toLowerCase() === "default" ? "default" : root.themes.find(x => x.toLowerCase() === name.toLowerCase());
            if (!t)
                return `No theme "${name}"; try: ${["default", ...root.themes].join(", ")}`;
            root.apply(t);
            return t === root.current ? `Already ${t}` : `Switching to ${t}`;
        }

        function next(): string {
            const all = ["default", ...root.themes];
            return set(all[(all.indexOf(root.current) + 1) % all.length]);
        }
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
