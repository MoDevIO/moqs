import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Pipewire
import qs.config

// The apps playing something, each with its own volume; a click on the icon mutes one.
ColumnLayout {
    id: root

    readonly property var streams: Pipewire.nodes.values.filter(n => n.type === PwNodeType.AudioOutStream && n.audio)

    function appName(node: var): string {
        const p = node.properties ?? {};
        return p["application.name"] || p["application.process.binary"] || node.description || node.name || "An app";
    }

    // What it plays, when that says more than the app's name.
    function media(node: var): string {
        const m = (node.properties ?? {})["media.name"] ?? "";
        return m && m !== appName(node) && !/^(playback|audio ?stream|audio-src|play)/i.test(m) ? m : "";
    }

    spacing: 8

    // Names and volumes are only there for nodes that are tracked.
    PwObjectTracker {
        objects: root.streams
    }

    Repeater {
        model: ScriptModel {
            values: root.streams
        }

        ColumnLayout {
            id: app

            required property PwNode modelData
            readonly property string playing: root.media(modelData)

            Layout.fillWidth: true
            spacing: 4

            Text {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                textFormat: Text.PlainText
                text: root.appName(app.modelData) + (app.playing ? ` · ${app.playing}` : "")
                elide: Text.ElideRight
                color: Config.colours.subtext
                font.family: Config.font.family
                font.pointSize: Config.font.small
            }

            Slider {
                Layout.fillWidth: true
                trackColour: Config.colours.button
                value: app.modelData.audio?.volume ?? 0
                dimmed: app.modelData.audio?.muted ?? false
                icon: dimmed || value === 0 ? "\u{F0581}" : "\u{F057E}"
                onMoved: v => {
                    if (app.modelData.audio) {
                        app.modelData.audio.muted = false;
                        app.modelData.audio.volume = v;
                    }
                }
                onIconClicked: if (app.modelData.audio) app.modelData.audio.muted = !app.modelData.audio.muted
            }
        }
    }
}
