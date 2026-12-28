import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.config

// A notification's card, for live ones and for those restored after a restart (Notifs.Saved,
// which has the same properties).
Rectangle {
    id: root

    required property var modelData
    readonly property var notif: modelData.notification
    // Quickshell hands every image over as a theme icon lookup (image://icon/…), even web links
    // and file paths, and a failed lookup draws Qt's black/purple "missing" checkerboard. Load
    // links and paths directly, and use theme icons only when the theme has them.
    readonly property string image: {
        const raw = notif?.image ?? "";
        if (raw.startsWith("image://icon/")) {
            const name = raw.slice("image://icon/".length);
            if (name.startsWith("/"))
                return `file://${name}`;
            if (/^[a-z]+:\/\//.test(name))
                return name;
            if (Quickshell.hasThemeIcon(name))
                return raw;
        } else if (raw) {
            return raw;
        }
        const app = notif?.appIcon ?? "";
        return app && Quickshell.hasThemeIcon(app) ? Quickshell.iconPath(app) : "";
    }
    // The pile this is on top of, if any (a NotifGroup): a click folds it out.
    property var pile: null
    property date now: new Date()

    function ago(): string {
        const mins = Math.floor((now - modelData.time) / 60000);
        if (mins < 1)
            return "now";
        if (mins < 60)
            return `${mins}m`;
        const hours = Math.floor(mins / 60);
        return hours < 24 ? `${hours}h` : `${Math.floor(hours / 24)}d`;
    }

    implicitHeight: layout.implicitHeight + Config.notifs.padding * 2
    radius: Config.corner.card
    color: Config.colours.card

    Surface {
        sunken: true
    }

    Timer {
        running: true
        repeat: true
        interval: 30000
        onTriggered: root.now = new Date()
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (root.pile) {
                root.pile.toggle();
                return;
            }
            root.modelData.seen = true;
            const action = root.notif?.actions.find(a => a.identifier === "default");
            if (action)
                action.invoke();
            else
                root.modelData.popup = false;
        }
    }

    RowLayout {
        id: layout

        anchors.fill: parent
        anchors.margins: Config.notifs.padding
        spacing: Config.notifs.padding

        Image {
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: 36
            Layout.preferredHeight: 36
            visible: root.image !== "" && status !== Image.Error
            source: root.image
            sourceSize: Qt.size(72, 72)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2

            RowLayout {
                Layout.fillWidth: true

                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: `${root.notif?.appName || "Notification"} · ${root.ago()}`
                    elide: Text.ElideRight
                    color: Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.font.small
                }

                Text {
                    text: "󰅖"
                    color: close.containsMouse ? Config.colours.text : Config.colours.subtext
                    font.family: Config.font.family
                    font.pointSize: Config.font.size

                    MouseArea {
                        id: close

                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.notif?.dismiss()
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                text: root.notif?.summary ?? ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Config.colours.text
                font.family: Config.font.title
                font.pointSize: Config.font.size
                font.bold: true
            }

            Text {
                Layout.fillWidth: true
                visible: text !== ""
                // Without pictures, which would be fetched from wherever they say.
                text: (root.notif?.body ?? "").replace(/<\s*img\b[^>]*>?/gi, "")
                textFormat: Text.StyledText
                wrapMode: Text.Wrap
                maximumLineCount: 4
                elide: Text.ElideRight
                color: Config.colours.subtext
                linkColor: Config.colours.text
                font.family: Config.font.family
                font.pointSize: Config.body
                onLinkActivated: link => Qt.openUrlExternally(link)
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 6
                visible: actions.count > 0
                spacing: 6

                Repeater {
                    id: actions

                    // The default action is triggered by clicking the card itself.
                    model: root.notif?.actions.filter(a => a.identifier !== "default") ?? []

                    Rectangle {
                        id: button

                        required property var modelData

                        // Sized by label, then stretched to share the row.
                        Layout.fillWidth: true
                        implicitWidth: label.implicitWidth + 16
                        implicitHeight: label.implicitHeight + 12
                        radius: Config.radius(height / 2)
                        color: buttonArea.containsMouse ? Config.colours.buttonHover : Config.colours.button

                        Surface {}

                        Behavior on color {
                            ColorAnimation {
                                duration: Config.motion.quick
                            }
                        }

                        Text {
                            id: label

                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            textFormat: Text.PlainText
                            text: button.modelData.text
                            elide: Text.ElideRight
                            color: Config.colours.text
                            font.family: Config.font.family
                            font.pointSize: Config.body
                        }

                        MouseArea {
                            id: buttonArea

                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: button.modelData.invoke()
                        }
                    }
                }
            }
        }
    }
}
