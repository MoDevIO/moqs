import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs.config
import qs.services
import qs.modules

// The games menu the control centre turns into (see Games): a grid of covers, the last
// played first, Steam itself at the end; a game without one shows its icon on a card of the same shape. Arrows or a
// controller's d-pad move, Enter or A plays, Escape or B goes back; hovering picks, a click
// plays. Once picked, a game's card says it's starting until its window opens.
Item {
    id: root

    property bool active
    property int current: 0
    readonly property var games: Games.entries
    readonly property var game: games[current] ?? null

    readonly property int columns: Config.games.columns
    readonly property real cellW: (width + Config.games.spacing) / columns
    readonly property real coverW: cellW - Config.games.spacing
    readonly property real cellH: coverW * 1.5 + Config.games.spacing
    readonly property int rows: Math.max(1, Math.ceil(games.length / columns))

    readonly property var starting: Games.starting
    readonly property real gridHeight: games.length ? Math.min(rows, Config.games.rows) * cellH - Config.games.spacing : empty.implicitHeight

    implicitHeight: starting ? Math.max(gridHeight, 240) : gridHeight

    onActiveChanged: if (active) {
        current = 0;
        grid.positionViewAtBeginning();
        forceActiveFocus();
    }

    function move(dx: int, dy: int): void {
        if (!games.length || starting)
            return;
        let i = current;
        if (dx)
            i = Math.max(0, Math.min(games.length - 1, i + dx));
        if (dy) {
            const j = i + dy * columns;
            // Down into a shorter last row lands on its last cover.
            i = j < 0 ? i : j >= games.length ? (Math.floor(i / columns) < rows - 1 ? games.length - 1 : i) : j;
        }
        current = i;
    }

    function back(): void {
        Games.open = false;
    }

    Keys.onLeftPressed: move(-1, 0)
    Keys.onRightPressed: move(1, 0)
    Keys.onUpPressed: move(0, -1)
    Keys.onDownPressed: move(0, 1)
    Keys.onReturnPressed: Games.play(game)
    Keys.onEnterPressed: Games.play(game)
    Keys.onEscapePressed: back()

    Connections {
        target: Games
        enabled: root.active

        function onPad(button: string): void {
            if (button === "left")
                root.move(-1, 0);
            else if (button === "right")
                root.move(1, 0);
            else if (button === "up")
                root.move(0, -1);
            else if (button === "down")
                root.move(0, 1);
            else if (button === "lb")
                root.move(-root.columns, 0);
            else if (button === "rb")
                root.move(root.columns, 0);
            else if (button === "a")
                Games.play(root.game);
            else if (button === "b")
                root.back();
        }
    }

    Text {
        id: empty

        width: parent.width
        visible: root.games.length === 0
        topPadding: 16
        bottomPadding: 16
        horizontalAlignment: Text.AlignHCenter
        text: "No games installed"
        color: Config.colours.subtext
        font.family: Config.font.family
        font.pointSize: Config.font.size
    }

    GridView {
        id: grid

        SmoothScroll {
            flickable: grid
        }

        width: parent.width + Config.games.spacing
        height: Math.min(root.rows, Config.games.rows) * root.cellH
        visible: root.games.length > 0 && opacity > 0
        opacity: root.starting ? 0 : 1
        scale: root.starting ? 0.96 : 1

        Behavior on opacity {
            Anim {}
        }

        Behavior on scale {
            Anim {
                duration: Config.motion.slow
            }
        }
        clip: true
        cellWidth: root.cellW
        cellHeight: root.cellH
        model: root.games
        currentIndex: root.current
        interactive: root.rows > Config.games.rows
        boundsBehavior: Flickable.StopAtBounds
        highlightFollowsCurrentItem: false
        onCurrentIndexChanged: positionViewAtIndex(currentIndex, GridView.Contain)

        delegate: Item {
            id: cell

            required property var modelData
            required property int index
            readonly property bool picked: index === root.current

            width: root.cellW
            height: root.cellH

            ClippingRectangle {
                id: cover

                width: root.coverW
                height: root.coverW * 1.5
                radius: Config.corner.inner
                color: Config.colours.card
                scale: cell.picked ? 1 : 0.94
                opacity: cell.picked ? 1 : 0.7

                Behavior on scale {
                    NumberAnimation {
                        duration: Config.motion.quick
                        easing.type: Easing.OutCubic
                    }
                }

                Behavior on opacity {
                    NumberAnimation {
                        duration: Config.motion.quick
                    }
                }

                Image {
                    id: capsule

                    anchors.fill: parent
                    source: cell.modelData.capsule ? `file://${cell.modelData.capsule}` : ""
                    sourceSize.width: root.coverW * 2
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }

                IconImage {
                    anchors.centerIn: parent
                    visible: capsule.status !== Image.Ready
                    implicitSize: root.coverW * 0.5
                    source: Quickshell.iconPath(cell.modelData.icon, "applications-games")
                    asynchronous: true
                }

                // A game that's running.
                Rectangle {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: 6
                    width: 8
                    height: 8
                    radius: 4
                    visible: Games.windowOf(cell.modelData) !== null
                    color: Config.colours.green
                    border.width: 1.5
                    border.color: Config.colours.card
                }
            }

            Rectangle {
                anchors.fill: cover
                scale: cover.scale
                radius: cover.radius
                color: "transparent"
                border.width: cell.picked ? 2 : 0
                border.color: Config.colours.active
            }

            MouseArea {
                anchors.fill: cover
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: root.current = cell.index
                onClicked: Games.play(cell.modelData)
            }
        }
    }

    // The game starting: its cover on a blur of its artwork, its name, and a moving bar.
    ClippingRectangle {
        id: launch

        // Kept while it fades out, so the card doesn't empty first.
        property var game: null

        width: parent.width
        height: root.implicitHeight
        radius: Config.corner.card
        color: Config.colours.card
        opacity: root.starting ? 1 : 0
        visible: opacity > 0
        scale: root.starting ? 1 : 1.03

        Connections {
            target: Games

            function onStartingChanged(): void {
                if (Games.starting)
                    launch.game = Games.starting;
            }
        }

        Behavior on opacity {
            Anim {
                duration: Config.motion.panel
            }
        }

        Behavior on scale {
            Anim {
                duration: Config.motion.slow
            }
        }

        // The artwork, blurred and dimmed behind everything.
        Image {
            id: backdrop

            anchors.fill: parent
            source: {
                const g = launch.game;
                const path = g ? g.hero || g.capsule || g.header : "";
                return path ? `file://${path}` : "";
            }
            sourceSize.width: 640
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: false
        }

        MultiEffect {
            anchors.fill: parent
            source: backdrop
            visible: backdrop.status === Image.Ready
            blurEnabled: true
            blur: 1
            blurMax: 48
            saturation: 0.2
            opacity: 0.55
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal

                GradientStop {
                    position: 0
                    color: Qt.alpha(Config.colours.card, 0.35)
                }

                GradientStop {
                    position: 1
                    color: Qt.alpha(Config.colours.card, 0.9)
                }
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 28

            // The cover, or the icon on a card of the same shape.
            Item {
                id: coverBox

                Layout.fillHeight: true
                Layout.preferredWidth: height / 1.5

                RectangularShadow {
                    anchors.fill: launchCover
                    radius: launchCover.radius
                    blur: 30
                    spread: 2
                    offset.y: 8
                    color: Qt.rgba(0, 0, 0, 0.6)
                    scale: launchCover.scale
                }

                ClippingRectangle {
                    id: launchCover

                    anchors.fill: parent
                    radius: Config.corner.inner
                    color: Config.colours.button
                    scale: root.starting ? 1 : 0.85

                    Behavior on scale {
                        Anim {
                            duration: Config.motion.slow
                            easing.type: Easing.OutBack
                        }
                    }

                    Image {
                        id: launchCapsule

                        anchors.fill: parent
                        source: launch.game?.capsule ? `file://${launch.game.capsule}` : ""
                        sourceSize.width: coverBox.width * 2
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }

                    IconImage {
                        anchors.centerIn: parent
                        visible: launchCapsule.status !== Image.Ready
                        implicitSize: parent.width * 0.5
                        source: launch.game ? Quickshell.iconPath(launch.game.icon, "applications-games") : ""
                        asynchronous: true
                    }

                    // A slow sheen across it while waiting.
                    Rectangle {
                        width: parent.width * 0.6
                        height: parent.height * 2
                        y: -parent.height / 2
                        rotation: 20
                        visible: launch.visible
                        gradient: Gradient {
                            orientation: Gradient.Horizontal

                            GradientStop {
                                position: 0
                                color: "transparent"
                            }

                            GradientStop {
                                position: 0.5
                                color: Qt.rgba(1, 1, 1, 0.12)
                            }

                            GradientStop {
                                position: 1
                                color: "transparent"
                            }
                        }

                        NumberAnimation on x {
                            from: -launchCover.width
                            to: launchCover.width * 1.6
                            duration: 2200
                            loops: Animation.Infinite
                            running: launch.visible
                            easing.type: Easing.InOutSine
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 10

                // Slides in after the cover.
                transform: Translate {
                    x: root.starting ? 0 : 16

                    Behavior on x {
                        Anim {
                            duration: Config.motion.slow
                        }
                    }
                }

                Row {
                    spacing: 0

                    Text {
                        text: "Starting game"
                        color: Config.colours.subtext
                        font.family: Config.font.family
                        font.pointSize: Config.font.size
                    }

                    // Three dots lighting up in turn.
                    Repeater {
                        model: 3

                        Text {
                            id: dot

                            required property int index

                            text: "."
                            color: Config.colours.subtext
                            font.family: Config.font.family
                            font.pointSize: Config.font.size

                            SequentialAnimation on opacity {
                                running: launch.visible
                                loops: Animation.Infinite

                                PauseAnimation {
                                    duration: dot.index * 200
                                }

                                NumberAnimation {
                                    from: 0.2
                                    to: 1
                                    duration: Config.motion.slow
                                }

                                NumberAnimation {
                                    from: 1
                                    to: 0.2
                                    duration: Config.motion.slow
                                }

                                PauseAnimation {
                                    duration: (2 - dot.index) * 200 + 200
                                }
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: launch.game?.name ?? ""
                    color: Config.colours.text
                    font.family: Config.font.title
                    font.pointSize: Config.font.size * 1.8
                    font.weight: Font.DemiBold
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }

                // A segment sweeping along a thin track.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    implicitHeight: 3
                    radius: 1.5
                    color: Qt.alpha(Config.colours.text, 0.12)
                    clip: true

                    Rectangle {
                        id: sweep

                        width: parent.width * 0.3
                        height: parent.height
                        radius: parent.radius
                        color: Config.colours.active

                        NumberAnimation on x {
                            from: -sweep.width
                            to: sweep.parent.width
                            duration: 1300
                            loops: Animation.Infinite
                            running: launch.visible
                            easing.type: Easing.InOutCubic
                        }
                    }
                }

                Text {
                    Layout.topMargin: 4
                    text: Games.pads ? "B to hide" : "Esc to hide"
                    color: Config.hint
                    font.family: Config.font.family
                    font.pointSize: Config.font.small
                }
            }
        }
    }

    component Anim: NumberAnimation {
        duration: Config.motion.normal
        easing.type: Easing.OutCubic
    }
}
