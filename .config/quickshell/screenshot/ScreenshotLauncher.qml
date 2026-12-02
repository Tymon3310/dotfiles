import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

import "../services"
import "./src"

// One entry point for the screenshot IPC interface. Every request starts with
// fresh state, including geometry and instant mode from the previous capture.
Scope {
    id: root

    // Opens the editor on an existing image (the thumbnail's Edit).
    function editImage(path: string, width: int, height: int): void {
        loader.active = false
        loader.setSource(Qt.resolvedUrl("shell.qml"), {
            isLoadedDynamically: true,
            mode: "region",
            editImagePath: path,
            editImageSize: Qt.size(width, height)
        })
        loader.active = true
    }

    function request(timestamp: string, mode: string, instant: string, geometry: string, engine: string): void {
        const validModes = ["region", "window", "screen", "analyze", "record"]
        const effMode = validModes.includes(mode) ? mode : "region"
        const effEngine = ["text", "ai", "lens"].includes(engine) ? engine : "text"
        loader.active = false
        loader.setSource(Qt.resolvedUrl("shell.qml"), {
            isLoadedDynamically: true,
            externalTimestamp: timestamp || "",
            mode: effMode,
            analyzeEngine: effEngine,
            instantCapture: instant === "1",
            externalGeom: geometry || ""
        })
        loader.active = true
    }

    Loader {
        id: loader
        active: false
        onLoaded: item.initializeCapture()
        onStatusChanged: {
            if (status === Loader.Error) {
                console.warn("[Screenshot] Failed to load capture tool")
                active = false
            }
        }
    }

    Connections {
        target: loader.item
        function onFinished(): void { loader.active = false }
    }

    // After a capture: one thumbnail at a time (a new shot replaces it).
    property var preview: null
    Loader {
        id: previewLoader
        active: root.preview !== null
        sourceComponent: ShotPreview {
            path: root.preview.path
            kept: root.preview.kept
            onDone: root.preview = null
            onPinRequested: (path, kept) => root.pin(path, kept, -1, -1)
            onEditRequested: (path, width, height) => root.editImage(path, width, height)
        }
    }

    property var pins: []
    property int _pinSeq: 0
    function pin(path: string, kept: bool, x: real, y: real): void {
        if (x < 0 || y < 0) {
            const mon = Hyprland.focusedMonitor
            x = mon ? mon.x + 80 : 80
            y = mon ? mon.y + 80 : 80
        }
        root.pins = root.pins.concat([{ id: root._pinSeq++, path: path, kept: kept, x: x, y: y }])
    }

    Instantiator {
        model: root.pins
        delegate: PinnedShot {
            required property var modelData
            path: modelData.path
            kept: modelData.kept
            globalX: modelData.x
            globalY: modelData.y
            onDone: {
                const id = modelData.id
                root.pins = root.pins.filter(p => p.id !== id)
            }
        }
    }

    // Hyprland binds these with hl.dsp.global("quickshell:screenshot"):
    // no process spawned per press, unlike the IPC route (~110 ms).
    GlobalShortcut {
        appid: "quickshell"
        name: "screenshot"
        description: "Open the screenshot tool"
        onPressed: root.request("", "region", "0", "", "")
    }

    GlobalShortcut {
        appid: "quickshell"
        name: "record"
        description: "Start or stop a screen recording"
        onPressed: {
            if (ScreenRecorderService.recording)
                ScreenRecorderService.stop()
            else
                root.request("", "record", "0", "", "")
        }
    }

    IpcHandler {
        target: "screenshot"

        function trigger(envId: string, mode: string, instant: string): void {
            root.request(envId, mode, instant, "", "")
        }
        function open(): void { root.request("", "region", "0", "", "") }
        function instant(geometry: string): void { root.request("", "region", "1", geometry, "") }
        function window(): void { root.request("", "window", "0", "", "") }
        function screen(): void { root.request("", "screen", "0", "", "") }
        function ocr(): void { root.request("", "analyze", "0", "", "text") }
        function lens(): void { root.request("", "analyze", "0", "", "lens") }
        function ai(): void { root.request("", "analyze", "0", "", "ai") }
        function analyze(): void { root.request("", "analyze", "0", "", "") }
        // From the capture's export script.
        function shown(path: string, kept: string): void {
            root.preview = null
            root.preview = { path: path, kept: kept === "1" }
        }
        function pin(path: string, kept: string, x: string, y: string): void {
            root.pin(path, kept === "1", parseFloat(x), parseFloat(y))
        }
        // Toggle: a second press stops the running recording.
        function record(): void {
            if (ScreenRecorderService.recording)
                ScreenRecorderService.stop()
            else
                root.request("", "record", "0", "", "")
        }
    }
}
