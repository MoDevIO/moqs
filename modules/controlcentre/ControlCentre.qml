import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pipewire
import qs.config
import qs.services

// Hangs from the clock in the middle of the bar.
Item {
    id: root

    property bool open: false
    // Turned into the games menu (see Games), from a controller's Xbox button or
    // over IPC; it grows out of the bar as this if the panel wasn't open, and turns back into
    // the panel when closed if it was.
    property bool games: false
    // Which list's popover is up: "", "wifi", "bluetooth", "airdrop", "power", "audio",
    // "awake", "capture", "look", "clipboard" or "updates".
    property string expanded: ""
    // A popover is up; it's its own window, so the pointer leaving for it mustn't close this.
    readonly property bool popupOpen: popover.visible
    // Opened from elsewhere in the bar (the update status): the pointer isn't over the panel,
    // so it stays open until the details close, rather than when the pointer moves.
    property bool holdOpen

    // Opens the list named from its chevron, where it was clicked; again closes it.
    // Without a click on the chevron itself, it opens from the chevron's middle.
    function toggle(name: string, button: Item, centred: bool): void {
        if (expanded === name && popover.visible) {
            popover.close();
            return;
        }
        // The list first, so the popover opens at its size.
        expanded = name;
        const at = centred ? Qt.point(button.width / 2, button.height / 2) : button.clickPos;
        popover.openAt(button, at.x, at.y);
    }

    // Opens the panel with the update details up, e.g. from the bar's snowflake. Once the
    // panel has grown, so the details open where it ends up.
    function showUpdates(): void {
        const wasOpen = open;
        open = true;
        holdOpen = true;
        if (expanded === "updates" && popover.visible)
            return;
        if (wasOpen)
            toggle("updates", updatesSpot, true);
        else
            showUpdatesLater.restart();
    }

    Timer {
        id: showUpdatesLater

        interval: 300
        onTriggered: if (root.open)
            root.toggle("updates", updatesSpot, true)
    }

    readonly property real targetWidth: games ? Config.games.width + Config.controlCentre.padding * 2 : open ? Config.controlCentre.width : 0
    readonly property real targetHeight: games ? gamesView.implicitHeight + Config.controlCentre.padding * 2 : open ? content.implicitHeight : 0

    readonly property PwNode sink: Pipewire.defaultAudioSink
    readonly property BluetoothAdapter adapter: Bluetooth.defaultAdapter
    readonly property var wifi: Networking.devices.values.filter(d => d.type === DeviceType.Wifi)
    readonly property string ssid: {
        for (const dev of wifi)
            for (const net of dev.networks.values)
                if (net.connected)
                    return net.name;
        return "";
    }
    readonly property var btConnected: adapter?.devices.values.filter(d => d.connected) ?? []

    onGamesChanged: if (games) {
        expanded = "";
        popover.close();
    }

    onOpenChanged: {
        if (!open) {
            holdOpen = false;
            expanded = "";
            popover.close();
        }
        if (open) {
            Brightness.refresh();
            PowerProfiles.refresh();
            // Before the look list opens: a popover that grows while opening is drawn stretched.
            Themes.refresh();
        }
    }

    width: targetWidth
    height: targetHeight
    visible: width > 0 && height > 0

    Behavior on width {
        Anim {}
    }

    Behavior on height {
        Anim {}
    }

    // Keeps the clipboard list current while the panel is open.
    Binding {
        target: Clipboard
        property: "active"
        value: true
        when: root.open
    }

    PwObjectTracker {
        objects: [root.sink]
    }

    Background {
        anchors.fill: parent
    }

    // Where the update details open from, for the bar's snowflake: they hang centred over the
    // panel (a popover grows down and to the left).
    Item {
        id: updatesSpot

        x: parent.width / 2 + popover.contentWidth / 2
        y: Config.controlCentre.padding
    }

    // Content keeps its full width while the panel animates, so it doesn't reflow.
    Item {
        anchors.fill: parent
        clip: true

        ColumnLayout {
            id: content

            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            width: Config.controlCentre.width - Config.controlCentre.padding * 2
            spacing: Config.controlCentre.spacing
            opacity: root.open && !root.games ? 1 : 0
            visible: opacity > 0
            enabled: !root.games

            Behavior on opacity {
                Anim {}
            }

            Item {
                implicitHeight: Config.controlCentre.padding - Config.controlCentre.spacing
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 2
                uniformCellWidths: true
                rowSpacing: Config.controlCentre.spacing
                columnSpacing: Config.controlCentre.spacing

                Tile {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    checked: Networking.wifiEnabled
                    enabled: Networking.wifiHardwareEnabled
                    icon: checked ? "\u{F05A9}" : "\u{F05AA}"
                    title: "Wi-Fi"
                    subtitle: !checked ? "Off" : root.ssid || "Not connected"
                    expanded: root.expanded === "wifi"
                    onClicked: Networking.wifiEnabled = !Networking.wifiEnabled
                    onExpandClicked: root.toggle("wifi", expandButton)
                }

                Tile {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    checked: root.adapter?.enabled ?? false
                    enabled: root.adapter !== null
                    icon: checked ? "\u{F00AF}" : "\u{F00B2}"
                    title: "Bluetooth"
                    subtitle: !root.adapter ? "No adapter" : !checked ? "Off" : root.btConnected.length === 0 ? "Not connected" : root.btConnected.map(d => d.name).join(", ")
                    expanded: root.expanded === "bluetooth"
                    onClicked: root.adapter.enabled = !root.adapter.enabled
                    onExpandClicked: root.toggle("bluetooth", expandButton)
                }

                Tile {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    checked: Owly.receiving
                    icon: "\u{F0003}"
                    title: "AirDrop"
                    subtitle: Owly.problem || (!Owly.available ? "Radio unavailable" : !checked ? "Off" : Owly.radioUp ? "Receiving" : "LocalSend only")
                    expanded: root.expanded === "airdrop"
                    onClicked: Owly.setReceiving(!Owly.receiving)
                    onExpandClicked: root.toggle("airdrop", expandButton)
                }

                // White unless on the default, balanced; click cycles through the profiles.
                Tile {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    enabled: PowerProfiles.available
                    checked: PowerProfiles.available && PowerProfiles.profile !== "balanced"
                    icon: PowerProfiles.icon(PowerProfiles.profile)
                    title: "Power"
                    subtitle: PowerProfiles.available ? PowerProfiles.name(PowerProfiles.profile) : "Unavailable"
                    expanded: root.expanded === "power"
                    onClicked: PowerProfiles.cycle()
                    onExpandClicked: root.toggle("power", expandButton)
                }
            }

            // Switches, then tools; those with a chevron have more behind it.
            GridLayout {
                Layout.fillWidth: true
                columns: 3
                uniformCellWidths: true
                rowSpacing: Config.controlCentre.spacing
                columnSpacing: Config.controlCentre.spacing

                // New notifications go to the centre without popping up.
                SmallTile {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    checked: Notifs.dnd
                    icon: checked ? "\u{F009B}" : "\u{F009A}"
                    label: checked && Notifs.unseen ? `${Notifs.unseen} waiting` : "Do not disturb"
                    onClicked: Notifs.setDnd(!Notifs.dnd)
                }

                // The screen stays on; how long is behind the chevron.
                SmallTile {
                    id: awakeTile

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    checked: KeepAwake.on
                    icon: "\u{F0176}"
                    label: KeepAwake.until ? KeepAwake.status : "Keep awake"
                    expandable: true
                    expanded: root.expanded === "awake"
                    onClicked: KeepAwake.toggle()
                    onExpandClicked: root.toggle("awake", awakeTile, true)
                }

                // Warmer colours from sunset to sunrise; a click overrides until the next one.
                SmallTile {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    available: NightLight.available
                    checked: NightLight.active
                    icon: "\u{F0594}"
                    label: "Night light"
                    onClicked: NightLight.toggle()
                }

                // A region screenshot, or the list of captures; while recording, stops it.
                SmallTile {
                    id: captureTile

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    checked: Capture.recording
                    icon: Capture.recording ? "\u{F0666}" : "\u{F0100}"
                    label: Capture.recording ? `Stop ${Capture.elapsed}` : "Capture"
                    expandable: true
                    expanded: root.expanded === "capture"
                    onClicked: {
                        if (Capture.recording) {
                            Capture.stop();
                        } else {
                            root.open = false;
                            Capture.screenshot("pick");
                        }
                    }
                    onExpandClicked: root.toggle("capture", captureTile, true)
                }

                // The history; the whole tile opens it.
                SmallTile {
                    id: clipboardTile

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    available: Clipboard.available
                    icon: "\u{F014C}"
                    label: "Clipboard"
                    onClicked: root.toggle("clipboard", clipboardTile, true)
                }

                // Workspace style, visualizer and theme: set once in a while, so together.
                SmallTile {
                    id: lookTile

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    icon: "\u{F03D8}"
                    label: "Look"
                    onClicked: root.toggle("look", lookTile, true)
                }
            }

            // Volume, with the outputs and each app's own volume behind the chevron.
            RowLayout {
                Layout.fillWidth: true
                spacing: 4

                Slider {
                    Layout.fillWidth: true
                    value: root.sink?.audio?.volume ?? 0
                    dimmed: root.sink?.audio?.muted ?? false
                    icon: dimmed || value === 0 ? "\u{F0581}" : "\u{F057E}"
                    onMoved: v => {
                        if (root.sink?.audio) {
                            root.sink.audio.muted = false;
                            root.sink.audio.volume = v;
                        }
                    }
                    onIconClicked: if (root.sink?.audio) root.sink.audio.muted = !root.sink.audio.muted
                }

                ExpandButton {
                    id: audioButton

                    expanded: root.expanded === "audio" && popover.visible
                    onClicked: root.toggle("audio", audioButton)
                }
            }

            Slider {
                Layout.fillWidth: true
                value: Brightness.value
                icon: "\u{F00DF}"
                onMoved: v => Brightness.set(v)
            }

            NowPlaying {
                Layout.fillWidth: true
            }

            Item {
                implicitHeight: Config.controlCentre.padding - Config.controlCentre.spacing
            }
        }
    }

    // The games menu, at its full width while the panel morphs into it.
    Item {
        anchors.fill: parent
        clip: true

        GamesView {
            id: gamesView

            anchors.top: parent.top
            anchors.topMargin: Config.controlCentre.padding
            anchors.horizontalCenter: parent.horizontalCenter
            width: Config.games.width
            active: root.games
            opacity: root.games ? 1 : 0
            visible: opacity > 0
            enabled: root.games

            Behavior on opacity {
                Anim {}
            }
        }
    }

    // The lists behind the chevrons, one at a time.
    Popover {
        id: popover

        onVisibleChanged: if (!visible && !reopening) {
            root.expanded = "";
            root.holdOpen = false;
        }

        Loader {
            width: parent.width
            sourceComponent: ({ wifi: wifiList, bluetooth: bluetoothList, airdrop: airdropList, power: powerList, awake: awakeList, look: lookList, capture: captureList, audio: audioList, clipboard: clipboardList, updates: updatesPanel })[root.expanded] ?? null
        }
    }

    Component {
        id: wifiList

        WifiList {
            color: "transparent"
            active: true
            devices: root.wifi
        }
    }

    Component {
        id: bluetoothList

        BluetoothList {
            color: "transparent"
            active: true
            adapter: root.adapter
        }
    }

    Component {
        id: airdropList

        AirDropList {
            color: "transparent"
            active: true
            onPicked: device => {
                Owly.pick(device);
                root.open = false;
            }
        }
    }

    Component {
        id: powerList

        PowerProfileList {
            color: "transparent"
            onPicked: popover.close()
        }
    }

    Component {
        id: awakeList

        KeepAwakeList {
            onPicked: popover.close()
        }
    }

    Component {
        id: lookList

        LookList {
            onPicked: popover.close()
        }
    }

    Component {
        id: captureList

        CaptureList {
            color: "transparent"
            onPicked: root.open = false
        }
    }

    Component {
        id: audioList

        AudioOutputList {
            onPicked: popover.close()
        }
    }

    Component {
        id: updatesPanel

        UpdatesPanel {}
    }

    Component {
        id: clipboardList

        ClipboardList {
            onPicked: root.open = false
        }
    }

    component Anim: NumberAnimation {
        duration: Config.motion.panel
        easing.type: Easing.OutCubic
    }
}
