import QtQuick

import "."

// Restart and shut down; no suspend, since there is no session yet.
//
// The first click arms a button and the second confirms, as in the shell;
// it disarms after 3 s. Shift-click on Restart reboots to UEFI setup,
// Alt-click to macOS (OpenCore).
Row {
    id: root

    property bool canReboot: false
    property bool canPowerOff: false

    property string armed: ""
    property string armedTarget: ""   // "uefi" | "mac" | ""

    // Shift/Alt currently held (from Main's key handler); pointer moves over
    // the chips report theirs back so the label also tracks without key focus.
    property int heldModifiers: 0
    readonly property string heldTarget: root.targetFor(root.heldModifiers)
    signal pointerModifiers(int modifiers)

    function targetFor(modifiers: int): string {
        return (modifiers & Qt.ShiftModifier) ? "uefi" : (modifiers & Qt.AltModifier) ? "mac" : ""
    }

    signal rebootRequested(string target)
    signal powerOffRequested()

    spacing: 8

    readonly property Timer disarm: Timer {
        interval: 3000
        onTriggered: {
            root.armed = ""
            root.armedTarget = ""
        }
    }

    component Chip: Capsule {
        id: chip

        required property string action
        required property string glyph
        required property string caption

        readonly property bool isArmed: root.armed === chip.action
        // Restart relabels live with Shift (UEFI) / Alt (macOS), even before arming.
        readonly property string liveTarget: chip.action === "reboot" ? (root.armedTarget || root.heldTarget) : ""
        readonly property bool showName: chip.isArmed || (chip.liveTarget !== "" && area.containsMouse)

        signal confirmed(string target)

        width: chip.showName ? name.implicitWidth + Theme.capsuleHeight + 16
                            : Theme.capsuleHeight
        hovered: area.containsMouse

        Behavior on width {
            NumberAnimation {
                duration: Theme.durationFast
                easing.type: Easing.OutCubic
            }
        }

        // Tint when armed: red for shutdown, warm amber for reboot
        color: chip.isArmed
            ? (chip.action === "shutdown"
                ? Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.45)
                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45))
            : (chip.hovered ? Theme.islandSurfaceHover : Theme.island)

        border.color: chip.isArmed
            ? (chip.action === "shutdown" ? Theme.danger : Theme.accent)
            : Theme.islandBorder

        Row {
            anchors.centerIn: parent
            spacing: 7

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.glyph
                font.family: Theme.fontMono
                font.pixelSize: 15
                color: Theme.text
                opacity: chip.isArmed || area.containsMouse ? 1 : 0.75

                Behavior on opacity { NumberAnimation { duration: Theme.durationFast } }
            }

            Text {
                id: name

                anchors.verticalCenter: parent.verticalCenter
                visible: chip.showName
                text: chip.liveTarget === "mac" ? qsTr("macOS")
                    : chip.liveTarget === "uefi" ? qsTr("UEFI Setup") : chip.caption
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
            preventStealing: true
            cursorShape: Qt.PointingHandCursor
            onPositionChanged: (event) => root.pointerModifiers(event.modifiers)
            onClicked: (event) => {
                event.accepted = true
                const target = chip.action !== "reboot" ? ""
                    : root.targetFor(event.modifiers | root.heldModifiers)
                if (chip.isArmed) {
                    const confirmedTarget = root.armedTarget || target
                    root.armed = ""
                    root.armedTarget = ""
                    root.disarm.stop()
                    chip.confirmed(confirmedTarget)
                    return
                }
                root.armed = chip.action
                root.armedTarget = target
                root.disarm.restart()
            }
        }
    }

    Chip {
        action: "reboot"
        glyph: "󰜉"
        caption: qsTr("Restart")
        visible: root.canReboot
        onConfirmed: (target) => root.rebootRequested(target)
    }

    Chip {
        action: "shutdown"
        glyph: "󰐥"
        caption: qsTr("Shut down")
        visible: root.canPowerOff
        onConfirmed: () => root.powerOffRequested()
    }
}
