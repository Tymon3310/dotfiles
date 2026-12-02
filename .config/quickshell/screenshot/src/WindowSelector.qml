import QtQuick
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

Item {
    id: root

    property var monitor: Hyprland.focusedMonitor
    property var windows: []
    property int _activeWsId: -1

    property real screenX: 0
    property real screenY: 0

    property var globalSelectedWindows: []

    signal regionSelected(real x, real y, real width, real height, bool openEditor)
    signal windowPicked(var windowInfo, bool openEditor)
    signal windowToggled(var windowInfo)  // Emit when ctrl+click to toggle
    signal captureRequested(bool openEditor)  // Emit when clicking on selected window

    property real dimOpacity: Theme.captureWash.a
    property real borderRadius: Theme.radiusMedium
    property real outlineThickness: 2.0
    property url fragmentShader: Qt.resolvedUrl("../shaders/dimming.frag.qsb")
    // Record mode hides the wash (the region layer already dims).
    property bool dimBackground: true
    // Ctrl+click multi-select (off in record mode: single window only).
    property bool multiSelect: true

    property real selectionX: 0
    property real selectionY: 0
    property real selectionWidth: 0
    property real selectionHeight: 0
    property bool hasSelection: false
    property string windowTitle: ""
    property string windowClass: ""
    property var hoveredWindow: null  // In GLOBAL coords




    // The screen is frozen, so windows can't move while picking: one query
    // per open is enough (it polled every 200 ms on each screen before).
    property bool _queried: false
    function refreshWindows() {
        if (root.visible && !root._queried && !_wsQuery.running) {
            root._queried = true
            _wsQuery.running = true
        }
    }

    // Every monitor's shown workspace (and special workspace), not just the
    // focused one: each screen offers its own windows.
    property var _visibleWsIds: []
    Process {
        id: _wsQuery
        running: false
        command: ["hyprctl", "monitors", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const ids = []
                    for (const m of JSON.parse(this.text)) {
                        if (m.activeWorkspace) ids.push(m.activeWorkspace.id)
                        if (m.specialWorkspace && m.specialWorkspace.id) ids.push(m.specialWorkspace.id)
                    }
                    root._visibleWsIds = ids
                    _clientsQuery.running = true
                } catch (e) {
                    console.warn("WindowSelector: failed to parse active workspace:", e)
                }
            }
        }
    }

    Process {
        id: _clientsQuery
        running: false
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const clients = JSON.parse(this.text)
                        .filter(c => c.workspace && root._visibleWsIds.indexOf(c.workspace.id) !== -1 && c.mapped !== false && !c.hidden)
                    // hyprctl lists windows in creation order. Approximate the
                    // stacking, topmost first: special workspace, fullscreen,
                    // floating/pinned, then most recently focused.
                    const layer = c => (c.workspace.id < 0 ? 8 : 0) + (c.fullscreen > 0 ? 4 : 0) + (c.floating || c.pinned ? 2 : 0)
                    clients.sort((a, b) => layer(b) - layer(a) || a.focusHistoryID - b.focusHistoryID)
                    root.windows = clients.map(c => ({ lastIpcObject: c }))
                } catch (e) {
                    console.warn("WindowSelector: failed to parse clients:", e)
                }
            }
        }
    }

    onVisibleChanged: if (visible) refreshWindows()

    Component.onCompleted: refreshWindows()

    function isWindowSelectedGlobal(windowInfo) {
        if (!windowInfo) return false
        for (var i = 0; i < globalSelectedWindows.length; i++) {
            if (windowInfo.address && globalSelectedWindows[i].address === windowInfo.address) {
                return true
            }
            // Fallback for older objects without address
            if (globalSelectedWindows[i].x === windowInfo.x && 
                globalSelectedWindows[i].y === windowInfo.y &&
                globalSelectedWindows[i].width === windowInfo.width &&
                globalSelectedWindows[i].height === windowInfo.height) {
                return true
            }
        }
        return false
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.captureWash
        visible: root.dimBackground
        z: 0
    }

    Rectangle {
        visible: root.hasSelection && !isWindowSelectedGlobal(root.hoveredWindow)
        x: root.selectionX
        y: root.selectionY
        width: root.selectionWidth
        height: root.selectionHeight
        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
        border.color: Theme.accent
        border.width: 2
        radius: root.borderRadius
        z: 1
    }

    Repeater {
        model: root.globalSelectedWindows

        Rectangle {
            property real localX: modelData.x - root.screenX
            property real localY: modelData.y - root.screenY
            
            visible: localX >= -modelData.width && localX < root.width &&
                     localY >= -modelData.height && localY < root.height

            x: localX
            y: localY
            width: modelData.width
            height: modelData.height
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
            border.color: Theme.accent
            border.width: 3
            radius: root.borderRadius
            z: 2

            Rectangle {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 8
                width: 24
                height: 24
                radius: 12
                color: Theme.accent

                Text {
                    anchors.centerIn: parent
                    text: "✓"
                    color: Theme.accentText
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    font.weight: Font.Bold
                }
            }
        }
    }

    Rectangle {
        visible: root.hasSelection && root.windowTitle
        x: root.selectionX + (root.selectionWidth - width) / 2
        y: root.selectionY + (root.selectionHeight - height) / 2
        width: windowLabelColumn.width + 32
        height: windowLabelColumn.height + 20
        radius: Theme.radiusMedium
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1
        z: 3

        Column {
            id: windowLabelColumn
            anchors.centerIn: parent
            spacing: 4

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.windowTitle
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Font.DemiBold
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideMiddle
                width: Math.min(implicitWidth, root.selectionWidth - 48)
            }

            Text {
                visible: root.windowClass && root.windowClass !== root.windowTitle
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.windowClass
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: Text.AlignHCenter
            }

            Text {
                visible: root.stack.length > 1
                anchors.horizontalCenter: parent.horizontalCenter
                text: `${root.stackIndex + 1} / ${root.stack.length} · scroll for windows below`
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeLabel
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Math.round(root.selectionWidth) + " × " + Math.round(root.selectionHeight)
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: Theme.fontSizeLabel
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }

    Rectangle {
        visible: root.globalSelectedWindows.length > 1
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottomMargin: 120
        width: selectionRow.implicitWidth + 32
        height: 34
        radius: height / 2
        color: Theme.island
        border.color: Theme.accent
        border.width: 1
        z: 4

        Row {
            id: selectionRow
            anchors.centerIn: parent
            spacing: 6

            Text {
                text: root.globalSelectedWindows.length + " windows selected"
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.DemiBold
            }

            Text {
                text: "•"
                color: Theme.islandBorder
                font.pixelSize: Theme.fontSizeSmall
            }

            Text {
                text: "Click to capture"
                color: Theme.accent
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.DemiBold
            }
        }
    }

    function infoOf(c) {
        return {
            address: c.address,
            x: c.at[0],
            y: c.at[1],
            width: c.size[0],
            height: c.size[1],
            title: c.title || "",
            class: c.class || ""
        }
    }

    // Windows under the pointer, topmost first. The wheel walks down the
    // stack, so a covered window can be picked: its capture comes from the
    // compositor, not from the frozen screen.
    property var stack: []
    property int stackIndex: 0
    function windowsAt(lx, ly) {
        const gx = lx + root.screenX
        const gy = ly + root.screenY
        const hits = []
        for (const w of root.windows) {
            const c = w.lastIpcObject
            if (c && c.at && c.size && gx >= c.at[0] && gx < c.at[0] + c.size[0] && gy >= c.at[1] && gy < c.at[1] + c.size[1])
                hits.push(root.infoOf(c))
        }
        return hits
    }
    function setHover(info) {
        root.hoveredWindow = info
        root.hasSelection = info !== null
        root.windowTitle = info ? info.title : ""
        root.windowClass = info ? info.class : ""
        if (info) {
            root.selectionX = info.x - root.screenX
            root.selectionY = info.y - root.screenY
            root.selectionWidth = info.width
            root.selectionHeight = info.height
        }
    }
    property point lastPointer: Qt.point(-1, -1)
    // The list arrives after the overlay: pick up a pointer already inside.
    onWindowsChanged: if (lastPointer.x >= 0) updateHover(lastPointer.x, lastPointer.y)
    function updateHover(lx, ly) {
        root.lastPointer = Qt.point(lx, ly)
        const hits = root.windowsAt(lx, ly)
        const same = hits.length === root.stack.length && hits.every((h, i) => h.address === root.stack[i].address)
        if (!same) {
            root.stack = hits
            root.stackIndex = 0
        }
        root.setHover(hits.length ? hits[Math.min(root.stackIndex, hits.length - 1)] : null)
    }

    // What the capture will hold: the window on its own, as the compositor
    // has it (covered parts included, no border or shadow).
    readonly property var hoveredToplevel: {
        if (!root.hoveredWindow)
            return null
        const addr = root.hoveredWindow.address.replace(/^0x/, "")
        const t = Hyprland.toplevels.values.find(t => t.address === addr)
        return t ? t.wayland : null
    }
    ScreencopyView {
        id: hoverPreview
        visible: root.hasSelection && root.stackIndex > 0 && hasContent
        x: root.selectionX
        y: root.selectionY
        width: root.selectionWidth
        height: root.selectionHeight
        captureSource: root.stackIndex > 0 ? root.hoveredToplevel : null
        live: false
        // See WindowGrid: blend translucent windows over the frozen screen.
        layer.enabled: true
        z: 0.5
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        z: 5
        hoverEnabled: true

        onPositionChanged: (mouse) => root.updateHover(mouse.x, mouse.y)

        onExited: {
            root.lastPointer = Qt.point(-1, -1)
            root.stack = []
            root.setHover(null)
        }

        onWheel: (wheel) => {
            if (root.stack.length < 2)
                return
            const step = wheel.angleDelta.y < 0 ? 1 : -1
            root.stackIndex = (root.stackIndex + step + root.stack.length) % root.stack.length
            root.setHover(root.stack[root.stackIndex])
        }

        onClicked: (mouse) => {
            const ctrlHeld = root.multiSelect && (mouse.modifiers & Qt.ControlModifier)
            const shiftHeld = (mouse.modifiers & Qt.ShiftModifier)

            if (root.stack.length === 0)
                root.updateHover(mouse.x, mouse.y)
            const windowInfo = root.hoveredWindow
            if (!windowInfo)
                return

            if (ctrlHeld) {
                root.windowToggled(windowInfo)
            } else {
                if (root.multiSelect && globalSelectedWindows.length > 0) {
                    if (isWindowSelectedGlobal(windowInfo)) {
                        root.captureRequested(shiftHeld)
                    } else {
                        root.windowPicked(windowInfo, shiftHeld)
                    }
                } else {
                    root.windowPicked(windowInfo, shiftHeld)
                }
            }
        }
    }
}
