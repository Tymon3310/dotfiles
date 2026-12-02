import QtQuick
import QtQuick.Effects

// One per screen while editing: shows the part of the editor's viewport on
// this screen (the source, its marks, the crop handles) and takes the
// pointer for new marks. The screen holding the viewport's centre shows
// the tool bar and renders the marks for export. Marks live in the
// controller in source coordinates (see shell.qml).
Item {
    id: annot

    required property var controller
    required property real screenX
    required property real screenY
    // Where keyboard focus returns after editing a text mark.
    property Item focusHome: null

    readonly property var ctrl: controller
    readonly property var vp: ctrl.editorViewport
    readonly property real vx: vp ? vp.x - screenX : 0
    readonly property real vy: vp ? vp.y - screenY : 0
    readonly property real vw: vp ? vp.width : 0
    readonly property real vh: vp ? vp.height : 0
    readonly property real zoom: ctrl.editorZoom
    readonly property real ox: ctrl.editorOriginX
    readonly property real oy: ctrl.editorOriginY
    readonly property bool onThisScreen: vx + vw > 0 && vx < width && vy + vh > 0 && vy < height
    readonly property bool holdsSelection: {
        if (!vp)
            return false
        const cx = vx + vw / 2
        const cy = vy + vh / 2
        return cx >= 0 && cx < width && cy >= 0 && cy < height
    }

    property var draft: null
    // Select tool: the mark being dragged, as it was when the drag began.
    property var moveFrom: null
    // Text being typed: {index (-1 = new), x, y} in source coordinates.
    property var editingText: null

    visible: ctrl.annotating
    anchors.fill: parent
    z: 20

    function toSource(lx, ly) {
        return [(lx - vx) / zoom + ox, (ly - vy) / zoom + oy]
    }
    function toLocal(sx, sy) {
        return [vx + (sx - ox) * zoom, vy + (sy - oy) * zoom]
    }
    function clampToRect(p) {
        const r = ctrl.annotationRect
        return [Math.max(r.x, Math.min(r.x + r.width, p[0])), Math.max(r.y, Math.min(r.y + r.height, p[1]))]
    }

    readonly property string textFont: Theme.fontFamily
    function textSize(mark) { return 10 + mark.width * 3 }
    function counterRadius(mark) { return 10 + mark.width * 2 }
    function contrast(color) {
        const c = Qt.color(color)
        return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.6 ? "#000000" : "#ffffff"
    }

    // Bounding box of a mark in source coordinates (for picking).
    function markBounds(mark) {
        const pts = mark.points
        if (mark.tool === "text") {
            const p = pts[0]
            return { x: p[0], y: p[1], w: mark.w || 40, h: mark.h || annot.textSize(mark) }
        }
        if (mark.tool === "counter") {
            const r = annot.counterRadius(mark)
            return { x: pts[0][0] - r, y: pts[0][1] - r, w: 2 * r, h: 2 * r }
        }
        let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity
        for (const p of pts) {
            x0 = Math.min(x0, p[0]); y0 = Math.min(y0, p[1])
            x1 = Math.max(x1, p[0]); y1 = Math.max(y1, p[1])
        }
        const pad = (mark.tool === "highlighter" ? mark.width * 2 : mark.width / 2) + 4
        return { x: x0 - pad, y: y0 - pad, w: x1 - x0 + 2 * pad, h: y1 - y0 + 2 * pad }
    }

    function markAt(sx, sy) {
        const marks = ctrl.annotations
        const slack = 6 / annot.zoom
        for (let i = marks.length - 1; i >= 0; i--) {
            const b = annot.markBounds(marks[i])
            if (sx >= b.x - slack && sx <= b.x + b.w + slack && sy >= b.y - slack && sy <= b.y + b.h + slack)
                return i
        }
        return -1
    }

    function counterNumber(index) {
        let n = 0
        for (let i = 0; i <= index; i++)
            if (ctrl.annotations[i].tool === "counter")
                n++
        return n
    }

    // Paints `marks` in source coordinates; `area` is the crop (spotlight
    // and the multi-pick wash cover it). The caller sets the transform.
    function paintMarks(ctx, marks, area, ui) {
        const spots = marks.filter(m => m.tool === "spotlight")
        if (spots.length > 0) {
            ctx.save()
            ctx.fillStyle = Qt.rgba(0, 0, 0, 0.55)
            ctx.fillRule = Qt.OddEvenFill
            ctx.beginPath()
            ctx.rect(area.x, area.y, area.width, area.height)
            for (const m of spots) {
                const a = m.points[0]
                const b = m.points[m.points.length - 1]
                ctx.roundedRect(Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1]), 8, 8)
            }
            ctx.fill()
            ctx.restore()
        }
        for (let i = 0; i < marks.length; i++)
            if (marks[i].tool !== "spotlight")
                annot.drawMark(ctx, marks[i], i, ui)
    }

    function drawMark(ctx, mark, index, ui) {
        const pts = mark.points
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
            const g = ctrl.arrowGeometry(a[0], a[1], b[0], b[1], mark.width)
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
        case "fill":
            ctx.fillRect(Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1]))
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
        case "text": {
            if (annot.editingText && annot.editingText.index === index)
                break
            const size = annot.textSize(mark)
            ctx.font = `600 ${size}px "${annot.textFont}"`
            ctx.textBaseline = "top"
            // A thin outline in the opposite tone keeps text readable on
            // any background.
            ctx.lineWidth = Math.max(2, size / 7)
            ctx.strokeStyle = annot.contrast(mark.color) === "#000000" ? "rgba(0,0,0,0.55)" : "rgba(255,255,255,0.7)"
            const lines = mark.text.split("\n")
            for (let i = 0; i < lines.length; i++) {
                ctx.strokeText(lines[i], a[0], a[1] + i * size * 1.25)
                ctx.fillText(lines[i], a[0], a[1] + i * size * 1.25)
            }
            break
        }
        case "counter": {
            const r = annot.counterRadius(mark)
            ctx.beginPath()
            ctx.arc(a[0], a[1], r, 0, 2 * Math.PI)
            ctx.fill()
            ctx.lineWidth = Math.max(1.5, r / 9)
            ctx.strokeStyle = annot.contrast(mark.color)
            ctx.stroke()
            ctx.fillStyle = annot.contrast(mark.color)
            ctx.font = `700 ${Math.round(r * 1.1)}px "${annot.textFont}"`
            ctx.textAlign = "center"
            ctx.textBaseline = "middle"
            ctx.fillText(String(annot.counterNumber(index)), a[0], a[1] + r * 0.05)
            break
        }
        case "blur":
            // Committed blurs are real (below); the one being dragged is outlined.
            if (!ui || index >= 0)
                break
            ctx.setLineDash([5, 4])
            ctx.lineWidth = 1.5 / annot.zoom
            ctx.strokeStyle = "#ffffff"
            ctx.strokeRect(Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1]))
            break
        }
        ctx.restore()
    }

    // An image edit floats over the dimmed screens.
    Rectangle {
        anchors.fill: parent
        visible: annot.ctrl.editorImage !== ""
        color: Theme.captureWash
    }

    // The source as the export will see it: the frozen screens (or the
    // image), window captures on top. Blur previews sample it.
    Item {
        id: viewport
        visible: annot.onThisScreen
        x: annot.vx
        y: annot.vy
        width: annot.vw
        height: annot.vh
        clip: true

        Item {
            id: content
            transform: [
                Translate { x: -annot.ox; y: -annot.oy },
                Scale { xScale: annot.zoom; yScale: annot.zoom }
            ]

            Item {
                id: baseGroup
                readonly property real originX: annot.ctrl.editorImage ? 0 : annot.ctrl.minScreenX
                readonly property real originY: annot.ctrl.editorImage ? 0 : annot.ctrl.minScreenY
                x: originX
                y: originY
                width: baseImage.implicitWidth
                height: baseImage.implicitHeight

                Image {
                    id: baseImage
                    source: !annot.ctrl.annotating ? ""
                        : annot.ctrl.editorImage ? "file://" + annot.ctrl.editorImage
                        : annot.ctrl.tempPath ? "file://" + annot.ctrl.tempPath : ""
                    asynchronous: true
                    smooth: annot.zoom < 1
                    mipmap: annot.zoom < 1
                }

                Repeater {
                    model: annot.ctrl.annotationItems.filter(it => it.source)

                    Image {
                        required property var modelData
                        x: modelData.x - baseGroup.originX
                        y: modelData.y - baseGroup.originY
                        width: modelData.width
                        height: modelData.height
                        source: "file://" + modelData.source
                        fillMode: modelData.cover ? Image.PreserveAspectCrop : Image.Stretch
                        asynchronous: true
                        smooth: true
                    }
                }
            }

            Repeater {
                model: annot.ctrl.annotations.filter(m => m.tool === "blur")

                Item {
                    required property var modelData
                    readonly property var a: modelData.points[0]
                    readonly property var b: modelData.points[modelData.points.length - 1]
                    x: Math.min(a[0], b[0])
                    y: Math.min(a[1], b[1])
                    width: Math.abs(b[0] - a[0])
                    height: Math.abs(b[1] - a[1])
                    clip: true

                    ShaderEffectSource {
                        anchors.fill: parent
                        sourceItem: baseGroup
                        sourceRect: Qt.rect(parent.x - baseGroup.x, parent.y - baseGroup.y, parent.width, parent.height)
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
        }

        Canvas {
            id: canvas
            anchors.fill: parent
            renderStrategy: Canvas.Cooperative

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.scale(annot.zoom, annot.zoom)
                ctx.translate(-annot.ox, -annot.oy)
                const r = annot.ctrl.annotationRect
                if (!r)
                    return
                // Multi-selection: what lies in the box but wasn't picked
                // is left out of the result, so wash it here.
                const items = annot.ctrl.annotationItems
                if (items.length > 1) {
                    ctx.save()
                    ctx.fillStyle = Theme.captureWash
                    ctx.fillRule = Qt.OddEvenFill
                    ctx.beginPath()
                    ctx.rect(r.x, r.y, r.width, r.height)
                    for (const it of items)
                        ctx.rect(it.x, it.y, it.width, it.height)
                    ctx.fill()
                    ctx.restore()
                }
                annot.paintMarks(ctx, annot.ctrl.annotations, r, true)
                if (annot.draft)
                    annot.drawMark(ctx, annot.draft, -1, true)
                const sel = annot.ctrl.annotations[annot.ctrl.selectedMark]
                if (sel) {
                    const bb = annot.markBounds(sel)
                    ctx.save()
                    ctx.lineWidth = 1.5 / annot.zoom
                    ctx.setLineDash([4, 3])
                    ctx.strokeStyle = Theme.accent
                    ctx.strokeRect(bb.x, bb.y, bb.w, bb.h)
                    ctx.restore()
                }
            }
        }
    }

    function repaint() { canvas.requestPaint() }
    onDraftChanged: repaint()
    onZoomChanged: repaint()
    onOxChanged: repaint()
    onOyChanged: repaint()
    onEditingTextChanged: repaint()
    Connections {
        target: annot.ctrl
        function onAnnotationsChanged() { annot.repaint() }
        function onSelectedMarkChanged() { annot.repaint() }
        function onAnnotationRectChanged() { annot.repaint() }
        function onAnnotationItemsChanged() { annot.repaint() }
    }

    // Export: the marks at full size over a transparent crop.
    Canvas {
        id: exportCanvas
        property string path: ""
        visible: path !== ""
        opacity: 0
        renderStrategy: Canvas.Immediate
        renderTarget: Canvas.Image
        onPaint: {
            const r = annot.ctrl.annotationRect
            const ctx = getContext("2d")
            ctx.reset()
            ctx.translate(-r.x, -r.y)
            annot.paintMarks(ctx, annot.ctrl.annotations, r, false)
        }
        onPainted: {
            if (!path)
                return
            const target = path
            path = ""
            annot.ctrl.overlayReady(exportCanvas.save(target))
        }
    }
    Connections {
        target: annot.ctrl
        function onRequestOverlay(path) {
            if (!annot.holdsSelection)
                return
            if (annot.editingText)
                annot.commitText()
            const r = annot.ctrl.annotationRect
            if (annot.ctrl.annotations.length === 0) {
                annot.ctrl.overlayReady(false)
                return
            }
            exportCanvas.width = Math.round(r.width)
            exportCanvas.height = Math.round(r.height)
            exportCanvas.path = path
            exportCanvas.requestPaint()
        }
    }

    // Text marks are typed in place, at the mark's size and colour.
    TextMetrics { id: metrics }
    function measureText(mark) {
        const size = annot.textSize(mark)
        let w = 0
        for (const line of mark.text.split("\n")) {
            metrics.font.family = annot.textFont
            metrics.font.pixelSize = size
            metrics.font.weight = Font.DemiBold
            metrics.text = line
            w = Math.max(w, metrics.advanceWidth)
        }
        return { w: w + 4, h: mark.text.split("\n").length * size * 1.25 }
    }

    function beginText(index, sx, sy) {
        const mark = index >= 0 ? annot.ctrl.annotations[index] : null
        annot.editingText = { index: index, x: sx, y: sy }
        textEditor.text = mark ? mark.text : ""
        textEditor.color = mark ? mark.color : annot.ctrl.annotateColor
        textEditor.markWidth = mark ? mark.width : annot.ctrl.annotateWidth
        annot.ctrl.promptFocused = true
        textEditor.forceActiveFocus()
        textEditor.cursorPosition = textEditor.text.length
    }

    function commitText() {
        const t = annot.editingText
        if (!t)
            return
        annot.editingText = null
        annot.ctrl.promptFocused = false
        const text = textEditor.text.replace(/\s+$/, "")
        const old = t.index >= 0 ? annot.ctrl.annotations[t.index] : null
        if (old && !text) {
            const marks = annot.ctrl.annotations.slice()
            marks.splice(t.index, 1)
            annot.ctrl.commitMarks(marks)
        } else if (text) {
            const mark = { tool: "text", color: textEditor.color, width: textEditor.markWidth, points: [[t.x, t.y]], text: text }
            Object.assign(mark, annot.measureText(mark))
            if (old)
                annot.ctrl.replaceMark(t.index, mark)
            else
                annot.ctrl.addAnnotation(mark)
        }
        // Inside the overlay's focus scope the hidden editor would keep
        // focus; let it go first.
        textEditor.focus = false
        if (annot.focusHome)
            annot.focusHome.forceActiveFocus()
    }

    function cancelText() {
        annot.editingText = null
        annot.ctrl.promptFocused = false
        // Inside the overlay's focus scope the hidden editor would keep
        // focus; let it go first.
        textEditor.focus = false
        if (annot.focusHome)
            annot.focusHome.forceActiveFocus()
    }

    MouseArea {
        id: drawArea
        anchors.fill: parent
        readonly property string tool: annot.ctrl.annotateTool
        readonly property bool brush: tool === "pen" || tool === "highlighter"
        readonly property bool overImage: containsMouse && mouseX >= annot.vx && mouseX <= annot.vx + annot.vw
            && mouseY >= annot.vy && mouseY <= annot.vy + annot.vh
        property bool overMark: false
        cursorShape: panFrom ? Qt.ClosedHandCursor
            : tool === "select" ? (annot.moveFrom ? Qt.ClosedHandCursor : overMark ? Qt.SizeAllCursor : Qt.ArrowCursor)
            : !overImage ? Qt.ArrowCursor
            : tool === "text" ? Qt.IBeamCursor
            : brush ? Qt.BlankCursor
            : Qt.CrossCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        hoverEnabled: true

        property var panFrom: null

        // The pen and highlighter show their stroke instead of a pointer.
        Rectangle {
            readonly property real size: Math.max(10, annot.ctrl.annotateWidth * (drawArea.tool === "highlighter" ? 4 : 1) * annot.zoom)
            visible: drawArea.brush && drawArea.overImage && !drawArea.panFrom
            x: drawArea.mouseX - size / 2
            y: drawArea.mouseY - size / 2
            width: size
            height: size
            radius: size / 2
            color: {
                if (drawArea.tool !== "highlighter")
                    return "transparent"
                const c = Qt.color(annot.ctrl.annotateColor)
                return Qt.rgba(c.r, c.g, c.b, 0.4)
            }
            border.color: Qt.rgba(0, 0, 0, 0.6)
            border.width: 1

            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: width / 2
                color: "transparent"
                border.color: drawArea.tool === "highlighter" ? "transparent" : annot.ctrl.annotateColor
                border.width: 1.5
            }

            Rectangle {
                anchors.centerIn: parent
                width: 2
                height: 2
                radius: 1
                color: Qt.rgba(1, 1, 1, 0.9)
            }
        }

        function inViewport(mouse) {
            return mouse.x >= annot.vx && mouse.x <= annot.vx + annot.vw && mouse.y >= annot.vy && mouse.y <= annot.vy + annot.vh
        }

        onPressed: mouse => {
            if (annot.editingText)
                annot.commitText()
            // Outside the viewport: swallow the press, so it can't start a
            // new selection underneath.
            if (!inViewport(mouse))
                return
            if (mouse.button === Qt.MiddleButton) {
                panFrom = { x: mouse.x, y: mouse.y, ox: annot.ox, oy: annot.oy }
                return
            }
            const s = annot.toSource(mouse.x, mouse.y)
            const tool = annot.ctrl.annotateTool
            if (tool === "select") {
                const hit = annot.markAt(s[0], s[1])
                annot.ctrl.selectedMark = hit
                if (hit >= 0)
                    annot.moveFrom = { index: hit, mark: annot.ctrl.annotations[hit], start: s, moved: false }
                return
            }
            annot.ctrl.selectedMark = -1
            if (tool === "text") {
                const hit = annot.markAt(s[0], s[1])
                if (hit >= 0 && annot.ctrl.annotations[hit].tool === "text")
                    annot.beginText(hit, annot.ctrl.annotations[hit].points[0][0], annot.ctrl.annotations[hit].points[0][1])
                else
                    annot.beginText(-1, s[0], s[1] - annot.textSize({ width: annot.ctrl.annotateWidth }) / 2)
                return
            }
            if (tool === "counter") {
                annot.ctrl.addAnnotation({ tool: "counter", color: annot.ctrl.annotateColor, width: annot.ctrl.annotateWidth, points: [s] })
                return
            }
            annot.draft = {
                tool: tool,
                color: annot.ctrl.annotateColor,
                width: annot.ctrl.annotateWidth,
                points: [s]
            }
        }

        onPositionChanged: mouse => {
            if (!pressed && tool === "select") {
                const s = annot.toSource(mouse.x, mouse.y)
                overMark = overImage && annot.markAt(s[0], s[1]) >= 0
            }
            if (panFrom) {
                annot.ctrl.panEditorTo(panFrom.ox - (mouse.x - panFrom.x) / annot.zoom, panFrom.oy - (mouse.y - panFrom.y) / annot.zoom)
                return
            }
            if (annot.moveFrom) {
                const s = annot.toSource(mouse.x, mouse.y)
                const dx = s[0] - annot.moveFrom.start[0]
                const dy = s[1] - annot.moveFrom.start[1]
                const moved = Object.assign({}, annot.moveFrom.mark, {
                    points: annot.moveFrom.mark.points.map(p => [p[0] + dx, p[1] + dy])
                })
                // Shown live without touching the undo history.
                const marks = annot.ctrl.annotations.slice()
                marks[annot.moveFrom.index] = moved
                annot.ctrl.annotations = marks
                annot.moveFrom.moved = true
                return
            }
            if (!annot.draft)
                return
            const g = annot.clampToRect(annot.toSource(mouse.x, mouse.y))
            const d = annot.draft
            if (d.tool === "pen" || d.tool === "highlighter") {
                const last = d.points[d.points.length - 1]
                if (Math.hypot(g[0] - last[0], g[1] - last[1]) < 1.5 / annot.zoom)
                    return
                d.points.push(g)
            } else {
                d.points = [d.points[0], g]
            }
            annot.draft = Object.assign({}, d)
        }

        onReleased: {
            panFrom = null
            if (annot.moveFrom) {
                const m = annot.moveFrom
                annot.moveFrom = null
                if (m.moved) {
                    const moved = annot.ctrl.annotations[m.index]
                    const before = annot.ctrl.annotations.slice()
                    before[m.index] = m.mark
                    annot.ctrl.annotations = before
                    annot.ctrl.replaceMark(m.index, moved)
                    annot.ctrl.selectedMark = m.index
                }
                return
            }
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
            annot.ctrl.addAnnotation(d)
        }

        onDoubleClicked: mouse => {
            const s = annot.toSource(mouse.x, mouse.y)
            const hit = annot.markAt(s[0], s[1])
            if (hit >= 0 && annot.ctrl.annotations[hit].tool === "text")
                annot.beginText(hit, annot.ctrl.annotations[hit].points[0][0], annot.ctrl.annotations[hit].points[0][1])
        }

        // Ctrl+wheel zooms at the pointer; the wheel scrolls when there is
        // more to see, else changes the width.
        onWheel: wheel => {
            const up = wheel.angleDelta.y > 0
            if (wheel.modifiers & Qt.ControlModifier) {
                annot.ctrl.zoomEditor(up ? 1.25 : 0.8, wheel.x + annot.screenX, wheel.y + annot.screenY)
            } else if (annot.ctrl.editorCanPan) {
                const step = 120 / annot.zoom
                const dx = (wheel.modifiers & Qt.ShiftModifier) ? (up ? -step : step) : -wheel.angleDelta.x / annot.zoom
                const dy = (wheel.modifiers & Qt.ShiftModifier) ? 0 : (up ? -step : step)
                annot.ctrl.panEditorTo(annot.ox + dx, annot.oy + dy)
            } else {
                annot.ctrl.setAnnotateWidth(annot.ctrl.annotateWidth + (up ? 1 : -1))
            }
        }
    }

    TextEdit {
        id: textEditor
        property int markWidth: 4
        readonly property real size: annot.textSize({ width: markWidth })
        visible: annot.editingText !== null && annot.onThisScreen
        x: annot.editingText ? annot.toLocal(annot.editingText.x, annot.editingText.y)[0] : 0
        y: annot.editingText ? annot.toLocal(annot.editingText.x, annot.editingText.y)[1] : 0
        width: Math.max(40, implicitWidth)
        font.family: annot.textFont
        font.pixelSize: size * annot.zoom
        font.weight: Font.DemiBold
        selectByMouse: true
        z: 30

        Rectangle {
            anchors.fill: parent
            anchors.margins: -4
            z: -1
            color: "transparent"
            border.color: Theme.accent
            border.width: 1
            radius: 4
        }

        // Enter commits (Shift+Enter is a new line), Escape drops the edit.
        Keys.onPressed: event => {
            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.ShiftModifier)) {
                annot.commitText()
                event.accepted = true
            } else if (event.key === Qt.Key_Escape) {
                annot.cancelText()
                event.accepted = true
            }
        }
    }

    // Crop handles: drag an edge or corner to change what the shot holds.
    Repeater {
        model: annot.ctrl.editorResizable && annot.onThisScreen && !annot.editingText
            ? [[0, 0], [0.5, 0], [1, 0], [1, 0.5], [1, 1], [0.5, 1], [0, 1], [0, 0.5]] : []

        Rectangle {
            id: handle
            required property var modelData
            readonly property real fx: modelData[0]
            readonly property real fy: modelData[1]
            x: annot.vx + fx * annot.vw - width / 2
            y: annot.vy + fy * annot.vh - height / 2
            width: 12
            height: 12
            radius: 6
            color: Theme.accent
            border.color: Theme.accentText
            border.width: 2
            z: 25

            MouseArea {
                anchors.fill: parent
                anchors.margins: -6
                cursorShape: handle.fx === 0.5 ? Qt.SizeVerCursor
                    : handle.fy === 0.5 ? Qt.SizeHorCursor
                    : (handle.fx === handle.fy) ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor
                property var from: null
                onPressed: mouse => {
                    const p = mapToItem(annot, mouse.x, mouse.y)
                    from = { x: p.x, y: p.y, r: annot.ctrl.annotationRect }
                }
                onPositionChanged: mouse => {
                    if (!from)
                        return
                    const p = mapToItem(annot, mouse.x, mouse.y)
                    const dx = p.x - from.x
                    const dy = p.y - from.y
                    let x0 = from.r.x, y0 = from.r.y, x1 = from.r.x + from.r.width, y1 = from.r.y + from.r.height
                    if (handle.fx === 0) x0 = Math.min(x1 - 10, x0 + dx)
                    if (handle.fx === 1) x1 = Math.max(x0 + 10, x1 + dx)
                    if (handle.fy === 0) y0 = Math.min(y1 - 10, y0 + dy)
                    if (handle.fy === 1) y1 = Math.max(y0 + 10, y1 + dy)
                    annot.ctrl.setEditorRect({ x: Math.round(x0), y: Math.round(y0), width: Math.round(x1 - x0), height: Math.round(y1 - y0) })
                }
                onReleased: from = null
            }
        }
    }

    // Tool bar: below the viewport, else above, else inside its bottom.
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
        z: 40
        x: Math.max(10, Math.min(annot.vx + (annot.vw - width) / 2, annot.width - width - 10))
        y: annot.vy + annot.vh + gap + height <= annot.height - 10 ? annot.vy + annot.vh + gap
            : annot.vy - gap - height >= 10 ? annot.vy - gap - height
            : annot.vy + annot.vh - height - gap

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.ArrowCursor
        }

        Row {
            id: barRow
            anchors.centerIn: parent
            spacing: 2

            Repeater {
                model: annot.ctrl.annotateTools

                Rectangle {
                    required property var modelData
                    readonly property bool active: annot.ctrl.annotateTool === modelData.id
                    width: 32
                    height: 32
                    radius: 16
                    color: active ? Theme.accent : (toolArea.containsMouse ? Theme.islandSurfaceHover : "transparent")

                    Text {
                        anchors.centerIn: parent
                        text: parent.modelData.glyph
                        color: parent.active ? Theme.accentText : Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 17
                    }

                    MouseArea {
                        id: toolArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            annot.ctrl.annotateTool = parent.modelData.id
                            if (parent.modelData.id !== "select")
                                annot.ctrl.selectedMark = -1
                        }
                    }

                    ToolTip_ {
                        shown: toolArea.containsMouse
                        label: `${parent.modelData.label}  ${parent.modelData.key}`
                    }
                }
            }

            Sep {}

            Repeater {
                model: annot.ctrl.annotateColors

                Item {
                    required property string modelData
                    width: 26
                    height: 32

                    Rectangle {
                        readonly property bool active: annot.ctrl.annotateColor === parent.modelData
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        radius: 10
                        color: parent.modelData
                        border.width: active ? 2 : 1
                        border.color: active ? Theme.text : Theme.islandBorder
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: annot.ctrl.setAnnotateColor(parent.modelData)
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                horizontalAlignment: Text.AlignHCenter
                text: annot.ctrl.annotateWidth + "px"
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: Theme.fontSizeLabel
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: annot.zoom !== 1 || !annot.ctrl.editingScreen
                width: 44
                horizontalAlignment: Text.AlignHCenter
                text: Math.round(annot.zoom * 100) + "%"
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: Theme.fontSizeLabel

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: annot.ctrl.resetEditorZoom()
                }
            }

            Sep {}

            Repeater {
                model: [
                    { glyph: "󰕌", tip: "Undo  Ctrl+Z", enabled: annot.ctrl.undoStack.length > 0, action: () => annot.ctrl.undoAnnotation() },
                    { glyph: "󰑎", tip: "Redo  Ctrl+Shift+Z", enabled: annot.ctrl.redoStack.length > 0, action: () => annot.ctrl.redoAnnotation() },
                    { glyph: "󰤱", tip: "Pin to screen  Ctrl+P", enabled: annot.ctrl.isLoadedDynamically, action: () => annot.ctrl.finishAnnotation("pin") },
                    { glyph: "󰆏", tip: "Copy  Enter", enabled: true, action: () => annot.ctrl.finishAnnotation("copy") },
                    { glyph: "󰆓", tip: "Save + copy  Ctrl+S", enabled: true, action: () => annot.ctrl.finishAnnotation("save") }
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
                        font.family: Theme.fontMono
                        font.pixelSize: 17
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

    component Sep: Rectangle {
        width: 1
        height: 24
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.islandBorder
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
