pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.config

// Behaviour settings from settings.json next to shell.qml:
//   { "dragToOpen": { "notifications": false, "music": true, "matrix": true },
//     "launcher": { "search": "https://duckduckgo.com/?q=%s" }, "lock": { "pam": "login" },
//     "updates": { "flake": "/home/me/nixos-config", "host": "laptop" },
//     "capture": { "ocr": ["eng", "deu"] },
//     "vocab": { "tokenCommand": "cat ~/.config/moqs/vocab-token" },
//     "themeFolder": "~/moqs-themes", "wallpaper": "~/.config/hypr/background.jpg" }
// dragToOpen: the corner's panel is pulled out of the border, like the dashboard, instead
// of opening when the pointer reaches the corner.
// launcher.search: the launcher's web search ("?…"), %s standing for the query. Without
// it, Config.launcher.search.
// lock.pam: the PAM service (a file in /etc/pam.d) the lock screen checks passwords with.
// updates: the system flake the shell updates and rebuilds (from the bar's snowflake), and its
// nixosConfigurations name (this machine's hostname without one); see Updates.
// capture.ocr: the languages Capture's "Copy text" reads, tesseract's codes; English and
// German without it.
// vocab.token, or vocab.tokenCommand printing it on its first line: your account's API token for
// the vocabulary (made in its web app, vocabulum.lat: Account settings → API tokens; see Vocab).
// vocab.server: where its API is; the web app's own (defaultVocabServer) without it, once there's
// a token. An old moqs-vocab server (http://worker-03) works too.
// themeFolder: the folder whose folders are themes, picked in the control centre (see Themes).
// wallpaper: the image set with awww while no theme (or a theme without a background) is on;
// the shell's own background.jpg without it.
Singleton {
    id: root

    readonly property alias dragToOpen: settings.dragToOpen
    readonly property string search: settings.launcher.search.includes("%s") ? settings.launcher.search : Config.launcher.search
    readonly property string lockPam: settings.lock.pam || "login"
    readonly property string updatesFlake: settings.updates.flake
    readonly property string updatesHost: settings.updates.host
    readonly property string ocrLanguages: Array.from(settings.capture.ocr ?? []).join("+") || "eng+deu"
    readonly property string themeFolder: settings.themeFolder
    readonly property string wallpaper: settings.wallpaper
    readonly property string defaultVocabServer: "https://cvubjksecohlryzrztfg.supabase.co/functions/v1/api"
    readonly property string vocabServer: (settings.vocab.server.trim() || (vocabToken ? defaultVocabServer : "")).replace(/\/+$/, "")
    readonly property string vocabToken: (settings.vocab.token || (settings.vocab.tokenCommand ? commandToken : "")).trim()
    // What vocab.tokenCommand printed.
    property string commandToken

    FileView {
        path: Quickshell.shellPath("settings.json")
        watchChanges: true
        printErrors: false
        onFileChanged: reload()

        JsonAdapter {
            id: settings

            property JsonObject dragToOpen: JsonObject {
                property bool notifications
                property bool music
                property bool matrix
            }

            property JsonObject launcher: JsonObject {
                property string search
            }

            property JsonObject lock: JsonObject {
                property string pam
            }

            property JsonObject updates: JsonObject {
                property string flake
                property string host
            }

            property string themeFolder
            property string wallpaper

            property JsonObject capture: JsonObject {
                property var ocr: []
            }

            property JsonObject vocab: JsonObject {
                property string server
                property string token
                property string tokenCommand

                // Set the command here: a binding on it would update only after this handler runs.
                onTokenCommandChanged: {
                    if (!tokenCommand)
                        return;
                    tokenProc.command = ["sh", "-c", tokenCommand];
                    tokenProc.running = true;
                }
            }
        }
    }

    Process {
        id: tokenProc

        stdout: StdioCollector {
            onStreamFinished: root.commandToken = text.split("\n")[0].trim()
        }
    }
}
