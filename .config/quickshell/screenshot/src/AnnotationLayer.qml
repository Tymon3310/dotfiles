import QtQuick
import QtQuick.Effects

// One per screen while annotating: draws the marks over the frozen frame,
// takes the pointer for new ones, and shows the tool bar on the screen that
// holds the selection. Marks live in the controller in global coordinates.
Item {
    id: annot

    required property var controller
    required property real screenX
    required property real screenY

    readonly property var rect: controller.annotationRect
    readonly property real rectX: rect ? rect.x - screenX : 0
    readonly property real rectY: rect ? rect.y - screenY : 0
    readonly property real rectW: rect ? rect.width : 0
    readonly property real rectH: rect ? rect.height : 0
    readonly property bool holdsSelection: {
        if (!rect)
            return false
        const cx = rectX + rectW / 2
        const cy = rectY + rectH / 2
        return cx >= 0 && cx < width && cy >= 0 && cy < height
    }

    property var draft: null

    visible: controller.annotating
    anchors.fill: parent
    z: 20

    function clampToRect(gx, gy) {
        const r = annot.rect
        return [Math.max(r.x, Math.min(r.x + r.width, gx)), Math.max(r.y, Math.min(r.y + r.height, gy))]
    }

    function drawMark(ctx, mark) {
        const pts = mark.points.map(p => [p[0] - annot.screenX, p[1] - annot.screenY])
        const a = pts[0]
        const b = pts[pts.length - 1]
        ctx.save()
        ctx.lineCap = "round"
        ctx.lineJoin = "round"
        ctx.strokeStyle = mark.color
        ctx.fillStyle = mark.color
        ctx.lineWidth = mark.width
        switch (mark.tool) {
        case "highlighter":
            ctx.globalAlpha = 0.4
            ctx.lineWidth = mark.width * 4
            // fall through
        case "pen":
            ctx.beginPath()
            ctx.moveTo(a[0], a[1])
            for (let i = 1; i < pts.length; i++)
                ctx.lineTo(pts[i][0], pts[i][1])
            if (pts.length === 1)
                ctx.lineTo(a[0] + 0.01, a[1])
            ctx.stroke()
            break
        case "line":
            ctx.beginPath()
            ctx.moveTo(a[0], a[1])
            ctx.lineTo(b[0], b[1])
            ctx.stroke()
            break
        case "arrow": {
            const g = annot.controller.arrowGeometry(a[0], a[1], b[0], b[1], mark.width)
            ctx.beginPath()
            ctx.moveTo(a[0], a[1])
            ctx.lineTo(g.shaftEnd[0], g.shaftEnd[1])
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(g.tip[0], g.tip[1])
            ctx.lineTo(g.left[0], g.left[1])
            ctx.lineTo(g.right[0], g.right[1])
            ctx.closePath()
            ctx.fill()
            break
        }
        case "rect":
            ctx.strokeRect(Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1]))
            break
        case "ellipse":
            ctx.beginPath()
            ctx.ellipse(Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1]))
            ctx.stroke()
            break
        case "cover":
            ctx.fillStyle = "#000000"
            ctx.fillRect(Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1]))
            break
        case "blur":
            // Committed blurs are real (below); the one being dragged is outlined.
            ctx.setLineDash([5, 4])
            ctx.lineWidth = 1.5
            ctx.strokeStyle = "#ffffff"
            ctx.strokeRect(Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1]))
            break
        }
        ctx.restore()
    }

    // Real blur previews for committed blur marks, cut from the capture.
    Repeater {
        model: annot.controller.annotations.filter(m => m.tool === "blur")

        Item {
            required property var modelData
            readonly property var a: modelData.points[0]
            readonly property var b: modelData.points[modelData.points.length - 1]
            x: Math.min(a[0], b[0]) - annot.screenX
            y: Math.min(a[1], b[1]) - annot.screenY
            width: Math.abs(b[0] - a[0])
            height: Math.abs(b[1] - a[1])
            clip: true

            Image {
                anchors.fill: parent
                source: annot.controller.tempPath ? "file://" + annot.controller.tempPath : ""
                sourceClipRect: Qt.rect(parent.x + annot.screenX - annot.controller.minScreenX,
                                        parent.y + annot.screenY - annot.controller.minScreenY,
                                        parent.width, parent.height)
                cache: false
                layer.enabled: true
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blur: 1.0
                    blurMax: 48
                    autoPaddingEnabled: false
                }
            }
        }
    }

    // Multi-selection: what lies in the box but wasn't picked (kitty 2 and 3
    // when 1 and 4 are) is left out of the result, so dim it here too.
    // Painted once per edit session, never on pointer moves.
    Canvas {
        id: unpicked
        visible: annot.controller.annotationItems.length > 0
        x: annot.rectX
        y: annot.rectY
        width: annot.rectW
        height: annot.rectH
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.fillStyle = Theme.captureWash
            ctx.fillRect(0, 0, width, height)
            for (const item of annot.controller.annotationItems)
                ctx.clearRect(item.x - annot.rect.x, item.y - annot.rect.y, item.width, item.height)
        }
        Connections {
            target: annot.controller
            function onAnnotationItemsChanged() { unpicked.requestPaint() }
        }
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
    }

    // Multi-selection: outline what the result keeps.
    Repeater {
        model: annot.controller.annotationItems

        Rectangle {
            required property var modelData
            x: modelData.x - annot.screenX
            y: modelData.y - annot.screenY
            width: modelData.width
            height: modelData.height
            color: "transparent"
            border.width: 2
            border.color: Theme.accent
            opacity: 0.7
        }
    }

    Canvas {
        id: canvas
        x: annot.rectX
        y: annot.rectY
        width: annot.rectW
        height: annot.rectH
        clip: true

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.translate(-x, -y)
            for (const mark of annot.controller.annotations)
                if (mark.tool !== "blur")
                    annot.drawMark(ctx, mark)
            if (annot.draft)
                annot.drawMark(ctx, annot.draft)
        }

        Connections {
            target: annot.controller
            function onAnnotationsChanged() { canvas.requestPaint() }
        }
    }
    onDraftChanged: canvas.requestPaint()

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.CrossCursor
        acceptedButtons: Qt.LeftButton

        onPressed: mouse => {
            const g = [mouse.x + annot.screenX, mouse.y + annot.screenY]
            const r = annot.rect
            // Outside the selection: swallow the press, so it can't start a
            // new selection underneath.
            if (!r || g[0] < r.x || g[0] > r.x + r.width || g[1] < r.y || g[1] > r.y + r.height)
                return
            annot.draft = {
                tool: annot.controller.annotateTool,
                color: annot.controller.annotateColor,
                width: annot.controller.annotateWidth,
                points: [g]
            }
        }

        onPositionChanged: mouse => {
            if (!annot.draft)
                return
            const g = annot.clampToRect(mouse.x + annot.screenX, mouse.y + annot.screenY)
            const d = annot.draft
            if (d.tool === "pen" || d.tool === "highlighter") {
                const last = d.points[d.points.length - 1]
                if (Math.hypot(g[0] - last[0], g[1] - last[1]) < 1.5)
                    return
                d.points.push(g)
            } else {
                d.points = [d.points[0], g]
            }
            annot.draft = Object.assign({}, d)
        }

        onReleased: {
            const d = annot.draft
            annot.draft = null
            if (!d)
                return
            const shape = d.tool !== "pen" && d.tool !== "highlighter"
            if (shape) {
                const a = d.points[0]
                const b = d.points[d.points.length - 1]
                if (d.points.length < 2 || Math.hypot(b[0] - a[0], b[1] - a[1]) < 3)
                    return
            }
            annot.controller.addAnnotation(d)
        }

        hoverEnabled: true
        onWheel: wheel => {
            const step = wheel.angleDelta.y > 0 ? 1 : -1
            annot.controller.annotateWidth = Math.max(1, Math.min(40, annot.controller.annotateWidth + step))
        }
    }

    // Tool bar: below the selection, else above, else inside its bottom.
    Rectangle {
        id: bar

        readonly property real gap: 12
        visible: annot.holdsSelection
        width: barRow.implicitWidth + 16
        height: 44
        radius: height / 2
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1
        x: Math.max(10, Math.min(annot.rectX + (annot.rectW - width) / 2, annot.width - width - 10))
        y: annot.rectY + annot.rectH + gap + height <= annot.height - 10 ? annot.rectY + annot.rectH + gap
            : annot.rectY - gap - height >= 10 ? annot.rectY - gap - height
            : annot.rectY + annot.rectH - height - gap

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.ArrowCursor
        }

        Row {
            id: barRow
            anchors.centerIn: parent
            spacing: 4

            Repeater {
                model: annot.controller.annotateTools

                Rectangle {
                    required property var modelData
                    required property int index
                    readonly property bool active: annot.controller.annotateTool === modelData.id
                    width: 32
                    height: 32
                    radius: 16
                    color: active ? Theme.accent : (toolArea.containsMouse ? Theme.islandSurfaceHover : "transparent")

                    Text {
                        anchors.centerIn: parent
                        text: parent.modelData.glyph
                        color: parent.active ? Theme.accentText : Theme.text
                        font.pixelSize: 15
                    }

                    MouseArea {
                        id: toolArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: annot.controller.annotateTool = parent.modelData.id
                    }

                    ToolTip_ {
                        shown: toolArea.containsMouse
                        label: `${parent.modelData.label}  ${parent.index + 1}`
                    }
                }
            }

            Rectangle { width: 1; height: 24; anchors.verticalCenter: parent.verticalCenter; color: Theme.islandBorder }

            Repeater {
                model: annot.controller.annotateColors

                Rectangle {
                    required property string modelData
                    readonly property bool active: annot.controller.annotateColor === modelData
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22
                    height: 22
                    radius: 11
                    color: modelData
                    border.width: active ? 2 : 1
                    border.color: active ? Theme.text : Theme.islandBorder

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -3
                        cursorShape: Qt.PointingHandCursor
                        onClicked: annot.controller.annotateColor = parent.modelData
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                horizontalAlignment: Text.AlignHCenter
                text: annot.controller.annotateWidth + "px"
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: Theme.fontSizeLabel
            }

            Rectangle { width: 1; height: 24; anchors.verticalCenter: parent.verticalCenter; color: Theme.islandBorder }

            Repeater {
                model: [
                    { glyph: "↶", tip: "Undo  Ctrl+Z", enabled: annot.controller.annotations.length > 0, action: () => annot.controller.undoAnnotation() },
                    { glyph: "↷", tip: "Redo  Ctrl+Shift+Z", enabled: annot.controller.redoStack.length > 0, action: () => annot.controller.redoAnnotation() },
                    { glyph: "⧉", tip: "Copy  Enter", enabled: true, action: () => annot.controller.finishAnnotation(false) },
                    { glyph: "⤓", tip: "Save + copy  Ctrl+S", enabled: true, action: () => annot.controller.finishAnnotation(true) }
                ]

                Rectangle {
                    required property var modelData
                    width: 32
                    height: 32
                    radius: 16
                    opacity: modelData.enabled ? 1 : 0.35
                    color: actionArea.containsMouse && modelData.enabled ? Theme.islandSurfaceHover : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: parent.modelData.glyph
                        color: Theme.text
                        font.pixelSize: 16
                    }

                    MouseArea {
                        id: actionArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: parent.modelData.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: if (parent.modelData.enabled) parent.modelData.action()
                    }

                    ToolTip_ {
                        shown: actionArea.containsMouse
                        label: parent.modelData.tip
                    }
                }
            }
        }
    }

    component ToolTip_: Rectangle {
        property bool shown: false
        property string label: ""
        visible: shown
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.top
        anchors.bottomMargin: 10
        width: tipText.implicitWidth + 16
        height: 24
        radius: 12
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1
        z: 10

        Text {
            id: tipText
            anchors.centerIn: parent
            text: parent.label
            color: Theme.text
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSizeLabel
        }
    }
}
