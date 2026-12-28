import QtQuick
import QtQuick.Layouts
import qs.config
import qs.services

// How long to keep the screen on; the running choice is white, and picking it turns it off.
Item {
    id: root

    signal picked

    implicitHeight: layout.implicitHeight + 12

    ColumnLayout {
        id: layout

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 6
        spacing: 2

        Repeater {
            model: KeepAwake.choices

            ListRow {
                required property int modelData

                Layout.fillWidth: true
                active: KeepAwake.on && KeepAwake.minutes === modelData
                icon: modelData ? "\u{F13AB}" : "\u{F0176}"
                title: modelData ? KeepAwake.duration(modelData) : "Until turned off"
                trailing: active && modelData ? KeepAwake.status : ""
                onClicked: {
                    if (active)
                        KeepAwake.stop();
                    else
                        KeepAwake.start(modelData);
                    root.picked();
                }
            }
        }
    }
}
