pragma Singleton

import QtQuick
import Quickshell

// The shell's look: the frame's colour, fonts and colours. Everything reads them through
// Config (Config.border.colour, Config.font, Config.colours).
//
// A theme (a folder in services.moqs.themeFolder, picked in the control centre) can replace
// this file alone to restyle the shell, or ship whole files under config/, modules/ and
// assets/ to change more. Keep every property here:
// the shell uses all of them.
Singleton {
    // The frame and the panels growing out of it.
    readonly property color frame: "#000000"
    // The roundest any corner inside the panels may be (Config.radius()); a theme can square
    // things off with a few pixels. The frame's own curve isn't affected.
    readonly property real maxRadius: 1000000
    // The frame's inner corners (Config.border.radius); undefined keeps the border's rounding.
    readonly property var frameRadius: undefined
    // Window corners in Hyprland (Config.hyprland.rounding); -1 leaves Hyprland's own.
    readonly property int windowRounding: -1

    readonly property QtObject font: QtObject {
        readonly property string family: "JetBrainsMono Nerd Font"
        // Proportional UI font, for short labels such as the battery percentage.
        readonly property string sans: "Inter"
        // Titles and names (a tile's, a card's, a song's); a theme can set a display face.
        readonly property string title: family
        readonly property int size: 12
        readonly property int small: 10
        readonly property int icon: 15
    }

    readonly property QtObject colours: QtObject {
        readonly property color text: "#ffffff"
        readonly property color subtext: "#9a9a9a"
        // Lines, tracks and things switched off.
        readonly property color muted: "#5a5a5a"
        // Dim text, such as placeholders (Config.hint): 4.5:1 on a button.
        readonly property color hint: "#8a8a8a"
        readonly property color card: "#141414"
        readonly property color button: "#232323"
        readonly property color buttonHover: "#323232"
        readonly property color active: "#ffffff"
        readonly property color activeText: "#000000"
        // Cancelled lessons and homework due today or overdue, tomorrow, within three days.
        readonly property color red: "#ff5f57"
        readonly property color orange: "#ff9f43"
        readonly property color yellow: "#f9d65c"
        // A right answer.
        readonly property color green: "#5fd068"
        // New words, and Easy, as in Anki.
        readonly property color blue: "#5ea1ff"
    }
}
