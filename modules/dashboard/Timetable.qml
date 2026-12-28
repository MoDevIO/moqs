import QtQuick
import QtQuick.Layouts
import qs.config
import qs.services
import qs.modules

// Today's lessons from the class dashboard (klas.tilt.mn) until the last one is over, then the next school day's.
// The arrows browse other days; reopening the dashboard goes back. A book marks lessons
// with homework due; pointing at one shows what it is in place of teacher and room.
Card {
    id: root

    title: "Timetable"
    note: School.dayName(School.viewDate)

    accessory: Row {
        spacing: 2

        IconButton {
            icon: "\u{F0141}"
            onClicked: School.step(-1)
        }

        IconButton {
            icon: "\u{F0142}"
            onClicked: School.step(1)
        }
    }

    Text {
        anchors.centerIn: parent
        visible: list.count === 0
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: {
            if (!School.configured)
                return School.secretError || "Set up school.json (an API token for klas.tilt.mn)";
            if (School.error)
                return School.error;
            if (School.loading || (School.selectedDate && !School.loaded[School.selectedDate]))
                return "Loading…";
            return School.selectedDate ? "No lessons" : `No lessons in the next ${Config.school.days} days`;
        }
        color: Config.colours.subtext
        font.family: Config.font.family
        font.pointSize: Config.font.small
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
        model: School.shownRows

        // One row per start and end time; lessons sharing both sit side by side.
        delegate: Row {
            id: lessonRow

            required property var modelData

            // Lessons in a row all take the height of the tallest.
            readonly property real tallest: Math.max(0, ...Array.from(children).map(c => c.implicitHeight))

            width: list.width
            spacing: 4

            Repeater {
                model: lessonRow.modelData

                delegate: Rectangle {
                    id: lesson

                    required property var modelData
                    readonly property bool current: modelData.date === School.today && School.time >= modelData.start && School.time < modelData.end && !modelData.cancelled
                    readonly property color fg: current ? Config.colours.activeText : modelData.cancelled ? Config.colours.red : Config.colours.text
                    readonly property color dim: current ? Qt.alpha(Config.colours.activeText, 0.6) : Config.colours.subtext
                    readonly property var homework: modelData.cancelled ? [] : School.homeworkFor(modelData)

                    width: (lessonRow.width - lessonRow.spacing * (lessonRow.modelData.length - 1)) / lessonRow.modelData.length
                    height: lessonRow.tallest
                    implicitHeight: row.implicitHeight + 16
                    radius: Config.radius(14)
                    color: current ? Config.colours.active : Config.colours.button

                    RowLayout {
                        id: row

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 12

                        ColumnLayout {
                            spacing: 0

                            Text {
                                text: School.clock(lesson.modelData.start)
                                color: lesson.fg
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }

                            Text {
                                text: School.clock(lesson.modelData.end)
                                color: lesson.dim
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: lesson.modelData.subject
                                    elide: Text.ElideRight
                                    color: lesson.fg
                                    font.family: Config.font.title
                                    font.pointSize: Config.font.small
                                    font.bold: true
                                    font.strikeout: lesson.modelData.cancelled
                                }

                                Text {
                                    visible: lesson.homework.length > 0
                                    text: "\u{F05DA}"
                                    color: lesson.fg
                                    font.family: Config.font.family
                                    font.pointSize: Config.font.small

                                    HoverHandler {
                                        id: homeworkHover
                                    }
                                }

                                Text {
                                    visible: lesson.modelData.cancelled || lesson.modelData.changed
                                    text: lesson.modelData.cancelled ? "Cancelled" : "Changed"
                                    color: lesson.modelData.cancelled ? Config.colours.red : lesson.dim
                                    font.family: Config.font.family
                                    font.pointSize: Config.font.small
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: text !== ""
                                textFormat: Text.PlainText
                                text: homeworkHover.hovered ? lesson.homework.map(h => h.text || "Homework").join(" · ") : [lesson.modelData.teachers, lesson.modelData.rooms].filter(x => x).join(" · ")
                                elide: Text.ElideRight
                                color: lesson.dim
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: text !== ""
                                textFormat: Text.PlainText
                                text: lesson.modelData.text
                                wrapMode: Text.Wrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                color: lesson.dim
                                font.family: Config.font.family
                                font.pointSize: Config.font.small
                                font.italic: true
                            }
                        }
                    }
                }
            }
        }
    }
}
