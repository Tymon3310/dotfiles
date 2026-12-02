import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

import "../theme"
import "../components"

// The picker on the focused screen. Clicking a choice shares it right away.
// Keys: arrows move, Enter shares, Tab switches tabs, Esc cancels.
PanelWindow {
    id: win

    required property var picker
    readonly property var req: picker.request

    readonly property var tabs: [
        { key: "screens", label: "Screens", count: req.outputs.length },
        { key: "windows", label: "Windows", count: req.windows.length },
        { key: "workspaces", label: "Workspaces", count: workspaceChoices.length },
        { key: "region", label: "Region", count: req.outputs.length > 0 ? 1 : 0 }
    ].filter(t => t.count > 0)
    property string tab: tabs.length > 0 ? tabs[0].key : ""
    property int current: 0
    readonly property var choices: tab === "screens" ? req.outputs
        : tab === "windows" ? windowChoices
        : tab === "workspaces" ? workspaceChoices : []

    // Only workspaces with windows.
    readonly property var workspaceChoices: req.workspaces.filter(w => picker.clients.some(c => c.workspace.name === w.name))

    // Most recently used first, from Hyprland's focus history.
    readonly property var windowChoices: req.windows.slice().sort((a, b) => focusRank(a) - focusRank(b))
    function focusRank(w) {
        const c = picker.clients.find(c => String(c.address).replace(/^0x/, "") === w.address)
        return c ? c.focusHistoryID : 1e6
    }

    // The screen previews are captured while this surface is still
    // see-through, so they don't show the picker itself.
    property bool shown: false
    property int screensCaptured: 0
    onScreensCapturedChanged: if (screensCaptured >= req.outputs.length) shown = true
    Timer { interval: 1500; running: !win.shown; onTriggered: win.shown = true }

    screen: {
        const name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
        return Quickshell.screens.find(s => s.name === name) || Quickshell.screens[0]
    }
    anchors { left: true; right: true; top: true; bottom: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "share-picker"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    function choose(index: int): void {
        const c = choices[index]
        if (tab === "screens")
            picker.answer(`screen:${c.name}`)
        else if (tab === "windows")
            picker.answer(`window:${c.handle}`)
        else if (tab === "workspaces")
            picker.answer(`workspace-id:${c.id}`)
    }

    function switchTab(step: int): void {
        const i = tabs.findIndex(t => t.key === tab)
        tab = tabs[(i + step + tabs.length) % tabs.length].key
        current = 0
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.scrim
        opacity: win.shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.durationMedium } }

        // Swallows clicks: a stray one shouldn't cancel the share.
        MouseArea { anchors.fill: parent }
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(1100, win.width - 120)
        // Tall enough for the fullest tab, so switching tabs doesn't resize it.
        height: {
            const most = Math.max(...win.tabs.map(t => t.key === "region" ? 0 : t.count))
            const rows = Math.ceil(most / grid.columns)
            const cardHeight = Math.round((grid.cardWidth - 16) * 9 / 16) + 68
            const content = Math.max(280, rows * cardHeight + (rows - 1) * grid.spacing)
            return Math.min(win.height - 120, 188 + content + 30 + 56)
        }
        radius: Theme.radiusLarge
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1
        opacity: win.shown ? 1 : 0
        scale: win.shown ? 1 : Theme.enterScale
        Behavior on opacity { NumberAnimation { duration: Theme.durationMedium } }
        Behavior on scale { NumberAnimation { duration: Theme.durationEnter; easing.type: Theme.easing } }

        focus: true
        Keys.onPressed: event => {
            const cols = grid.columns
            if (event.key === Qt.Key_Escape) win.picker.answer("")
            else if (event.key === Qt.Key_Tab) win.switchTab(1)
            else if (event.key === Qt.Key_Backtab) win.switchTab(-1)
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (win.tab === "region") win.picker.drawingRegion = true
                else if (win.choices.length > 0) win.choose(win.current)
            }
            else if (event.key === Qt.Key_Right) win.current = Math.min(win.choices.length - 1, win.current + 1)
            else if (event.key === Qt.Key_Left) win.current = Math.max(0, win.current - 1)
            else if (event.key === Qt.Key_Down) win.current = Math.min(win.choices.length - 1, win.current + cols)
            else if (event.key === Qt.Key_Up) win.current = Math.max(0, win.current - cols)
            else return
            event.accepted = true
        }

        Column {
            id: header
            x: 28
            y: 24
            width: parent.width - 56
            spacing: 4

            Text {
                text: "Choose what to share"
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 22
                font.weight: Font.DemiBold
            }

            Text {
                text: "The app sees only what you pick here, until you stop sharing."
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeRegular
            }
        }

        Row {
            id: tabBar
            x: 28
            anchors.top: header.bottom
            anchors.topMargin: 18
            spacing: 6

            Repeater {
                model: win.tabs

                Rectangle {
                    required property var modelData
                    readonly property bool active: win.tab === modelData.key
                    width: tabLabel.implicitWidth + 28
                    height: 32
                    radius: 16
                    color: active ? Theme.accent : (tabArea.containsMouse ? Theme.islandSurfaceHover : Theme.islandSurface)
                    border.color: active ? Theme.accent : Theme.islandBorder
                    border.width: 1
                    Behavior on color { ColorAnimation { duration: Theme.durationFast } }

                    Text {
                        id: tabLabel
                        anchors.centerIn: parent
                        text: parent.modelData.key === "region" ? parent.modelData.label
                            : `${parent.modelData.label}  ${parent.modelData.count}`
                        color: parent.active ? Theme.accentText : Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeRegular
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: tabArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { win.tab = parent.modelData.key; win.current = 0 }
                    }
                }
            }
        }

        Flickable {
            id: flick
            visible: win.tab !== "region"
            anchors.top: tabBar.bottom
            anchors.topMargin: 18
            anchors.bottom: footer.top
            anchors.bottomMargin: 12
            x: 28
            width: parent.width - 56
            contentHeight: grid.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Grid {
                id: grid
                readonly property real cardWidth: (flick.width - (columns - 1) * spacing) / columns
                columns: Math.max(1, Math.floor((flick.width + spacing) / (300 + spacing)))
                spacing: 14

                // Screens: captured once, before the picker shows, and kept.
                Repeater {
                    model: win.req.outputs

                    ChoiceCard {
                        id: screenCard
                        required property var modelData
                        required property int index
                        readonly property var shellScreen: Quickshell.screens.find(s => s.name === modelData.name) || null
                        visible: win.tab === "screens"
                        width: grid.cardWidth
                        title: modelData.name
                        subtitle: `${modelData.width} × ${modelData.height}`
                        glyph: "󰍹"
                        selected: win.current === index
                        onHovered: win.current = index
                        onActivated: win.choose(index)

                        ScreencopyView {
                            id: screenView
                            readonly property real fit: hasContent ? Math.min(parent.width / sourceSize.width, parent.height / sourceSize.height) : 1
                            anchors.centerIn: parent
                            width: hasContent ? sourceSize.width * fit : parent.width
                            height: hasContent ? sourceSize.height * fit : parent.height
                            captureSource: screenCard.shellScreen
                            live: false
                            onHasContentChanged: if (hasContent) win.screensCaptured++
                        }
                    }
                }

                Repeater {
                    model: win.tab === "windows" ? win.windowChoices : []

                    ChoiceCard {
                        id: windowCard
                        required property var modelData
                        required property int index
                        readonly property var toplevel: win.picker.toplevelFor(modelData.address)
                        width: grid.cardWidth
                        title: modelData.title || modelData.cls
                        subtitle: modelData.cls
                        icon: win.picker.iconFor(modelData.cls)
                        selected: win.current === index
                        onHovered: win.current = index
                        onActivated: win.choose(index)

                        ScreencopyView {
                            readonly property real fit: hasContent ? Math.min(parent.width / sourceSize.width, parent.height / sourceSize.height) : 1
                            anchors.centerIn: parent
                            width: hasContent ? sourceSize.width * fit : parent.width
                            height: hasContent ? sourceSize.height * fit : parent.height
                            captureSource: windowCard.toplevel
                            live: windowCard.selected
                            layer.enabled: true
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: !windowCard.toplevel
                            text: "No preview"
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSizeSmall
                        }
                    }
                }

                Repeater {
                    model: win.tab === "workspaces" ? win.workspaceChoices : []

                    ChoiceCard {
                        id: wsCard
                        required property var modelData
                        required property int index
                        readonly property var hyprWs: win.picker.hyprWorkspaces.find(w => w.name === modelData.name) || null
                        readonly property var wsClients: win.picker.clients.filter(c => c.workspace.name === modelData.name && c.mapped !== false)
                        width: grid.cardWidth
                        title: /^-?\d+$/.test(modelData.name) ? `Workspace ${modelData.name}` : modelData.name
                        subtitle: {
                            const n = wsClients.length
                            const where = modelData.outputs.length > 0 ? modelData.outputs.join(", ") : (hyprWs ? hyprWs.monitor : "")
                            return `${n === 0 ? "No windows" : n === 1 ? "1 window" : n + " windows"}${where ? " · " + where : ""}`
                        }
                        glyph: "󱇙"
                        selected: win.current === index
                        onHovered: win.current = index
                        onActivated: win.choose(index)

                        WorkspacePreview {
                            anchors.fill: parent
                            monitor: wsCard.hyprWs ? win.picker.monitors.find(m => m.name === wsCard.hyprWs.monitor) || null : null
                            clients: wsCard.wsClients
                            live: wsCard.selected
                        }
                    }
                }
            }
        }

        // Region: drawn on the screens, which the picker steps aside for.
        Column {
            visible: win.tab === "region"
            anchors.centerIn: flick
            spacing: 14

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "󰩭"
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 64
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Share part of a screen"
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeLarge
                font.weight: Font.DemiBold
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "The picker hides while you drag out the area."
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeRegular
            }

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: drawLabel.implicitWidth + 40
                height: 38
                radius: 19
                color: drawArea.containsMouse ? Theme.accentHover : Theme.accent

                Text {
                    id: drawLabel
                    anchors.centerIn: parent
                    text: "Draw region"
                    color: Theme.accentText
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSizeRegular
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: drawArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.picker.drawingRegion = true
                }
            }
        }

        Item {
            id: footer
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 20
            x: 28
            width: parent.width - 56
            height: 36

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10

                Rectangle {
                    id: toggle
                    anchors.verticalCenter: parent.verticalCenter
                    width: 38
                    height: 22
                    radius: 11
                    color: win.picker.allowToken ? Theme.accent : Theme.islandSurfaceHover
                    border.color: win.picker.allowToken ? Theme.accent : Theme.islandBorder
                    border.width: 1
                    Behavior on color { ColorAnimation { duration: Theme.durationFast } }

                    Rectangle {
                        width: 16
                        height: 16
                        radius: 8
                        y: 3
                        x: win.picker.allowToken ? parent.width - width - 3 : 3
                        color: "#ffffff"
                        Behavior on x { NumberAnimation { duration: Theme.durationFast; easing.type: Theme.easing } }
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        text: "Remember this choice"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeRegular
                    }

                    Text {
                        text: "The app may share it again later without asking"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }
            }

            MouseArea {
                x: 0
                width: 300
                height: parent.height
                cursorShape: Qt.PointingHandCursor
                onClicked: win.picker.allowToken = !win.picker.allowToken
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 14

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Enter share · Tab switch · Esc cancel"
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSizeSmall
                }

                Rectangle {
                    width: cancelLabel.implicitWidth + 32
                    height: 34
                    radius: 17
                    color: cancelArea.containsMouse ? Theme.islandSurfaceHover : Theme.islandSurface
                    border.color: Theme.islandBorder
                    border.width: 1

                    Text {
                        id: cancelLabel
                        anchors.centerIn: parent
                        text: "Cancel"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeRegular
                    }

                    MouseArea {
                        id: cancelArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.picker.answer("")
                    }
                }
            }
        }
    }
}
