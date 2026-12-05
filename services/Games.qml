pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Io

// The games menu, which the control centre turns into on the focused monitor: every installed
// game, the last played first, Steam's with their covers. A controller's Xbox (Guide, Home)
// button opens and closes it, as on Windows (tapped: holding it instead shows a small
// indicator under the clock, and after two seconds disconnects that controller); the d-pad or left stick moves, A plays (or goes
// to a game already running), B goes back. Also over IPC:
//   qs ipc call games toggle   (open, close)
// Controllers are read from /dev/input by scripts/gamepad.py, which needs the "input" group.
// Steam's games come from its manifests (scripts/steam-games.py), the rest from desktop
// entries in the Game category.
Singleton {
    id: root

    property bool open
    // Monitor it opened on.
    property string screen
    // Controllers connected.
    property int pads
    // Steam's installed games: [{ id, name, lastPlayed, capsule, hero, logo, header }]
    property var steam: []

    // The Xbox button held down: on which controller (its Bluetooth address, "-" for none),
    // and how far to disconnecting it, 0..1. A press shorter than tapTime is a tap.
    property bool holding
    property string holdAddress
    property real holdStart
    property real hold
    // The indicator is up: while held past a tap, and for a moment once disconnected.
    property bool holdShown
    property bool disconnected
    // A controller just connected, by name; the indicator says so for a moment.
    property bool connectedShown
    property string connectedName
    readonly property int tapTime: 300
    readonly property int holdTime: 2000

    // Steam's own desktop entry (native or Flatpak), or null if it isn't installed.
    readonly property var steamApp: DesktopEntries.applications.values.find(e => root.isSteam(e.id)) ?? null

    // A button on a controller while the menu is open: up down left right a b x y lb rb start back.
    signal pad(string button)

    // Steam's games, last played first, then by name: [{ key, name, steamId, entry,
    // lastPlayed (ms), capsule, hero, logo, header, icon }]
    readonly property var steamGames: steam.map(g => ({
                key: `steam:${g.id}`,
                name: g.name,
                steamId: g.id,
                entry: null,
                lastPlayed: g.lastPlayed * 1000,
                capsule: g.capsule,
                hero: g.hero,
                logo: g.logo,
                header: g.header,
                icon: `steam_icon_${g.id}`
            })).sort(byPlayed)

    // The other games' desktop entries (the Game category, but not Steam, its shortcuts or
    // Bottles), the same way.
    readonly property var otherGames: {
        const out = [];
        const usage = Launcher.usage;
        for (const e of DesktopEntries.applications.values) {
            if (e.noDisplay || !e.categories.includes("Game") || isSteam(e.id) || /bottles/i.test(e.id))
                continue;
            // Steam's shortcuts to its own games are there already.
            if (/steam:\/\/rungameid\//.test(e.execString))
                continue;
            out.push(appGame(e, usage[e.id]?.last ?? 0));
        }
        return out.sort(byPlayed);
    }

    // Every game, for counting.
    readonly property var games: steamGames.concat(otherGames)

    // What the menu shows: Steam's games, Steam itself, then the rest.
    readonly property var entries: steamGames.concat(steamApp ? [appGame(steamApp, 0)] : [], otherGames)

    // The game being started from the menu, which says so until its window opens; null
    // otherwise.
    property var starting: null
    property real startedAt

    function byPlayed(a: var, b: var): int {
        return b.lastPlayed - a.lastPlayed || a.name.localeCompare(b.name);
    }

    function appGame(e: var, lastPlayed: real): var {
        return {
            key: `app:${e.id}`,
            name: e.name,
            steamId: "",
            entry: e,
            lastPlayed: lastPlayed,
            capsule: "",
            hero: "",
            logo: "",
            header: "",
            icon: e.icon
        };
    }

    function isSteam(id: string): bool {
        return /^(steam|com\.valvesoftware\.Steam)$/i.test(id);
    }

    // Runs a script from scripts/ with the python3 the package links there, or else the one
    // on PATH (a copy run from the source tree).
    function python(script: string): var {
        return ["sh", "-c", 'p="$(dirname "$1")/python3"; [ -x "$p" ] || p=python3; exec "$p" "$1"', "sh", Quickshell.shellPath(`scripts/${script}`)];
    }

    // The focused workspace has a full-screen window. Hyprland counts a maximized one too, so
    // a workspace whose windows are known to be only maximized doesn't count.
    function fullscreen(): bool {
        const ws = Hyprland.focusedMonitor?.activeWorkspace;
        if (!ws?.hasFullscreen)
            return false;
        const modes = ws.toplevels.values.map(t => t.lastIpcObject?.fullscreen ?? -1);
        return !(modes.includes(1) && !modes.includes(2));
    }

    function show(): void {
        // Not over a window that's full screen, such as a game already playing.
        if (fullscreen())
            return;
        screen = Hyprland.focusedMonitor?.name ?? "";
        // It takes the launcher's spot.
        Launcher.open = false;
        Lock.menuOpen = false;
        Overview.open = false;
        if (Displays.open)
            Displays.close();
        Owly.closeSend();
        Hyprland.refreshToplevels();
        steamList.running = true;
        open = true;
    }

    function toggle(): void {
        if (open)
            open = false;
        else
            show();
    }

    function on(s: ShellScreen): bool {
        return open && (screen === "" || s.name === screen);
    }

    // The window of a game that's running, or null.
    function windowOf(game: var): var {
        if (!game)
            return null;
        for (const t of Hyprland.toplevels.values) {
            const cls = t.lastIpcObject?.class ?? "";
            if (game.steamId) {
                if (GameGate.gameOf[t.address] === game.steamId || cls === `steam_app_${game.steamId}`)
                    return t;
            } else if (cls && DesktopEntries.heuristicLookup(cls)?.id === game.entry?.id) {
                return t;
            }
        }
        return null;
    }

    // Starts a game, or goes to it if it's running.
    function play(game: var): void {
        if (!game || starting)
            return;
        const w = windowOf(game);
        if (w) {
            open = false;
            Hyprland.dispatch(`hl.dsp.focus({window = "address:0x${w.address}"})`);
            return;
        }
        starting = game;
        startedAt = Date.now();
        if (game.steamId) {
            Quickshell.execDetached(["steam", "-silent", `steam://rungameid/${game.steamId}`]);
        } else {
            Launcher.used(game.entry.id);
            run(game.entry);
        }
    }

    // Starts a desktop entry; a Steam game's shortcut (steam steam://rungameid/N) with
    // -silent, so Steam starts in the tray rather than showing its window too.
    function run(entry: var): void {
        const cmd = Array.from(entry.command);
        const i = cmd.findIndex(a => /^steam:\/\/rungameid\//.test(a));
        if (i < 0 || cmd.includes("-silent")) {
            entry.execute();
            return;
        }
        cmd.splice(i, 0, "-silent");
        Quickshell.execDetached(entry.workingDirectory ? {
            command: cmd,
            workingDirectory: entry.workingDirectory
        } : cmd);
    }

    function holdDown(address: string): void {
        holding = true;
        holdAddress = address;
        holdStart = Date.now();
        hold = 0;
        hideHold.stop();
        holdTick.start();
    }

    // Let go: a tap opens or closes the menu, a longer hold gives up.
    function holdUp(): void {
        if (!holding)
            return;
        holding = false;
        holdTick.stop();
        // One on a cable can't be disconnected, so any press of it is a tap.
        if (Date.now() - holdStart < tapTime || holdAddress === "-")
            toggle();
        holdShown = false;
    }

    // The controller with this Bluetooth address, through BlueZ.
    function disconnect(address: string): void {
        const d = Bluetooth.devices.values.find(x => x.address.toUpperCase() === address);
        if (d)
            d.disconnect();
        else
            Quickshell.execDetached(["bluetoothctl", "disconnect", address]);
    }

    // Runs the indicator while held; only a controller on Bluetooth can be disconnected, so
    // one on a cable shows nothing.
    Timer {
        id: holdTick

        interval: 16
        repeat: true
        onTriggered: {
            const held = Date.now() - root.holdStart;
            if (held < root.tapTime || root.holdAddress === "-")
                return;
            root.hold = Math.min(1, held / root.holdTime);
            root.disconnected = false;
            root.holdShown = true;
            if (root.hold < 1)
                return;
            stop();
            root.holding = false;
            root.disconnect(root.holdAddress);
            root.disconnected = true;
            hideHold.restart();
        }
    }

    // Closes the menu once the game's window is up (or the vocabulary card took over), or
    // after a while if it never shows one.
    Timer {
        interval: 500
        repeat: true
        running: root.starting !== null
        onTriggered: {
            Hyprland.refreshToplevels();
            if (root.windowOf(root.starting) || GameGate.active || Date.now() - root.startedAt > 45000)
                root.open = false;
        }
    }

    onOpenChanged: if (!open)
        starting = null

    Timer {
        id: hideConnected

        interval: 2500
        onTriggered: root.connectedShown = false
    }

    // Says it's done for a moment, then goes.
    Timer {
        id: hideHold

        interval: 1200
        onTriggered: root.holdShown = false
    }

    Process {
        id: steamList

        command: root.python("steam-games.py")
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const list = JSON.parse(text);
                    if (Array.isArray(list))
                        root.steam = list;
                } catch (e) {}
            }
        }
    }

    // The controllers. Started again if it stops (a missing python3 just leaves it off).
    Process {
        id: reader

        running: true
        command: root.python("gamepad.py")
        stdout: SplitParser {
            onRead: line => {
                if (line.startsWith("pads "))
                    root.pads = parseInt(line.slice(5)) || 0;
                else if (line.startsWith("connected ")) {
                    root.connectedName = line.slice(10);
                    root.connectedShown = true;
                    hideConnected.restart();
                }
                else if (line.startsWith("guide ")) {
                    // Not over the lock screen or a game's vocabulary card.
                    if (!Lock.locked && !Lock.closing && !GameGate.active)
                        root.holdDown(line.slice(6));
                } else if (line === "guide-up")
                    root.holdUp();
                else if (root.open)
                    root.pad(line);
            }
        }
        onExited: code => {
            if (code !== 127)
                restart.restart();
        }
    }

    // Locking closes it.
    Connections {
        target: Lock

        function onClosingChanged(): void {
            if (Lock.closing)
                root.open = false;
        }

        function onLockedChanged(): void {
            if (Lock.locked)
                root.open = false;
        }
    }

    Timer {
        id: restart

        interval: 5000
        onTriggered: reader.running = true
    }

    Component.onCompleted: steamList.running = true

    IpcHandler {
        target: "games"

        function toggle(): void {
            root.toggle();
        }
        function open(): void {
            root.show();
        }
        function close(): void {
            root.open = false;
        }
        // For trying the menu without a controller: up down left right a b.
        function press(button: string): void {
            if (button === "guide")
                root.toggle();
            else if (root.open)
                root.pad(button);
        }
    }
}
