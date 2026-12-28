pragma Singleton

import QtQuick
import Quickshell

Singleton {
    id: root

    readonly property QtObject border: QtObject {
        readonly property int thickness: 8
        readonly property int rounding: 20
        // The curve the frame's inner corners are drawn with; rounding still sizes the
        // panels' hover margins. A theme sets Theme.frameRadius (0 for square corners).
        readonly property int radius: Theme.frameRadius ?? rounding
        readonly property color colour: Theme.frame
    }

    readonly property QtObject bar: QtObject {
        readonly property int height: 36
        readonly property int padding: 12
        // Battery percentage beside the icon at start; clicking the icon toggles it.
        readonly property bool showBatteryPercentage: false
        // Download or upload rate (bytes per second) above which the bar shows the rates.
        readonly property real netThreshold: 100000
        // ms a song's title shows when it starts, and how wide it may get.
        readonly property int songTime: 6000
        readonly property int songWidth: 260
    }

    readonly property QtObject workspaces: QtObject {
        // Workspaces 1..shown are always visible; the rest only when occupied or active.
        readonly property int shown: 5
        // Workspaces per monitor (monitor id * perMonitor + 1..perMonitor).
        readonly property int perMonitor: 10
        readonly property int size: 26
        // Width each workspace takes, and its dot sizes.
        readonly property int slot: 18
        readonly property int dot: 6
        readonly property int activeDot: 10
        // Width each workspace takes as an icon or number, the icon's size, and the size of
        // the active number's disc.
        readonly property int wideSlot: 28
        readonly property int icon: 16
        readonly property int activeBadge: 24
    }

    readonly property QtObject notifs: QtObject {
        readonly property int width: 360
        readonly property int timeout: 5000
        // How many outlast a restart, the newest.
        readonly property int kept: 100
        readonly property int padding: 12
        readonly property int spacing: 8
        // Fraction of the screen height the notification centre may use.
        readonly property real maxHeight: 0.7
        // How close (px) to the top-right screen corner the pointer must get.
        readonly property int hotCorner: 2
    }

    readonly property QtObject controlCentre: QtObject {
        // Wide enough that the tiles' names (Bluetooth, Night light) and states fit.
        readonly property int width: 440
        readonly property int padding: 12
        readonly property int spacing: 8
    }

    // The games menu the control centre turns into (the Xbox button).
    readonly property QtObject games: QtObject {
        readonly property int width: 640
        // Covers in a row (2:3, as Steam's), and rows shown before the grid scrolls.
        readonly property int columns: 6
        readonly property int rows: 2
        readonly property int spacing: 8
    }

    readonly property QtObject launcher: QtObject {
        readonly property int width: 560
        // Width it starts growing from, so it swells out of the bar rather than a point.
        readonly property int seed: 200
        readonly property int padding: 12
        // Height of one app row, and how many rows show before the list scrolls.
        readonly property int row: 44
        readonly property int shown: 8
        // Web search for "?…", %s being the query, unless settings.json sets launcher.search
        // (the Nix option services.moqs.launcher.searchEngine).
        readonly property string search: "https://duckduckgo.com/?q=%s"
    }

    // The level shown in place of the clock while volume or brightness changes.
    readonly property QtObject osd: QtObject {
        // Width of the level bar.
        readonly property int width: 140
        // How much one up or down changes the level, 0..1.
        readonly property real step: 0.05
        // ms the level stays after the last change, unless pressed.
        readonly property int timeout: 1500
    }

    readonly property QtObject clipboard: QtObject {
        // Most entries the clipboard list shows.
        readonly property int shown: 50
    }

    readonly property QtObject music: QtObject {
        readonly property int width: 420
        readonly property int height: 520
    }

    readonly property QtObject matrix: QtObject {
        readonly property int width: 440
        readonly property int height: 580
    }

    readonly property QtObject dashboard: QtObject {
        readonly property int width: 1400
        // As high as the fullest card needs, between these.
        readonly property int minHeight: 240
        readonly property int height: 440
        // How far it peeks out while the pointer rests on the bottom border.
        readonly property int peek: 14
        // Fraction of its height it must be pulled up to stay open on release; the same goes
        // for corner panels set to be pulled out (dragToOpen in settings.json).
        readonly property real openAt: 0.3
        readonly property int padding: 12
        readonly property int spacing: 8
    }

    readonly property QtObject school: QtObject {
        // Days ahead fetched to find the next school day, and homework looked at.
        readonly property int days: 14
        // Minutes before a lesson the bar starts to show it.
        readonly property int soon: 30
        // When homework still open for the next day is reminded of, as HHMM; -1 for never.
        readonly property int remindAt: 1600
        // Days open homework stays listed once it's overdue.
        readonly property int overdueDays: 14
        // Days ahead exams are looked for.
        readonly property int examDays: 120
        // Back-to-back lessons with the same details merge into one if the break between
        // them is at most this many minutes.
        readonly property int mergeGap: 15
        // Minutes between refreshes.
        readonly property int refresh: 15
        // Minutes between timetable-only fetches that look for changes to notify about.
        readonly property int changeCheck: 2
    }

    readonly property QtObject weather: QtObject {
        // Days in the forecast (today included) and hours in the hourly row.
        readonly property int days: 7
        readonly property int hours: 6
        // Minutes between refreshes.
        readonly property int refresh: 15
    }

    readonly property QtObject overview: QtObject {
        // Width of one workspace, workspaces per row, and the space around and between them.
        readonly property int cell: 300
        readonly property int columns: 3
        readonly property int padding: 12
        readonly property int spacing: 10
    }

    readonly property QtObject displays: QtObject {
        // The display popup's width, the space inside it, and the height of the arrangement.
        readonly property int width: 520
        readonly property int padding: 18
        readonly property int stage: 240
    }

    readonly property QtObject nightLight: QtObject {
        // Colour temperature in kelvin while on.
        readonly property int temperature: 4000
        // When it's on without a location for the weather (or where the sun doesn't set).
        readonly property string from: "20:00"
        readonly property string until: "07:00"
    }

    readonly property QtObject visualizer: QtObject {
        // How high (px) the bars reach at full level until it's set in the control centre (the
        // bottom border and the gap above it), and the most the slider goes to.
        readonly property int height: 12
        readonly property int maxHeight: 200
        readonly property int bars: 64
        readonly property int framerate: 30
        // Space between bars, and how strongly they show.
        readonly property int gap: 3
        readonly property real opacity: 0.55
    }

    readonly property QtObject vocab: QtObject {
        // Seconds the lock's and games' word step waits before offering an emergency way
        // through. (Scheduling is the vocabulary server's; see Vocab.)
        readonly property int emergency: 60
        // Misses after which a word's mnemonic suggestions are prepared ahead (Mnemonic).
        readonly property int prepareMisses: 2
        // The hour a new day starts, as on the server, for the stats' days.
        readonly property int dayStart: 4
        // Hours between notifications about words due for review; 0 turns them off.
        readonly property real notifyEvery: 3
    }

    readonly property QtObject capture: QtObject {
        // Where screenshots and recordings go.
        readonly property string dir: "~/Pictures/Screenshots"
    }

    readonly property QtObject updates: QtObject {
        // Days nixpkgs is behind its branch before the bar shows it.
        readonly property int days: 3
    }

    readonly property QtObject hass: QtObject {
        // Seconds between Home Assistant updates while the dashboard is open.
        readonly property int poll: 5
    }

    readonly property QtObject power: QtObject {
        // Battery level (0..1) at which power saver is offered, on balanced or performance.
        readonly property real lowBattery: 0.2
    }

    // A corner radius, capped by the theme's maxRadius.
    function radius(r: real): real {
        return Math.min(r, Theme.maxRadius ?? r);
    }

    // The look comes from Theme.qml, which a theme (see Themes) can replace alone.
    readonly property QtObject font: Theme.font
    readonly property QtObject colours: Theme.colours
    // Hints, placeholders and other dim text: readable on buttons too, unlike muted, which is
    // for lines, dots and tracks. A theme without one of its own keeps its muted.
    readonly property color hint: Theme.colours.hint ?? Theme.colours.muted

    // Text to read and panel titles; a theme without them keeps its small and usual size.
    readonly property int body: Theme.font.body ?? Theme.font.small
    readonly property int heading: Theme.font.heading ?? Theme.font.size
    // Sliders; a theme without colours for them fills them with its active one.
    readonly property color level: Theme.colours.level ?? Theme.colours.active
    readonly property color levelText: Theme.colours.levelText ?? Theme.colours.activeText
    readonly property color levelDim: Theme.colours.levelDim ?? Theme.colours.subtext

    // The corners there are, besides the border's rounding and fully round ones (half the
    // height): cards and tiles, things inside them, and thin bars and outlines.
    readonly property QtObject corner: QtObject {
        readonly property real card: root.radius(14)
        readonly property real inner: root.radius(8)
        readonly property real bar: root.radius(3)
    }

    // How long things take to move, in ms: hovering and small changes, things that move or
    // fade, panels opening, and slow changes such as a level creeping up.
    readonly property QtObject motion: QtObject {
        readonly property int quick: 120
        readonly property int normal: 200
        readonly property int panel: 250
        readonly property int slow: 400
    }

    readonly property QtObject hyprland: QtObject {
        // Outer gap between windows and the frame.
        readonly property int gapsOut: 4
        // Window corner rounding, as the theme says (Theme.windowRounding): -1 leaves
        // Hyprland's own setting.
        readonly property int rounding: Theme.windowRounding ?? -1
    }
}
