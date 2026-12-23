//@ pragma UseQApplication

import Quickshell
import Quickshell.Io
import qs.config
import qs.modules
import qs.modules.capture
import qs.modules.lock
import qs.modules.vocab
import qs.services

ShellRoot {
    // The wallpaper: the theme's background or settings.json's (see Wallpaper).
    readonly property string wallpaper: Wallpaper.path

    Variants {
        model: Quickshell.screens

        Frame {}
    }

    LockScreen {}

    // Steam games wait behind a vocabulary word.
    GameGateScreen {}

    // Picking what to screenshot or record.
    CaptureSelect {}

    // Drawing on a screenshot picked with Shift held.
    CaptureAnnotate {}

    // One shell at a time: two would each reserve the frame's space, doubling the margins.
    // The newest wins, so starting a copy (qs -p .) replaces the installed one and a rebuild
    // starting the service replaces the copy. Another moqs is known by this marker line:
    // moqs-single-instance. The service is stopped rather than killed, so systemd doesn't
    // bring it back. MOQS_ALLOW_DUPLICATE=1 skips this, for side-by-side test copies.
    Process {
        running: Quickshell.env("MOQS_ALLOW_DUPLICATE") !== "1"
        command: ["sh", "-c", `
            service=$(systemctl --user show quickshell -p MainPID --value 2>/dev/null)
            qs list --all 2>/dev/null | sed -n 's/^ *Process ID: //p; s/^ *Config path: //p' | paste - - |
            while IFS="$(printf '\\t')" read -r pid path; do
                [ "$pid" = "$1" ] && continue
                grep -qs moqs-single-instance "$path" || continue
                if [ "$pid" = "$service" ]; then
                    systemctl --user stop quickshell
                else
                    kill "$pid"
                fi
            done`, "sh", String(Quickshell.processId)]
    }

    // Let windows sit flush against the frame.
    Process {
        running: true
        command: ["hyprctl", "eval", `hl.config({ general = { gaps_out = ${Config.hyprland.gapsOut} } })`]
    }

    // Window rounding, as the config (or a theme's) says: Config.hyprland.rounding, -1 for
    // Hyprland's own. Before overriding it, Hyprland's own is kept in
    // $XDG_STATE_HOME/moqs/rounding, and put back once a shell without an override starts.
    Process {
        running: true
        command: ["sh", "-c", `
            state=\${XDG_STATE_HOME:-$HOME/.local/state}/moqs/rounding
            set_rounding() { hyprctl eval "hl.config({ decoration = { rounding = $1 } })" >/dev/null; }
            if [ "$1" -ge 0 ]; then
                if [ ! -s "$state" ]; then
                    mkdir -p "$(dirname "$state")"
                    hyprctl getoption decoration:rounding -j | sed -n 's/.*"int": *\\([0-9]*\\).*/\\1/p' > "$state"
                fi
                set_rounding "$1"
            elif [ -s "$state" ]; then
                set_rounding "$(cat "$state")" && rm -f "$state"
            fi`, "sh", String(Config.hyprland.rounding ?? -1)]
    }
}
