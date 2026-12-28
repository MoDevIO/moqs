import QtQuick
import qs.config

// What a card or panel shows with nothing in it: an icon over a short sentence, and below it
// what to do about that, such as setting it up.
Column {
    id: root

    property string icon
    property string title
    property string detail

    spacing: 6

    Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        visible: text !== ""
        text: root.icon
        color: Config.colours.muted
        font.family: Config.font.family
        font.pointSize: 24
    }

    Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: root.title
        color: Config.colours.subtext
        font.family: Config.font.family
        font.pointSize: Config.body
    }

    Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        visible: text !== ""
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: root.detail
        color: Config.hint
        font.family: Config.font.family
        font.pointSize: Config.font.small
    }
}
