import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland

import "../theme"

// The screen-share picker for xdg-desktop-portal-hyprland. xdph runs
// scripts/share-picker.sh as its custom_picker_binary; that script hands the
// request over IPC and waits for the reply file this writes:
// "[SELECTION]{r}/{choice}" to share, empty to cancel.
Scope {
    id: root

    // { id, reply, allowToken, windows, outputs, workspaces }
    property var request: null
    property bool allowToken: false
    property bool drawingRegion: false
    property var clients: []
    property var monitors: []
    property var hyprWorkspaces: []

    IpcHandler {
        target: "sharepicker"

        function open(id: string, reply: string, allowToken: string, windows: string, outputs: string, workspaces: string): void {
            if (root.request)
                root.answer("")
            root.allowToken = allowToken === "1"
            root.drawingRegion = false
            root.request = {
                id: id,
                reply: reply,
                windows: root.parseWindows(windows),
                outputs: root.parseOutputs(outputs),
                workspaces: root.parseWorkspaces(workspaces)
            }
            clientsQuery.running = true
            monitorsQuery.running = true
            workspacesQuery.running = true
        }

        // Polled by the script, so a reload or crash cancels instead of hanging xdph.
        function alive(id: string): bool {
            return root.request !== null && root.request.id === id
        }
    }

    function answer(choice: string): void {
        if (!root.request)
            return
        const text = choice ? `[SELECTION]${root.allowToken ? "r" : ""}/${choice}` : ""
        Quickshell.execDetached(["sh", "-c", 'printf "%s\\n" "$1" > "$2.tmp" && mv -f "$2.tmp" "$2"', "sh", text, root.request.reply])
        root.request = null
        root.drawingRegion = false
    }

    // xdph counts lengths in UTF-8 bytes; JS strings are UTF-16.
    function takeBytes(s, i, bytes) {
        let n = 0
        let j = i
        while (j < s.length && n < bytes) {
            const cp = s.codePointAt(j)
            n += cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4
            j += cp > 0xffff ? 2 : 1
        }
        return [s.slice(i, j), j]
    }

    // "{handleLo}[HC>]{class}[HT>]{title}[HE>]{hyprland address, decimal}[HA>]"...
    function parseWindows(s) {
        return s.split("[HA>]").filter(e => e.includes("[HC>]")).map(e => {
            const [handle, a] = [e.slice(0, e.indexOf("[HC>]")), e.slice(e.indexOf("[HC>]") + 5)]
            const cls = a.slice(0, a.indexOf("[HT>]"))
            const b = a.slice(a.indexOf("[HT>]") + 5)
            const title = b.slice(0, b.indexOf("[HE>]"))
            const addr = Number(b.slice(b.indexOf("[HE>]") + 5))
            return { handle: handle, cls: cls, title: title, address: addr ? addr.toString(16) : "" }
        })
    }

    // "{len}:{name}:{x}:{y}:{w}:{h};"...
    function parseOutputs(s) {
        const out = []
        let i = 0
        while (i < s.length) {
            const colon = s.indexOf(":", i)
            if (colon < 0)
                break
            const [name, j] = root.takeBytes(s, colon + 1, parseInt(s.slice(i, colon)))
            const end = s.indexOf(";", j)
            if (end < 0)
                break
            const [x, y, w, h] = s.slice(j + 1, end).split(":").map(Number)
            out.push({ name: name, x: x, y: y, width: w, height: h })
            i = end + 1
        }
        return out
    }

    // "{id}[HN>]{len}:{name}[HM>]{n}:{len}:{output}...[HE>]"...
    function parseWorkspaces(s) {
        const out = []
        let i = 0
        while (i < s.length) {
            const hn = s.indexOf("[HN>]", i)
            if (hn < 0)
                break
            const id = s.slice(i, hn)
            const colon = s.indexOf(":", hn + 5)
            const [name, j] = root.takeBytes(s, colon + 1, parseInt(s.slice(hn + 5, colon)))
            if (s.slice(j, j + 5) !== "[HM>]")
                break
            let k = s.indexOf(":", j + 5)
            const count = parseInt(s.slice(j + 5, k))
            const outputs = []
            k += 1
            for (let n = 0; n < count; n++) {
                const c = s.indexOf(":", k)
                const [o, next] = root.takeBytes(s, c + 1, parseInt(s.slice(k, c)))
                outputs.push(o)
                k = next
            }
            if (s.slice(k, k + 5) !== "[HE>]")
                break
            out.push({ id: id, name: name, outputs: outputs })
            i = k + 5
        }
        return out
    }

    function toplevelFor(address) {
        if (!address)
            return null
        const t = Hyprland.toplevels.values.find(t => t.address === address)
        return t ? t.wayland : null
    }

    function iconFor(cls) {
        const entry = DesktopEntries.heuristicLookup(cls)
        return Quickshell.iconPath(entry && entry.icon ? entry.icon : cls.toLowerCase(), true)
    }

    function monitorOf(workspaceName) {
        const ws = root.hyprWorkspaces.find(w => w.name === workspaceName)
        return ws ? root.monitors.find(m => m.name === ws.monitor) : null
    }

    component JsonQuery: Process {
        id: query
        property var handler
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    query.handler(JSON.parse(this.text))
                } catch (e) {
                    console.warn("SharePicker:", e)
                }
            }
        }
    }

    JsonQuery {
        id: clientsQuery
        command: ["hyprctl", "clients", "-j"]
        handler: v => root.clients = v
    }
    JsonQuery {
        id: monitorsQuery
        command: ["hyprctl", "monitors", "-j"]
        handler: v => root.monitors = v
    }
    JsonQuery {
        id: workspacesQuery
        command: ["hyprctl", "workspaces", "-j"]
        handler: v => root.hyprWorkspaces = v
    }

    LazyLoader {
        active: root.request !== null && !root.drawingRegion
        PickerWindow { picker: root }
    }

    // Drawing a region: every screen takes the drag; the region stays on the
    // screen it started on, since xdph shares one output.
    Variants {
        model: root.drawingRegion ? Quickshell.screens : []

        RegionDraw {
            required property var modelData
            screen: modelData
            picker: root
        }
    }
}
