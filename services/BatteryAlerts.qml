pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.UPower

// Warns when the battery runs low: a notification at 15% and another at 5%, each once and
// staying until dismissed, until the laptop is plugged in or the battery is back above it. Also the time left (to
// empty, or to full while charging) and the level icon, for the bar's and the lock screen's battery.
Singleton {
    id: root

    readonly property UPowerDevice device: UPower.displayDevice
    readonly property bool laptop: device?.isLaptopBattery ?? false
    readonly property real level: device?.percentage ?? 1
    readonly property bool onBattery: UPower.onBattery
    // battery-outline, battery-10 .. battery-90, battery
    readonly property list<int> discharging: [0xF008E, 0xF007A, 0xF007B, 0xF007C, 0xF007D, 0xF007E, 0xF007F, 0xF0080, 0xF0081, 0xF0082, 0xF0079]
    // battery-charging-outline, battery-charging-10 .. battery-charging-100
    readonly property list<int> charging: [0xF089F, 0xF089C, 0xF0086, 0xF0087, 0xF0088, 0xF089D, 0xF0089, 0xF089E, 0xF008A, 0xF008B, 0xF0085]
    // The glyph for the level, in tens, with a bolt while plugged in.
    readonly property string icon: String.fromCodePoint((onBattery ? discharging : charging)[Math.round(level * 10)])

    // Hours and minutes left, or "" while UPower doesn't know yet.
    readonly property string timeLeft: {
        const secs = onBattery ? device?.timeToEmpty ?? 0 : device?.timeToFull ?? 0;
        if (!secs || secs < 60)
            return "";
        const min = Math.round(secs / 60);
        return `${Math.floor(min / 60)}:${String(min % 60).padStart(2, "0")}`;
    }

    property bool warnedLow
    property bool warnedCritical

    function check(): void {
        if (!laptop)
            return;
        if (!onBattery || level > 0.18) {
            warnedLow = false;
            warnedCritical = false;
        } else if (level > 0.07) {
            warnedCritical = false;
        }
        if (!onBattery)
            return;
        const left = timeLeft ? `About ${timeLeft} h left. ` : "";
        if (level <= 0.05 && !warnedCritical) {
            warnedCritical = true;
            warnedLow = true;
            Quickshell.execDetached(["notify-send", "-a", "Battery", "-u", "critical", "-i", "battery-caution", `Battery at ${Math.round(level * 100)}%`, `${left}Plug in now, or save your work.`]);
        } else if (level <= 0.15 && !warnedLow) {
            warnedLow = true;
            Quickshell.execDetached(["notify-send", "-a", "Battery", "-u", "critical", "-i", "battery-low", `Battery at ${Math.round(level * 100)}%`, `${left}Time to plug in.`]);
        }
    }

    onLevelChanged: check()
    onOnBatteryChanged: check()
    Component.onCompleted: check()
}
