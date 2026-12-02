import QtQuick
import QtQuick.Shapes
import Quickshell

Item {
    id: crossScreenSelector

    required property var controller
    required property real screenX
    required property real screenY
    visible: ["region", "analyze", "record", "scroll"].includes(crossScreenSelector.controller.mode)
    anchors.fill: parent

    property real localSelX: crossScreenSelector.controller.selectionX - crossScreenSelector.screenX
    property real localSelY: crossScreenSelector.controller.selectionY - crossScreenSelector.screenY
    property real localSelWidth: crossScreenSelector.controller.selectionWidth
    property real localSelHeight: crossScreenSelector.controller.selectionHeight

    property real clampedX: Math.max(0, localSelX)
    property real clampedY: Math.max(0, localSelY)
    property real clampedRight: Math.min(crossScreenSelector.width, localSelX + localSelWidth)
    property real clampedBottom: Math.min(crossScreenSelector.height, localSelY + localSelHeight)
    property real clampedWidth: Math.max(0, clampedRight - clampedX)
    property real clampedHeight: Math.max(0, clampedBottom - clampedY)

    property real mouseX: 0
    property real mouseY: 0


    ShaderEffect {
        anchors.fill: parent
        z: 0

        property vector4d selectionRect: Qt.vector4d(
            crossScreenSelector.clampedX,
            crossScreenSelector.clampedY,
            crossScreenSelector.clampedWidth,
            crossScreenSelector.clampedHeight
        )
        property real dimOpacity: Theme.captureWash.a
        property vector2d screenSize: Qt.vector2d(parent.width, parent.height)
        property real borderRadius: Theme.radiusMedium
        property real outlineThickness: (crossScreenSelector.clampedWidth > 1 && crossScreenSelector.clampedHeight > 1) ? 2.0 : 0.0
        property color outlineColor: Theme.accent

        fragmentShader: Qt.resolvedUrl("../shaders/dimming.frag.qsb")
    }

    // Dashed guides: a crosshair at the pointer while hovering, else lines
    // through the selection's edges. Moved, never redrawn: the full-screen
    // Canvas they replace repainted 2560x1440 in software on every pointer
    // move, on every screen.
    readonly property bool guidesOn: !controller.annotating
    readonly property bool hoverGuides: guidesOn && !controller.isSelecting && regionMouseArea.containsMouse && !(liveOn && hoveringWord)
    readonly property bool edgeGuides: guidesOn && !hoverGuides && clampedWidth > 0 && clampedHeight > 0

    component DashLine: Shape {
        property bool vertical: true
        z: 2
        width: vertical ? 1 : crossScreenSelector.width
        height: vertical ? crossScreenSelector.height : 1
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: Qt.rgba(1, 1, 1, 0.35)
            strokeWidth: 1
            strokeStyle: ShapePath.DashLine
            dashPattern: [4, 4]
            fillColor: "transparent"
            startX: 0.5
            startY: 0.5
            PathLine { x: vertical ? 0.5 : crossScreenSelector.width; y: vertical ? crossScreenSelector.height : 0.5 }
        }
    }

    DashLine { visible: crossScreenSelector.hoverGuides; x: crossScreenSelector.mouseX }
    DashLine { visible: crossScreenSelector.hoverGuides; vertical: false; y: crossScreenSelector.mouseY }
    DashLine { visible: crossScreenSelector.edgeGuides; x: crossScreenSelector.clampedX }
    DashLine { visible: crossScreenSelector.edgeGuides; x: crossScreenSelector.clampedX + crossScreenSelector.clampedWidth }
    DashLine { visible: crossScreenSelector.edgeGuides; vertical: false; y: crossScreenSelector.clampedY }
    DashLine { visible: crossScreenSelector.edgeGuides; vertical: false; y: crossScreenSelector.clampedY + crossScreenSelector.clampedHeight }

    Rectangle {
        visible: crossScreenSelector.controller.isSelecting && crossScreenSelector.clampedWidth > 20 && crossScreenSelector.clampedHeight > 20
        x: Math.min(Math.max(10, crossScreenSelector.clampedX + (crossScreenSelector.clampedWidth - width) / 2),
                    parent.width - width - 10)
        y: crossScreenSelector.clampedY > height + 10
            ? crossScreenSelector.clampedY - height - 8
            : crossScreenSelector.clampedY + 8
        width: readingLabel.implicitWidth + 20
        height: 28
        radius: height / 2
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1
        z: 4

        Text {
            id: readingLabel
            anchors.centerIn: parent
            text: Math.round(crossScreenSelector.controller.selectionWidth) + " × " + Math.round(crossScreenSelector.controller.selectionHeight)
            font.family: Theme.fontMono
            font.pixelSize: Theme.fontSizeSmall
            font.weight: Font.DemiBold
            color: Theme.text
        }
    }

    // Text mode: what the selection reads, beside it (left, else right, else
    // inside), with a button to copy it.
    Rectangle {
        id: ocrBox

        readonly property var ctrl: crossScreenSelector.controller
        readonly property real gap: 12
        readonly property real centerX: ctrl.selectionX + ctrl.selectionWidth / 2 - crossScreenSelector.screenX
        readonly property real centerY: ctrl.selectionY + ctrl.selectionHeight / 2 - crossScreenSelector.screenY
        readonly property bool onThisScreen: centerX >= 0 && centerX < crossScreenSelector.width
            && centerY >= 0 && centerY < crossScreenSelector.height
        readonly property bool fitsLeft: crossScreenSelector.clampedX - gap - width >= 10
        readonly property bool fitsRight: crossScreenSelector.clampedX + crossScreenSelector.clampedWidth + gap + width
            <= crossScreenSelector.width - 10
        readonly property string shown: ctrl.ocrText.length > 600 ? ctrl.ocrText.substring(0, 600) + "…" : ctrl.ocrText

        visible: ctrl.ocrActive && ctrl.ocrHasSelection && onThisScreen
        z: 6
        width: Math.max(200, Math.min(320, ocrLabel.implicitWidth + 24))
        height: ocrColumn.implicitHeight + 20
        x: fitsLeft ? crossScreenSelector.clampedX - gap - width
            : fitsRight ? crossScreenSelector.clampedX + crossScreenSelector.clampedWidth + gap
            : Math.max(10, Math.min(crossScreenSelector.clampedX + crossScreenSelector.clampedWidth - width - 10,
                                    crossScreenSelector.width - width - 10))
        y: Math.max(10, Math.min(crossScreenSelector.clampedY, crossScreenSelector.height - height - 10))
        radius: Theme.radiusMedium
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1

        // Clicks on the box must not start a new selection underneath.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }

        Column {
            id: ocrColumn
            x: 12
            y: 10
            width: parent.width - 24
            spacing: 10

            Text {
                id: ocrLabel
                width: parent.width
                text: ocrBox.ctrl.ocrError ? "Couldn't read the text: " + ocrBox.ctrl.ocrError
                    : ocrBox.shown ? ocrBox.shown
                    : ocrBox.ctrl.ocrBusy ? "Reading…"
                    : "No text found"
                color: ocrBox.ctrl.ocrError ? Theme.red
                    : ocrBox.shown ? Theme.text : Theme.textMuted
                opacity: ocrBox.ctrl.ocrBusy && ocrBox.shown ? 0.55 : 1
                wrapMode: Text.Wrap
                maximumLineCount: 15
                elide: Text.ElideRight
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall

                Behavior on opacity { NumberAnimation { duration: Theme.durationFast } }
            }

            Rectangle {
                id: ocrCopy
                readonly property bool enabled_: ocrBox.ctrl.ocrText !== "" || ocrBox.ctrl.ocrBusy
                width: parent.width
                height: 30
                radius: Theme.radiusSmall
                color: !enabled_ ? Theme.islandSurface
                    : ocrCopyArea.containsMouse ? Theme.accentHover : Theme.accent
                opacity: enabled_ ? 1 : 0.5

                Behavior on color { ColorAnimation { duration: Theme.durationFast } }

                Text {
                    anchors.centerIn: parent
                    text: ocrBox.ctrl.ocrCopyPending ? "Copying…" : "Copy text  ⏎"
                    color: Theme.accentText
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: ocrCopyArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: ocrCopy.enabled_ ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: ocrBox.ctrl.copyOcrText()
                }
            }
        }
    }

    // Live Text: the words read from the screen. Hovering shows them,
    // dragging across selects them, double click takes a word, triple
    // click a line.
    readonly property bool liveOn: controller.ocrActive && !controller.annotating
    Repeater {
        model: crossScreenSelector.liveOn ? crossScreenSelector.controller.liveWords : []

        Rectangle {
            required property var modelData
            required property int index
            readonly property bool selected: {
                const c = crossScreenSelector.controller
                return c.liveHasSelection && index >= Math.min(c.liveAnchor, c.liveCursor) && index <= Math.max(c.liveAnchor, c.liveCursor)
            }
            visible: x + width > 0 && x < crossScreenSelector.width && y + height > 0 && y < crossScreenSelector.height
            x: modelData.x - crossScreenSelector.screenX - 2
            y: modelData.y - crossScreenSelector.screenY - 2
            width: modelData.width + 4
            height: modelData.height + 4
            radius: 3
            z: 2
            color: selected ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.42)
                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, crossScreenSelector.controller.isSelecting ? 0 : 0.10)
        }
    }

    // What a word selection holds, beside its last word.
    Rectangle {
        id: livePill
        readonly property var ctrl: crossScreenSelector.controller
        readonly property var last: ctrl.liveHasSelection ? ctrl.liveWords[Math.max(ctrl.liveAnchor, ctrl.liveCursor)] : null
        readonly property real lx: last ? last.x + last.width - crossScreenSelector.screenX : 0
        readonly property real ly: last ? last.y + last.height - crossScreenSelector.screenY : 0
        visible: crossScreenSelector.liveOn && last !== null && !crossScreenSelector.wordDragging
            && lx >= 0 && lx < crossScreenSelector.width && ly >= 0 && ly < crossScreenSelector.height
        x: Math.max(10, Math.min(lx - width / 2, crossScreenSelector.width - width - 10))
        y: ly + 10 + height < crossScreenSelector.height - 10 ? ly + 10 : ly - height - 30
        z: 6
        width: pillRow.implicitWidth + 20
        height: 32
        radius: 16
        color: pillArea.containsMouse ? Theme.accentHover : Theme.accent

        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 8
            Text {
                text: {
                    const t = livePill.ctrl.liveSelectionText.replace(/\s+/g, " ")
                    return t.length > 40 ? t.substring(0, 40) + "…" : t
                }
                color: Theme.accentText
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
            }
            Text {
                text: "Copy ⏎"
                color: Theme.accentText
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.DemiBold
            }
        }

        MouseArea {
            id: pillArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: livePill.ctrl.copyLiveSelection()
        }
    }

    property bool wordDragging: false
    property bool hoveringWord: false
    property real lastPressTime: 0
    property int pressCount: 0

    MouseArea {
        id: regionMouseArea
        anchors.fill: parent
        z: 3
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton

        cursorShape: crossScreenSelector.liveOn && crossScreenSelector.hoveringWord ? Qt.IBeamCursor : Qt.CrossCursor

        onPressed: (mouse) => {
            const ctrl = crossScreenSelector.controller
            if (crossScreenSelector.liveOn) {
                const gx = crossScreenSelector.screenX + mouse.x
                const gy = crossScreenSelector.screenY + mouse.y
                const now = Date.now()
                crossScreenSelector.pressCount = now - crossScreenSelector.lastPressTime < 400 ? crossScreenSelector.pressCount + 1 : 1
                crossScreenSelector.lastPressTime = now
                const hit = ctrl.liveWordAt(gx, gy, false)
                if (hit >= 0) {
                    // The region selection gives way to the word selection.
                    ctrl.globalStartX = ctrl.globalEndX = gx
                    ctrl.globalStartY = ctrl.globalEndY = gy
                    if (crossScreenSelector.pressCount >= 3) {
                        ctrl.liveSelectLine(hit)
                    } else if (crossScreenSelector.pressCount === 2) {
                        ctrl.liveAnchor = hit
                        ctrl.liveCursor = hit
                    } else {
                        if ((mouse.modifiers & Qt.ShiftModifier) && ctrl.liveAnchor >= 0)
                            ctrl.liveCursor = hit
                        else {
                            ctrl.liveAnchor = hit
                            ctrl.liveCursor = hit
                        }
                        crossScreenSelector.wordDragging = true
                    }
                    return
                }
                ctrl.liveAnchor = -1
                ctrl.liveCursor = -1
            }
            crossScreenSelector.controller.shiftHeld = (mouse.modifiers & Qt.ShiftModifier)
            crossScreenSelector.controller.isSelecting = true
            const globalX = crossScreenSelector.screenX + mouse.x
            const globalY = crossScreenSelector.screenY + mouse.y
            crossScreenSelector.controller.globalStartX = globalX
            crossScreenSelector.controller.globalStartY = globalY
            crossScreenSelector.controller.globalEndX = globalX
            crossScreenSelector.controller.globalEndY = globalY
        }

        onPositionChanged: (mouse) => {
            crossScreenSelector.mouseX = mouse.x
            crossScreenSelector.mouseY = mouse.y
            if (crossScreenSelector.liveOn) {
                const gx = crossScreenSelector.screenX + mouse.x
                const gy = crossScreenSelector.screenY + mouse.y
                if (crossScreenSelector.wordDragging) {
                    const near = crossScreenSelector.controller.liveWordAt(gx, gy, true)
                    if (near >= 0)
                        crossScreenSelector.controller.liveCursor = near
                    return
                }
                crossScreenSelector.hoveringWord = !pressed && crossScreenSelector.controller.liveWordAt(gx, gy, false) >= 0
            }

            if (pressed) {
                crossScreenSelector.controller.globalEndX = crossScreenSelector.screenX + mouse.x
                crossScreenSelector.controller.globalEndY = crossScreenSelector.screenY + mouse.y
            }
        }

        onReleased: (mouse) => {
            const ctrl = crossScreenSelector.controller
            if (crossScreenSelector.wordDragging) {
                crossScreenSelector.wordDragging = false
                return
            }
            ctrl.isSelecting = false
            if (ctrl.mode === "record") {
                const w = ctrl.selectionWidth
                const h = ctrl.selectionHeight
                if (w < 5 && h < 5) {
                    const gx = ctrl.selectionX
                    const gy = ctrl.selectionY
                    let sx = crossScreenSelector.screenX
                    let sy = crossScreenSelector.screenY
                    let sw = crossScreenSelector.width
                    let sh = crossScreenSelector.height
                    for (var i = 0; i < Quickshell.screens.length; i++) {
                        const s = Quickshell.screens[i]
                        if (gx >= s.x && gx < s.x + s.width && gy >= s.y && gy < s.y + s.height) {
                            sx = s.x
                            sy = s.y
                            sw = s.width
                            sh = s.height
                            break
                        }
                    }
                    ctrl.startRecording(sx, sy, sw, sh)
                } else {
                    ctrl.startRecording(ctrl.selectionX, ctrl.selectionY, w, h)
                }
                return
            }
            if (ctrl.mode === "scroll") {
                ctrl.startScrollCapture(ctrl.selectionX, ctrl.selectionY, ctrl.selectionWidth, ctrl.selectionHeight)
                return
            }
            // Text mode keeps the selection: its text is read live and copied
            // from the box beside it (or with Enter).
            if (ctrl.ocrActive)
                return
            const openEditor = (mouse.modifiers & Qt.ShiftModifier) || ctrl.shiftHeld
            ctrl.processScreenshot(
                ctrl.selectionX,
                ctrl.selectionY,
                ctrl.selectionWidth,
                ctrl.selectionHeight,
                openEditor
            )
        }
    }

    Repeater {
        model: crossScreenSelector.controller.mode === "analyze" && crossScreenSelector.controller.analyzeEngine === "lens"
            ? crossScreenSelector.controller.detectedQRCodes
            : []

        Rectangle {
            id: qrOverlay
            required property var modelData
            required property int index

            property real imgX: modelData.x + crossScreenSelector.controller.minScreenX
            property real imgY: modelData.y + crossScreenSelector.controller.minScreenY
            property real localX: imgX - crossScreenSelector.screenX
            property real localY: imgY - crossScreenSelector.screenY

            visible: localX + modelData.width > 0 && localX < crossScreenSelector.width &&
                     localY + modelData.height > 0 && localY < crossScreenSelector.height

            x: localX - 8
            y: localY - 8
            width: modelData.width + 16
            height: modelData.height + 16
            radius: Theme.radiusSmall
            color: qrMouseArea.containsMouse ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.25) : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
            border.color: Theme.accent
            border.width: 2
            z: 5

            Behavior on color { ColorAnimation { duration: Theme.durationFast } }

            Rectangle {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: -6
                width: 28
                height: 28
                radius: 14
                color: Theme.accent

                Image {
                    anchors.centerIn: parent
                    width: 16
                    height: 16
                    sourceSize: Qt.size(64, 64)
                    source: Qt.resolvedUrl("../icons/qr.svg")
                    fillMode: Image.PreserveAspectFit
                }
            }

            Rectangle {
                visible: qrMouseArea.containsMouse
                anchors.top: parent.bottom
                anchors.left: parent.left
                anchors.topMargin: 8
                width: qrDataColumn.width + 24
                height: qrDataColumn.height + 14
                radius: Theme.radiusSmall
                color: Theme.island
                border.color: Theme.islandBorder
                border.width: 1
                z: 10

                Column {
                    id: qrDataColumn
                    anchors.centerIn: parent
                    spacing: 3

                    Text {
                        text: qrOverlay.modelData.data.length > 60
                            ? qrOverlay.modelData.data.substring(0, 60) + "..."
                            : qrOverlay.modelData.data
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    Text {
                        text: "Click to copy" + (qrOverlay.modelData.data.indexOf("http") === 0 ? " & open" : "")
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeLabel
                        font.weight: Font.DemiBold
                    }
                }
            }

            MouseArea {
                id: qrMouseArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                z: 10

                onClicked: {
                    var data = qrOverlay.modelData.data
                    var isUrl = data.indexOf("http://") === 0 || data.indexOf("https://") === 0
                    var cmd = isUrl
                        ? "printf '%s' '" + data.replace(/'/g, "'\"'\"'") + "' | wl-copy && notify-send 'QR Code' 'Copied & opening...' && xdg-open '" + data.replace(/'/g, "'\"'\"'") + "'"
                        : "printf '%s' '" + data.replace(/'/g, "'\"'\"'") + "' | wl-copy && notify-send 'QR Code' 'Copied to clipboard'"
                    cmd += " && rm -f '" + crossScreenSelector.controller.tempPath + "'"
                    crossScreenSelector.controller.ready = false
                    Quickshell.execDetached(["sh", "-c", cmd])
                    crossScreenSelector.controller.tempPath = ""
                    crossScreenSelector.controller.requestFlash()
                    crossScreenSelector.controller.scheduleExit()
                }
            }
        }
    }
}
