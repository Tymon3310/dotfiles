pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The wallpaper per monitor, read from hyprpaper.conf, for previews that
// rebuild a screen from its windows.
Singleton {
    id: root

    // { "<monitor>": path }, "" holding the one for every other monitor.
    property var paths: ({})

    function pathFor(monitor: string): string {
        return root.paths[monitor] || root.paths[""] || ""
    }

    FileView {
        path: Quickshell.env("HOME") + "/.config/hypr/hyprpaper.conf"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const home = Quickshell.env("HOME")
            const found = {}
            const blocks = /wallpaper\s*\{([^}]*)\}/g
            let block
            while ((block = blocks.exec(text())) !== null) {
                const monitor = (block[1].match(/^[ \t]*monitor[ \t]*=[ \t]*(.*?)[ \t]*$/m) || [])[1] || ""
                const file = (block[1].match(/^[ \t]*path[ \t]*=[ \t]*(.*?)[ \t]*$/m) || [])[1]
                if (file)
                    found[monitor] = file.replace(/^~(?=\/)/, home)
            }
            root.paths = found
        }
    }
}
