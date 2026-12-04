import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets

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
    readonly property bool hovered: hover.hovered || actionsHover.hovered
    readonly property real actionsSpace: pill.height + 8
    implicitWidth: Math.max(card.width, pill.width) + 40
    implicitHeight: card.height + actionsSpace + 40
    mask: Region {
        item: card
        Region { item: actions.shown ? actions : null }
    }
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
        running: !root.hovered && !drag.active
        onTriggered: root.dismiss()
    }

    Rectangle {
        id: card
        readonly property real maxW: 280
        readonly property real maxH: 190
        // Enough for the rounded corners; a thinner shot sits in the middle.
        readonly property real minW: 56
        readonly property real minH: 56
        readonly property real ratio: image.implicitWidth > 0 ? image.implicitWidth / image.implicitHeight : 16 / 9
        readonly property real fitW: Math.round(ratio >= maxW / maxH ? maxW : maxH * ratio)
        readonly property real fitH: Math.round(ratio >= maxW / maxH ? maxW / ratio : maxH)
        readonly property bool letterboxed: fitW < minW || fitH < minH
        width: Math.max(minW, fitW)
        height: Math.max(minH, fitH)
        x: root.width - 20 - width + drag.dx
        y: 20 + root.actionsSpace + drag.dy
        radius: Theme.radiusMedium + 4
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1
        opacity: 1 - Math.min(0.8, Math.max(drag.dx, drag.dy, 0) / 200)

        // Slides in from the right.
        transform: Translate { id: enter; x: 60 }
        NumberAnimation { target: enter; property: "x"; to: 0; duration: 260; easing.type: Easing.OutCubic; running: true }
        Component.onCompleted: opacity = 1

        ClippingRectangle {
            anchors.fill: parent
            radius: card.radius
            color: "transparent"

            // Behind a letterboxed shot: itself, blurred and dimmed.
            Image {
                id: backdrop
                anchors.fill: parent
                anchors.margins: -48
                visible: false
                source: card.letterboxed ? "file://" + root.path : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: false
                sourceSize.width: 200
            }

            // Larger than the card: the blur fades out toward its own edges.
            MultiEffect {
                anchors.fill: parent
                anchors.margins: -48
                visible: card.letterboxed
                source: backdrop
                blurEnabled: true
                blur: 1
                blurMax: 64
                brightness: -0.35
                saturation: -0.2
            }

            Image {
                id: image
                anchors.fill: parent
                source: "file://" + root.path
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: false
                smooth: true
                mipmap: true
                sourceSize.width: 600
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: card.radius
            color: "transparent"
            border.color: Theme.islandBorder
            border.width: 1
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
            // Otherwise the drag shows the image at full size.
            Drag.imageSourceSize: Qt.size(Math.max(1, card.fitW), Math.max(1, card.fitH))
            Drag.onDragFinished: dropAction => { if (dropAction !== Qt.IgnoreAction) root.dismiss() }
        }

    }

    // Actions float above the card, so they fit whatever its shape. The
    // strip is part of the input region only while shown, and touches the
    // card, so moving onto it keeps the hover.
    Item {
        id: actions
        readonly property bool shown: root.hovered && !drag.active
        x: Math.max(20, card.x + card.width - width)
        y: card.y - height
        width: pill.width
        height: pill.height + 8
        opacity: shown ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.durationFast } }

        HoverHandler { id: actionsHover }

        Rectangle {
            id: pill
            width: buttons.width + 12
            height: buttons.height + 12
            radius: height / 2
            color: Theme.island
            border.color: Theme.islandBorder
            border.width: 1

            Row {
                id: buttons
                anchors.centerIn: parent
                spacing: 4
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
                        color: btn.containsMouse ? Theme.accent : "transparent"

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
}
