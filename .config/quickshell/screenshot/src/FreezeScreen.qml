import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

PanelWindow {
    id: root

    property var targetScreen: Quickshell.screens[0]
    property alias contentItem: root.contentItem
    property bool frozen: frozenSource !== ""
    // A capture of this screen to show instead of a live screencopy.
    property string frozenSource: ""
    // Native capture: the one-shot screencopy frame shown here is also
    // written to this file (PPM), so no grim run is needed.
    property string nativeCapturePath: ""
    signal nativeCaptured(bool ok)
    // The capture is a screencopy of this same output, so anything drawn
    // before its frame arrives (the pointer guides, toolbar) would be in it.
    property bool nativeFrameTaken: false
    readonly property bool showUi: root.nativeCapturePath === "" || root.nativeFrameTaken
    Binding {
        target: root.contentItem
        property: "opacity"
        value: root.showUi ? 1 : 0
    }
    // Scrolling capture: show the live desktop and let the pointer through,
    // except over `inputItem`.
    property bool passThrough: false
    property Item inputItem: null

    HyprlandFocusGrab {
        id: focusGrab
        active: root.visible && !root.passThrough
        windows: [root]
    }

    // Live screencopy only without a capture: freeze after its first frames.
    Timer {
        interval: 20
        running: root.frozenSource === "" && root.nativeCapturePath === ""
        repeat: false
        onTriggered: root.frozen = true
    }

    screen: targetScreen

    anchors {
        left: true
        right: true
        top: true
        bottom: true
    }

    WlrLayershell.exclusiveZone: -1
    WlrLayershell.namespace: "screenshot"

    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.passThrough ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive
    mask: root.passThrough ? passMask : null
    Region {
        id: passMask
        item: root.inputItem
    }
    // exclusionMode: ExclusionMode.Exclude // Causes undefined warning, handled by visibility race for now

    Item {
        id: contentContainer
        anchors.fill: parent
        opacity: 0
        visible: !root.passThrough

        OpacityAnimator {
            target: contentContainer
            from: 0
            to: 1
            duration: 90
            running: true
        }

        Image {
            visible: root.frozenSource !== ""
            anchors.fill: parent
            z: -1
            source: root.frozenSource ? "file://" + root.frozenSource : ""
            asynchronous: true
            cache: false
            smooth: false
        }

        ScreencopyView {
            id: copyView
            visible: root.frozenSource === ""
            captureSource: root.frozenSource === "" ? root.targetScreen : null
            live: root.nativeCapturePath === "" && !root.frozen
            anchors.fill: parent
            z: -1

            onHasContentChanged: {
                if (!hasContent || root.nativeCapturePath === "" || root.frozen)
                    return
                root.frozen = true
                root.nativeFrameTaken = true
                const ok = copyView.grabToImage(result => {
                    const saved = result.saveToFile(root.nativeCapturePath)
                    root.nativeCaptured(saved)
                }, copyView.sourceSize)
                if (!ok)
                    root.nativeCaptured(false)
            }
        }
    }

    Rectangle {
        id: flash
        anchors.fill: parent
        color: "white"
        opacity: 0
        z: 999
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 200 } }
    }

    function triggerFlash() {
        flash.opacity = 0.35
        flashTimer.restart()
    }

    Timer {
        id: flashTimer
        interval: 50
        onTriggered: flash.opacity = 0
    }
}
