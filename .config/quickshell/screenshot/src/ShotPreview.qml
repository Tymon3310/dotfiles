import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

// The thumbnail after a capture, bottom-right of the focused screen:
// click opens the image, dragging it up or left drops the file into
// another app, a swipe right dismisses it and a swipe down deletes the
// shot and puts back what was on the clipboard before.
PanelWindow {
    id: root

    required property string path
    required property bool kept
    signal done()
    signal pinRequested(string path, bool kept)
    signal editRequested(string path, int width, int height)

    readonly property string clipBackup: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/qs-screenshot-clipboard"
    property bool saved: kept

    screen: {
        const name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
        return Quickshell.screens.find(s => s.name === name) || Quickshell.screens[0]
    }
    anchors { right: true; bottom: true }
    margins { right: 24; bottom: 24 }
    implicitWidth: card.width + 40
    implicitHeight: card.height + 40
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "screenshot-preview"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    function dismiss(): void {
        // A copy-only shot lives in the cache until the thumbnail goes; the
        // clipboard holds its own copy.
        if (!root.saved)
            Quickshell.execDetached(["rm", "-f", root.path])
        root.done()
    }

    function discard(): void {
        Quickshell.execDetached(["sh", "-c",
            'rm -f "$1"; b=$2; if [ -s "$b.type" ] && [ -f "$b.data" ]; then wl-copy --type "$(cat "$b.type")" < "$b.data"; else wl-copy --clear; fi; rm -f "$b.data" "$b.type"',
            "sh", root.path, root.clipBackup])
        root.done()
    }

    function save(): void {
        const dir = Quickshell.env("SCREENSHOT_DIR") || Quickshell.env("XDG_SCREENSHOTS_DIR") || Quickshell.env("XDG_PICTURES_DIR") || (Quickshell.env("HOME") + "/Pictures")
        const target = `${dir}/screenshot-${Qt.formatDateTime(new Date(), "yyyy-MM-dd_hh-mm-ss")}.png`
        Quickshell.execDetached(["sh", "-c", 'mkdir -p "$(dirname "$2")" && cp "$1" "$2"', "sh", root.path, target])
        root.path = target
        root.saved = true
    }

    Timer {
        id: lifetime
        interval: 6000
        running: !hover.hovered && !drag.active
        onTriggered: root.dismiss()
    }

    Rectangle {
        id: card
        readonly property real maxW: 280
        readonly property real maxH: 190
        readonly property real ratio: image.implicitWidth > 0 ? image.implicitWidth / image.implicitHeight : 16 / 9
        width: Math.round(ratio >= maxW / maxH ? maxW : maxH * ratio) + 12
        height: Math.round(ratio >= maxW / maxH ? maxW / ratio : maxH) + 12
        x: 20 + drag.dx
        y: 20 + drag.dy
        radius: Theme.radiusMedium + 4
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1
        opacity: 1 - Math.min(0.8, Math.max(drag.dx, drag.dy, 0) / 200)

        // Slides in from the right.
        transform: Translate { id: enter; x: 60 }
        NumberAnimation { target: enter; property: "x"; to: 0; duration: 260; easing.type: Easing.OutCubic; running: true }
        Component.onCompleted: opacity = 1

        Image {
            id: image
            anchors.fill: parent
            anchors.margins: 6
            source: "file://" + root.path
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            smooth: true
            mipmap: true
            sourceSize.width: 600
        }

        HoverHandler { id: hover }

        MouseArea {
            id: drag
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: active ? Qt.ClosedHandCursor : Qt.PointingHandCursor
            property real startX: 0
            property real startY: 0
            property real dx: 0
            property real dy: 0
            property bool active: false
            property bool dropping: false

            onPressed: mouse => { startX = mouse.x; startY = mouse.y; active = false; dropping = false }
            onPositionChanged: mouse => {
                if (!pressed || dropping)
                    return
                const mx = mouse.x - startX
                const my = mouse.y - startY
                if (!active && Math.hypot(mx, my) < 8)
                    return
                if (!active && mx <= Math.abs(my) && my <= Math.abs(mx)) {
                    // Up or left, toward the screen: hand the file to another app.
                    dropping = true
                    fileDrag.Drag.active = true
                    return
                }
                active = true
                // Right dismisses, down deletes: follow one axis.
                if (Math.abs(mx) > Math.abs(my)) { dx = Math.max(0, mx); dy = 0 }
                else { dy = Math.max(0, my); dx = 0 }
            }
            onReleased: {
                if (dropping) {
                    fileDrag.Drag.active = false
                    dropping = false
                    return
                }
                if (active) {
                    active = false
                    if (dx > 90) { root.dismiss(); return }
                    if (dy > 70) { root.discard(); return }
                    dx = 0
                    dy = 0
                    return
                }
                Quickshell.execDetached(["xdg-open", root.path])
                root.dismiss()
            }

            Behavior on dx { enabled: !drag.active; NumberAnimation { duration: 160 } }
            Behavior on dy { enabled: !drag.active; NumberAnimation { duration: 160 } }
        }

        Item {
            id: fileDrag
            anchors.fill: parent
            Drag.dragType: Drag.Automatic
            Drag.supportedActions: Qt.CopyAction
            Drag.mimeData: { "text/uri-list": "file://" + root.path + "\r\n" }
            Drag.imageSource: "file://" + root.path
            Drag.onDragFinished: dropAction => { if (dropAction !== Qt.IgnoreAction) root.dismiss() }
        }

        // Actions, on hover.
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 12
            spacing: 6
            opacity: hover.hovered && !drag.active ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: Theme.durationFast } }

            Repeater {
                model: [
                    { glyph: "󰲶", tip: "Edit", show: true, action: () => { root.editRequested(root.path, image.implicitWidth, image.implicitHeight); root.done() } },
                    { glyph: "󰤱", tip: "Pin", show: true, action: () => { root.pinRequested(root.path, root.saved); root.done() } },
                    { glyph: "󰆓", tip: "Save", show: !root.saved, action: () => root.save() },
                    { glyph: "󰧧", tip: "Delete", show: true, action: () => root.discard() },
                    { glyph: "󰅖", tip: "Close", show: true, action: () => root.dismiss() }
                ].filter(a => a.show)

                Rectangle {
                    required property var modelData
                    width: 32
                    height: 32
                    radius: 16
                    color: btn.containsMouse ? Theme.accent : Theme.island
                    border.color: Theme.islandBorder
                    border.width: 1

                    Text {
                        anchors.centerIn: parent
                        text: parent.modelData.glyph
                        color: btn.containsMouse ? Theme.accentText : Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 16
                    }

                    MouseArea {
                        id: btn
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: parent.modelData.action()
                    }
                }
            }
        }
    }
}
