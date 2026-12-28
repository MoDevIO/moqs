pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.config

// Screenshots and screen recordings, from the control centre's Capture tile. What to take is
// picked on CaptureSelect, a dimmed layer over the focused screen: a click takes the window
// under the pointer, a drag a region, Space the whole screen. A screenshot (grim) is copied
// and saved to Config.capture.dir, with Shift held while picking after drawing on it
// (CaptureAnnotate); a recording (wf-recorder) is saved there as an mp4 when
// stopped. Text (tesseract, in Settings.ocrLanguages, those of them installed) is read from
// a screenshot taken at twice the size, which it reads better, and copied. Over IPC:
//   qs ipc call capture screenshot pick     (also screen, window: the active one)
//   qs ipc call capture text pick           (also screen, window)
//   qs ipc call capture record pick         (also screen; record again stops it)
//   qs ipc call capture stop
Singleton {
    id: root

    readonly property string dir: Config.capture.dir.replace(/^~/, Quickshell.env("HOME"))
    // wf-recorder and tesseract are installed.
    property bool canRecord: true
    property bool canRead: true
    readonly property bool recording: recorder.running
    property real since
    property real now: Date.now()
    property string recordingPath
    readonly property string elapsed: {
        const s = Math.max(0, Math.floor((now - since) / 1000));
        return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
    }

    // CaptureSelect is up on `selectScreen`, for a "screenshot" or a "record".
    property bool selecting
    property string selectFor
    property string selectScreen

    function stamp(): string {
        return Qt.formatDateTime(new Date(), "yyyy-MM-dd_HH-mm-ss");
    }

    // "x,y wxh" in the layout's logical pixels, as grim and wf-recorder take it.
    function geometry(x: real, y: real, w: real, h: real): string {
        return `${Math.round(x)},${Math.round(y)} ${Math.round(w)}x${Math.round(h)}`;
    }

    function screenGeometry(): string {
        const m = Hyprland.focusedMonitor;
        if (!m)
            return "";
        return geometry(m.x, m.y, m.width / (m.scale || 1), m.height / (m.scale || 1));
    }

    // Runs a capture (a function) once the control centre it was picked in is off the screen.
    function afterPanel(run: var): void {
        panelGone.run = run;
        panelGone.restart();
    }

    Timer {
        id: panelGone

        property var run: null

        interval: 400
        onTriggered: {
            const r = run;
            run = null;
            r?.();
        }
    }

    function screenshot(mode: string): void {
        if (mode === "screen") {
            take(screenGeometry());
        } else if (mode === "window") {
            Hyprland.refreshToplevels();
            const w = Hyprland.activeToplevel?.lastIpcObject;
            take(w?.at && w?.size ? geometry(w.at[0], w.at[1], w.size[0], w.size[1]) : screenGeometry());
        } else {
            pick("screenshot");
        }
    }

    // Reads the text in a picked region, the screen or the active window, and copies it.
    function text(mode: string): void {
        if (mode === "screen") {
            read(screenGeometry());
        } else if (mode === "window") {
            Hyprland.refreshToplevels();
            const w = Hyprland.activeToplevel?.lastIpcObject;
            read(w?.at && w?.size ? geometry(w.at[0], w.at[1], w.size[0], w.size[1]) : screenGeometry());
        } else {
            pick("text");
        }
    }

    function read(g: string): void {
        if (!g || ocr.running)
            return;
        ocr.command = ["sh", "-c", `have=$(tesseract --list-langs 2>/dev/null | tail -n +2)
langs=$(for l in $(echo "$2" | tr "+" " "); do printf "%s\\n" "$have" | grep -qx "$l" && echo "$l"; done | paste -sd+)
grim -s 2 -g "$1" - | tesseract stdin stdout -l "\${langs:-eng}" 2>/dev/null`, "sh", g, Settings.ocrLanguages];
        ocr.running = true;
    }

    function record(mode: string): void {
        if (recording) {
            stop();
            return;
        }
        if (mode === "screen")
            startRecording(screenGeometry());
        else
            pick("record");
    }

    function pick(purpose: string): void {
        // Not over a screenshot being drawn on, unless its screen is gone.
        if (annotating) {
            if (Quickshell.screens.some(s => s.name === annotating.screen))
                return;
            discardAnnotation();
        }
        Hyprland.refreshToplevels();
        selectFor = purpose;
        selectScreen = Hyprland.focusedMonitor?.name ?? "";
        selecting = true;
    }

    // From CaptureSelect: the geometry picked, or "" for none, on which screen, and whether
    // to draw on the screenshot before it's saved.
    function picked(g: string, screen: string, annotate: bool): void {
        selecting = false;
        if (!g)
            return;
        pending = g;
        pendingScreen = annotate && selectFor === "screenshot" ? screen : "";
        // Once the dimmed layer is off the screen.
        afterSelect.restart();
    }

    property string pending
    // The screen to draw on the screenshot on, or "" to save it as it is.
    property string pendingScreen

    Timer {
        id: afterSelect

        interval: 250
        onTriggered: {
            if (root.selectFor === "record")
                root.startRecording(root.pending);
            else if (root.selectFor === "text")
                root.read(root.pending);
            else if (root.pendingScreen)
                root.takeForAnnotation(root.pending, root.pendingScreen);
            else
                root.take(root.pending);
        }
    }

    function take(g: string): void {
        if (!g || shot.running)
            return;
        const file = `${dir}/Screenshot_${stamp()}.png`;
        shot.file = file;
        shot.command = ["sh", "-c", 'mkdir -p "$1" && grim -g "$3" "$2" && wl-copy --type image/png < "$2"', "sh", dir, file, g];
        shot.running = true;
    }

    // The screenshot being drawn on, on CaptureAnnotate: { file, screen, x, y, w, h }, the
    // place in the layout; the file is a temporary one.
    property var annotating: null

    function takeForAnnotation(g: string, screen: string): void {
        if (!g || draft.running || annotating)
            return;
        const [x, y, w, h] = g.split(/[ ,x]/).map(Number);
        const file = `${Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"}/moqs-annotate-${Date.now()}.png`;
        draft.taken = { file: file, screen: screen, x: x, y: y, w: w, h: h };
        draft.command = ["grim", "-g", g, file];
        draft.running = true;
    }

    function discardAnnotation(): void {
        if (annotating)
            Quickshell.execDetached(["rm", "-f", annotating.file]);
        annotating = null;
    }

    // From CaptureAnnotate: the picture drawn on (an ItemGrabResult), or null if nothing was
    // drawn. Copied and saved as any screenshot.
    function annotated(result: var): void {
        const from = annotating?.file;
        if (!from)
            return;
        // Written over the temporary file, which the command then moves into place.
        const written = !result || result.saveToFile(from);
        annotating = null;
        const file = `${dir}/Screenshot_${stamp()}.png`;
        shot.file = file;
        shot.command = written ? ["sh", "-c", 'mkdir -p "$1" && mv "$3" "$2" && wl-copy --type image/png < "$2"', "sh", dir, file, from] : ["false"];
        shot.running = true;
    }

    Process {
        id: draft

        property var taken

        onExited: code => {
            if (code === 0)
                root.annotating = taken;
            else
                Quickshell.execDetached(["notify-send", "-a", "Screenshot", "-i", "dialog-error", "Couldn't take the screenshot"]);
        }
    }

    function startRecording(g: string): void {
        if (!g || recording)
            return;
        recordingPath = `${dir}/Recording_${stamp()}.mp4`;
        recorder.command = ["sh", "-c", 'mkdir -p "$1" && exec wf-recorder -g "$3" -f "$2"', "sh", dir, recordingPath, g];
        since = Date.now();
        recorder.running = true;
    }

    function stop(): void {
        if (recording)
            recorder.signal(2);
    }

    // Says where it went; its buttons open the file or the folder. Separate, so waiting for
    // a click on them doesn't hold up the next capture.
    function announce(app: string, title: string, file: string, image: bool): void {
        Quickshell.execDetached(["sh", "-c", `action=$(notify-send -a "$1" -i "$3" ${image ? '-h "string:image-path:$2"' : ""} -A default=Open -A folder="Show in folder" "$4" "$(basename "$2")")
case "$action" in default) xdg-open "$2" ;; folder) xdg-open "$(dirname "$2")" ;; esac`, "sh", app, file, image ? file : "video-x-generic", title]);
    }

    Process {
        id: shot

        property string file

        onExited: code => {
            if (code === 0)
                root.announce("Screenshot", "Screenshot copied and saved", file, true);
            else
                Quickshell.execDetached(["notify-send", "-a", "Screenshot", "-i", "dialog-error", "Couldn't take the screenshot"]);
        }
    }

    // The text read: copied, and shown in a notification.
    Process {
        id: ocr

        stdout: StdioCollector {
            id: ocrOut
        }

        onExited: code => {
            const text = ocrOut.text.replace(/[ \t]+\n/g, "\n").replace(/\n{3,}/g, "\n\n").trim();
            if (code !== 0) {
                Quickshell.execDetached(["notify-send", "-a", "Text", "-i", "dialog-error", "Couldn't read the text", "Is tesseract installed?"]);
            } else if (!text) {
                Quickshell.execDetached(["notify-send", "-a", "Text", "-i", "edit-copy", "No text found"]);
            } else {
                Quickshell.execDetached(["wl-copy", "--", text]);
                Quickshell.execDetached(["notify-send", "-a", "Text", "-i", "edit-copy", `Text copied · ${text.split(/\s+/).length} words`, Markup.plain(text.length > 300 ? `${text.slice(0, 300)}…` : text)]);
            }
        }
    }

    Process {
        id: recorder

        onExited: code => {
            if (Date.now() - root.since < 1000)
                Quickshell.execDetached(["notify-send", "-a", "Recording", "-i", "dialog-error", "Couldn't record the screen"]);
            else
                root.announce("Recording", "Recording saved", root.recordingPath, false);
        }
    }

    Timer {
        running: root.recording
        repeat: true
        interval: 500
        onTriggered: root.now = Date.now()
    }

    Process {
        running: true
        command: ["sh", "-c", "command -v wf-recorder"]
        onExited: code => root.canRecord = code === 0
    }

    Process {
        running: true
        command: ["sh", "-c", "command -v tesseract"]
        onExited: code => root.canRead = code === 0
    }

    IpcHandler {
        target: "capture"

        function screenshot(mode: string): void {
            root.screenshot(mode || "pick");
        }

        function text(mode: string): void {
            root.text(mode || "pick");
        }

        function record(mode: string): void {
            root.record(mode || "pick");
        }

        function stop(): void {
            root.stop();
        }
    }
}
