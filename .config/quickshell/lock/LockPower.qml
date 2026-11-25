import QtQuick

import "../theme"
import "../services"

// Shift-clicking restart boots to UEFI setup, Alt-clicking to macOS.
Row {
    id: root

    property string armed: ""
    property string armedReboot: ""
    spacing: 8

    readonly property Timer disarm: Timer {
        interval: 3000
        onTriggered: {
            root.armed = ""
            root.armedReboot = ""
        }
    }

    component Chip: Rectangle {
        id: chip

        property string action: ""
        property string glyph: ""
        property string caption: ""

        readonly property bool isArmed: root.armed === chip.action
        // Restart relabels live with Shift (UEFI) / Alt (macOS), even before arming.
        readonly property string rebootText: chip.action === "reboot"
            ? SessionService.rebootLabel(root.armedReboot || SessionService.heldRebootVariant, "UEFI") : ""
        readonly property bool showName: chip.isArmed || (chip.rebootText !== "" && area.containsMouse)

        width: chip.showName ? name.implicitWidth + Theme.capsuleHeight + 14
                            : Theme.capsuleHeight
        height: Theme.capsuleHeight
        radius: height / 2

        color: {
            if (chip.isArmed)
                return Theme.red
            return area.containsMouse ? Theme.islandSurfaceHover : Theme.island
        }
        border.width: 1
        border.color: chip.isArmed ? Theme.red : Theme.islandBorder

        Behavior on width { NumberAnimation { duration: Theme.durationFast; easing.type: Theme.easing } }
        Behavior on color { ColorAnimation { duration: Theme.durationFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.durationFast } }

        Row {
            anchors.centerIn: parent
            spacing: 6

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.glyph
                font.family: Theme.fontMono
                font.pixelSize: 15
                color: Theme.text
                opacity: chip.isArmed || area.containsMouse ? 1 : 0.75
            }

            Text {
                id: name
                anchors.verticalCenter: parent.verticalCenter
                visible: chip.showName
                text: chip.rebootText || chip.caption
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.DemiBold
                color: Theme.text
            }
        }

        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPositionChanged: (event) => SessionService.trackPointer(event.modifiers)
            onClicked: (event) => {
                const variant = chip.action === "reboot"
                    ? SessionService.rebootVariant(event.modifiers | SessionService.heldModifiers) : ""
                if (chip.isArmed) {
                    const actionToRun = root.armedReboot || variant || chip.action
                    root.armed = ""
                    root.armedReboot = ""
                    root.disarm.stop()
                    SessionService.run(actionToRun)
                    return
                }
                root.armed = chip.action
                root.armedReboot = variant
                root.disarm.restart()
            }
        }
    }

    Chip {
        action: "reboot"
        glyph: "󰜉"
        caption: "Restart"
    }

    Chip {
        action: "shutdown"
        glyph: "󰐥"
        caption: "Shut down"
    }
}
