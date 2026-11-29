pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.common
import qs.modules.common.widgets
import qs.services

CaptureSurface {
    id: root

    required property string selectionMode
    required property bool captureOptions
    required property bool recordingAvailable
    required property bool precision
    required property int delaySeconds
    required property bool recording
    required property bool textMode
    required property bool colorMode
    required property bool systemAudio
    required property bool microphone
    required property real availableWidth
    required property bool canConfirm

    signal selectMode(string mode)
    signal togglePrecision()
    signal cycleDelay()
    signal selectRecording(bool enabled)
    signal toggleText()
    signal toggleColor()
    signal toggleSystemAudio()
    signal toggleMicrophone()
    signal confirmCapture()
    signal cancel()

    readonly property bool compact: availableWidth < 530
    readonly property bool showCaptureTools: captureOptions && !textMode && !colorMode
    readonly property string hint: {
        if (colorMode)
            return Translation.tr("Click a pixel to copy its hex color");
        if (textMode)
            return Translation.tr("Drag around the text you want to copy");
        if (recording && canConfirm)
            return selectionMode === "screen" ? Translation.tr("Start recording this display · Super+Shift+R to stop")
                : Translation.tr("Adjust the area, then start · Super+Shift+R to stop");
        if (canConfirm && selectionMode === "region")
            return Translation.tr("Move or resize the area, then capture");
        if (selectionMode === "window")
            return Translation.tr("Click the window you want to capture");
        if (selectionMode === "screen")
            return Translation.tr("Click the display you want to capture");
        return Translation.tr("Drag to select an area");
    }

    implicitWidth: buttons.width + Appearance.spacing.xl
    implicitHeight: buttons.height + Appearance.spacing.xl

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
    }

    Flow {
        id: buttons
        anchors.centerIn: parent
        spacing: Appearance.spacing.xxs
        readonly property real naturalWidth: {
            const visibleButtons = Array.from(children).filter(item => item.visible && item.implicitWidth > 0);
            return visibleButtons.reduce((width, item) => width + item.implicitWidth, 0)
                + Math.max(0, visibleButtons.length - 1) * spacing;
        }
        width: Math.max(38, Math.min(naturalWidth, root.availableWidth - Appearance.spacing.xl))

        move: Transition {
            enabled: !Appearance.reducedMotion
            NumberAnimation { properties: "x,y"; duration: Math.round(160 * Appearance.motionScale); easing.type: Easing.OutCubic }
        }

        CaptureButton {
            visible: root.captureOptions
            iconName: "photo_camera"
            text: Translation.tr("Screenshot")
            showLabel: !root.compact
            animateState: true
            selected: !root.recording && !root.textMode && !root.colorMode
            Accessible.checkable: true
            Accessible.checked: selected
            onClicked: root.selectRecording(false)
        }
        CaptureButton {
            visible: root.captureOptions
            enabled: root.recording || root.recordingAvailable
            iconName: "videocam"
            text: Translation.tr("Recording")
            tooltip: text + " · V"
            showLabel: !root.compact
            animateState: true
            selected: root.recording
            Accessible.checkable: true
            Accessible.checked: selected
            onClicked: root.selectRecording(true)
        }
        CaptureButton {
            visible: root.captureOptions && !root.recording
            iconName: "text_select_start"
            text: Translation.tr("Extract text")
            tooltip: text + " · T"
            showLabel: false
            animateState: true
            selected: root.textMode
            Accessible.checkable: true
            Accessible.checked: selected
            onClicked: root.toggleText()
        }
        CaptureButton {
            visible: root.captureOptions && !root.recording
            iconName: "colorize"
            text: Translation.tr("Pick color")
            tooltip: text + " · C"
            showLabel: false
            animateState: true
            selected: root.colorMode
            Accessible.checkable: true
            Accessible.checked: selected
            onClicked: root.toggleColor()
        }

        Item {
            visible: root.showCaptureTools
            implicitWidth: Appearance.spacing.md
            implicitHeight: 36
            Rectangle { anchors.centerIn: parent; width: 1; height: 20; color: Appearance.material.groupBorder }
        }

        Repeater {
            model: [
                {mode: "region", icon: "crop_free", label: Translation.tr("Region"), key: "1"},
                {mode: "window", icon: "window", label: Translation.tr("Window"), key: "W"},
                {mode: "screen", icon: "desktop_windows", label: Translation.tr("Display"), key: "2"}
            ]
            delegate: CaptureButton {
                required property var modelData
                visible: root.showCaptureTools && (!root.recording || modelData.mode !== "window")
                iconName: modelData.icon
                text: modelData.label
                tooltip: text + " · " + modelData.key
                showLabel: false
                animateState: true
                selected: root.selectionMode === modelData.mode
                Accessible.role: Accessible.RadioButton
                Accessible.checkable: true
                Accessible.checked: selected
                onClicked: root.selectMode(modelData.mode)
            }
        }

        CaptureButton {
            visible: root.showCaptureTools && !root.recording && root.selectionMode === "region"
            iconName: "straighten"
            text: Translation.tr("Adjust before capture")
            showLabel: false
            tooltip: text + " · P"
            selected: root.precision
            Accessible.checkable: true
            Accessible.checked: selected
            onClicked: root.togglePrecision()
        }

        CaptureButton {
            visible: root.showCaptureTools
            iconName: "timer"
            text: root.delaySeconds ? Translation.tr("%1 s").arg(root.delaySeconds) : Translation.tr("Delay")
            showLabel: root.delaySeconds > 0
            tooltip: root.delaySeconds
                ? Translation.tr("Capture delay: %1 seconds · D").arg(root.delaySeconds)
                : Translation.tr("Capture delay off · D")
            selected: root.delaySeconds > 0
            onClicked: root.cycleDelay()
        }

        CaptureButton {
            visible: root.recording
            iconName: root.systemAudio ? "volume_up" : "volume_off"
            text: Translation.tr("System audio")
            tooltip: root.systemAudio ? Translation.tr("System audio on") : Translation.tr("System audio off")
            showLabel: false
            selected: root.systemAudio
            Accessible.checkable: true
            Accessible.checked: selected
            onClicked: root.toggleSystemAudio()
        }

        CaptureButton {
            visible: root.recording
            iconName: root.microphone ? "mic" : "mic_off"
            text: Translation.tr("Microphone")
            tooltip: root.microphone ? Translation.tr("Microphone on") : Translation.tr("Microphone off")
            showLabel: false
            selected: root.microphone
            Accessible.checkable: true
            Accessible.checked: selected
            onClicked: root.toggleMicrophone()
        }

        CaptureButton {
            enabled: root.canConfirm
            visible: root.recording || root.canConfirm
            iconName: root.recording ? "radio_button_checked" : "photo_camera"
            text: root.recording ? Translation.tr("Start recording") : Translation.tr("Capture")
            tooltip: text + " · Enter"
            showLabel: !root.compact
            highlighted: enabled
            opacity: enabled ? 1 : 0.5
            onClicked: root.confirmCapture()
        }
        CaptureButton {
            iconName: "close"
            text: Translation.tr("Cancel capture")
            tooltip: text + " · Esc"
            showLabel: false
            onClicked: root.cancel()
        }
    }

    CaptureSurface {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.top
        anchors.bottomMargin: Appearance.spacing.sm
        visible: root.captureOptions
        implicitWidth: Math.min(root.availableWidth, instruction.implicitWidth + Appearance.spacing.xl * 2)
        implicitHeight: instruction.implicitHeight + Appearance.spacing.sm * 2

        StyledText {
            id: instruction
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width - Appearance.spacing.xl * 2)
            text: root.hint
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            color: Appearance.material.textPrimary
            font.pixelSize: Appearance.font.pixelSize.smaller
        }
    }
}
