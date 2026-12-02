import QtQuick
import Quickshell.Hyprland
import Quickshell.Wayland

import "../services"

// A workspace rebuilt from its windows' own buffers, each at its place on the
// monitor over the wallpaper, so it works for workspaces not on screen.
// `monitor` and `clients` are `hyprctl monitors -j` / `clients -j` entries.
Item {
    id: root

    property var monitor: null
    property var clients: []
    property bool live: false

    readonly property bool rotated: monitor ? monitor.transform % 2 === 1 : false
    readonly property real monitorWidth: monitor ? (rotated ? monitor.height : monitor.width) / monitor.scale : 1920
    readonly property real monitorHeight: monitor ? (rotated ? monitor.width : monitor.height) / monitor.scale : 1080
    readonly property real k: Math.min(width / monitorWidth, height / monitorHeight)

    Rectangle {
        id: frame
        anchors.centerIn: parent
        width: Math.round(root.monitorWidth * root.k)
        height: Math.round(root.monitorHeight * root.k)
        color: "#101010"
        clip: true

        Image {
            anchors.fill: parent
            source: root.monitor ? WallpaperService.pathFor(root.monitor.name) : ""
            fillMode: Image.PreserveAspectCrop
            sourceSize.width: 640
            asynchronous: true
            cache: true
        }

        Repeater {
            // Floating windows above tiled ones.
            model: root.clients.slice().sort((a, b) => (a.floating ? 1 : 0) - (b.floating ? 1 : 0))

            ScreencopyView {
                required property var modelData
                readonly property var toplevel: {
                    const addr = String(modelData.address).replace(/^0x/, "")
                    const t = Hyprland.toplevels.values.find(t => t.address === addr)
                    return t ? t.wayland : null
                }
                x: root.monitor ? (modelData.at[0] - root.monitor.x) * root.k : 0
                y: root.monitor ? (modelData.at[1] - root.monitor.y) * root.k : 0
                width: modelData.size[0] * root.k
                height: modelData.size[1] * root.k
                captureSource: root.monitor ? toplevel : null
                live: root.live
                // Drawn directly, a translucent buffer replaces the pixels
                // under it instead of blending.
                layer.enabled: true
            }
        }
    }
}
