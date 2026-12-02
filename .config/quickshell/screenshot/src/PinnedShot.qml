import QtQuick
import Quickshell
import Quickshell.Wayland

// A screenshot kept floating above the windows: drag to move, wheel to
// zoom, Ctrl+wheel for opacity, Escape, middle click or the close button to close.
// The surface covers the whole screen and takes input only on the image:
// a surface that moved itself under the pointer would get pointer
// positions relative to wherever the compositor had it, and lag behind.
PanelWindow {
    id: root

    required property string path
    required property bool kept
    required property real globalX
    required property real globalY
    signal done()

    property real zoom: 1
    property real px: globalX - screen.x
    property real py: globalY - screen.y

    screen: Quickshell.screens.find(s => globalX >= s.x && globalX < s.x + s.width && globalY >= s.y && globalY < s.y + s.height)
        || Quickshell.screens[0]
    anchors { left: true; right: true; top: true; bottom: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "screenshot-pin"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    mask: Region { item: pinned }

    function close(): void {
        if (!root.kept)
            Quickshell.execDetached(["rm", "-f", root.path])
        root.done()
    }

    Item {
        id: pinned
        x: Math.round(Math.max(40 - width, Math.min(root.width - 40, root.px)))
        y: Math.round(Math.max(0, Math.min(root.height - 40, root.py)))
        width: Math.max(40, Math.round(image.implicitWidth * root.zoom))
        height: Math.max(40, Math.round(image.implicitHeight * root.zoom))
        focus: true
        Keys.onEscapePressed: root.close()

        Image {
            id: image
            anchors.fill: parent
            source: "file://" + root.path
            cache: false
            smooth: true
            mipmap: root.zoom < 1
        }

        Rectangle {
            anchors.fill: parent
            color: "transparent"
            border.color: hover.hovered ? Theme.accent : Theme.islandBorder
            border.width: 1
        }

        HoverHandler { id: hover }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            property point grab
            onPressed: mouse => {
                if (mouse.button === Qt.MiddleButton) {
                    root.close()
                    return
                }
                pinned.forceActiveFocus()
                grab = Qt.point(mouse.x, mouse.y)
            }
            onPositionChanged: mouse => {
                if (!pressed)
                    return
                root.px = pinned.x + mouse.x - grab.x
                root.py = pinned.y + mouse.y - grab.y
            }
            // Zoom about the pointer.
            onWheel: wheel => {
                const up = wheel.angleDelta.y > 0
                if (wheel.modifiers & Qt.ControlModifier) {
                    image.opacity = Math.max(0.2, Math.min(1, image.opacity + (up ? 0.1 : -0.1)))
                    return
                }
                const old = root.zoom
                root.zoom = Math.max(0.1, Math.min(4, old * (up ? 1.1 : 1 / 1.1)))
                const f = root.zoom / old
                root.px = pinned.x + wheel.x * (1 - f)
                root.py = pinned.y + wheel.y * (1 - f)
            }
        }

        Rectangle {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 6
            width: 24
            height: 24
            radius: 12
            visible: hover.hovered
            color: closeArea.containsMouse ? Theme.red : Theme.island
            border.color: Theme.islandBorder
            border.width: 1

            Text {
                anchors.centerIn: parent
                text: "󰅖"
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 13
            }

            MouseArea {
                id: closeArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.close()
            }
        }
    }
}
