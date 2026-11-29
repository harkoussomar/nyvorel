pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.services

PanelWindow {
    id: root

    required property string phase
    required property int seconds
    required property bool busy
    required property bool requested
    required property ShellScreen captureScreen
    required property rect captureBounds
    signal controlRequested(string kind)

    readonly property bool paused: phase === "paused"
    readonly property bool canPause: phase === "recording" || paused
    readonly property bool pending: phase === "countdown"
    readonly property int edgeGapX: 18
    readonly property int edgeGapY: 16
    readonly property int paddingX: 6
    readonly property int paddingY: 4
    readonly property var placement: {
        if (!captureScreen || implicitWidth <= 0 || implicitHeight <= 0)
            return null;
        return [{ top: false, right: true }, { top: false, right: false },
            { top: true, right: true }, { top: true, right: false }].find(candidate => fitsOutsideCapture(candidate)) ?? null;
    }
    readonly property var alternateScreen: Quickshell.screens.find(output => output.name !== captureScreen?.name) ?? null
    readonly property bool alignTop: placement?.top ?? false
    readonly property bool alignRight: placement?.right ?? true
    property real reveal: 0

    function edgeInset(output, vertical, reverse) {
        const barOnOutput = GlobalStates.barOpen && !!output
            && (Config.options.bar.screenList.length === 0 || Config.options.bar.screenList.includes(output.name));
        const barAtEdge = barOnOutput && Config.options.bar.vertical === vertical
            && Config.options.bar.bottom === reverse;
        return (vertical ? edgeGapX : edgeGapY) + (barAtEdge
            ? (vertical ? Appearance.sizes.verticalBarWidth : Appearance.sizes.barHeight) : 0);
    }

    function fitsOutsideCapture(candidate) {
        const xInset = edgeInset(captureScreen, true, candidate.right);
        const yInset = edgeInset(captureScreen, false, !candidate.top);
        const x = candidate.right ? captureScreen.width - xInset - implicitWidth : xInset;
        const y = candidate.top ? yInset : captureScreen.height - yInset - implicitHeight;
        return x >= 0 && y >= 0 && x + implicitWidth <= captureScreen.width && y + implicitHeight <= captureScreen.height
            && (x + implicitWidth + 4 <= captureBounds.x || x >= captureBounds.x + captureBounds.width + 4
                || y + implicitHeight + 4 <= captureBounds.y || y >= captureBounds.y + captureBounds.height + 4);
    }
    readonly property string elapsed: {
        const hours = Math.floor(seconds / 3600);
        const minutes = String(Math.floor(seconds / 60) % 60).padStart(2, "0");
        const remainder = String(seconds % 60).padStart(2, "0");
        return (hours ? hours + ":" : "") + minutes + ":" + remainder;
    }

    screen: placement ? captureScreen : alternateScreen
    visible: requested && !!captureScreen && (!!placement || !!alternateScreen)
    color: "transparent"
    implicitWidth: actions.implicitWidth + paddingX * 2
    implicitHeight: actions.implicitHeight + paddingY * 2
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "quickshell:recordingControls"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    mask: Region { item: surface }
    anchors {
        top: root.alignTop
        bottom: !root.alignTop
        right: root.alignRight
        left: !root.alignRight
    }
    margins {
        top: root.edgeInset(root.screen, false, false)
        bottom: root.edgeInset(root.screen, false, true)
        left: root.edgeInset(root.screen, true, false)
        right: root.edgeInset(root.screen, true, true)
    }

    onVisibleChanged: {
        entrance.stop();
        reveal = Appearance.reducedMotion && visible ? 1 : 0;
        if (visible && !Appearance.reducedMotion)
            Qt.callLater(entrance.start);
    }

    NumberAnimation {
        id: entrance
        target: root
        property: "reveal"
        to: 1
        duration: Math.round(170 * Appearance.motionScale)
        easing.type: Easing.OutCubic
    }

    CaptureSurface {
        id: surface
        anchors.fill: parent
        opacity: root.reveal
        transform: Translate { y: (root.alignTop ? -1 : 1) * (1 - root.reveal) * 6 }

        RowLayout {
            id: actions
            anchors.centerIn: parent
            spacing: Appearance.spacing.xxs

            StyledText {
                id: timerLabel
                Layout.leftMargin: Appearance.spacing.xs
                Layout.rightMargin: Appearance.spacing.xs
                Layout.minimumWidth: Math.ceil(timerSize.advanceWidth)
                opacity: root.phase === "recording" ? 1 : 0.64
                text: root.elapsed
                color: Appearance.material.textPrimary
                font.family: Appearance.font.family.monospace
                Accessible.name: root.pending ? Translation.tr("Recording starts in %1 seconds").arg(root.seconds)
                    : root.paused ? Translation.tr("Recording paused at %1").arg(text)
                    : Translation.tr("Recording time %1").arg(text)
            }

            CaptureButton {
                Layout.preferredWidth: 34
                Layout.preferredHeight: 32
                enabled: root.canPause && !root.busy
                opacity: enabled ? 1 : 0.48
                iconName: root.paused ? "play_arrow" : "pause"
                text: root.paused ? Translation.tr("Resume") : Translation.tr("Pause")
                showLabel: false
                tooltip: ""
                onClicked: root.controlRequested(root.paused ? "resume" : "pause")
            }
            CaptureButton {
                Layout.preferredWidth: 34
                Layout.preferredHeight: 32
                enabled: root.phase !== "stopping" && !root.busy
                iconName: root.pending || root.phase === "starting" ? "close" : "stop"
                text: root.pending || root.phase === "starting" ? Translation.tr("Cancel") : Translation.tr("Stop")
                showLabel: false
                tooltip: ""
                onClicked: root.controlRequested("stop")
            }
        }
    }

    TextMetrics { id: timerSize; font: timerLabel.font; text: "00:00" }
}
