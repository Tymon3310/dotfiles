import QtQuick
import Quickshell.Widgets

import "../theme"

// One shareable thing: a preview over a title line with an icon.
Rectangle {
    id: card

    property string title: ""
    property string subtitle: ""
    property string icon: ""
    property string glyph: ""
    property bool selected: false
    default property alias preview: frame.data
    signal hovered()
    signal activated()

    height: frame.height + 68
    radius: Theme.radiusMedium
    color: selected ? Theme.islandSurfaceHover : Theme.islandSurface
    border.color: selected ? Theme.accent : Theme.islandBorder
    border.width: selected ? 2 : 1
    Behavior on color { ColorAnimation { duration: Theme.durationFast } }

    // Opaque backing: translucent windows would show the screen through.
    ClippingRectangle {
        id: frame
        x: 8
        y: 8
        width: parent.width - 16
        height: Math.round(width * 9 / 16)
        radius: Theme.radiusSmall
        color: "#0c0c0c"
    }

    Row {
        x: 12
        anchors.top: frame.bottom
        anchors.topMargin: 10
        width: parent.width - 24
        spacing: 10

        Item {
            width: 26
            height: 26
            anchors.verticalCenter: parent.verticalCenter

            IconImage {
                anchors.fill: parent
                visible: card.icon !== ""
                source: card.icon
                asynchronous: true
            }

            Text {
                anchors.centerIn: parent
                visible: card.icon === ""
                text: card.glyph
                color: card.selected ? Theme.accent : Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 22
            }
        }

        Column {
            width: parent.width - 36
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Text {
                width: parent.width
                text: card.title
                elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeRegular
                font.weight: Font.DemiBold
            }

            Text {
                width: parent.width
                text: card.subtitle
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: card.hovered()
        onClicked: card.activated()
    }
}
