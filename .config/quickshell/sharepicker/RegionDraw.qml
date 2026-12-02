import QtQuick
import Quickshell
import Quickshell.Wayland

import "../theme"

// One screen while a region is drawn: drag out the area, release to share
// it, Esc to go back to the picker.
PanelWindow {
    id: win

    required property var picker
    property point from: Qt.point(-1, -1)
    property point to: Qt.point(-1, -1)
    readonly property bool dragging: from.x >= 0
    readonly property rect area: Qt.rect(Math.min(from.x, to.x), Math.min(from.y, to.y), Math.abs(to.x - from.x), Math.abs(to.y - from.y))

    anchors { left: true; right: true; top: true; bottom: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "share-picker-region"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    Item {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: win.picker.drawingRegion = false

        // Dim everywhere but the area.
        Rectangle { color: Theme.captureWash; x: 0; y: 0; width: parent.width; height: win.dragging ? win.area.y : parent.height }
        Rectangle { visible: win.dragging; color: Theme.captureWash; x: 0; y: win.area.y + win.area.height; width: parent.width; height: parent.height - y }
        Rectangle { visible: win.dragging; color: Theme.captureWash; x: 0; y: win.area.y; width: win.area.x; height: win.area.height }
        Rectangle { visible: win.dragging; color: Theme.captureWash; x: win.area.x + win.area.width; y: win.area.y; width: parent.width - x; height: win.area.height }

        Rectangle {
            visible: win.dragging
            x: win.area.x - 2
            y: win.area.y - 2
            width: win.area.width + 4
            height: win.area.height + 4
            color: "transparent"
            border.color: Theme.accent
            border.width: 2
            radius: 3
        }

        Rectangle {
            visible: win.dragging && win.area.width > 0
            x: Math.min(win.area.x, parent.width - width - 8)
            y: win.area.y + win.area.height + 8 + height < parent.height ? win.area.y + win.area.height + 8 : win.area.y - height - 8
            width: sizeLabel.implicitWidth + 16
            height: 24
            radius: 12
            color: Theme.island

            Text {
                id: sizeLabel
                anchors.centerIn: parent
                text: `${Math.round(win.area.width)} × ${Math.round(win.area.height)}`
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: Theme.fontSizeSmall
            }
        }

        Rectangle {
            visible: !win.dragging
            anchors.horizontalCenter: parent.horizontalCenter
            y: 80
            width: hint.implicitWidth + 32
            height: 40
            radius: 20
            color: Theme.island
            border.color: Theme.islandBorder
            border.width: 1

            Text {
                id: hint
                anchors.centerIn: parent
                text: "Drag out the area to share · Esc to go back"
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeRegular
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.CrossCursor
            onPressed: mouse => { win.from = Qt.point(mouse.x, mouse.y); win.to = win.from }
            onPositionChanged: mouse => {
                if (win.dragging)
                    win.to = Qt.point(Math.max(0, Math.min(width, mouse.x)), Math.max(0, Math.min(height, mouse.y)))
            }
            onReleased: {
                // Plain numbers: a rect read from a property follows later changes to it.
                const [x, y, w, h] = [win.area.x, win.area.y, win.area.width, win.area.height].map(Math.round)
                win.from = Qt.point(-1, -1)
                if (w < 8 || h < 8)
                    return
                win.picker.answer(`region:${win.screen.name}@${x},${y},${w},${h}`)
            }
        }
    }
}
