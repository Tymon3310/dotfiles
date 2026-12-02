import QtQuick
import Quickshell
import Quickshell.Io

import "./src"

Scope {
    id: root

    property string externalTimestamp: ""
    property bool isLoadedDynamically: false
    signal finished()

    function exitTool() {
        const standalone = !root.isLoadedDynamically
        root.cleanup()
        root.finished()
        if (standalone) {
            Qt.quit()
        }
    }

    property string tempPath: ""
    property string cropPath: ""
    property bool saveToDisk: true
    property bool recordSystemAudio: true
    property bool recordMic: false
    property string mode: "region"
    property string externalGeom: ""
    property bool ready: false
    property var pendingAction: null
    property bool instantCapture: false
    signal requestFlash()
    property var modes: [
        { mode: "region", icon: "region", label: "Region" },
        { mode: "window", icon: "window", label: "Window" },
        { mode: "screen", icon: "screen", label: "Screen" },
        { mode: "analyze", icon: "analyze", label: "Analyze" },
        { mode: "record", icon: "record", label: "Record" }
    ]
    property string analyzeEngine: "text"
    property string aiSystemPrompt: "You are a concise desktop assistant. Your output goes directly to a system notification and the clipboard. Rules:
    - Keep the entire response under 3 to 4 short sentences.
    - Never use markdown formatting (no asterisks, backticks, bolding, or headers).
    - Put any exact terminal command, config key, or path on its own line so it is easy to read and copy.
    - No conversational filler or introductory greetings."

    property string aiPrompt: "Analyze this screenshot. If an error or issue is visible, state the cause and provide the exact fix. Otherwise, provide a short 1-2 sentence summary of what is shown."
    property bool shiftHeld: false
    property bool promptFocused: false
    property bool shiftDown: false
    property bool ctrlDown: false

    Shortcut {
        sequence: "Escape"
        context: Qt.ApplicationShortcut
        onActivated: root.exitTool()
    }

    property var detectedQRCodes: []  // Array of {x, y, width, height, data} in image coords

    // grim's combined output starts at (0,0) for the top-left of the bounding box
    property real minScreenX: {
        var minX = Infinity
        for (var i = 0; i < Quickshell.screens.length; i++) {
            if (Quickshell.screens[i].x < minX) minX = Quickshell.screens[i].x
        }
        return minX
    }
    property real minScreenY: {
        var minY = Infinity
        for (var i = 0; i < Quickshell.screens.length; i++) {
            if (Quickshell.screens[i].y < minY) minY = Quickshell.screens[i].y
        }
        return minY
    }

    property var primaryScreen: {
        var maxArea = 0
        var bestScreen = Quickshell.screens[0]
        for (var i = 0; i < Quickshell.screens.length; i++) {
            var s = Quickshell.screens[i]
            var area = s.width * s.height
            if (area > maxArea) {
                maxArea = area
                bestScreen = s
            }
        }
        return bestScreen
    }

    property bool isSelecting: false
    property real globalStartX: 0
    property real globalStartY: 0
    property real globalEndX: 0
    property real globalEndY: 0

    property var selectedWindows: [] // Array of window objects (address, x, y, width, height)
    property var selectedScreens: [] // Array of screen names

    // Recording is single-target only: drop any multi-selection.
    onModeChanged: {
        if (mode === "record") {
            selectedWindows = []
            selectedScreens = []
        }
        if (mode !== "region" && annotating)
            annotating = false
    }
    readonly property int windowMultiSelectCount: root.selectedWindows.length

    property real selectionX: Math.min(globalStartX, globalEndX)
    property real selectionY: Math.min(globalStartY, globalEndY)
    property real selectionWidth: Math.abs(globalEndX - globalStartX)
    property real selectionHeight: Math.abs(globalEndY - globalStartY)

    // Separate from `ready`, which is toggled during save; the frozen overlays must survive that.
    property bool screensFrozen: false

    Timer {
        id: startupTimer
        interval: 0
        running: false
        repeat: false
        onTriggered: {
            if (!root.isLoadedDynamically) {
                root.initializeCapture()
            }
        }
    }

    Component.onCompleted: startupTimer.start()

    function initializeCapture() {

        const envMode = root.isLoadedDynamically ? "" : (Quickshell.env("QS_MODE") || "")
        const envInstant = root.isLoadedDynamically ? "" : (Quickshell.env("QS_INSTANT") || "")
        const envId = root.isLoadedDynamically ? "" : (Quickshell.env("QS_ID") || "")
        const validModes = ["region", "window", "screen", "analyze", "record"]
        if (validModes.includes(envMode)) {
            root.mode = envMode
        }
        const envEngine = root.isLoadedDynamically ? "" : (Quickshell.env("QS_ENGINE") || "")
        if (root.mode === "analyze" && ["text", "ai", "lens"].includes(envEngine)) {
            root.analyzeEngine = envEngine
        }
        root.instantCapture = root.instantCapture || envInstant === "1"
        if (root.instantCapture && !root.externalGeom && (root.mode === "screen" || root.mode === "window")) {
            // Hyprland's QML API isn't available yet, so geometry comes from hyprctl.
            if (root.mode === "screen") {
                instantGeoProcess.command = ["sh", "-c", "hyprctl monitors -j | jq -r '[.[] | select(.focused)][0] | [.x, .y, .width, .height] | @tsv'"]
            } else {
                instantGeoProcess.command = ["sh", "-c", "hyprctl activewindow -j | jq -r '[.at[0], .at[1], .size[0], .size[1]] | @tsv'"]
            }
            instantGeoProcess.running = true
        } else if (root.instantCapture && !root.externalGeom) {
            root.instantCapture = false
        }

        if (root.externalGeom) {
            const m = root.externalGeom.trim().match(/^(-?\d+),(-?\d+)\s+(\d+)x(\d+)$/)
                   || root.externalGeom.trim().match(/^(-?\d+)[\s,]+(-?\d+)[\s,]+(\d+)[\s,]+(\d+)$/)
            if (m) {
                const w = parseInt(m[3])
                const h = parseInt(m[4])
                if (w > 0 && h > 0) {
                    root._instantGeo = {
                        x: parseInt(m[1]),
                        y: parseInt(m[2]),
                        w: w,
                        h: h
                    }
                    root.instantCapture = true
                } else {
                    console.warn("[Screenshot] Invalid dimensions in external geometry:", root.externalGeom)
                    root.instantCapture = false
                }
            } else {
                console.warn("[Screenshot] Failed to parse external geometry:", root.externalGeom)
                root.instantCapture = false
            }
        }

        const timestamp = root.externalTimestamp ? root.externalTimestamp : (envId ? envId : Date.now())
        // Raw PPM: stitching to PNG took ~450 ms of the ~520 ms before the tool
        // could act; everything that reads it (magick, PIL, Qt) takes PPM.
        tempPath = `/tmp/quickshell-screenshot-${timestamp}.ppm`
        root.captureStamp = String(timestamp)

        // Hyprland 0.54 + grim 1.5.0: full multi-output grim hangs.
        // Fix: capture each output in parallel, then stitch with magick.
        const screens = Quickshell.screens
        let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity
        for (let i = 0; i < screens.length; i++) {
            const s = screens[i]
            if (s.x < minX) minX = s.x
            if (s.y < minY) minY = s.y
            if (s.x + s.width > maxX) maxX = s.x + s.width
            if (s.y + s.height > maxY) maxY = s.y + s.height
        }
        const totalW = maxX - minX
        const totalH = maxY - minY

        root._stitchTmpFiles = []
        let compositeArgs = ""
        for (let i = 0; i < screens.length; i++) {
            const s = screens[i]
            const tmpFile = `/tmp/quickshell-screenshot-${timestamp}-${s.name}.ppm`
            root._stitchTmpFiles.push(tmpFile)
            const offsetX = s.x - minX
            const offsetY = s.y - minY
            compositeArgs += ` "${tmpFile}" -geometry +${offsetX}+${offsetY} -composite`
        }

        root._stitchCmd = `magick -size ${totalW}x${totalH} canvas:black${compositeArgs} "${tempPath}"`

        if (root.externalTimestamp || envId) {
            // Under wrapper script: grim is already running/finished in background.
            // Wait for the done file touched by the wrapper script.
            const doneFile = `/tmp/quickshell-screenshot-${timestamp}.done`
            captureProcess.command = ["timeout", "4", "sh", "-c", `while [ ! -f "${doneFile}" ]; do sleep 0.005; done && rm -f "${doneFile}"`]
        } else if (!root.instantCapture) {
            root.nativeCapture = true
            root._capturedScreens = {}
            root.screensFrozen = true
            return
        } else {
            let grabCmd = "pkill -9 -x grim 2>/dev/null; "
            for (let i = 0; i < screens.length; i++) {
                const s = screens[i]
                const tmpFile = `/tmp/quickshell-screenshot-${timestamp}-${s.name}.ppm`
                grabCmd += `timeout 3 grim -t ppm -o "${s.name}" "${tmpFile}" & `
            }
            grabCmd += "wait"
            captureProcess.command = ["sh", "-c", grabCmd]
        }
        captureProcess.running = true
    }

    // The overlays show grim's per-screen captures as their frozen frame
    // (cleanup() deletes them). A live ScreencopyView per screen, frozen
    // after its first frame, blocked the UI for ~200 ms on every open.
    property string captureStamp: ""
    function screenCapturePath(name: string): string {
        return root.captureStamp ? `/tmp/quickshell-screenshot-${root.captureStamp}-${name}.ppm` : ""
    }

    // Interactive opens capture in-process: each overlay's one-shot
    // screencopy frame is both what it shows and the file that gets
    // stitched, so the overlays appear at once instead of after grim
    // (~120 ms). Instant captures (no overlays) and the wrapper-script
    // path still use grim.
    property bool nativeCapture: false
    property var _capturedScreens: ({})

    function screenCaptured(name: string, ok: bool): void {
        if (!ok) {
            console.warn("[Screenshot] Native capture failed for", name)
            Quickshell.execDetached(["notify-send", "Screenshot Failed", "Could not capture " + name, "-u", "critical"])
            root.exitTool()
            return
        }
        const done = Object.assign({}, root._capturedScreens)
        done[name] = true
        root._capturedScreens = done
        if (Object.keys(done).length === Quickshell.screens.length && !stitchProcess.running) {
            stitchProcess.command = ["sh", "-c", root._stitchCmd]
            stitchProcess.running = true
        }
    }

    property var _stitchTmpFiles: []
    property string _stitchCmd: ""
    property var _instantGeo: null

    Process {
        id: instantGeoProcess
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = this.text.trim().split("\t")
                if (parts.length === 4) {
                    root._instantGeo = {
                        x: parseInt(parts[0]),
                        y: parseInt(parts[1]),
                        w: parseInt(parts[2]),
                        h: parseInt(parts[3])
                    }
                    root.tryInstantCapture()
                } else {
                    console.warn("Failed to parse instant geometry:", this.text)
                    root.instantCapture = false
                    root.screensFrozen = root.ready
                }
            }
        }
    }

    Process {
        id: captureProcess
        running: false
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                console.warn("Grim capture failed with exit code:", exitCode)
                Quickshell.execDetached(["notify-send", "Screenshot Failed", "grim capture failed. Try restarting Hyprland.", "-u", "critical"])
                root.exitTool()
                return
            }
            if (!root.instantCapture) {
                root.screensFrozen = true
            }
            stitchProcess.command = ["sh", "-c", root._stitchCmd]
            stitchProcess.running = true
        }
    }

    Process {
        id: stitchProcess
        running: false
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                console.warn("[Screenshot] Stitch failed:", exitCode)
                root.exitTool()
                return
            }
            root.ready = true

            if (!root.instantCapture) {
                root.screensFrozen = true
            }
            root.tryInstantCapture()
        }
    }

    Process {
        id: qrScanProcess
        running: false

        // qr.py prints each code as soon as it's found, so add them as they arrive
        stdout: SplitParser {
            onRead: data => {
                var line = data.trim()
                if (!line || line.startsWith("[ WARN")) return // Skip OpenCV warnings
                var parts = line.split('|')
                if (parts.length < 5) return
                root.detectedQRCodes = root.detectedQRCodes.concat([{
                    x: parseInt(parts[0]),
                    y: parseInt(parts[1]),
                    width: parseInt(parts[2]),
                    height: parseInt(parts[3]),
                    // qr.py escapes \\, \n, \r so each code stays on one line
                    data: parts.slice(4).join('|').replace(/\\(\\|n|r)/g, function(m, c) {
                        return c === 'n' ? '\n' : c === 'r' ? '\r' : '\\'
                    })
                }])
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (this.text.trim()) console.warn("QR scan stderr:", this.text)
            }
        }
    }

    function startQRScan() {
        if (!tempPath) {
            console.warn("startQRScan: No tempPath")
            return
        }
        var scanScript = Qt.resolvedUrl("src/qr.py").toString().replace("file://", "")
        var cmd = "/usr/bin/python3 '" + scanScript + "' '" + tempPath + "'"
        root.detectedQRCodes = []
        qrScanProcess.command = ["sh", "-c", cmd]
        qrScanProcess.running = true
    }

    // Text mode reads the selection live, like hyprscreenshot: src/ocr.py
    // keeps tesseract loaded and answers the newest rectangle; the result
    // shows beside the selection and Enter / its Copy button copies it.
    readonly property bool ocrActive: mode === "analyze" && analyzeEngine === "text"
    readonly property bool ocrHasSelection: selectionWidth >= 10 && selectionHeight >= 10
    property string ocrText: ""
    property string ocrError: ""
    property bool ocrBusy: false
    property bool ocrCopyPending: false
    property int ocrSeq: 0
    property string ocrPendingLine: ""

    onSelectionXChanged: ocrDebounce.restart()
    onSelectionYChanged: ocrDebounce.restart()
    onSelectionWidthChanged: ocrDebounce.restart()
    onSelectionHeightChanged: ocrDebounce.restart()
    onOcrActiveChanged: ocrDebounce.restart()

    Timer {
        id: ocrDebounce
        interval: 50
        onTriggered: root.requestOcr()
    }

    function requestOcr(): void {
        if (!root.ocrActive || !root.ocrHasSelection || !root.ready || !root.tempPath)
            return
        root.ocrSeq += 1
        root.ocrBusy = true
        root.ocrError = ""
        const x = Math.round(root.selectionX - root.minScreenX)
        const y = Math.round(root.selectionY - root.minScreenY)
        const line = `${root.ocrSeq} ${x} ${y} ${Math.round(root.selectionWidth)} ${Math.round(root.selectionHeight)}\n`
        if (ocrProcess.running) {
            ocrProcess.write(line)
        } else {
            root.ocrPendingLine = line
            ocrProcess.command = ["python3", "-I", Qt.resolvedUrl("src/ocr.py").toString().replace("file://", ""), root.tempPath]
            ocrProcess.running = true
        }
    }

    Process {
        id: ocrProcess
        stdinEnabled: true
        onStarted: {
            if (root.ocrPendingLine) {
                ocrProcess.write(root.ocrPendingLine)
                root.ocrPendingLine = ""
            }
        }
        onExited: (code, status) => {
            if (root.ocrBusy) {
                root.ocrBusy = false
                root.ocrError = "OCR worker exited"
                root.ocrCopyPending = false
            }
        }
        stdout: SplitParser {
            onRead: data => {
                let result
                try { result = JSON.parse(data) } catch (e) { return }
                if (result.seq !== root.ocrSeq)
                    return
                root.ocrBusy = false
                root.ocrText = result.text || ""
                root.ocrError = result.error || ""
                if (root.ocrCopyPending)
                    root.copyOcrText()
            }
        }
        stderr: StdioCollector {
            onStreamFinished: if (this.text.trim()) console.warn("OCR stderr:", this.text)
        }
    }

    function copyOcrText(): void {
        if (!root.ocrActive || !root.ocrHasSelection)
            return
        if (root.ocrBusy || ocrDebounce.running) {
            root.ocrCopyPending = true
            return
        }
        root.ocrCopyPending = false
        if (!root.ocrText)
            return
        Quickshell.execDetached(["sh", "-c",
            'printf "%s" "$1" | wl-copy --type text/plain && notify-send -a Screenshot "Text copied" "$1"',
            "sh", root.ocrText])
        root.exitTool()
    }

    // Built-in annotation (replaces satty): Shift+select keeps the frozen
    // screen up with a tool bar; marks are kept in global coordinates and
    // drawn into the crop by ImageMagick on export, at full resolution.
    property bool annotating: false
    property var annotationRect: null        // {x, y, width, height}, global
    // Multi-selection: the windows/screens inside annotationRect that the
    // result keeps (the rest of the box stays transparent). Empty: all of it.
    property var annotationItems: []
    property var annotations: []             // {tool, color, width, points: [[x, y], ...]}
    property var redoStack: []
    property string annotateTool: "pen"
    property string annotateColor: "#ff453a"
    property int annotateWidth: 4
    readonly property var annotateTools: [
        { id: "pen", glyph: "✎", label: "Pen" },
        { id: "highlighter", glyph: "▍", label: "Highlighter" },
        { id: "line", glyph: "╱", label: "Line" },
        { id: "arrow", glyph: "↗", label: "Arrow" },
        { id: "rect", glyph: "▭", label: "Rectangle" },
        { id: "ellipse", glyph: "◯", label: "Ellipse" },
        { id: "blur", glyph: "▒", label: "Blur" },
        { id: "cover", glyph: "■", label: "Cover" }
    ]
    readonly property var annotateColors: ["#ff453a", "#ffd60a", "#32d74b", "#0a84ff", "#ffffff", "#000000"]

    function startAnnotating(x, y, width, height, items): void {
        root.annotationRect = { x: x, y: y, width: width, height: height }
        root.annotationItems = items && items.length > 1 ? items : []
        root.selectedWindows = []
        root.selectedScreens = []
        root.annotations = []
        root.redoStack = []
        // The region layer draws the dimmed frame around the selection.
        root.mode = "region"
        root.globalStartX = x
        root.globalStartY = y
        root.globalEndX = x + width
        root.globalEndY = y + height
        root.annotating = true
    }

    function addAnnotation(mark): void {
        root.annotations = root.annotations.concat([mark])
        root.redoStack = []
    }

    function undoAnnotation(): void {
        if (root.annotations.length === 0)
            return
        const last = root.annotations[root.annotations.length - 1]
        root.annotations = root.annotations.slice(0, -1)
        root.redoStack = root.redoStack.concat([last])
    }

    function redoAnnotation(): void {
        if (root.redoStack.length === 0)
            return
        const mark = root.redoStack[root.redoStack.length - 1]
        root.redoStack = root.redoStack.slice(0, -1)
        root.annotations = root.annotations.concat([mark])
    }

    // Arrow head: tip plus the two back corners, and where the shaft stops.
    function arrowGeometry(x0, y0, x1, y1, width) {
        const angle = Math.atan2(y1 - y0, x1 - x0)
        const len = Math.max(12, width * 4)
        const spread = 0.5
        const back = [x1 - len * Math.cos(angle), y1 - len * Math.sin(angle)]
        return {
            tip: [x1, y1],
            left: [x1 - len * Math.cos(angle - spread), y1 - len * Math.sin(angle - spread)],
            right: [x1 - len * Math.cos(angle + spread), y1 - len * Math.sin(angle + spread)],
            shaftEnd: [(back[0] + x1) / 2, (back[1] + y1) / 2]
        }
    }

    function annotationMvg(mark, ox, oy): string {
        const p = mark.points.map(pt => [Math.round((pt[0] - ox) * 10) / 10, Math.round((pt[1] - oy) * 10) / 10])
        const a = p[0]
        const b = p[p.length - 1]
        const color = `'${mark.color}'`
        const stroke = `stroke ${color} stroke-width ${mark.width} fill none stroke-linecap round stroke-linejoin round`
        const pathOf = pts => "path 'M " + pts.map(q => `${q[0]},${q[1]}`).join(" L ") + (pts.length === 1 ? ` L ${pts[0][0]},${pts[0][1]}` : "") + "'"
        switch (mark.tool) {
        case "pen":
            return `${stroke} ${pathOf(p)}`
        case "highlighter":
            return `stroke ${color} stroke-opacity 0.4 stroke-width ${mark.width * 4} fill none stroke-linecap round stroke-linejoin round ${pathOf(p)}`
        case "line":
            return `${stroke} ${pathOf([a, b])}`
        case "arrow": {
            const g = root.arrowGeometry(a[0], a[1], b[0], b[1], mark.width)
            return `${stroke} ${pathOf([a, g.shaftEnd])} fill ${color} stroke none polygon ${g.tip.join(",")} ${g.left.join(",")} ${g.right.join(",")}`
        }
        case "rect":
            return `stroke ${color} stroke-width ${mark.width} fill none stroke-linejoin round rectangle ${Math.min(a[0], b[0])},${Math.min(a[1], b[1])} ${Math.max(a[0], b[0])},${Math.max(a[1], b[1])}`
        case "ellipse":
            return `stroke ${color} stroke-width ${mark.width} fill none ellipse ${(a[0] + b[0]) / 2},${(a[1] + b[1]) / 2} ${Math.abs(b[0] - a[0]) / 2},${Math.abs(b[1] - a[1]) / 2} 0,360`
        case "cover":
            return `fill black stroke none rectangle ${Math.min(a[0], b[0])},${Math.min(a[1], b[1])} ${Math.max(a[0], b[0])},${Math.max(a[1], b[1])}`
        }
        return ""
    }

    // Blurs go first, as on screen, where they sit under the drawn marks.
    function annotationArgs(ox, oy): var {
        const args = []
        for (const mark of root.annotations) {
            if (mark.tool !== "blur")
                continue
            const a = mark.points[0]
            const b = mark.points[mark.points.length - 1]
            const x = Math.round(Math.min(a[0], b[0]) - ox)
            const y = Math.round(Math.min(a[1], b[1]) - oy)
            const w = Math.round(Math.abs(b[0] - a[0]))
            const h = Math.round(Math.abs(b[1] - a[1]))
            if (w > 1 && h > 1)
                args.push("-region", `${w}x${h}+${x}+${y}`, "-blur", "0x14", "+region")
        }
        for (const mark of root.annotations) {
            const mvg = root.annotationMvg(mark, ox, oy)
            if (mvg)
                args.push("-draw", mvg)
        }
        return args
    }

    function finishAnnotation(save): void {
        const r = root.annotationRect
        if (!r || !root.tempPath)
            return
        const cropX = Math.round(r.x - root.minScreenX)
        const cropY = Math.round(r.y - root.minScreenY)
        const picturesDir = Quickshell.env("SCREENSHOT_DIR") || Quickshell.env("XDG_SCREENSHOTS_DIR") || Quickshell.env("XDG_PICTURES_DIR") || (Quickshell.env("HOME") + "/Pictures")
        const timestamp = Qt.formatDateTime(new Date(), "yyyy-MM-dd_hh-mm-ss")
        const keep = save || root.saveToDisk
        const out = keep ? `${picturesDir}/screenshot-${timestamp}.png` : Quickshell.cachePath(`screenshot-annotated-${Date.now()}.png`)
        let base = [root.tempPath, "-crop", `${Math.round(r.width)}x${Math.round(r.height)}+${cropX}+${cropY}`, "+repage"]
        if (root.annotationItems.length > 0) {
            base = ["-size", `${Math.round(r.width)}x${Math.round(r.height)}`, "xc:none"]
            for (const item of root.annotationItems) {
                base.push("(", root.tempPath,
                          "-crop", `${Math.round(item.width)}x${Math.round(item.height)}+${Math.round(item.x - root.minScreenX)}+${Math.round(item.y - root.minScreenY)}`,
                          "+repage", ")",
                          "-geometry", `+${Math.round(item.x - r.x)}+${Math.round(item.y - r.y)}`, "-composite")
            }
        }
        const magickArgs = base.concat(root.annotationArgs(r.x, r.y))
        // $1 output, $2 temp capture, $3 keep (1/0), rest: magick arguments.
        const script = 'out=$1; tmp=$2; keep=$3; shift 3; mkdir -p "$(dirname "$out")" && ' +
            'magick "$@" -depth 8 -define png:compression-level=1 "$out" && wl-copy --type image/png < "$out" && ' +
            '{ if [ "$keep" = 1 ]; then ' +
            '( if [ "$(notify-send "Screenshot saved" "$(basename "$out") · copied" -a Screenshot -h "string:image-path:$out" --action=default=Open --wait)" = default ]; then xdg-open "$out"; fi ) & ' +
            'else notify-send "Screenshot copied" -a Screenshot; rm -f "$out"; fi; } ; ' +
            'paplay /usr/share/sounds/freedesktop/stereo/camera-shutter.oga; rm -f "$tmp"'
        Quickshell.execDetached(["sh", "-c", script, "sh", out, root.tempPath, keep ? "1" : "0"].concat(magickArgs))
        root.annotating = false
        root.tempPath = ""
        root.requestFlash()
        quitTimer.start()
    }

    function toggleWindowSelection(win) {
        let index = -1
        for (let i = 0; i < selectedWindows.length; i++) {
            if (selectedWindows[i].address === win.address) {
                index = i
                break
            }
        }

        // Reassigned as a copy: QML only notices a changed array reference.
        let newSelection = []
        for (let i = 0; i < selectedWindows.length; i++) {
            newSelection.push(selectedWindows[i])
        }

        if (index !== -1) {
            newSelection.splice(index, 1)
        } else {
            newSelection.push(win)
        }

        selectedWindows = newSelection
    }

    function toggleScreenSelection(screenName) {
        let index = selectedScreens.indexOf(screenName)

        let newSelection = []
        for (let i = 0; i < selectedScreens.length; i++) {
            newSelection.push(selectedScreens[i])
        }

        if (index !== -1) {
            newSelection.splice(index, 1)
        } else {
            newSelection.push(screenName)
        }

        selectedScreens = newSelection
    }

    function cleanup() {
        root.screensFrozen = false
        if (qrScanProcess.running) qrScanProcess.running = false
        if (ocrProcess.running) ocrProcess.running = false
        if (tempPath) Quickshell.execDetached(["rm", "-f", tempPath])
        if (cropPath) Quickshell.execDetached(["rm", "-f", cropPath])

        if (root._stitchTmpFiles && root._stitchTmpFiles.length > 0) {
            for (var i = 0; i < root._stitchTmpFiles.length; i++) {
                Quickshell.execDetached(["rm", "-f", root._stitchTmpFiles[i]])
            }
        }

        const envId = root.externalTimestamp || (root.isLoadedDynamically ? "" : Quickshell.env("QS_ID")) || ""
        if (envId) {
            Quickshell.execDetached(["rm", "-f", `/tmp/quickshell-screenshot-${envId}.done`])
        }
    }

    Timer {
        id: quitTimer
        // Just long enough for the shutter flash; the work runs detached.
        interval: 70
        onTriggered: {
            root.exitTool()
        }
    }

    function tryInstantCapture(): void {
        if (!root.instantCapture || !root.ready || !root._instantGeo)
            return
        root.instantCapture = false
        const geometry = root._instantGeo
        root.processScreenshot(geometry.x, geometry.y, geometry.w, geometry.h, false)
    }

    function scheduleExit(): void { quitTimer.restart() }

    Component.onDestruction: cleanup()

    onReadyChanged: {
        if (ready) {
            if (pendingAction) {
                root.processScreenshot(
                    pendingAction.x,
                    pendingAction.y,
                    pendingAction.width,
                    pendingAction.height,
                    pendingAction.openEditor
                )
                root.pendingAction = null
            } else if (!root.instantCapture && tempPath) {
                startQRScan()
                ocrDebounce.restart()
            }
        }
    }

    // Screen recording: a single region, window or monitor is handed to
    // ScreenRecorderService in the main shell via IPC. Coords are global
    // compositor coords, matching `slurp` output for gsr -region.
    function startRecording(x, y, width, height) {
        // gsr region capture can't span outputs: clip to the monitor the
        // region overlaps most.
        var best = null
        var bestArea = 0
        for (var n = 0; n < Quickshell.screens.length; n++) {
            var sc = Quickshell.screens[n]
            var ix = Math.max(0, Math.min(x + width, sc.x + sc.width) - Math.max(x, sc.x))
            var iy = Math.max(0, Math.min(y + height, sc.y + sc.height) - Math.max(y, sc.y))
            if (ix * iy > bestArea) {
                bestArea = ix * iy
                best = sc
            }
        }
        if (best) {
            var cx = Math.max(x, best.x)
            var cy = Math.max(y, best.y)
            width = Math.min(x + width, best.x + best.width) - cx
            height = Math.min(y + height, best.y + best.height) - cy
            x = cx
            y = cy
        }
        if (width < 10 || height < 10) return
        const region = `${Math.round(width)}x${Math.round(height)}+${Math.round(x)}+${Math.round(y)}`
        const sys = root.recordSystemAudio ? "1" : "0"
        const mic = root.recordMic ? "1" : "0"
        Quickshell.execDetached([Quickshell.env("HOME") + "/.config/quickshell/scripts/qs-ipc.sh", "call", "recorder", "start", region, sys, mic])
        root.scheduleExit()
    }

    function processScreenshot(x, y, width, height, openEditor) {
        if (!root.ready) {
            root.pendingAction = {
                x: x,
                y: y,
                width: width,
                height: height,
                openEditor: openEditor
            }
            return
        }
        if (selectedWindows.length > 0 || selectedScreens.length > 0) {
            var items = []

            if (selectedWindows.length > 0) {
                for (var i = 0; i < selectedWindows.length; i++) {
                    var w = selectedWindows[i]
                    items.push({
                        x: w.x, y: w.y, width: w.width, height: w.height
                    })
                }
            } else if (selectedScreens.length > 0) {
                for (var i = 0; i < selectedScreens.length; i++) {
                    var name = selectedScreens[i]
                    for (var s = 0; s < Quickshell.screens.length; s++) {
                        if (Quickshell.screens[s].name === name) {
                            var scr = Quickshell.screens[s]
                            items.push({
                                x: scr.x, y: scr.y, width: scr.width, height: scr.height
                            })
                            break
                        }
                    }
                }
            }

            if (items.length > 0) {
                var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity
                for (var i = 0; i < items.length; i++) {
                    minX = Math.min(minX, items[i].x)
                    minY = Math.min(minY, items[i].y)
                    maxX = Math.max(maxX, items[i].x + items[i].width)
                    maxY = Math.max(maxY, items[i].y + items[i].height)
                }

                x = minX
                y = minY
                width = maxX - minX
                height = maxY - minY
                if (mode !== "analyze") {
                     const picturesDir = Quickshell.env("SCREENSHOT_DIR") || Quickshell.env("XDG_SCREENSHOTS_DIR") || Quickshell.env("XDG_PICTURES_DIR") || (Quickshell.env("HOME") + "/Pictures")
                    const now = new Date()
                    const timestamp = Qt.formatDateTime(now, "yyyy-MM-dd_hh-mm-ss")
                    const outputPath = root.saveToDisk ? `${picturesDir}/screenshot-${timestamp}.png` : tempPath.replace(/\.ppm$/, "-crop.png")

                    var cmd = `magick -size ${width}x${height} -depth 8 xc:none `

                    for (var i = 0; i < items.length; i++) {
                        var item = items[i]
                        var cropX = Math.round(item.x - root.minScreenX)
                        var cropY = Math.round(item.y - root.minScreenY)
                        var destX = Math.round(item.x - minX)
                        var destY = Math.round(item.y - minY)

                        cmd += `\\( "${tempPath}" -crop ${item.width}x${item.height}+${cropX}+${cropY} +repage \\) -geometry +${destX}+${destY} -composite `
                    }


                    if (openEditor) {
                        root.startAnnotating(minX, minY, width, height, items)
                        return
                    } else {
                        cmd += `-define png:compression-level=1 "${outputPath}" && ` +
                               `wl-copy < "${outputPath}" && ` +
                               `( if [ "$(notify-send "Screenshot saved" "$(basename "${outputPath}") · copied" -a "Screenshot" -h "string:image-path:${outputPath}" --action=default=Open --wait)" = "default" ]; then xdg-open "${outputPath}"; fi ) & ` +
                               `paplay /usr/share/sounds/freedesktop/stereo/camera-shutter.oga && ` +
                               `rm "${tempPath}"`
                    }

                    Quickshell.execDetached(["sh", "-c", cmd])

                    tempPath = ""
                    root.requestFlash()
                    quitTimer.start()
                    return

                }
            }
        }

        // Ignore tiny accidental drags
        if (width < 10 || height < 10) return

        const normalizedX = Math.round(x - root.minScreenX)
        const normalizedY = Math.round(y - root.minScreenY)
        const scaledWidth = Math.round(width)
        const scaledHeight = Math.round(height)

        if (openEditor && ["region", "window", "screen"].includes(mode)) {
            root.startAnnotating(x, y, width, height)
            return
        }

        root.ready = false


        if (mode === "analyze" && analyzeEngine === "ai") {
            const model = "gemini-3.8-flash"
            const timestamp = Date.now()
            cropPath = Quickshell.cachePath(`screenshot-crop-${timestamp}.png`)
            const jsonPath = Quickshell.cachePath(`gemini-request-${timestamp}.json`)
            const b64Path = Quickshell.cachePath(`screenshot-b64-${timestamp}.txt`)
            const responsePath = Quickshell.cachePath(`gemini-response-${timestamp}.json`)
            // Prompts go in as positional arguments and jq builds the JSON, so
            // quotes or % in an edited prompt can't break the command. The key
            // is read from the inherited environment and handed to curl on
            // stdin, keeping it out of every process's argv.
            const cmd = `magick "${tempPath}" -crop ${scaledWidth}x${scaledHeight}+${normalizedX}+${normalizedY} +repage "${cropPath}" && ` +
                `base64 -w0 "${cropPath}" > "${b64Path}" && ` +
                `jq -n --arg system "$2" --arg prompt "$1" --rawfile img "${b64Path}" ` +
                `'{system_instruction: {parts: [{text: $system}]}, contents: [{parts: [{text: $prompt}, {inline_data: {mime_type: "image/png", data: $img}}]}], generationConfig: {thinkingConfig: {thinkingLevel: "low"}}}' > "${jsonPath}" && ` +
                `printf 'x-goog-api-key: %s\n' "$GEMINI_API_KEY" | curl -s --max-time 120 "https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent" ` +
                `-H @- -H "Content-Type: application/json" ` +
                `-X POST -d @"${jsonPath}" -o "${responsePath}" && ` +
                `TEXT=$(jq -r '.candidates[0].content.parts[0].text // .error.message // "Error: No response"' "${responsePath}") && ` +
                `printf '%s' "$TEXT" | wl-copy && ` +
                `( if [ "$(notify-send 'AI Analysis' "$TEXT" --action=default=Open --wait)" = "default" ]; then out="\${XDG_RUNTIME_DIR:-/tmp}/qs-ai.txt"; printf '%s' "$TEXT" > "$out" && xdg-open "$out"; fi ) & ` +
                `paplay /usr/share/sounds/freedesktop/stereo/camera-shutter.oga && ` +
                `rm -f "${tempPath}" "${cropPath}" "${jsonPath}" "${b64Path}" "${responsePath}"`

            Quickshell.execDetached(["sh", "-c", cmd, "sh", root.aiPrompt, root.aiSystemPrompt])

            tempPath = ""

            root.requestFlash()
            quitTimer.start()

        } else if (mode === "analyze" && analyzeEngine === "text") {
            const cmd = `text=$(magick "${tempPath}" -crop ${scaledWidth}x${scaledHeight}+${normalizedX}+${normalizedY} +repage -filter Triangle -resize 150% png:- | tesseract - - -l pol+eng --psm 3 --dpi 192 2>/dev/null) && [ -n "$text" ] && printf '%s' "$text" | wl-copy && ( if [ "$(notify-send 'OCR Complete' "$text" --action=default=Open --wait)" = "default" ]; then out="\${XDG_RUNTIME_DIR:-/tmp}/qs-ocr.txt"; printf '%s' "$text" > "$out" && xdg-open "$out"; fi ) & paplay /usr/share/sounds/freedesktop/stereo/camera-shutter.oga && rm "${tempPath}"`
            Quickshell.execDetached(["sh", "-c", cmd])

            tempPath = ""
            root.requestFlash()
            quitTimer.start()

        } else if (mode === "analyze" && analyzeEngine === "lens") {
            const timestamp = Date.now()
            cropPath = Quickshell.cachePath(`screenshot-crop-${timestamp}.png`)
            const cmd = `magick "${tempPath}" -crop ${scaledWidth}x${scaledHeight}+${normalizedX}+${normalizedY} +repage "${cropPath}" && ` +
                // Lens answers the upload with a redirect to the results page;
                // opening that URL needs no cookies from this request.
                `lensUrl=$(curl -s --max-time 30 -o /dev/null -w '%{redirect_url}' ` +
                `-F "encoded_image=@${cropPath};type=image/png" "https://lens.google.com/v3/upload?ep=ccm&s=&st=$(date +%s%3N)") && ` +
                `[ -n "$lensUrl" ] && xdg-open "$lensUrl" || notify-send 'Google Lens' 'Upload failed'; ` +
                `rm -f "${tempPath}" "${cropPath}"`

            Quickshell.execDetached(["sh", "-c", cmd])

            tempPath = ""
            root.requestFlash()
            quitTimer.start()

        } else {
            const picturesDir = Quickshell.env("SCREENSHOT_DIR") || Quickshell.env("XDG_SCREENSHOTS_DIR") || Quickshell.env("XDG_PICTURES_DIR") || (Quickshell.env("HOME") + "/Pictures")
            const now = new Date()
            const timestamp = Qt.formatDateTime(now, "yyyy-MM-dd_hh-mm-ss")
            const outputPath = root.saveToDisk ? `${picturesDir}/screenshot-${timestamp}.png` : tempPath.replace(/\.ppm$/, "-crop.png")

            const cmd = `magick "${tempPath}" -define png:compression-level=1 -crop ${scaledWidth}x${scaledHeight}+${normalizedX}+${normalizedY} +repage "${outputPath}" && ` +
                `wl-copy < "${outputPath}" && ` +
                `( if [ "$(notify-send "Screenshot saved" "$(basename "${outputPath}") · copied" -a "Screenshot" -h "string:image-path:${outputPath}" --action=default=Open --wait)" = "default" ]; then xdg-open "${outputPath}"; fi ) & ` +
                `paplay /usr/share/sounds/freedesktop/stereo/camera-shutter.oga && ` +
                `rm "${tempPath}"`

            Quickshell.execDetached(["sh", "-c", cmd])

            tempPath = ""

            root.requestFlash()
            quitTimer.start()
        }
    }

    Variants {
        // Wait until grim releases screencopy before creating frozen overlays.
        model: root.screensFrozen ? Quickshell.screens : []

        CaptureOverlay {
            controller: root
        }
    }
}
