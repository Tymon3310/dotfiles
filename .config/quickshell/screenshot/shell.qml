import QtQuick
import Quickshell
import Quickshell.Io

import "./src"

Scope {
    id: root

    property string externalTimestamp: ""
    property bool isLoadedDynamically: false
    // Edit this image instead of capturing (the thumbnail's Edit).
    property string editImagePath: ""
    property size editImageSize: Qt.size(0, 0)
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
        { mode: "record", icon: "record", label: "Record" },
        { mode: "scroll", icon: "scroll", label: "Scroll" }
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
        gridOpen = false
        if (mode === "record") {
            selectedWindows = []
            selectedScreens = []
        }
        if (mode !== "region" && annotating)
            annotating = false
    }
    readonly property int windowMultiSelectCount: root.selectedWindows.length
    // Tab: every window (window mode) or every workspace (screen mode).
    property bool gridOpen: false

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
        const validModes = ["region", "window", "screen", "scroll", "analyze", "record"]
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

    // Prints the copy's real size: callers pass a size measured from a
    // downscaled thumbnail, and the editor crops the export to it.
    Process {
        id: editCopy
        property string target: ""
        stdout: StdioCollector { id: editCopySize }
        onExited: code => {
            if (code !== 0) {
                root.exitTool()
                return
            }
            const [w, h] = editCopySize.text.trim().split(" ").map(Number)
            if (w > 0 && h > 0)
                root.startImageEditor(target, w, h)
            else
                root.startImageEditor(target, root.editImageSize.width, root.editImageSize.height)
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
    property var ocrPending: []
    property bool ocrStarting: false

    onSelectionXChanged: ocrDebounce.restart()
    onSelectionYChanged: ocrDebounce.restart()
    onSelectionWidthChanged: ocrDebounce.restart()
    onSelectionHeightChanged: ocrDebounce.restart()
    onOcrActiveChanged: {
        ocrDebounce.restart()
        root.requestLiveWords()
    }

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
        root.ocrWrite(line)
    }

    function ocrWrite(line): void {
        if (ocrProcess.running) {
            ocrProcess.write(line)
        } else {
            root.ocrPending = root.ocrPending.concat([line])
            if (!root.ocrStarting) {
                root.ocrStarting = true
                ocrProcess.command = ["python3", "-I", Qt.resolvedUrl("src/ocr.py").toString().replace("file://", ""), root.tempPath]
                ocrProcess.running = true
            }
        }
    }

    // Live Text: every word on the screens, read once per open (one request
    // per screen), in global coordinates and reading order. Dragging over
    // words selects them like text in a document.
    property var liveWords: []           // {x, y, width, height, text, line}
    property int liveAnchor: -1
    property int liveCursor: -1
    property bool liveRequested: false
    property var _liveRequests: ({})     // seq -> line offset base
    property int _liveSeq: 1000000
    readonly property bool liveHasSelection: liveAnchor >= 0 && liveCursor >= 0
    readonly property string liveSelectionText: {
        if (!liveHasSelection)
            return ""
        const a = Math.min(liveAnchor, liveCursor)
        const b = Math.max(liveAnchor, liveCursor)
        let out = ""
        for (let i = a; i <= b; i++) {
            const w = root.liveWords[i]
            if (!w)
                continue
            if (i > a)
                out += w.line !== root.liveWords[i - 1].line ? "\n" : " "
            out += w.text
        }
        return out
    }

    function requestLiveWords(): void {
        if (!root.ocrActive || !root.ready || !root.tempPath || root.liveRequested)
            return
        root.liveRequested = true
        const screens = Quickshell.screens.slice().sort((a, b) => a.x - b.x || a.y - b.y)
        const reqs = {}
        for (let i = 0; i < screens.length; i++) {
            const s = screens[i]
            const seq = root._liveSeq++
            reqs[seq] = { order: i, words: null }
            root.ocrWrite(`${seq} words ${s.x - root.minScreenX} ${s.y - root.minScreenY} ${s.width} ${s.height}\n`)
        }
        root._liveRequests = reqs
    }

    // Screens answer in any order; words are kept in screen order so
    // indices follow reading order across them.
    function liveWordsArrived(seq, words): void {
        const req = root._liveRequests[seq]
        if (!req)
            return
        req.words = words || []
        const ordered = Object.values(root._liveRequests).sort((a, b) => a.order - b.order)
        const all = []
        let lineBase = 0
        for (const r of ordered) {
            if (!r.words)
                continue
            let maxLine = -1
            for (const w of r.words) {
                all.push({ x: w.x + root.minScreenX, y: w.y + root.minScreenY, width: w.w, height: w.h,
                           text: w.text, line: lineBase + w.line })
                maxLine = Math.max(maxLine, w.line)
            }
            lineBase += maxLine + 1
        }
        root.liveAnchor = -1
        root.liveCursor = -1
        root.liveWords = all
    }

    function liveWordAt(gx, gy, nearest): int {
        let best = -1
        let bestD = Infinity
        for (let i = 0; i < root.liveWords.length; i++) {
            const w = root.liveWords[i]
            const dx = Math.max(w.x - gx, 0, gx - (w.x + w.width))
            const dy = Math.max(w.y - gy, 0, gy - (w.y + w.height))
            if (dx === 0 && dy === 0)
                return i
            // Same-line words win over closer words on other lines.
            const d = dx + dy * 4
            if (d < bestD) {
                bestD = d
                best = i
            }
        }
        return nearest ? best : -1
    }

    function liveSelectLine(index): void {
        const line = root.liveWords[index].line
        let a = index, b = index
        while (a > 0 && root.liveWords[a - 1].line === line) a--
        while (b < root.liveWords.length - 1 && root.liveWords[b + 1].line === line) b++
        root.liveAnchor = a
        root.liveCursor = b
    }

    function liveSelectAll(): void {
        if (root.liveWords.length === 0)
            return
        root.liveAnchor = 0
        root.liveCursor = root.liveWords.length - 1
    }

    function copyLiveSelection(): void {
        const text = root.liveSelectionText
        if (!text)
            return
        Quickshell.execDetached(["sh", "-c",
            'printf "%s" "$1" | wl-copy --type text/plain && notify-send -a Screenshot "Text copied" "$1"',
            "sh", text])
        root.exitTool()
    }

    Process {
        id: ocrProcess
        stdinEnabled: true
        onStarted: {
            root.ocrStarting = false
            for (const line of root.ocrPending)
                ocrProcess.write(line)
            root.ocrPending = []
        }
        onExited: (code, status) => {
            root.ocrStarting = false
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
                if (result.seq in root._liveRequests) {
                    root.liveWordsArrived(result.seq, result.words)
                    return
                }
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
        if (root.ocrActive && root.liveHasSelection) {
            root.copyLiveSelection()
            return
        }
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

    // Editor (Shift+select, Shift+click). Marks live in source coordinates:
    // global screen coordinates when editing the frozen screens, image
    // pixels when editing an image (editorImage, e.g. a scrolling capture).
    // The view shows the source at editorZoom with editorOrigin at the
    // viewport's top-left; a screen edit at zoom 1 sits exactly in place.
    // On export, magick blurs the base and the editor's own drawing of the
    // marks is composited on top, so text and numbers look as on screen.
    property bool annotating: false
    property var annotationRect: null        // the crop {x, y, width, height}
    // Drawn over the base: windows from their own captures, or multi-picks
    // (the rest of the box stays transparent).
    property var annotationItems: []         // [{x, y, width, height, source}]
    property string editorImage: ""
    property var editorViewport: null        // global rect showing the source
    property real editorZoom: 1
    property real editorMinZoom: 1
    property real editorOriginX: 0
    property real editorOriginY: 0
    property var annotations: []             // {tool, color, width, points: [[x, y], ...], text?}
    property var undoStack: []
    property var redoStack: []
    property int selectedMark: -1
    property string annotateTool: "pen"
    property string annotateColor: "#ff453a"
    property int annotateWidth: 4
    readonly property var annotateTools: [
        { id: "select", glyph: "󰆿", label: "Select / move", key: "V" },
        { id: "pen", glyph: "󰲶", label: "Pen", key: "P" },
        { id: "highlighter", glyph: "󰙒", label: "Highlighter", key: "H" },
        { id: "line", glyph: "󰕞", label: "Line", key: "L" },
        { id: "arrow", glyph: "󰁜", label: "Arrow", key: "A" },
        { id: "rect", glyph: "󰹟", label: "Rectangle", key: "R" },
        { id: "fill", glyph: "󰹞", label: "Filled box", key: "F" },
        { id: "ellipse", glyph: "󰺡", label: "Ellipse", key: "E" },
        { id: "text", glyph: "󰊄", label: "Text", key: "T" },
        { id: "counter", glyph: "󰲡", label: "Number", key: "N" },
        { id: "spotlight", glyph: "󰉄", label: "Spotlight", key: "S" },
        { id: "blur", glyph: "󰂵", label: "Blur", key: "B" },
        { id: "cover", glyph: "󰝤", label: "Cover", key: "X" }
    ]
    // 1-8 keep picking the tools they always did.
    readonly property var digitTools: ["pen", "highlighter", "line", "arrow", "rect", "ellipse", "blur", "cover"]
    readonly property var annotateColors: ["#ff453a", "#ffd60a", "#32d74b", "#0a84ff", "#ffffff", "#000000"]

    readonly property bool editingScreen: root.annotating && root.editorImage === ""
    // Crop handles: screen edits at zoom 1, not window shots.
    readonly property bool editorResizable: root.editingScreen && root.editorZoom === 1 && root.annotationItems.length === 0

    function startAnnotating(x, y, width, height, items): void {
        root.annotationItems = items && (items.length > 1 || items.some(it => it.source)) ? items : []
        root.editorImage = ""
        root.selectedWindows = []
        root.selectedScreens = []
        root.annotations = []
        root.undoStack = []
        root.redoStack = []
        root.selectedMark = -1
        // The region layer draws the dimmed frame around the selection.
        root.mode = "region"
        root.setEditorRect({ x: x, y: y, width: width, height: height })
        root.annotating = true
    }

    // Edit an image file (a scrolling capture): shown fitted on the primary
    // screen, scrolled with the wheel when taller.
    function startImageEditor(path, imgW, imgH): void {
        const scr = root.primaryScreen
        const availW = scr.width - 160
        const availH = scr.height - 220
        const zoom = Math.min(1, availW / imgW)
        const vw = imgW * zoom
        const vh = Math.min(availH, imgH * zoom)
        root.editorImage = path
        root.annotationItems = []
        root.annotations = []
        root.undoStack = []
        root.redoStack = []
        root.selectedMark = -1
        root.annotationRect = { x: 0, y: 0, width: imgW, height: imgH }
        root.editorViewport = { x: scr.x + (scr.width - vw) / 2, y: scr.y + (scr.height - 90 - vh) / 2, width: vw, height: vh }
        root.editorZoom = zoom
        root.editorMinZoom = zoom
        root.editorOriginX = 0
        root.editorOriginY = 0
        root.mode = "region"
        root.globalStartX = root.globalStartY = root.globalEndX = root.globalEndY = 0
        root.annotating = true
    }

    // Screen edits: the crop is also the viewport (resized by the handles).
    function setEditorRect(r): void {
        root.annotationRect = r
        root.editorViewport = r
        root.editorZoom = 1
        root.editorMinZoom = 1
        root.editorOriginX = r.x
        root.editorOriginY = r.y
        root.globalStartX = r.x
        root.globalStartY = r.y
        root.globalEndX = r.x + r.width
        root.globalEndY = r.y + r.height
    }

    // Zoom about a global point; the origin stays inside the crop.
    function zoomEditor(factor, gx, gy): void {
        const vp = root.editorViewport
        const z0 = root.editorZoom
        const z = Math.max(root.editorMinZoom, Math.min(8, z0 * factor))
        const sx = root.editorOriginX + (gx - vp.x) / z0
        const sy = root.editorOriginY + (gy - vp.y) / z0
        root.editorZoom = z
        root.panEditorTo(sx - (gx - vp.x) / z, sy - (gy - vp.y) / z)
    }

    function panEditorTo(ox, oy): void {
        const r = root.annotationRect
        const vp = root.editorViewport
        const z = root.editorZoom
        root.editorOriginX = Math.max(r.x, Math.min(r.x + r.width - vp.width / z, ox))
        root.editorOriginY = Math.max(r.y, Math.min(r.y + r.height - vp.height / z, oy))
    }

    readonly property bool editorCanPan: root.annotating && root.annotationRect && root.editorViewport
        && (root.annotationRect.width * root.editorZoom > root.editorViewport.width + 0.5
            || root.annotationRect.height * root.editorZoom > root.editorViewport.height + 0.5)

    function resetEditorZoom(): void {
        if (root.editingScreen)
            root.setEditorRect(root.annotationRect)
        else {
            root.editorZoom = root.editorMinZoom
            root.panEditorTo(0, 0)
        }
    }

    function commitMarks(marks): void {
        root.undoStack = root.undoStack.concat([root.annotations])
        root.redoStack = []
        root.annotations = marks
    }

    function addAnnotation(mark): void {
        root.commitMarks(root.annotations.concat([mark]))
    }

    function replaceMark(index, mark): void {
        const marks = root.annotations.slice()
        marks[index] = mark
        root.commitMarks(marks)
    }

    function deleteSelectedMark(): void {
        if (root.selectedMark < 0 || root.selectedMark >= root.annotations.length)
            return
        const marks = root.annotations.slice()
        marks.splice(root.selectedMark, 1)
        root.selectedMark = -1
        root.commitMarks(marks)
    }

    function undoAnnotation(): void {
        if (root.undoStack.length === 0)
            return
        root.redoStack = root.redoStack.concat([root.annotations])
        root.annotations = root.undoStack[root.undoStack.length - 1]
        root.undoStack = root.undoStack.slice(0, -1)
        root.selectedMark = -1
    }

    function redoAnnotation(): void {
        if (root.redoStack.length === 0)
            return
        root.undoStack = root.undoStack.concat([root.annotations])
        root.annotations = root.redoStack[root.redoStack.length - 1]
        root.redoStack = root.redoStack.slice(0, -1)
        root.selectedMark = -1
    }

    // Colour and width also restyle the selected mark.
    function setAnnotateColor(color): void {
        root.annotateColor = color
        const m = root.annotations[root.selectedMark]
        if (m && m.color !== color)
            root.replaceMark(root.selectedMark, Object.assign({}, m, { color: color }))
    }

    function setAnnotateWidth(width): void {
        root.annotateWidth = Math.max(1, Math.min(40, width))
        const m = root.annotations[root.selectedMark]
        if (m && m.width !== root.annotateWidth && m.tool !== "blur" && m.tool !== "cover" && m.tool !== "spotlight")
            root.replaceMark(root.selectedMark, Object.assign({}, m, { width: root.annotateWidth }))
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

    // Export: the primary screen's editor paints the marks into
    // overlayPath, then overlayReady() builds the PNG.
    signal requestOverlay(string path)
    property var _pendingFinish: null

    // how: "copy", "save" or "pin"
    function finishAnnotation(how): void {
        const r = root.annotationRect
        if (!r || root._pendingFinish)
            return
        const path = `/tmp/quickshell-screenshot-${root.captureStamp}-overlay-${Date.now()}.png`
        root._pendingFinish = { how: how, path: path }
        root.selectedMark = -1
        root.requestOverlay(path)
    }

    function overlayReady(ok): void {
        const finish = root._pendingFinish
        root._pendingFinish = null
        if (!finish)
            return
        const r = root.annotationRect
        const w = Math.round(r.width)
        const h = Math.round(r.height)
        let args
        if (root.editorImage)
            args = [root.editorImage, "-crop", `${w}x${h}+${Math.round(r.x)}+${Math.round(r.y)}`, "+repage"]
        else if (root.annotationItems.length > 0)
            args = root.composeArgs(root.annotationItems, r)
        else
            args = [root.tempPath, "-crop", `${w}x${h}+${Math.round(r.x - root.minScreenX)}+${Math.round(r.y - root.minScreenY)}`, "+repage"]
        for (const mark of root.annotations) {
            if (mark.tool !== "blur")
                continue
            const a = mark.points[0]
            const b = mark.points[mark.points.length - 1]
            const bw = Math.round(Math.abs(b[0] - a[0]))
            const bh = Math.round(Math.abs(b[1] - a[1]))
            if (bw > 1 && bh > 1)
                args.push("-region", `${bw}x${bh}+${Math.round(Math.min(a[0], b[0]) - r.x)}+${Math.round(Math.min(a[1], b[1]) - r.y)}`, "-blur", "0x14", "+region")
        }
        if (ok) {
            args.push(finish.path, "-composite")
            root.windowFiles = root.windowFiles.concat([finish.path])
        } else {
            console.warn("[Screenshot] Could not render the marks; exporting without them")
        }
        if (root.editorImage)
            root.windowFiles = root.windowFiles.concat([root.editorImage])
        const vp = root.editorViewport
        root.exportImage(args, finish.how === "save", finish.how === "pin" ? { x: vp.x, y: vp.y } : null)
    }

    // Window shots come from the compositor (toplevel export): the window on
    // its own, covered parts included, without border or shadow. A
    // WindowCapture item on the primary overlay grabs each job to `path`.
    property var windowJobs: []              // [{address, path}]
    property var windowFiles: []             // to delete unless handed to an export
    property var _windowCallback: null
    property int _windowJobSeq: 0

    function captureWindowImages(wins, callback): void {
        const jobs = wins.map(w => ({
            address: String(w.address).replace(/^0x/, ""),
            path: `/tmp/quickshell-screenshot-${root.captureStamp}-win${root._windowJobSeq++}.ppm`
        }))
        root._windowCallback = { pending: jobs.length, results: {}, callback: callback }
        root.windowFiles = root.windowFiles.concat(jobs.map(j => j.path))
        root.windowJobs = jobs
        windowJobTimeout.restart()
    }

    function windowCaptured(job, ok): void {
        const cb = root._windowCallback
        if (!cb || !(job.address in cb.results) && cb.pending <= 0)
            return
        if (!(job.address in cb.results)) {
            cb.results[job.address] = ok ? job.path : ""
            cb.pending -= 1
        }
        if (cb.pending === 0)
            root._finishWindowJobs()
    }

    function _finishWindowJobs(): void {
        const cb = root._windowCallback
        root._windowCallback = null
        root.windowJobs = []
        windowJobTimeout.stop()
        if (cb)
            cb.callback(cb.results)
    }

    // A window that never sends a frame (gone, or not a toplevel Hyprland
    // exports) falls back to the frozen screen instead of hanging the tool.
    Timer {
        id: windowJobTimeout
        interval: 1500
        onTriggered: root._finishWindowJobs()
    }

    // One or more windows, each from its own capture (else cropped from
    // the frozen screen), laid out where they are on screen.
    function captureWindows(wins, openEditor): void {
        if (!root.ready) {
            root.pendingAction = { windows: wins, openEditor: openEditor }
            return
        }
        root.ready = false
        root.captureWindowImages(wins, results => {
            root.ready = true
            const items = wins.map(w => {
                const source = results[String(w.address).replace(/^0x/, "")] || ""
                return { x: w.x, y: w.y, width: w.width, height: w.height, source: source, workspace: w.workspace }
            })
            root.finishItems(root.arrangeAcrossWorkspaces(items), openEditor)
        })
    }

    // Windows picked from several workspaces of one monitor share screen
    // coordinates and would cover each other: such a selection is laid out
    // side by side instead, one workspace after another, each keeping its
    // own arrangement. `cropX/Y` keep where they are on screen.
    function arrangeAcrossWorkspaces(items): var {
        const groups = []
        for (const it of items) {
            let g = groups.find(g => g.workspace === it.workspace)
            if (!g)
                groups.push(g = { workspace: it.workspace, items: [] })
            g.items.push(it)
        }
        const overlap = (a, b) => a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height
        const clash = groups.some((g, i) => groups.some((h, j) => j > i && g.items.some(a => h.items.some(b => overlap(a, b)))))
        if (!clash)
            return items
        const out = []
        let left = 0
        for (const g of groups) {
            const b = root.boundsOf(g.items)
            for (const it of g.items)
                out.push(Object.assign({}, it, { x: left + it.x - b.x, y: it.y - b.y, cropX: it.x, cropY: it.y }))
            left += b.width + 40
        }
        return out
    }

    // magick arguments that build the picture of `items` inside `r`. An
    // item with `cover` fills its box like a wallpaper, cropping the excess.
    function composeArgs(items, r): var {
        const args = ["-size", `${Math.round(r.width)}x${Math.round(r.height)}`, "xc:none"]
        for (const item of items) {
            const w = Math.round(item.width)
            const h = Math.round(item.height)
            const cx = item.cropX !== undefined ? item.cropX : item.x
            const cy = item.cropY !== undefined ? item.cropY : item.y
            if (item.source && item.cover)
                args.push("(", item.source, "-resize", `${w}x${h}^`, "-gravity", "center", "-extent", `${w}x${h}`, "+gravity", ")")
            else if (item.source)
                args.push("(", item.source, "-resize", `${w}x${h}!`, ")")
            else
                args.push("(", root.tempPath, "-crop", `${w}x${h}+${Math.round(cx - root.minScreenX)}+${Math.round(cy - root.minScreenY)}`, "+repage", ")")
            args.push("-geometry", `+${Math.round(item.x - r.x)}+${Math.round(item.y - r.y)}`, "-composite")
        }
        return args
    }

    function boundsOf(items): var {
        let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity
        for (const it of items) {
            minX = Math.min(minX, it.x)
            minY = Math.min(minY, it.y)
            maxX = Math.max(maxX, it.x + it.width)
            maxY = Math.max(maxY, it.y + it.height)
        }
        return { x: minX, y: minY, width: maxX - minX, height: maxY - minY }
    }

    function finishItems(items, openEditor): void {
        const r = root.boundsOf(items)
        if (openEditor && items.some(it => it.cropX !== undefined)) {
            // Laid out away from the screen: edit the composed picture.
            const path = `/tmp/quickshell-screenshot-${root.captureStamp}-layout.png`
            root.windowFiles = root.windowFiles.concat([path])
            root.ready = false
            composeJob.path = path
            composeJob.size = Qt.size(r.width, r.height)
            composeJob.command = ["magick"].concat(root.composeArgs(items, r), [path])
            composeJob.running = true
            return
        }
        if (openEditor) {
            root.startAnnotating(r.x, r.y, r.width, r.height, items)
            return
        }
        root.exportImage(root.composeArgs(items, r), false, null)
    }

    Process {
        id: composeJob
        property string path: ""
        property size size
        onExited: code => {
            root.ready = true
            if (code === 0)
                root.startImageEditor(path, size.width, size.height)
            else
                root.exitTool()
        }
    }

    // A workspace, shown or not: a shown one is cut from its frozen
    // monitor; a hidden one is rebuilt from the wallpaper and its windows'
    // own buffers, each where it sits (layer surfaces like the bar aren't
    // there). `monitor` and `clients` are hyprctl JSON entries.
    function captureWorkspace(monitor, clients, wallpaper, shown, openEditor): void {
        const rotated = monitor.transform % 2 === 1
        const w = (rotated ? monitor.height : monitor.width) / monitor.scale
        const h = (rotated ? monitor.width : monitor.height) / monitor.scale
        root.gridOpen = false
        if (shown) {
            root.processScreenshot(monitor.x, monitor.y, w, h, openEditor)
            return
        }
        if (!root.ready)
            return
        const wins = clients.slice().sort((a, b) => (a.floating ? 1 : 0) - (b.floating ? 1 : 0))
        root.ready = false
        root.captureWindowImages(wins, results => {
            root.ready = true
            const items = wallpaper ? [{ x: monitor.x, y: monitor.y, width: w, height: h, source: wallpaper, cover: true }] : []
            for (const c of wins) {
                const source = results[String(c.address).replace(/^0x/, "")]
                if (source)
                    items.push({ x: c.at[0], y: c.at[1], width: c.size[0], height: c.size[1], source: source })
            }
            if (items.length === 0) {
                root.exitTool()
                return
            }
            root.finishItems(items, openEditor)
        })
    }

    readonly property string picturesDir: Quickshell.env("SCREENSHOT_DIR") || Quickshell.env("XDG_SCREENSHOTS_DIR") || Quickshell.env("XDG_PICTURES_DIR") || (Quickshell.env("HOME") + "/Pictures")

    // Every image result ends here: magick builds the PNG from `magickArgs`,
    // it goes to the clipboard (the previous clipboard is kept, so a
    // discarded shot can put it back), and the thumbnail in the main shell
    // takes over; run standalone, a notification does. The capture files go
    // with it and are deleted once the PNG is written.
    function exportImage(magickArgs, forceSave, pinAt): void {
        const keep = forceSave || root.saveToDisk
        const stamp = Qt.formatDateTime(new Date(), "yyyy-MM-dd_hh-mm-ss")
        const out = keep ? `${root.picturesDir}/screenshot-${stamp}.png`
                         : Quickshell.cachePath(`screenshot-${Date.now()}.png`)
        const doomed = [root.tempPath].concat(root.windowFiles).filter(f => f)
        // thumb: "pin X Y" pins the result there, "1" shows the thumbnail.
        const thumb = !root.isLoadedDynamically ? "0"
            : pinAt ? `pin ${Math.round(pinAt.x)} ${Math.round(pinAt.y)}` : "1"
        const script = 'out=$1; keep=$2; thumb=$3; n=$4; shift 4; del=""; ' +
            'while [ "$n" -gt 0 ]; do del="$del $1"; shift; n=$((n - 1)); done; ' +
            'mkdir -p "$(dirname "$out")"; ' +
            'if ! magick "$@" -depth 8 -define png:compression-level=1 "$out"; then ' +
            '  notify-send -a Screenshot -u critical "Screenshot failed" "ImageMagick could not write $out"; rm -f $del; exit 1; fi; ' +
            'rm -f $del; ' +
            'clip="${XDG_RUNTIME_DIR:-/tmp}/qs-screenshot-clipboard"; rm -f "$clip.data" "$clip.type"; ' +
            't=$(wl-paste --list-types 2>/dev/null | head -n1); ' +
            'if [ -n "$t" ] && wl-paste --no-newline --type "$t" > "$clip.data" 2>/dev/null; then printf "%s" "$t" > "$clip.type"; fi; ' +
            'wl-copy --type image/png < "$out"; ' +
            'paplay /usr/share/sounds/freedesktop/stereo/camera-shutter.oga & ' +
            'ipc="$HOME/.config/quickshell/scripts/qs-ipc.sh"; ' +
            'case "$thumb" in pin*) set -- $thumb; "$ipc" call screenshot pin "$out" "$keep" "$2" "$3" ;; ' +
            '1) "$ipc" call screenshot shown "$out" "$keep" ;; ' +
            '*) if [ "$keep" = 1 ]; then ' +
            '  ( if [ "$(notify-send "Screenshot saved" "$(basename "$out") · copied" -a Screenshot -h "string:image-path:$out" --action=default=Open --wait)" = default ]; then xdg-open "$out"; fi ) & ' +
            'else notify-send -a Screenshot "Screenshot copied"; rm -f "$out"; fi ;; esac; wait'
        Quickshell.execDetached(["sh", "-c", script, "sh", out, keep ? "1" : "0", thumb, String(doomed.length)]
                                .concat(doomed, magickArgs))
        root.tempPath = ""
        root.windowFiles = []
        root.annotating = false
        root.requestFlash()
        quitTimer.start()
    }

    // Scrolling capture: the overlays let the pointer through while the
    // user scrolls the app under the region; grim grabs the region every
    // tick and src/scroll.py stitches the frames.
    property bool scrolling: false
    property var scrollRect: null
    property int scrollFrames: 0
    property int scrollHeight: 0
    property int scrollWidth: 0
    property string scrollPreview: ""
    property string scrollProblem: ""
    property bool scrollEditAfter: false
    property int _scrollIndex: 0
    property bool _scrollClosing: false
    readonly property string scrollDir: `/tmp/quickshell-screenshot-${root.captureStamp}-scroll`

    function startScrollCapture(x, y, width, height): void {
        if (width < 40 || height < 40)
            return
        root.scrollRect = { x: Math.round(x), y: Math.round(y), width: Math.round(width), height: Math.round(height) }
        root.scrollFrames = 0
        root.scrollHeight = 0
        root.scrollPreview = ""
        root.scrollProblem = ""
        root._scrollIndex = 0
        root._scrollClosing = false
        root.scrolling = true
        scrollProcess.command = ["sh", "-c", 'mkdir -p "$1" && exec python3 -I "$2" --preview "$1/preview.png" --preview-height 600',
                                 "sh", root.scrollDir, Qt.resolvedUrl("src/scroll.py").toString().replace("file://", "")]
        scrollProcess.running = true
    }

    function finishScrollCapture(edit): void {
        if (!root.scrolling || root._scrollClosing)
            return
        if (root.scrollFrames === 0) {
            root.exitTool()
            return
        }
        root._scrollClosing = true
        root.scrollEditAfter = edit
        scrollTimer.stop()
        scrollProcess.write(`done ${root.scrollDir}/result.png\n`)
    }

    Timer {
        id: scrollTimer
        interval: 60
        repeat: true
        running: root.scrolling && scrollProcess.running && !root._scrollClosing
        triggeredOnStart: true
        onTriggered: {
            if (scrollGrab.running || scrollProcess.awaiting)
                return
            const r = root.scrollRect
            const path = `${root.scrollDir}/frame-${root._scrollIndex++}.ppm`
            scrollGrab.path = path
            scrollGrab.command = ["grim", "-t", "ppm", "-g", `${r.x},${r.y} ${r.width}x${r.height}`, path]
            scrollGrab.running = true
        }
    }

    Process {
        id: scrollGrab
        property string path: ""
        onExited: code => {
            if (code !== 0 || !root.scrolling || root._scrollClosing)
                return
            scrollProcess.awaiting = path
            scrollProcess.write(`frame ${path}\n`)
        }
    }

    Process {
        id: scrollProcess
        property string awaiting: ""
        stdinEnabled: true
        stdout: SplitParser {
            onRead: data => {
                let reply
                try { reply = JSON.parse(data) } catch (e) { return }
                if (reply.done !== undefined) {
                    root.scrollDone(reply.done)
                    return
                }
                if (scrollProcess.awaiting) {
                    Quickshell.execDetached(["rm", "-f", scrollProcess.awaiting])
                    scrollProcess.awaiting = ""
                }
                if (reply.ok) {
                    root.scrollFrames = reply.frames
                    root.scrollHeight = reply.height
                    root.scrollWidth = reply.width
                    root.scrollProblem = ""
                    if (reply.preview) {
                        // Same path every time: bust the image cache.
                        root.scrollPreview = ""
                        root.scrollPreview = reply.preview
                    }
                } else if (reply.reason) {
                    root.scrollProblem = reply.reason === "lost" ? "Lost track: scroll back a little, then more slowly"
                        : reply.reason === "full" ? "That's as long as it gets: press Done"
                        : "Capture problem: " + reply.reason
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: if (this.text.trim()) console.warn("scroll.py:", this.text)
        }
    }

    function scrollDone(path): void {
        root.scrolling = false
        if (!path) {
            root.exitTool()
            return
        }
        // The stitch moves out of the scroll folder, which goes now.
        scrollMove.target = `/tmp/quickshell-screenshot-${root.captureStamp}-scroll.png`
        scrollMove.command = ["sh", "-c", 'mv "$1" "$2" && rm -rf "$3"', "sh", path, scrollMove.target, root.scrollDir]
        scrollMove.running = true
    }

    Process {
        id: scrollMove
        property string target: ""
        onExited: code => {
            if (code !== 0) {
                root.exitTool()
                return
            }
            if (root.scrollEditAfter) {
                root.startImageEditor(target, root.scrollWidth, root.scrollHeight)
            } else {
                root.windowFiles = root.windowFiles.concat([target])
                root.exportImage([target], false, null)
            }
        }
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
        if (root.windowFiles.length) Quickshell.execDetached(["rm", "-f"].concat(root.windowFiles))
        if (root.editorImage && root.annotating) Quickshell.execDetached(["rm", "-f", root.editorImage])
        if (scrollProcess.running) scrollProcess.running = false
        if (root.captureStamp) Quickshell.execDetached(["rm", "-rf", root.scrollDir])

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
            if (root.editImagePath && !root.annotating) {
                // The editor owns a copy: the thumbnail's file may go away.
                const copy = `/tmp/quickshell-screenshot-${root.captureStamp}-edit.png`
                editCopy.command = ["sh", "-c", 'cp "$1" "$2" && magick identify -format "%w %h" "$2"', "sh", root.editImagePath, copy]
                editCopy.target = copy
                editCopy.running = true
            } else if (pendingAction && pendingAction.windows) {
                const action = pendingAction
                root.pendingAction = null
                root.captureWindows(action.windows, action.openEditor)
            } else if (pendingAction) {
                root.processScreenshot(
                    pendingAction.x,
                    pendingAction.y,
                    pendingAction.width,
                    pendingAction.height,
                    pendingAction.openEditor
                )
                root.pendingAction = null
            } else if (!root.instantCapture && tempPath && !root.editImagePath) {
                startQRScan()
                ocrDebounce.restart()
                root.requestLiveWords()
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
        if (mode !== "analyze" && selectedWindows.length > 0) {
            const wins = selectedWindows
            selectedWindows = []
            root.captureWindows(wins, openEditor)
            return
        }
        if (mode !== "analyze" && selectedScreens.length > 0) {
            const items = []
            for (const name of selectedScreens) {
                const scr = Quickshell.screens.find(sc => sc.name === name)
                if (scr)
                    items.push({ x: scr.x, y: scr.y, width: scr.width, height: scr.height, source: "" })
            }
            selectedScreens = []
            if (items.length > 0) {
                root.finishItems(items, openEditor)
                return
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
            root.ready = true
            root.exportImage([root.tempPath, "-crop", `${scaledWidth}x${scaledHeight}+${normalizedX}+${normalizedY}`, "+repage"], false, null)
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
