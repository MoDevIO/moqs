import QtQuick

// Drawn over the frame, just above its border and below the panels: nothing in the shell
// itself. A theme replaces this file to decorate the frame (a rim along its inner edge, an
// ornament in the border) without replacing Frame.qml. It fills the screen; side is the
// border's width and barHeight the top's, closed is 0..1 while the lock pane covers the screen.
Item {
    property real side
    property real barHeight
    property real closed
}
