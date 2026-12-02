import QtQuick
import Quickshell.Hyprland
import Quickshell.Wayland

// Grabs the controller's window jobs from the compositor, each to its file.
// Invisible: a ScreencopyView still receives the frame and can be grabbed
// at opacity 0.
Item {
    id: root
    required property var controller
    opacity: 0

    Repeater {
        model: root.visible ? root.controller.windowJobs : []

        ScreencopyView {
            id: view
            required property var modelData
            readonly property var toplevel: {
                const t = Hyprland.toplevels.values.find(t => t.address === modelData.address)
                return t ? t.wayland : null
            }
            captureSource: toplevel
            live: false
            width: Math.max(1, sourceSize.width / Screen.devicePixelRatio)
            height: Math.max(1, sourceSize.height / Screen.devicePixelRatio)

            Component.onCompleted: if (!toplevel) root.controller.windowCaptured(modelData, false)

            onHasContentChanged: {
                if (!hasContent)
                    return
                // Grab once laid out at the buffer's size, so the file
                // holds the window's own pixels.
                Qt.callLater(() => {
                    const job = view.modelData
                    const size = Qt.size(view.sourceSize.width / Screen.devicePixelRatio, view.sourceSize.height / Screen.devicePixelRatio)
                    if (!view.grabToImage(r => root.controller.windowCaptured(job, r.saveToFile(job.path)), size))
                        root.controller.windowCaptured(job, false)
                })
            }
        }
    }
}
