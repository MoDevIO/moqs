import QtQuick
import QtQuick.Layouts
import qs.config
import qs.services

// Pulled up from the bottom border: timetable and homework from the class dashboard
// (klas.tilt.mn), the weather and Home Assistant.
Item {
    id: root

    property bool open: false
    // Pointer resting on the bottom border: a sliver shows that it can be pulled up.
    property bool peek: false
    // Height while the border is being dragged, or -1 when not dragging.
    property real dragHeight: -1
    // Keeps it open after a drag until the pointer has been over it: a pull past its full
    // height leaves the pointer above it, outside the frame, which would otherwise close it.
    property bool holdOpen

    readonly property bool dragging: dragHeight >= 0
    // As high as the fullest card needs.
    readonly property real needed: Math.round(Math.max(Config.dashboard.minHeight, Math.min(Config.dashboard.height, Math.max(timetable.wanted, homework.wanted, weather.wanted, home.wanted) + Config.dashboard.padding * 2 + 10)))
    property real fullHeight: Config.dashboard.minHeight
    readonly property real targetWidth: open || dragging || peek ? Config.dashboard.width : 0
    readonly property real targetHeight: open ? fullHeight : 0

    // Follows the pointer while dragging; on release opens if pulled far enough.
    function dragTo(h: real): void {
        dragHeight = Math.max(0, Math.min(fullHeight, h));
    }

    function release(): void {
        open = dragHeight >= fullHeight * Config.dashboard.openAt;
        holdOpen = open;
        dragHeight = -1;
    }

    // Home Assistant polls only while the dashboard is up.
    Binding {
        target: HomeAssistant
        property: "active"
        value: root.open
    }

    // Once the cards have settled: their lists only know their height after laying out in this one.
    onNeededChanged: Qt.callLater(() => root.fullHeight = root.needed)

    onOpenChanged: {
        if (!open) {
            holdOpen = false;
        } else {
            // Back to the automatic day after browsing.
            School.selectedDate = 0;
            School.refreshIfStale();
            Weather.refreshIfStale();
        }
    }

    width: targetWidth
    height: dragging ? dragHeight : open ? fullHeight : peek ? Config.dashboard.peek : 0
    visible: width > 0 && height > 0

    Behavior on width {
        Anim {}
    }

    Behavior on height {
        enabled: !root.dragging

        Anim {}
    }

    Background {
        anchors.fill: parent
    }

    // Content keeps its full size while the panel animates, so it doesn't reflow.
    Item {
        anchors.fill: parent
        clip: true

        Item {
            id: content

            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            width: Config.dashboard.width
            height: root.fullHeight

            // Grab handle.
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 6
                width: 40
                height: 4
                radius: Config.corner.bar
                color: Config.colours.muted
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: Config.dashboard.padding
                anchors.topMargin: Config.dashboard.padding + 10
                spacing: Config.dashboard.spacing
                opacity: root.open || root.dragging ? 1 : 0

                Behavior on opacity {
                    Anim {}
                }

                // Cards with nothing set up take less room.
                Timetable {
                    id: timetable

                    Layout.fillWidth: true
                    Layout.preferredWidth: School.configured ? 100 : 60
                    Layout.fillHeight: true
                }

                Homework {
                    id: homework

                    Layout.fillWidth: true
                    Layout.preferredWidth: School.configured ? 120 : 60
                    Layout.fillHeight: true
                }

                WeatherCard {
                    id: weather

                    Layout.fillWidth: true
                    Layout.preferredWidth: Weather.configured ? 100 : 60
                    Layout.fillHeight: true
                }

                HomeCard {
                    id: home

                    Layout.fillWidth: true
                    Layout.preferredWidth: HomeAssistant.configured ? 100 : 60
                    Layout.fillHeight: true
                }
            }
        }
    }

    component Anim: NumberAnimation {
        duration: Config.motion.panel
        easing.type: Easing.OutCubic
    }
}
