import QtQuick

// A theme's finish on a control or card: nothing in the shell itself. The shell puts one in
// its buttons and tiles (raised) and in its lists, fields and cards (sunken: true); a theme
// replaces this file to give them an edge, a lip or an outline. It fills its parent and can
// read the parent's colour and radius.
Item {
    property bool sunken

    anchors.fill: parent
}
