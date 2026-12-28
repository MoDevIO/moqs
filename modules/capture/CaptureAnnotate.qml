import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.config
import qs.services

// Draws on a screenshot picked with Shift held (Capture.annotating): it stays where it was
// taken, the rest of the screen dimmed, with the tools beside it. Enter copies and saves it
// like any other screenshot, Escape throws it away. Shift keeps lines to 45° steps and boxes
// and ellipses even.
Variants {
    model: Quickshell.screens

    PanelWindow {
        id: win

        required property ShellScreen modelData
        readonly property HyprlandMonitor monitor: Hyprland.monitorFor(modelData)
        // The screenshot's { file, screen, x, y, w, h }, if it was taken on this screen.
        readonly property var shot: Capture.annotating?.screen === modelData.name ? Capture.annotating : null

        // What the tools draw, as in Mark; `undone` is what undo took off, last first.
        property var marks: []
        property var undone: []
        property var current: null
        property string tool: "arrow"
        // Strings: a color kept in a mark would go on following the property it came from.
        property string colour: colours[0]
        property int size: 4
        property bool saving

        readonly property var tools: [
            { id: "pen", key: "P", icon: "\u{F03EB}", name: "Pen" },
            { id: "marker", key: "H", icon: "\u{F0652}", name: "Highlighter" },
            { id: "line", key: "L", icon: "\u{F0374}", name: "Line" },
            { id: "arrow", key: "A", icon: "\u{F005C}", name: "Arrow" },
            { id: "box", key: "R", icon: "\u{F0E5F}", name: "Rectangle" },
            { id: "ellipse", key: "E", icon: "\u{F0EA1}", name: "Ellipse" },
            { id: "text", key: "T", icon: "\u{F0284}", name: "Text" },
            { id: "pixelate", key: "X", icon: "\u{F013A}", name: "Pixelate" }
        ]
        readonly property var colours: ["#ff3b30", "#ff9f0a", "#ffd60a", "#30d158", "#0a84ff", "#ffffff", "#000000"]
        readonly property var sizes: [2, 4, 8]

        // What the button under the pointer does, shown in place of the hint.
        property string tip

        function add(mark: var): void {
            marks = marks.concat([mark]);
            undone = [];
        }

        function undo(): void {
            commitText();
            if (!marks.length)
                return;
            undone = undone.concat([marks[marks.length - 1]]);
            marks = marks.slice(0, -1);
        }

        function redo(): void {
            commitText();
            if (!undone.length)
                return;
            marks = marks.concat([undone[undone.length - 1]]);
            undone = undone.slice(0, -1);
        }

        function pickTool(id: string): void {
            commitText();
            tool = id;
        }

        // The text being typed becomes a mark; empty, it's dropped.
        function commitText(): void {
            if (!editor.visible)
                return;
            editor.visible = false;
            if (editor.text.trim())
                add({ tool: "text", colour: colour, size: size, points: [editor.x, editor.y], text: editor.text });
            editor.text = "";
            keys.forceActiveFocus();
        }

        // The drag's end, with Shift held: a multiple of 45° for lines, square for boxes.
        function constrained(x1: real, y1: real, x2: real, y2: real): var {
            const dx = x2 - x1;
            const dy = y2 - y1;
            if (tool === "line" || tool === "arrow") {
                const angle = Math.round(Math.atan2(dy, dx) / (Math.PI / 4)) * Math.PI / 4;
                const length = Math.hypot(dx, dy);
                return [x1 + Math.cos(angle) * length, y1 + Math.sin(angle) * length];
            }
            const side = Math.max(Math.abs(dx), Math.abs(dy));
            return [x1 + (dx < 0 ? -side : side), y1 + (dy < 0 ? -side : side)];
        }

        function save(): void {
            if (saving || photo.status !== Image.Ready)
                return;
            commitText();
            current = null;
            if (!marks.length) {
                Capture.annotated(null);
                return;
            }
            // At the screenshot's own resolution: the size asked for is multiplied by the scale.
            const scale = win.devicePixelRatio;
            saving = canvas.grabToImage(result => Capture.annotated(result), Qt.size(photo.implicitWidth / scale, photo.implicitHeight / scale));
        }

        screen: modelData
        visible: shot !== null
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "moqs-annotate"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        // Each screenshot starts empty; the tool, colour and size stay as they were.
        onShotChanged: {
            marks = [];
            undone = [];
            current = null;
            saving = false;
            tip = "";
            editor.visible = false;
            editor.text = "";
            if (shot)
                keys.forceActiveFocus();
        }

        Item {
            id: keys

            anchors.fill: parent
            focus: true

            Keys.onPressed: event => {
                event.accepted = true;
                const ctrl = event.modifiers & Qt.ControlModifier;
                if (event.key === Qt.Key_Escape) {
                    // Gives up the shape being drawn first.
                    if (win.current)
                        win.current = null;
                    else
                        Capture.discardAnnotation();
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || (ctrl && (event.key === Qt.Key_C || event.key === Qt.Key_S))) {
                    win.save();
                } else if (ctrl && (event.key === Qt.Key_Y || (event.key === Qt.Key_Z && event.modifiers & Qt.ShiftModifier))) {
                    win.redo();
                } else if (ctrl && event.key === Qt.Key_Z) {
                    win.undo();
                } else if (!ctrl) {
                    const picked = win.tools.find(t => t.key === event.text.toUpperCase());
                    if (picked)
                        win.pickTool(picked.id);
                    else if (event.key >= Qt.Key_1 && event.key < Qt.Key_1 + win.colours.length)
                        win.colour = win.colours[event.key - Qt.Key_1];
                }
            }
        }

        // The rest of the screen, dimmed as while picking.
        component Dim: Rectangle {
            color: Qt.alpha("#000000", 0.45)
        }

        Dim {
            width: win.width
            height: Math.max(0, canvas.y)
        }

        Dim {
            y: canvas.y + canvas.height
            width: win.width
            height: Math.max(0, win.height - y)
        }

        Dim {
            y: canvas.y
            width: Math.max(0, canvas.x)
            height: canvas.height
        }

        Dim {
            x: canvas.x + canvas.width
            y: canvas.y
            width: Math.max(0, win.width - x)
            height: canvas.height
        }

        // A click beside the picture only ends the text being typed.
        MouseArea {
            anchors.fill: parent
            onPressed: win.commitText()
        }

        // What is saved: the screenshot and the marks on it.
        Item {
            id: canvas

            x: (win.shot?.x ?? 0) - (win.monitor?.x ?? 0)
            y: (win.shot?.y ?? 0) - (win.monitor?.y ?? 0)
            width: win.shot?.w ?? 0
            height: win.shot?.h ?? 0
            clip: true

            Image {
                id: photo

                anchors.fill: parent
                source: win.shot ? `file://${win.shot.file}` : ""
                cache: false
            }

            Repeater {
                model: win.marks

                Mark {
                    required property var modelData

                    anchors.fill: parent
                    mark: modelData
                    picture: photo.source
                }
            }

            Mark {
                anchors.fill: parent
                visible: win.current !== null
                mark: win.current
                picture: photo.source
            }
        }

        Rectangle {
            x: canvas.x - 2
            y: canvas.y - 2
            width: canvas.width + 4
            height: canvas.height + 4
            color: "transparent"
            radius: Config.corner.bar
            border.width: 2
            border.color: Config.colours.active
        }

        MouseArea {
            id: drawing

            x: canvas.x
            y: canvas.y
            width: canvas.width
            height: canvas.height
            enabled: !win.saving
            cursorShape: win.tool === "text" ? Qt.IBeamCursor : Qt.CrossCursor

            onPressed: event => {
                if (win.tool === "text") {
                    // While typing, a click elsewhere only ends the text.
                    if (editor.visible) {
                        win.commitText();
                        return;
                    }
                    editor.x = event.x;
                    editor.y = event.y - editor.height / 2;
                    editor.visible = true;
                    editor.forceActiveFocus();
                    return;
                }
                const freehand = win.tool === "pen" || win.tool === "marker";
                win.current = { tool: win.tool, colour: win.colour, size: win.size, points: freehand ? [event.x, event.y] : [event.x, event.y, event.x, event.y] };
            }
            onPositionChanged: event => {
                const c = win.current;
                if (!c)
                    return;
                let points;
                if (c.tool === "pen" || c.tool === "marker")
                    points = c.points.concat([event.x, event.y]);
                else if (event.modifiers & Qt.ShiftModifier && c.tool !== "pixelate")
                    points = c.points.slice(0, 2).concat(win.constrained(c.points[0], c.points[1], event.x, event.y));
                else
                    points = [c.points[0], c.points[1], event.x, event.y];
                win.current = Object.assign({}, c, { points: points });
            }
            onReleased: {
                const c = win.current;
                win.current = null;
                if (!c)
                    return;
                // A click without a drag draws only a pen's dot.
                const [x1, y1, x2, y2] = c.points;
                if (c.tool === "pen" || c.tool === "marker" || Math.hypot(x2 - x1, y2 - y1) >= 3)
                    win.add(c);
            }
            onCanceled: win.current = null

            // Text being typed, looking as it will in Mark.
            TextEdit {
                id: editor

                visible: false
                color: win.colour
                selectByMouse: true
                font.family: Config.font.sans
                font.pixelSize: 12 + win.size * 3
                font.bold: true

                Keys.onEscapePressed: {
                    text = "";
                    win.commitText();
                }
                Keys.onPressed: event => {
                    // Shift+Enter starts a new line.
                    if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.ShiftModifier)) {
                        event.accepted = true;
                        win.commitText();
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -4
                    z: -1
                    color: "transparent"
                    radius: Config.corner.bar
                    border.width: 1
                    border.color: Qt.alpha(win.colour, 0.6)
                }
            }
        }

        component ToolButton: Rectangle {
            id: button

            property string icon
            property string name
            property bool picked

            signal clicked

            width: 32
            height: 32
            radius: Config.corner.inner
            opacity: enabled ? 1 : 0.35
            color: picked ? Config.colours.active : buttonArea.containsMouse ? Config.colours.buttonHover : "transparent"

            Text {
                anchors.centerIn: parent
                text: button.icon
                color: button.picked ? Config.colours.activeText : Config.colours.text
                font.family: Config.font.family
                font.pointSize: Config.font.icon
            }

            MouseArea {
                id: buttonArea

                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onContainsMouseChanged: win.tip = containsMouse ? button.name : ""
                onClicked: button.clicked()
            }
        }

        component Separator: Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 1
            height: 20
            color: Config.colours.buttonHover
        }

        // The tools: under the picture, above it, or inside at its bottom, where there's room.
        Rectangle {
            id: toolbar

            readonly property real below: canvas.y + canvas.height + 10
            readonly property real above: canvas.y - height - 10
            // The hint under or over the tools needs room too.
            readonly property real room: height + 10 + hint.height

            x: Math.max(8, Math.min(win.width - width - 8, canvas.x + (canvas.width - width) / 2))
            y: below + room < win.height - 8 ? below : above - hint.height - 6 > Config.bar.height ? above : Math.min(win.height, canvas.y + canvas.height) - height - 16
            width: row.width + 16
            height: 48
            radius: Config.corner.card
            color: Config.colours.card

            Surface {
                sunken: true
            }

            // Clicks between the buttons don't draw.
            MouseArea {
                anchors.fill: parent
            }

            Row {
                id: row

                anchors.centerIn: parent
                spacing: 4

                Repeater {
                    model: win.tools

                    ToolButton {
                        required property var modelData

                        icon: modelData.icon
                        name: `${modelData.name} (${modelData.key})`
                        picked: win.tool === modelData.id
                        onClicked: win.pickTool(modelData.id)
                    }
                }

                Separator {}

                Repeater {
                    model: win.colours

                    Item {
                        id: swatch

                        required property string modelData
                        required property int index

                        width: 24
                        height: 32

                        Rectangle {
                            anchors.centerIn: parent
                            width: win.colour === swatch.modelData ? 22 : 16
                            height: width
                            radius: Config.radius(width / 2)
                            color: swatch.modelData
                            border.width: 2
                            border.color: win.colour === swatch.modelData ? Config.colours.active : Config.colours.buttonHover
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onContainsMouseChanged: win.tip = containsMouse ? `Colour (${swatch.index + 1})` : ""
                            onClicked: win.colour = swatch.modelData
                        }
                    }
                }

                Separator {}

                Repeater {
                    model: win.sizes

                    ToolButton {
                        id: sizeButton

                        required property int modelData
                        required property int index

                        name: ["Thin", "Medium", "Thick"][index]
                        picked: win.size === modelData
                        onClicked: win.size = modelData

                        Rectangle {
                            anchors.centerIn: parent
                            width: 4 + sizeButton.modelData * 1.5
                            height: width
                            radius: width / 2
                            color: sizeButton.picked ? Config.colours.activeText : Config.colours.text
                        }
                    }
                }

                Separator {}

                ToolButton {
                    icon: "\u{F054C}"
                    name: "Undo (Ctrl+Z)"
                    enabled: win.marks.length > 0
                    onClicked: win.undo()
                }

                ToolButton {
                    icon: "\u{F044E}"
                    name: "Redo (Ctrl+Shift+Z)"
                    enabled: win.undone.length > 0
                    onClicked: win.redo()
                }

                ToolButton {
                    icon: "\u{F0156}"
                    name: "Discard (Esc)"
                    onClicked: Capture.discardAnnotation()
                }

                ToolButton {
                    icon: "\u{F012C}"
                    name: "Copy and save (Enter)"
                    onClicked: win.save()
                }
            }
        }

        // The hint, or the button under the pointer, on the tools' far side from the picture.
        Rectangle {
            id: hint

            readonly property bool under: toolbar.y === toolbar.below

            x: toolbar.x + (toolbar.width - width) / 2
            y: under ? toolbar.y + toolbar.height + 6 : toolbar.y - height - 6
            width: hintText.implicitWidth + 24
            height: hintText.implicitHeight + 10
            radius: Config.radius(height / 2)
            color: Config.colours.card

            Surface {
                sunken: true
            }

            Text {
                id: hintText

                anchors.centerIn: parent
                text: win.tip || (editor.visible ? "Enter ends the text · Shift+Enter for a new line · Esc drops it" : "Enter copies and saves · Ctrl+Z undoes · Shift for straight · Esc discards")
                color: Config.colours.subtext
                font.family: Config.font.family
                font.pointSize: Config.font.small
            }
        }
    }
}
