import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.config
import qs.services
import qs.modules

// Homework from the class dashboard (klas.tilt.mn), by due date and coloured by how soon it's
// due; ticking it off ticks it there, for you alone. New entries are made there too, only for
// you unless the text starts with "!"; they need a subject, a date and a task, picked out of
// the typed text (see School.parseEntry). The pencil renames an entry (a new revision there),
// × deletes one you made, once clicked again. Below, a smaller list of exams ("exam: …" in the
// same field), each
// with a slider for how far the learning is.
Card {
    id: root

    readonly property var colours: ({ late: Config.colours.red, soon: Config.colours.orange, near: Config.colours.yellow })

    function dueColour(due: int): color {
        return colours[School.urgency(due)] ?? Config.colours.subtext;
    }

    function examColour(date: int): color {
        return colours[School.examUrgency(date)] ?? Config.colours.subtext;
    }

    // The height that fits everything in it: its title and margins, the fields and exams, then
    // the list.
    readonly property real wanted: column.parent.y + Config.dashboard.padding * 2 + column.implicitHeight + (list.count ? list.contentHeight : empty.implicitHeight + 24)

    title: "Homework"
    note: {
        const open = School.homework.filter(h => !h.done).length;
        return open ? `${open} open` : "";
    }

    ColumnLayout {
        id: column

        anchors.fill: parent
        spacing: Config.dashboard.spacing

        // New entry
        Rectangle {
            Layout.fillWidth: true
            visible: School.configured
            implicitHeight: 32
            radius: Config.radius(height / 2)
            color: Config.colours.button

            Surface {}

            Text {
                id: plus

                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: "\u{F0415}"
                color: Config.colours.subtext
                font.family: Config.font.family
                font.pointSize: Config.font.size
            }

            TextInput {
                id: input

                // A pointing hand over the field, as over everything clickable.
                HoverHandler {
                    cursorShape: Qt.PointingHandCursor
                }

                anchors.left: plus.right
                anchors.right: parent.right
                anchors.leftMargin: 10
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                color: Config.colours.text
                selectionColor: Config.colours.subtext
                font.family: Config.font.family
                font.pointSize: Config.body
                clip: true

                readOnly: School.adding
                onAccepted: School.addHomework(text, () => text = "")
                Keys.onEscapePressed: text = ""

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !input.text
                    text: "Eng S. 42 bis 21.11. · exam: M 3.12."
                    color: Config.hint
                    font: input.font
                }
            }
        }

        // What the typed text becomes: subject and due date, then the rest as the description.
        ColumnLayout {
            id: preview

            readonly property var entry: School.parseEntry(input.text)
            readonly property string names: School.subjects.map(s => s.name).slice(0, 4).join(", ")

            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            visible: input.text.trim() !== ""
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                // Marks an exam.
                Rectangle {
                    visible: preview.entry.exam
                    implicitWidth: examLabel.implicitWidth + 12
                    implicitHeight: examLabel.implicitHeight + 2
                    radius: Config.radius(height / 2)
                    color: Config.colours.active

                    Surface {}

                    Text {
                        id: examLabel

                        anchors.centerIn: parent
                        text: "Exam"
                        color: Config.colours.activeText
                        font.family: Config.font.title
                        font.pointSize: Config.font.small - 1
                        font.bold: true
                    }
                }

                // Who will see it.
                Rectangle {
                    implicitWidth: whoLabel.implicitWidth + 12
                    implicitHeight: whoLabel.implicitHeight + 2
                    radius: Config.radius(height / 2)
                    color: preview.entry.shared ? Config.colours.orange : Config.colours.button

                    Surface {}

                    Text {
                        id: whoLabel

                        anchors.centerIn: parent
                        text: preview.entry.shared ? "Class" : "Only you"
                        color: preview.entry.shared ? Config.colours.activeText : Config.colours.subtext
                        font.family: Config.font.title
                        font.pointSize: Config.font.small - 1
                        font.bold: true
                    }
                }

                Text {
                    text: preview.entry.subject || (preview.names ? `Subject? (${preview.names}…)` : "Subject? Set \"subjects\"")
                    color: preview.entry.subject ? Config.colours.text : Config.colours.red
                    font.family: Config.font.family
                    font.pointSize: Config.body
                    font.bold: !!preview.entry.subject
                }

                Text {
                    Layout.fillWidth: true
                    text: preview.entry.due ? School.dayName(preview.entry.due) + (preview.entry.guessed ? " (next lesson)" : "") : "Date?"
                    elide: Text.ElideRight
                    color: !preview.entry.due ? Config.colours.red : preview.entry.exam ? root.examColour(preview.entry.due) : root.dueColour(preview.entry.due)
                    font.family: Config.font.family
                    font.pointSize: Config.body
                }

                Text {
                    visible: School.adding
                    text: "Adding…"
                    color: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.font.small
                }
            }

            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: preview.entry.text || "Task?"
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: preview.entry.text ? Config.colours.subtext : Config.colours.red
                font.family: Config.font.family
                font.pointSize: Config.body
            }
        }

        // A change klas turned down.
        Text {
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            visible: School.refusal !== ""
            textFormat: Text.PlainText
            text: School.refusal
            wrapMode: Text.Wrap
            color: Config.colours.red
            font.family: Config.font.family
            font.pointSize: Config.body
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            EmptyState {
                id: empty

                anchors.centerIn: parent
                visible: list.count === 0
                width: parent.width - 16
                icon: "\u{F05DA}"
                title: !School.configured ? "Your homework goes here" : School.error || (School.loading ? "Loading…" : "Nothing to do")
                detail: School.configured ? "" : School.secretError || "Put an API token for klas.tilt.mn in school.json"
            }

            ListView {
                id: list

                SmoothScroll {
                    flickable: list
                }

                anchors.fill: parent
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                // Rows are kept through a refresh, and with one a text being renamed.
                currentIndex: -1
                model: KeyedModel {
                    objectProp: "id"
                    rows: School.homework
                }

                delegate: Rectangle {
                    id: entry

                    required property var modelData
                    // The text is being renamed.
                    property bool editing

                    width: list.width
                    implicitHeight: row.implicitHeight + 12
                    radius: Config.corner.card
                    color: hover.hovered ? Config.colours.button : "transparent"

                    HoverHandler {
                        id: hover
                    }

                    // Due soon: a coloured edge.
                    Rectangle {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 4
                        width: 3
                        height: parent.height - 14
                        radius: Config.corner.bar
                        visible: !entry.modelData.done && School.urgency(entry.modelData.due) !== ""
                        color: root.dueColour(entry.modelData.due)
                    }

                    MouseArea {
                        id: area

                        anchors.fill: parent
                        enabled: !entry.editing
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: School.toggle(entry.modelData)
                    }

                    RowLayout {
                        id: row

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10

                        // Tick
                        Rectangle {
                            Layout.alignment: Qt.AlignTop
                            Layout.topMargin: 1
                            implicitWidth: 16
                            implicitHeight: 16
                            radius: Config.radius(height / 2)
                            color: entry.modelData.done ? Config.colours.active : "transparent"
                            border.width: entry.modelData.done ? 0 : 1.5
                            border.color: Config.colours.subtext

                            Text {
                                anchors.centerIn: parent
                                visible: entry.modelData.done
                                text: "\u{F012C}"
                                color: Config.colours.activeText
                                font.family: Config.font.family
                                font.pointSize: Config.font.small - 1
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            RowLayout {
                                Layout.fillWidth: true
                                visible: entry.modelData.subject !== "" || entry.modelData.due !== 0
                                spacing: 8

                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: entry.modelData.subject
                                    elide: Text.ElideRight
                                    color: entry.modelData.done ? Config.colours.subtext : Config.colours.text
                                    font.family: Config.font.title
                                    font.pointSize: Config.body
                                    font.bold: true
                                }

                                // Only you see it.
                                Text {
                                    visible: !entry.modelData.shared
                                    text: "\u{F033E}"
                                    color: Config.hint
                                    font.family: Config.font.family
                                    font.pointSize: Config.font.small - 1
                                }

                                Text {
                                    visible: entry.modelData.due !== 0
                                    text: School.dayName(entry.modelData.due)
                                    color: entry.modelData.done ? Config.colours.subtext : root.dueColour(entry.modelData.due)
                                    font.family: Config.font.family
                                    font.pointSize: Config.font.small
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: !entry.editing
                                textFormat: Text.PlainText
                                text: entry.modelData.text
                                wrapMode: Text.Wrap
                                maximumLineCount: 4
                                elide: Text.ElideRight
                                color: entry.modelData.done ? Config.colours.subtext : Config.colours.text
                                font.family: Config.font.family
                                font.pointSize: Config.body
                                font.strikeout: entry.modelData.done
                            }

                            EditField {
                                Layout.fillWidth: true
                                visible: entry.editing
                                editing: entry.editing
                                original: entry.modelData.text
                                onDone: title => {
                                    entry.editing = false;
                                    School.rename(entry.modelData, title);
                                }
                            }
                        }

                        // Rename, and delete what you made.
                        IconLink {
                            Layout.alignment: Qt.AlignTop
                            visible: hover.hovered && !entry.editing
                            icon: "\u{F03EB}"
                            onClicked: entry.editing = true
                        }

                        IconLink {
                            Layout.alignment: Qt.AlignTop
                            visible: entry.modelData.mine && hover.hovered && !entry.editing
                            icon: "\u{F0156}"
                            confirm: true
                            onClicked: School.remove(entry.modelData)
                        }
                    }
                }
            }
        }

        // Exams: one compact line each, the learning progress as a slider along the bottom
        // edge. Two show, the rest scroll.
        ColumnLayout {
            Layout.fillWidth: true
            visible: School.exams.length > 0
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                spacing: 8

                Text {
                    text: "Exams"
                    color: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.font.small
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: Config.colours.button

                    Surface {}
                }
            }

            ListView {
                id: examList

                SmoothScroll {
                    flickable: examList
                }

                readonly property int rowHeight: 36
                readonly property int rows: Math.min(count, 2)

                Layout.fillWidth: true
                Layout.preferredHeight: rows * rowHeight + Math.max(0, rows - 1) * spacing
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                // Rows are kept through a refresh, and with one a text being renamed.
                currentIndex: -1
                model: KeyedModel {
                    objectProp: "id"
                    rows: School.exams
                }

                delegate: Rectangle {
                    id: exam

                    required property var modelData
                    readonly property bool ready: modelData.progress >= 100
                    property bool editing

                    width: examList.width
                    height: examList.rowHeight
                    radius: Config.corner.card
                    color: examHover.hovered ? Config.colours.button : "transparent"

                    HoverHandler {
                        id: examHover
                    }

                    // Coming up soon: a coloured edge, as on homework.
                    Rectangle {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 4
                        width: 3
                        height: parent.height - 14
                        radius: Config.corner.bar
                        visible: School.examUrgency(exam.modelData.date) !== "" && !exam.ready
                        color: root.examColour(exam.modelData.date)
                    }

                    RowLayout {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        anchors.topMargin: 5
                        spacing: 8

                        Text {
                            textFormat: Text.PlainText
                            text: exam.modelData.subject
                            color: Config.colours.text
                            font.family: Config.font.title
                            font.pointSize: Config.body
                            font.bold: true
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: !exam.editing
                            textFormat: Text.PlainText
                            text: [exam.modelData.text, exam.modelData.note].filter(x => x).join(" · ")
                            elide: Text.ElideRight
                            color: Config.colours.subtext
                            font.family: Config.font.family
                            font.pointSize: Config.font.small
                        }

                        EditField {
                            Layout.fillWidth: true
                            visible: exam.editing
                            editing: exam.editing
                            original: exam.modelData.text
                            onDone: title => {
                                exam.editing = false;
                                School.rename(exam.modelData, title);
                            }
                        }

                        // The learning progress while pointed at, a tick once done.
                        Text {
                            visible: (examHover.hovered || exam.ready) && !exam.editing
                            text: exam.ready ? "\u{F012C}" : `${slider.shown}%`
                            color: exam.ready ? Config.colours.text : Config.colours.subtext
                            font.family: Config.font.family
                            font.pointSize: Config.font.small
                        }

                        // The date itself while pointed at.
                        Text {
                            text: dateHover.hovered ? School.dayName(exam.modelData.date) : School.countdown(exam.modelData.date)
                            color: root.examColour(exam.modelData.date)
                            font.family: Config.font.family
                            font.pointSize: Config.font.small

                            HoverHandler {
                                id: dateHover
                            }
                        }

                        // Rename, and delete what you made.
                        IconLink {
                            visible: examHover.hovered && !exam.editing
                            icon: "\u{F03EB}"
                            onClicked: exam.editing = true
                        }

                        IconLink {
                            visible: exam.modelData.mine && examHover.hovered && !exam.editing
                            icon: "\u{F0156}"
                            confirm: true
                            onClicked: School.remove(exam.modelData)
                        }
                    }

                    ProgressSlider {
                        id: slider

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        anchors.bottomMargin: 3
                        value: exam.modelData.progress
                        onCommitted: v => School.setExamProgress(exam.modelData, v)
                    }
                }
            }
        }
    }

    // A small icon that does something when clicked; with confirm, when clicked again after
    // asking.
    component IconLink: Text {
        id: link

        property string icon
        property bool confirm
        property bool asking

        signal clicked

        onVisibleChanged: asking = false

        text: asking ? "Delete?" : icon
        color: asking ? Config.colours.red : linkArea.containsMouse ? Config.colours.text : Config.colours.subtext
        font.family: Config.font.family
        font.pointSize: Config.font.small

        MouseArea {
            id: linkArea

            anchors.fill: parent
            anchors.margins: -6
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (link.confirm && !link.asking) {
                    link.asking = true;
                    askTimer.restart();
                    sure.restart();
                    return;
                }
                // A double click isn't an answer.
                if (sure.running)
                    return;
                link.asking = false;
                link.clicked();
            }
        }

        Timer {
            id: sure

            interval: 400
        }

        Timer {
            id: askTimer

            interval: 3000
            onTriggered: link.asking = false
        }
    }

    // An entry's text to rename: starts as it is, with the focus; Enter saves (done with the new
    // text), Escape or leaving it keeps it as it was (done with the old), since the class may
    // see it.
    component EditField: TextInput {
        id: field

        property bool editing
        property string original
        property bool finished

        signal done(string title)

        function finish(title: string): void {
            if (finished)
                return;
            finished = true;
            done(title);
        }

        color: Config.colours.text
        selectionColor: Config.colours.subtext
        font.family: Config.font.family
        font.pointSize: Config.body
        clip: true
        onEditingChanged: if (editing) {
            finished = false;
            text = original;
            forceActiveFocus();
            selectAll();
        }
        onAccepted: finish(text)
        onActiveFocusChanged: if (!activeFocus && editing) finish(original)
        Keys.onEscapePressed: finish(original)
    }

    // How far the learning is, 0..100 in steps of 5: drag or click the track. Scrolling
    // passes through to the list.
    // committed fires once the value is let go of, so the progress isn't saved on every move.
    component ProgressSlider: Item {
        id: slider

        property int value
        property int dragged: -1
        readonly property int shown: dragged >= 0 ? dragged : value
        readonly property bool active: area.containsMouse || area.pressed

        signal committed(int value)

        function at(x: real): int {
            return Math.round(Math.max(0, Math.min(1, x / width)) * 20) * 5;
        }

        implicitHeight: 10

        // Track
        Rectangle {
            id: track

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: slider.active ? 5 : 3
            radius: Config.radius(height / 2)
            color: Config.colours.muted

            Behavior on height {
                NumberAnimation {
                    duration: Config.motion.quick
                }
            }

            Rectangle {
                width: slider.shown > 0 ? Math.max(parent.height, parent.width * slider.shown / 100) : 0
                height: parent.height
                radius: parent.radius
                color: Config.colours.text

                Behavior on width {
                    enabled: !area.pressed

                    NumberAnimation {
                        duration: Config.motion.normal
                        easing.type: Easing.OutCubic
                    }
                }
            }
        }

        // Knob, shown while pointed at.
        Rectangle {
            x: Math.max(0, Math.min(slider.width - width, slider.width * slider.shown / 100 - width / 2))
            anchors.verticalCenter: parent.verticalCenter
            width: 10
            height: 10
            radius: Config.radius(5)
            color: Config.colours.text
            border.width: 2
            border.color: Config.colours.card
            scale: slider.active ? 1 : 0
            visible: scale > 0

            Behavior on scale {
                NumberAnimation {
                    duration: Config.motion.quick
                    easing.type: Easing.OutBack
                }
            }

            Behavior on x {
                enabled: !area.pressed

                NumberAnimation {
                    duration: Config.motion.normal
                    easing.type: Easing.OutCubic
                }
            }
        }

        MouseArea {
            id: area

            anchors.fill: parent
            anchors.topMargin: -4
            anchors.bottomMargin: -4
            hoverEnabled: true
            preventStealing: true
            cursorShape: Qt.PointingHandCursor
            onPressed: mouse => slider.dragged = slider.at(mouse.x)
            onPositionChanged: mouse => {
                if (pressed)
                    slider.dragged = slider.at(mouse.x);
            }
            onReleased: {
                const v = slider.dragged;
                slider.dragged = -1;
                if (v !== slider.value)
                    slider.committed(v);
            }
            onCanceled: slider.dragged = -1
        }
    }
}
