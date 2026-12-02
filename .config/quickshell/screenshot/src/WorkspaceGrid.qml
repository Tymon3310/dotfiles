import QtQuick
import Quickshell.Io

import "../../components"
import "../../services"

// Screen mode, Tab: every workspace with windows, shown or not. Click captures it,
// Shift+click opens it in the editor. A hidden one is rebuilt from the
// wallpaper and its windows, without the bar and other layers.
Item {
    id: root

    required property var controller
    property var workspaces: []
    property var monitors: []
    property var clients: []

    anchors.fill: parent
    z: 30

    onVisibleChanged: if (visible) {
        workspacesQuery.running = true
        monitorsQuery.running = true
        clientsQuery.running = true
    }

    component JsonQuery: Process {
        id: query
        property var handler
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    query.handler(JSON.parse(this.text))
                } catch (e) {
                    console.warn("WorkspaceGrid:", e)
                }
            }
        }
    }

    JsonQuery {
        id: workspacesQuery
        command: ["hyprctl", "workspaces", "-j"]
        // Special workspaces (negative ids) last.
        handler: v => root.workspaces = v.sort((a, b) => (a.id < 0 ? 1e6 - a.id : a.id) - (b.id < 0 ? 1e6 - b.id : b.id))
    }
    JsonQuery {
        id: monitorsQuery
        command: ["hyprctl", "monitors", "-j"]
        handler: v => root.monitors = v
    }
    JsonQuery {
        id: clientsQuery
        command: ["hyprctl", "clients", "-j"]
        handler: v => root.clients = v.filter(c => c.mapped !== false && c.size && c.size[0] > 0)
    }

    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.72)

        MouseArea {
            anchors.fill: parent
            onClicked: root.controller.gridOpen = false
            onWheel: wheel => flick.flick(0, wheel.angleDelta.y * 8)
        }
    }

    Text {
        id: heading
        anchors.horizontalCenter: parent.horizontalCenter
        y: 60
        text: "All workspaces · click to capture · Shift+click to edit · Tab or Esc to go back"
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSizeSmall
    }

    Flickable {
        id: flick
        readonly property int columns: Math.max(1, Math.floor((root.width - 120) / 380))
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: heading.bottom
        anchors.topMargin: 24
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 110
        width: columns * 380
        contentHeight: grid.height
        clip: true

        Grid {
            id: grid
            columns: flick.columns
            spacing: 20

            Repeater {
                model: root.workspaces.filter(w => w.windows > 0)

                Rectangle {
                    id: card
                    required property var modelData
                    readonly property var monitor: root.monitors.find(m => m.name === modelData.monitor) || null
                    readonly property bool shown: monitor !== null && (monitor.activeWorkspace.id === modelData.id
                        || (monitor.specialWorkspace && monitor.specialWorkspace.id === modelData.id))
                    readonly property var windows: root.clients.filter(c => c.workspace.id === modelData.id)
                    width: 360
                    height: 250
                    radius: Theme.radiusMedium
                    color: area.containsMouse ? Theme.islandSurfaceHover : Theme.island
                    border.color: area.containsMouse ? Theme.accent : Theme.islandBorder
                    border.width: area.containsMouse ? 2 : 1

                    WorkspacePreview {
                        x: 10
                        y: 10
                        width: 340
                        height: 192
                        monitor: card.monitor
                        clients: card.windows
                        live: area.containsMouse
                    }

                    Column {
                        x: 12
                        y: 208
                        width: parent.width - 24
                        spacing: 1

                        Text {
                            width: parent.width
                            text: card.modelData.id < 0 ? card.modelData.name.replace(/^special:/, "Special: ")
                                : /^\d+$/.test(card.modelData.name) ? `Workspace ${card.modelData.name}` : card.modelData.name
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Font.DemiBold
                        }

                        Text {
                            width: parent.width
                            text: {
                                const n = card.windows.length
                                const count = n === 0 ? "No windows" : n === 1 ? "1 window" : `${n} windows`
                                return `${count} · ${card.modelData.monitor}${card.shown ? " · on screen" : ""}`
                            }
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSizeLabel
                        }
                    }

                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            if (!card.monitor)
                                return
                            root.controller.captureWorkspace(card.monitor, card.windows,
                                WallpaperService.pathFor(card.monitor.name), card.shown,
                                (mouse.modifiers & Qt.ShiftModifier) !== 0)
                        }
                    }
                }
            }
        }
    }
}
