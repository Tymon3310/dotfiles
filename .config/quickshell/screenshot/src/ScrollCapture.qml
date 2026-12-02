import QtQuick

// Scrolling capture, per screen: the region stays outlined (the frame sits
// outside it, so it never lands in a capture) while the pointer goes
// through to the app. The screen holding the region shows the panel with
// the stitch so far.
Item {
    id: root

    required property var controller
    required property real screenX
    required property real screenY
    // The only part of the overlay that takes input; null elsewhere.
    readonly property Item panelItem: holdsRegion ? panel : null

    readonly property var r: controller.scrollRect
    readonly property real rx: r ? r.x - screenX : 0
    readonly property real ry: r ? r.y - screenY : 0
    readonly property real rw: r ? r.width : 0
    readonly property real rh: r ? r.height : 0
    readonly property bool holdsRegion: r !== null && rx + rw / 2 >= 0 && rx + rw / 2 < width && ry + rh / 2 >= 0 && ry + rh / 2 < height

    visible: controller.scrolling

    // Dim around the region.
    Rectangle { color: Qt.rgba(0, 0, 0, 0.35); x: 0; y: 0; width: parent.width; height: Math.max(0, root.ry) }
    Rectangle { color: Qt.rgba(0, 0, 0, 0.35); x: 0; y: root.ry + root.rh; width: parent.width; height: Math.max(0, parent.height - root.ry - root.rh) }
    Rectangle { color: Qt.rgba(0, 0, 0, 0.35); x: 0; y: root.ry; width: Math.max(0, root.rx); height: root.rh }
    Rectangle { color: Qt.rgba(0, 0, 0, 0.35); x: root.rx + root.rw; y: root.ry; width: Math.max(0, parent.width - root.rx - root.rw); height: root.rh }

    Rectangle {
        x: root.rx - 3
        y: root.ry - 3
        width: root.rw + 6
        height: root.rh + 6
        color: "transparent"
        border.color: root.controller.scrollProblem ? Theme.red : Theme.accent
        border.width: 2
        radius: 4
    }

    Rectangle {
        id: panel

        readonly property real gap: 16
        readonly property bool fitsRight: root.rx + root.rw + gap + width <= root.width - 10
        readonly property bool fitsLeft: root.rx - gap - width >= 10
        visible: root.holdsRegion
        width: 220
        height: panelColumn.implicitHeight + 24
        x: fitsRight ? root.rx + root.rw + gap : fitsLeft ? root.rx - gap - width : root.width - width - 10
        y: Math.max(10, Math.min(root.ry, root.height - height - 10))
        radius: Theme.radiusMedium
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1

        Column {
            id: panelColumn
            x: 12
            y: 12
            width: parent.width - 24
            spacing: 10

            Text {
                width: parent.width
                text: root.controller.scrollFrames === 0 ? "Scroll the page slowly…"
                    : `${root.controller.scrollHeight} px tall`
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.DemiBold
            }

            Text {
                visible: text !== ""
                width: parent.width
                text: root.controller.scrollProblem
                color: Theme.red
                wrapMode: Text.Wrap
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeLabel
            }

            // The stitch so far, its bottom in view.
            Rectangle {
                visible: root.controller.scrollPreview !== ""
                width: parent.width
                height: Math.min(320, preview.implicitHeight * width / Math.max(1, preview.implicitWidth))
                color: "#000000"
                radius: Theme.radiusSmall
                clip: true

                Image {
                    id: preview
                    width: parent.width
                    height: implicitHeight * width / Math.max(1, implicitWidth)
                    y: Math.min(0, parent.height - height)
                    source: root.controller.scrollPreview ? "file://" + root.controller.scrollPreview : ""
                    cache: false
                    asynchronous: true
                    smooth: true
                }
            }

            Row {
                spacing: 6

                Repeater {
                    model: [
                        { label: "Done", tip: "Copy and save", accent: true, action: () => root.controller.finishScrollCapture(false) },
                        { label: "Edit", tip: "Open in the editor", accent: false, action: () => root.controller.finishScrollCapture(true) },
                        { label: "󰅖", icon: true, tip: "Cancel", accent: false, action: () => root.controller.exitTool() }
                    ]

                    Rectangle {
                        required property var modelData
                        width: modelData.icon ? 32 : (panelColumn.width - 32 - 12) / 2
                        height: 30
                        radius: Theme.radiusSmall
                        color: modelData.accent ? (btn.containsMouse ? Theme.accentHover : Theme.accent)
                            : (btn.containsMouse ? Theme.islandSurfaceHover : Theme.islandSurface)
                        border.color: Theme.islandBorder
                        border.width: modelData.accent ? 0 : 1

                        Text {
                            anchors.centerIn: parent
                            text: parent.modelData.label
                            color: parent.modelData.accent ? Theme.accentText : Theme.text
                            font.family: parent.modelData.icon ? Theme.fontMono : Theme.fontFamily
                            font.pixelSize: parent.modelData.icon ? 16 : Theme.fontSizeSmall
                            font.weight: Font.DemiBold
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

        focus: root.holdsRegion && root.controller.scrolling
        Keys.onReturnPressed: root.controller.finishScrollCapture(false)
        Keys.onEscapePressed: root.controller.exitTool()
    }
}
