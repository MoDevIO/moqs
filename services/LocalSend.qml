pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// LocalSend (https://localsend.org), AirDrop's counterpart for Android, Windows and everything
// else on the same network. scripts/localsend.py speaks its protocol and runs only while it's
// needed; Owly switches it together with AirDrop and shows both as one.
Singleton {
    id: root

    // Set by Owly.
    property bool enabled
    property bool receiving
    // Nearby devices should be looked for.
    property bool browse
    // What others see; "" for the host name.
    property string name

    property string error: ""
    // Nearby devices: [{ via: "localsend", id, name, addr, port, protocol, type }]
    property var devices: []

    property bool sending: false
    signal accepted
    signal progressed(sent: real, total: real)
    // state: delivered, declined, failed
    signal finished(state: string, detail: string)

    readonly property bool wanted: enabled && (receiving || browse || sending)

    onWantedChanged: {
        error = "";
        if (wanted)
            start();
        else
            stop();
    }
    onReceivingChanged: tell({ cmd: "receive", on: receiving })
    onBrowseChanged: tell({ cmd: "browse", on: browse })
    // It's started again with the new name.
    onNameChanged: if (!sending) stop()

    // Files, or else links as one text.
    function send(device: var, files: var, urls: var): void {
        if (sending)
            return;
        const command = { cmd: "send", to: device, files, text: urls.join("\n") };
        // A helper started for this gets it once it's up.
        if (helper.ready)
            tell(command);
        else
            helper.queued = command;
        sending = true;
    }

    function start(): void {
        if (!helper.running)
            helper.running = true;
    }

    function stop(): void {
        if (!helper.running)
            return;
        helper.ready = false;
        helper.stopping = true;
        helper.running = false;
    }

    function tell(command: var): void {
        if (helper.ready)
            helper.write(JSON.stringify(command) + "\n");
    }

    function finish(state: string, detail: string): void {
        if (!sending)
            return;
        sending = false;
        finished(state, detail);
    }

    function handle(msg: var): void {
        switch (msg.event) {
        case "devices":
            devices = msg.devices.map(d => Object.assign({ via: "localsend" }, d));
            break;
        case "request":
            helper.asking = requestPrompt.createObject(root, {
                request: msg.id,
                command: notification(["-e", "-t", "60000", "-A", "accept=Accept", "-A", "decline=Decline"], `${msg.sender} wants to send`, `${list(msg.files)}\n${size(msg.size)}`)
            });
            break;
        case "withdrawn":
            if (helper.asking?.request === msg.id)
                helper.asking.close();
            break;
        case "received":
            received(msg);
            break;
        case "text":
            textPrompt.createObject(root, { message: msg.text, sender: msg.sender });
            break;
        case "accepted":
            accepted();
            break;
        case "progress":
            progressed(msg.sent, msg.total);
            break;
        case "sent":
            finish(msg.result, msg.detail);
            break;
        case "error":
            error = msg.message;
            break;
        }
    }

    function received(msg: var): void {
        const n = msg.files.length;
        const all = n + msg.missing;
        const title = msg.missing ? (n ? `Only ${n} of ${all} files received` : "Transfer cancelled") : n === 1 ? "File received" : `${n} files received`;
        Quickshell.execDetached(notification([], title, n ? list(msg.files) : `Nothing arrived from ${msg.sender}`));
    }

    // The first few, one a line.
    function list(files: var): string {
        const more = files.length - 4;
        return more > 1 ? `${files.slice(0, 4).join("\n")}\nand ${more} more` : files.join("\n");
    }

    function size(bytes: real): string {
        const units = ["B", "KB", "MB", "GB"];
        let i = 0;
        while (bytes >= 1000 && i < units.length - 1) {
            bytes /= 1000;
            i++;
        }
        return `${bytes.toFixed(i && bytes < 10 ? 1 : 0)} ${units[i]}`;
    }

    // The notify-send command. Names and texts come from other devices: the body takes markup
    // and backslash escapes, which they don't get to use.
    function notification(options: var, title: string, body: string): var {
        const plain = body.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\\/g, "\\\\");
        return ["notify-send", "-a", "LocalSend", "-i", "document-save", ...options, "--", title, plain];
    }

    Process {
        id: helper

        // Started and told what to do; commands before that would be lost.
        property bool ready: false
        property bool stopping: false
        // A send waiting for it to start.
        property var queued: null
        // The notification asking about an incoming transfer.
        property var asking: null

        // The python3 the package links in scripts/, or else the one on PATH.
        command: ["sh", "-c", 'p="$(dirname "$1")/python3"; [ -x "$p" ] || p=python3; exec "$p" "$@"', "sh", Quickshell.shellPath("scripts/localsend.py"), root.name, `${Quickshell.env("HOME")}/Downloads`, `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/moqs/localsend`]
        stdinEnabled: true

        onStarted: {
            ready = true;
            root.tell({ cmd: "receive", on: root.receiving });
            root.tell({ cmd: "browse", on: root.browse });
            if (queued)
                root.tell(queued);
            queued = null;
        }

        stdout: SplitParser {
            onRead: line => {
                try {
                    root.handle(JSON.parse(line));
                } catch (e) {
                    console.warn("localsend: bad event", e);
                }
            }
        }

        onExited: {
            const asked = stopping;
            ready = false;
            stopping = false;
            asking?.close();
            root.devices = [];
            // A send still waiting for a start goes with the next one.
            if (!queued)
                root.finish("failed", root.error || "Couldn't send");
            if (root.wanted) {
                restart.interval = asked ? 50 : 5000;
                restart.start();
            }
        }
    }

    Timer {
        id: restart

        onTriggered: if (root.wanted) root.start()
    }

    // Asks about an incoming transfer. Without an answer (it's dismissed or times out) it's
    // declined.
    Component {
        id: requestPrompt

        Process {
            id: ask

            required property string request
            property bool over: false

            // The transfer is off; SIGINT has notify-send take its notification along.
            function close(): void {
                over = true;
                ask.signal(2);
            }

            running: true
            stdout: StdioCollector {
                onStreamFinished: if (!ask.over) root.tell({ cmd: "answer", id: ask.request, accept: text.trim() === "accept" })
            }
            onExited: {
                if (helper.asking === ask)
                    helper.asking = null;
                destroy();
            }
        }
    }

    // A received text, to copy, or to open if it's a link.
    Component {
        id: textPrompt

        Process {
            id: prompt

            required property string message
            required property string sender
            readonly property bool link: /^https?:\/\/\S+$/.test(message.trim())

            running: true
            command: root.notification([...(link ? ["-A", "open=Open"] : []), "-A", "copy=Copy"], `${link ? "Link" : "Text"} from ${sender}`, message.slice(0, 500))
            stdout: StdioCollector {
                onStreamFinished: {
                    const action = text.trim();
                    if (action === "open")
                        Qt.openUrlExternally(prompt.message.trim());
                    else if (action === "copy")
                        // Through stdin: a long text doesn't fit an argument.
                        copier.createObject(root, { message: prompt.message });
                }
            }
            onExited: destroy()
        }
    }

    Component {
        id: copier

        Process {
            required property string message

            running: true
            command: ["wl-copy"]
            stdinEnabled: true
            onStarted: {
                write(message);
                stdinEnabled = false;
            }
            onExited: destroy()
        }
    }
}
