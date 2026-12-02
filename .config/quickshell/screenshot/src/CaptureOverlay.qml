import QtQuick
import Quickshell.Hyprland

FreezeScreen {
    id: freezeWindow
    required property var modelData
    required property var controller

    Connections {
        target: freezeWindow.controller
        function onRequestFlash() {
            freezeWindow.triggerFlash()
        }
    }

    visible: true
    targetScreen: modelData
    passThrough: controller.scrolling
    inputItem: scrollPanel.panelItem
    frozenSource: controller.nativeCapture ? "" : controller.screenCapturePath(modelData.name)
    nativeCapturePath: controller.nativeCapture ? controller.screenCapturePath(modelData.name) : ""
    onNativeCaptured: ok => controller.screenCaptured(modelData.name, ok)

    property real screenX: modelData.x
    property real screenY: modelData.y
    property var hyprlandMonitor: Hyprland.focusedMonitor

    // Editing: letters (V P H L A R F E T N S B X) and 1-8 pick a tool,
    // Ctrl+Z / Ctrl+Shift+Z / Ctrl+Y undo and redo, [ and ] change the
    // width, Delete removes the selected mark, Ctrl+0 resets the zoom,
    // Enter copies, Ctrl+S saves, Ctrl+P pins.
    function handleAnnotateKey(event): void {
        const ctrl = freezeWindow.controller
        const mods = event.modifiers
        const ctrlKey = mods & Qt.ControlModifier
        const digit = event.key - Qt.Key_1
        const letterTool = !ctrlKey ? ctrl.annotateTools.find(t => Qt["Key_" + t.key] === event.key) : null
        if (digit >= 0 && digit < ctrl.digitTools.length && !ctrlKey) {
            ctrl.annotateTool = ctrl.digitTools[digit]
        } else if (letterTool) {
            ctrl.annotateTool = letterTool.id
            if (letterTool.id !== "select")
                ctrl.selectedMark = -1
        } else if (event.key === Qt.Key_Z && ctrlKey) {
            if (mods & Qt.ShiftModifier)
                ctrl.redoAnnotation()
            else
                ctrl.undoAnnotation()
        } else if (event.key === Qt.Key_Y && ctrlKey) {
            ctrl.redoAnnotation()
        } else if (event.key === Qt.Key_S && ctrlKey) {
            ctrl.finishAnnotation("save")
        } else if (event.key === Qt.Key_P && ctrlKey) {
            if (ctrl.isLoadedDynamically)
                ctrl.finishAnnotation("pin")
        } else if (event.key === Qt.Key_0 && ctrlKey) {
            ctrl.resetEditorZoom()
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                   || (event.key === Qt.Key_C && ctrlKey)) {
            ctrl.finishAnnotation("copy")
        } else if (event.key === Qt.Key_Delete || event.key === Qt.Key_Backspace) {
            ctrl.deleteSelectedMark()
        } else if (event.key === Qt.Key_BracketLeft) {
            ctrl.setAnnotateWidth(ctrl.annotateWidth - 1)
        } else if (event.key === Qt.Key_BracketRight) {
            ctrl.setAnnotateWidth(ctrl.annotateWidth + 1)
        } else if (event.key === Qt.Key_Escape) {
            if (ctrl.selectedMark >= 0)
                ctrl.selectedMark = -1
            else
                ctrl.exitTool()
        } else {
            return
        }
        event.accepted = true
    }

    ScrollCapture {
        id: scrollPanel
        anchors.fill: parent
        controller: freezeWindow.controller
        screenX: freezeWindow.screenX
        screenY: freezeWindow.screenY
    }

    FocusScope {
        id: keyScope
        anchors.fill: parent
        focus: true
        visible: !freezeWindow.controller.scrolling

        Component.onCompleted: keyScope.forceActiveFocus()

        Connections {
            target: freezeWindow
            function onFrozenChanged() {
                if (freezeWindow.frozen) keyScope.forceActiveFocus()
            }
            function onVisibleChanged() {
                if (freezeWindow.visible) keyScope.forceActiveFocus()
            }
        }

        // Hidden while scrolling, the scope lost focus; take it back.
        Connections {
            target: freezeWindow.controller
            function onScrollingChanged() {
                if (!freezeWindow.controller.scrolling) keyScope.forceActiveFocus()
            }
        }

        Keys.onPressed: (event) => {
            if (freezeWindow.controller.promptFocused) {
                if (event.key === Qt.Key_Escape) {
                    freezeWindow.controller.promptFocused = false
                    keyScope.forceActiveFocus()
                    event.accepted = true
                }
                return
            }

            if (freezeWindow.controller.annotating) {
                freezeWindow.handleAnnotateKey(event)
                return
            }

            switch (event.key) {
            case Qt.Key_Tab:
                if (freezeWindow.controller.mode === "window" || freezeWindow.controller.mode === "screen") {
                    freezeWindow.controller.gridOpen = !freezeWindow.controller.gridOpen
                    event.accepted = true
                }
                break
            case Qt.Key_Escape:
                if (freezeWindow.controller.gridOpen) {
                    freezeWindow.controller.gridOpen = false
                    event.accepted = true
                    break
                }
                freezeWindow.controller.exitTool()
                event.accepted = true
                break
            case Qt.Key_1:
                freezeWindow.controller.mode = "region"
                event.accepted = true
                break
            case Qt.Key_2:
                freezeWindow.controller.mode = "window"
                event.accepted = true
                break
            case Qt.Key_3:
                freezeWindow.controller.mode = "screen"
                event.accepted = true
                break
            case Qt.Key_4:
                freezeWindow.controller.mode = "analyze"
                event.accepted = true
                break
            case Qt.Key_5:
                freezeWindow.controller.mode = "record"
                event.accepted = true
                break
            case Qt.Key_6:
                freezeWindow.controller.mode = "scroll"
                event.accepted = true
                break
            case Qt.Key_T:
                if (freezeWindow.controller.mode === "analyze") {
                    freezeWindow.controller.analyzeEngine = "text"
                    event.accepted = true
                }
                break
            case Qt.Key_L:
                if (freezeWindow.controller.mode === "analyze") {
                    freezeWindow.controller.analyzeEngine = "lens"
                    event.accepted = true
                }
                break
            case Qt.Key_Shift:
                freezeWindow.controller.shiftDown = true
                event.accepted = true
                break
            case Qt.Key_Control:
                freezeWindow.controller.ctrlDown = true
                event.accepted = true
                break
            case Qt.Key_S:
                freezeWindow.controller.saveToDisk = !freezeWindow.controller.saveToDisk
                event.accepted = true
                break
            case Qt.Key_A:
                if ((event.modifiers & Qt.ControlModifier) && freezeWindow.controller.ocrActive) {
                    freezeWindow.controller.liveSelectAll()
                    event.accepted = true
                    break
                }
                if (freezeWindow.controller.mode === "analyze") {
                    freezeWindow.controller.analyzeEngine = "ai"
                    event.accepted = true
                }
                break
            case Qt.Key_C:
                if ((event.modifiers & Qt.ControlModifier) && freezeWindow.controller.ocrActive) {
                    freezeWindow.controller.copyOcrText()
                    event.accepted = true
                }
                break
            case Qt.Key_Return:
            case Qt.Key_Enter:
                if (freezeWindow.controller.ocrActive) {
                    freezeWindow.controller.copyOcrText()
                    event.accepted = true
                    break
                }
                if (freezeWindow.controller.mode === "window" && freezeWindow.controller.selectedWindows.length > 0) {
                    freezeWindow.controller.gridOpen = false
                    freezeWindow.controller.processScreenshot(0, 0, 0, 0, (event.modifiers & Qt.ShiftModifier) !== 0)
                    event.accepted = true
                    break
                }
                if (freezeWindow.controller.gridOpen)
                    break
                // fall through
            case Qt.Key_Space:
                if (freezeWindow.controller.mode === "screen" || freezeWindow.controller.mode === "record") {
                    if (freezeWindow.controller.mode === "record") {
                        freezeWindow.controller.startRecording(freezeWindow.screenX, freezeWindow.screenY, freezeWindow.modelData.width, freezeWindow.modelData.height)
                    } else {
                        freezeWindow.controller.processScreenshot(freezeWindow.screenX, freezeWindow.screenY, freezeWindow.modelData.width, freezeWindow.modelData.height, false)
                    }
                    event.accepted = true
                }
                break
            }
        }

        Keys.onReleased: (event) => {
            if (event.key === Qt.Key_Shift)
                freezeWindow.controller.shiftDown = false
            else if (event.key === Qt.Key_Control)
                freezeWindow.controller.ctrlDown = false
        }



        RegionSelection {
            controller: freezeWindow.controller
            screenX: freezeWindow.screenX
            screenY: freezeWindow.screenY
        }

        AnnotationLayer {
            controller: freezeWindow.controller
            screenX: freezeWindow.screenX
            screenY: freezeWindow.screenY
            focusHome: keyScope
        }

        WindowGrid {
            controller: freezeWindow.controller
            visible: freezeWindow.controller.gridOpen && freezeWindow.controller.mode === "window"
                && freezeWindow.modelData === freezeWindow.controller.primaryScreen
        }

        WorkspaceGrid {
            controller: freezeWindow.controller
            visible: freezeWindow.controller.gridOpen && freezeWindow.controller.mode === "screen"
                && freezeWindow.modelData === freezeWindow.controller.primaryScreen
        }

        WindowCapture {
            visible: freezeWindow.modelData === freezeWindow.controller.primaryScreen
            controller: freezeWindow.controller
        }

        WindowSelector {
            // Record mode: hold Shift for per-window picking.
            visible: freezeWindow.controller.mode === "window"
                || (freezeWindow.controller.mode === "record" && freezeWindow.controller.shiftDown)
            dimBackground: freezeWindow.controller.mode !== "record"
            multiSelect: freezeWindow.controller.mode !== "record"
            anchors.fill: parent
            monitor: freezeWindow.hyprlandMonitor
            screenX: freezeWindow.screenX
            screenY: freezeWindow.screenY
            dimOpacity: 0.6
            borderRadius: 10.0
            outlineThickness: 2.0

            globalSelectedWindows: freezeWindow.controller.selectedWindows

            onWindowPicked: (win, openEditor) => {
                // A plain click captures that window only.
                freezeWindow.controller.selectedWindows = []
                freezeWindow.controller.selectedScreens = []

                if (freezeWindow.controller.mode === "record")
                    freezeWindow.controller.startRecording(win.x, win.y, win.width, win.height)
                else
                    freezeWindow.controller.captureWindows([win], openEditor)
            }
            onCaptureRequested: (openEditor) => {
                freezeWindow.controller.processScreenshot(0, 0, 0, 0, openEditor)
            }
            onWindowToggled: (windowInfo) => {
                freezeWindow.controller.toggleWindowSelection(windowInfo)
            }
        }

        // Screen mode - click anywhere on this monitor to capture it.
        // Record mode: hold Ctrl to pick a monitor (the region layer already
        // dims, so this layer only highlights on hover).
        Item {
            id: screenSelector
            visible: freezeWindow.controller.mode === "screen"
                || (freezeWindow.controller.mode === "record"
                    && freezeWindow.controller.ctrlDown
                    && !freezeWindow.controller.shiftDown)
            anchors.fill: parent

            property bool isHovered: false
            property real pressX: 0
            property real pressY: 0
            readonly property bool recordMode: freezeWindow.controller.mode === "record"

            ShaderEffect {
                anchors.fill: parent
                z: 0

                // Inset, so the outline sits fully on screen instead of on
                // its edge (only the rounded corners showed).
                readonly property real inset: 6
                property vector4d selectionRect: screenSelector.isHovered
                    ? Qt.vector4d(inset, inset, parent.width - 2 * inset, parent.height - 2 * inset)
                    : Qt.vector4d(0, 0, 0, 0)
                property real dimOpacity: (screenSelector.recordMode && !screenSelector.isHovered) ? 0 : Theme.captureWash.a
                property vector2d screenSize: Qt.vector2d(parent.width, parent.height)
                property real borderRadius: Theme.radiusLarge
                property real outlineThickness: screenSelector.isHovered ? 3.0 : 0.0
                property color outlineColor: Theme.accent

                fragmentShader: Qt.resolvedUrl("../shaders/dimming.frag.qsb")
            }

            Rectangle {
                visible: screenSelector.isHovered
                anchors.centerIn: parent
                width: monitorLabelColumn.width + 48
                height: monitorLabelColumn.height + 24
                radius: Theme.radiusLarge
                color: Theme.island
                border.color: Theme.islandBorder
                border.width: 1

                Column {
                    id: monitorLabelColumn
                    anchors.centerIn: parent
                    spacing: 4

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: freezeWindow.modelData.name
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeLarge
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: freezeWindow.modelData.width + " × " + freezeWindow.modelData.height
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fontSizeRegular
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                z: 3
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor

                onEntered: screenSelector.isHovered = true
                onExited: screenSelector.isHovered = false

                onPressed: (mouse) => {
                    screenSelector.pressX = mouse.x
                    screenSelector.pressY = mouse.y
                }

                onClicked: (mouse) => {
                    // Ignore drags ending here (region selection owns those)
                    if (Math.hypot(mouse.x - screenSelector.pressX, mouse.y - screenSelector.pressY) > 6)
                        return
                    // Record mode: Ctrl is only the picker modifier, record this monitor
                    if (screenSelector.recordMode) {
                        freezeWindow.controller.startRecording(
                            freezeWindow.screenX,
                            freezeWindow.screenY,
                            freezeWindow.modelData.width,
                            freezeWindow.modelData.height
                        )
                        return
                    }

                    if (mouse.modifiers & Qt.ControlModifier) {
                        freezeWindow.controller.toggleScreenSelection(freezeWindow.modelData.name)
                        return
                    }

                    if (freezeWindow.controller.selectedScreens.indexOf(freezeWindow.modelData.name) !== -1 && freezeWindow.controller.selectedScreens.length > 0) {
                        freezeWindow.controller.processScreenshot(0, 0, 0, 0, false)
                        return
                    }

                    freezeWindow.controller.selectedWindows = []
                    freezeWindow.controller.selectedScreens = []

                    const openEditor = (mouse.modifiers & Qt.ShiftModifier)
                    freezeWindow.controller.processScreenshot(
                        freezeWindow.screenX,
                        freezeWindow.screenY,
                        freezeWindow.modelData.width,
                        freezeWindow.modelData.height,
                        openEditor
                    )
                }
            }

            Rectangle {
                visible: freezeWindow.controller.selectedScreens.indexOf(freezeWindow.modelData.name) !== -1
                // Same inset and rounding as the hover outline.
                anchors.fill: parent
                anchors.margins: 6
                radius: Theme.radiusLarge
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                border.color: Theme.accent
                border.width: 3
                z: 5
            }
        }

        CaptureToolbar {
            id: bottomNotch
            controller: freezeWindow.controller
            frozen: freezeWindow.frozen
            primary: freezeWindow.modelData === freezeWindow.controller.primaryScreen
        }

        NotchFillet {
            z: 10
            visible: bottomNotch.visible
            x: bottomNotch.x - width
            y: bottomNotch.y + bottomNotch.height - height
            mirrored: true
            atBottom: true
            color: Theme.island
        }

        NotchFillet {
            z: 10
            visible: bottomNotch.visible
            x: bottomNotch.x + bottomNotch.width
            y: bottomNotch.y + bottomNotch.height - height
            atBottom: true
            color: Theme.island
        }
    }
}
