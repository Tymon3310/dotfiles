import QtQuick
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

// Window mode, Tab: every window on every workspace, each previewed from
// its own buffer. Click captures it, Shift+click opens it in the editor,
// Ctrl+click picks several (Enter captures them). Apps that stop drawing
// while hidden show their last frame.
Item {
    id: root

    required property var controller
    property var windows: []

    anchors.fill: parent
    z: 30

    function infoOf(c) {
        return {
            address: c.address, x: c.at[0], y: c.at[1], width: c.size[0], height: c.size[1],
            title: c.title || "", class: c.class || "", workspace: c.workspace.id
        }
    }

    onVisibleChanged: if (visible) query.running = true

    Process {
        id: query
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const clients = JSON.parse(this.text).filter(c => c.mapped !== false && c.size && c.size[0] > 0)
                    // Special workspaces (negative ids) last.
                    const key = c => c.workspace.id < 0 ? 1e6 - c.workspace.id : c.workspace.id
                    clients.sort((a, b) => key(a) - key(b) || a.focusHistoryID - b.focusHistoryID)
                    root.windows = clients
                } catch (e) {
                    console.warn("WindowGrid: failed to parse clients:", e)
                }
            }
        }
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
        text: "All windows · click to capture · Ctrl+click to pick several · Shift+click to edit · Tab or Esc to go back"
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSizeSmall
    }

    Flickable {
        id: flick
        readonly property int columns: Math.max(1, Math.floor((root.width - 120) / 340))
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: heading.bottom
        anchors.topMargin: 24
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 130
        width: columns * 340
        contentHeight: grid.height
        clip: true

        Grid {
            id: grid
            columns: flick.columns
            spacing: 20

            Repeater {
                model: root.windows

                Rectangle {
                    id: card
                    required property var modelData
                    readonly property bool picked: root.controller.selectedWindows.some(w => w.address === modelData.address)
                    readonly property var toplevel: {
                        const addr = String(modelData.address).replace(/^0x/, "")
                        const t = Hyprland.toplevels.values.find(t => t.address === addr)
                        return t ? t.wayland : null
                    }
                    width: 320
                    height: 236
                    radius: Theme.radiusMedium
                    color: area.containsMouse || picked ? Theme.islandSurfaceHover : Theme.island
                    border.color: area.containsMouse || picked ? Theme.accent : Theme.islandBorder
                    border.width: area.containsMouse || picked ? 2 : 1

                    // Opaque backing: translucent windows would show the screen.
                    Rectangle {
                        id: frame
                        x: 10
                        y: 10
                        width: 300
                        height: 180
                        radius: Theme.radiusSmall
                        color: "#101010"
                        clip: true

                        ScreencopyView {
                            id: thumb
                            readonly property real fit: hasContent ? Math.min(frame.width / sourceSize.width, frame.height / sourceSize.height) : 1
                            anchors.centerIn: parent
                            width: hasContent ? sourceSize.width * fit : frame.width
                            height: hasContent ? sourceSize.height * fit : frame.height
                            captureSource: root.visible ? card.toplevel : null
                            live: false
                            // Drawn directly, a translucent buffer replaces the
                            // pixels under it and the desktop shows through.
                            layer.enabled: true
                        }
                    }

                    Text {
                        visible: !thumb.hasContent
                        anchors.centerIn: frame
                        text: card.toplevel ? "…" : "No preview"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    Column {
                        x: 12
                        y: 196
                        width: parent.width - 24
                        spacing: 1

                        Text {
                            width: parent.width
                            text: card.modelData.title || card.modelData.class
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Font.DemiBold
                        }

                        Text {
                            width: parent.width
                            text: `${card.modelData.class} · workspace ${card.modelData.workspace.name}`
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSizeLabel
                        }
                    }

                    Rectangle {
                        visible: card.picked
                        x: parent.width - width - 18
                        y: 18
                        width: 26
                        height: 26
                        radius: 13
                        color: Theme.accent
                        border.color: Theme.island
                        border.width: 2

                        Text {
                            anchors.centerIn: parent
                            text: "󰄬"
                            color: Theme.accentText
                            font.family: Theme.fontMono
                            font.pixelSize: 15
                        }
                    }

                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            const ctrl = root.controller
                            if (mouse.modifiers & Qt.ControlModifier) {
                                ctrl.toggleWindowSelection(root.infoOf(card.modelData))
                                return
                            }
                            const edit = (mouse.modifiers & Qt.ShiftModifier) !== 0
                            // A plain click on a picked window captures the picks.
                            const wins = card.picked ? ctrl.selectedWindows : [root.infoOf(card.modelData)]
                            ctrl.gridOpen = false
                            ctrl.selectedWindows = []
                            ctrl.captureWindows(wins, edit)
                        }
                    }
                }
            }
        }
    }

    // The picks so far.
    Rectangle {
        visible: root.controller.selectedWindows.length > 0
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 120
        width: pickRow.implicitWidth + 32
        height: 40
        radius: 20
        color: Theme.island
        border.color: Theme.islandBorder
        border.width: 1

        Row {
            id: pickRow
            anchors.centerIn: parent
            spacing: 12

            Text {
                text: root.controller.selectedWindows.length === 1 ? "1 window picked" : `${root.controller.selectedWindows.length} windows picked`
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.DemiBold
            }

            Text {
                text: "Enter to capture · Shift+Enter to edit"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
            }
        }
    }
}
