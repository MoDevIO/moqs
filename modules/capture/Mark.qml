import QtQuick
import QtQuick.Shapes
import qs.config

// One annotation over a screenshot (CaptureAnnotate), filling the picture's area:
// { tool, colour, size, points: [x, y, x, y, …] } in its coordinates, the points being the
// whole stroke for a pen or marker and the drag's two ends for the rest; text has { text }
// at its first point. `picture` is the screenshot, which pixelate reads again coarsely.
Item {
    id: root

    required property var mark
    property url picture

    readonly property string tool: mark?.tool ?? ""
    readonly property var p: mark?.points ?? [0, 0, 0, 0]
    readonly property real size: mark?.size ?? 1
    readonly property color colour: mark?.colour ?? "transparent"
    // The box dragged, whichever way.
    readonly property rect box: Qt.rect(Math.min(p[0], p[2] ?? 0), Math.min(p[1], p[3] ?? 0), Math.abs((p[2] ?? 0) - p[0]), Math.abs((p[3] ?? 0) - p[1]))

    // The arrow's head: its tip, and the two corners behind it.
    readonly property var head: {
        const [x1, y1, x2, y2] = p;
        const length = Math.hypot(x2 - x1, y2 - y1);
        const h = Math.min(length, 8 + size * 3);
        const ux = length ? (x2 - x1) / length : 0;
        const uy = length ? (y2 - y1) / length : 0;
        return { x: x2 - ux * h, y: y2 - uy * h, w: h * 0.5, ux: ux, uy: uy };
    }

    // A pen's points joined by curves through the middle of each step, so it isn't jagged.
    function stroke(p: var): string {
        let d = `M ${p[0]} ${p[1]}`;
        for (let i = 2; i + 3 < p.length; i += 2)
            d += ` Q ${p[i]} ${p[i + 1]} ${(p[i] + p[i + 2]) / 2} ${(p[i + 1] + p[i + 3]) / 2}`;
        // A dot is a line too short to see, with round ends.
        const n = p.length;
        return d + (n > 2 ? ` L ${p[n - 2]} ${p[n - 1]}` : ` L ${p[0] + 0.1} ${p[1]}`);
    }

    readonly property string path: {
        const b = box;
        switch (tool) {
        case "pen":
        case "marker":
            return stroke(p);
        case "line":
            return `M ${p[0]} ${p[1]} L ${p[2]} ${p[3]}`;
        case "arrow":
            return `M ${p[0]} ${p[1]} L ${head.x} ${head.y}`;
        case "box":
            return `M ${b.x} ${b.y} h ${b.width} v ${b.height} h ${-b.width} Z`;
        case "ellipse":
            return `M ${b.x} ${b.y + b.height / 2} a ${b.width / 2} ${b.height / 2} 0 1 0 ${b.width} 0 a ${b.width / 2} ${b.height / 2} 0 1 0 ${-b.width} 0 Z`;
        }
        return "";
    }

    Shape {
        anchors.fill: parent
        visible: root.path !== ""
        preferredRendererType: Shape.CurveRenderer
        // Flattened before it's made see-through, or a stroke crossing itself gets darker.
        opacity: root.tool === "marker" ? 0.4 : 1
        layer.enabled: root.tool === "marker"
        layer.textureSize: Qt.size(width * 2, height * 2)

        ShapePath {
            strokeColor: root.colour
            strokeWidth: root.tool === "marker" ? root.size * 4 : root.size
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: root.tool === "box" ? ShapePath.MiterJoin : ShapePath.RoundJoin

            PathSvg {
                path: root.path
            }
        }

        ShapePath {
            strokeColor: "transparent"
            strokeWidth: -1
            fillColor: root.tool === "arrow" ? root.colour : "transparent"

            PathSvg {
                path: {
                    if (root.tool !== "arrow")
                        return "";
                    const h = root.head;
                    return `M ${root.p[2]} ${root.p[3]} L ${h.x - h.uy * h.w} ${h.y + h.ux * h.w} L ${h.x + h.uy * h.w} ${h.y - h.ux * h.w} Z`;
                }
            }
        }
    }

    Text {
        visible: root.tool === "text"
        x: root.p[0]
        y: root.p[1]
        text: root.mark?.text ?? ""
        textFormat: Text.PlainText
        color: root.colour
        font.family: Config.font.sans
        font.pixelSize: 12 + root.size * 3
        font.bold: true
    }

    // The picture again, read at a fraction of its size and blown up without smoothing.
    Item {
        visible: root.tool === "pixelate"
        x: root.box.x
        y: root.box.y
        width: root.box.width
        height: root.box.height
        clip: true

        Image {
            x: -root.box.x
            y: -root.box.y
            width: root.width
            height: root.height
            source: root.tool === "pixelate" ? root.picture : ""
            sourceSize: Qt.size(Math.max(1, Math.ceil(root.width / 12)), Math.max(1, Math.ceil(root.height / 12)))
            smooth: false
        }
    }
}
