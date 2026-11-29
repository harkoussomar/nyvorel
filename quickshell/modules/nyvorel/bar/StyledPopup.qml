import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

import QtQuick
import QtQuick.Window

import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

LazyLoader {
    id: root

    property Item hoverTarget
    default property Item contentItem
    property Component contentComponent
    readonly property Item popupContent: contentComponent ? deferredContent.item : contentItem
    property Loader deferredContent: Loader {
        active: root.contentComponent !== null && (root.fadeRequested || hasOpened)
        asynchronous: root.fadeMotionAllowed
        property bool hasOpened: false
        sourceComponent: root.contentComponent
        // Preserve panel selections and actions in progress after first use.
        onLoaded: hasOpened = true
    }

    property real popupBackgroundMargin: 0
    property real contentMargin: 12

    // Optional overrides. Defaults preserve all existing popups.
    property real popupRadius: Appearance.rounding.small

    property color popupColor: Appearance.colors.colLayer0

    property bool showOnHover: true
    property bool forceActive: false

    property bool dismissOnOutsideClick: false

    signal dismissRequested()

    property bool irisAnimation: false
    property bool coordinateHandoff: false
    readonly property bool fadeRequested: root.forceActive
        || (root.showOnHover && root.hoverTarget && root.hoverTarget.containsMouse)
    readonly property bool fadeOptIn: root.irisAnimation
        && Appearance.barLayout.axiomComponents
    readonly property bool attachedToBar: Config.options.bar.showBackground
    readonly property bool fadeMotionAllowed: root.fadeOptIn && !Appearance.reducedMotion
    readonly property bool presentationRequested: root.fadeRequested
        && (!root.coordinateHandoff || GlobalStates.barPopupPresentation === root)
    readonly property bool preparingPresentation: root.fadeMotionAllowed && root.fadeRequested
        && root.coordinateHandoff && GlobalStates.queuedBarPopupPresentation === root
    readonly property bool contentReady: !!popupContent
        && (!root.contentComponent || (popupContent.implicitWidth > 0 && popupContent.implicitHeight > 0))
    property bool presentationRetained: false
    property bool presentationPrepared: false

    function syncPresentationRequest() {
        if (coordinateHandoff) {
            if (fadeRequested) {
                GlobalStates.requestBarPopupPresentation(root)
            } else if (!presentationRetained) {
                GlobalStates.releaseBarPopupPresentation(root)
            }
        }
        syncPresentation()
    }

    function syncPresentation() {
        if (!fadeMotionAllowed || (!presentationRequested && !presentationRetained)) {
            presentationRetained = presentationRequested && contentReady
            if (!fadeRequested && coordinateHandoff)
                GlobalStates.releaseBarPopupPresentation(root)
        } else if (presentationRequested && contentReady) {
            presentationRetained = true
        }
    }

    function finishPresentation() {
        if (presentationRequested)
            return
        presentationRetained = false
        if (coordinateHandoff)
            GlobalStates.releaseBarPopupPresentation(root)
    }

    onFadeRequestedChanged: syncPresentationRequest()
    onPresentationRequestedChanged: syncPresentation()
    onContentReadyChanged: syncPresentation()
    onFadeMotionAllowedChanged: syncPresentation()
    Component.onCompleted: syncPresentationRequest()
    Component.onDestruction: {
        if (coordinateHandoff)
            GlobalStates.releaseBarPopupPresentation(root)
    }

    active: root.presentationRetained
        || (root.contentReady && (root.presentationRequested || root.preparingPresentation))
    onActiveChanged: {
        if (!active)
            presentationPrepared = false
    }


    component:
        PanelWindow {
            id: popupWindow
            screen: root.hoverTarget?.QsWindow?.window?.screen

            // Reveal height from a horizontal bar or width from a vertical bar.
            // The panel stays attached to its owning edge throughout.
            readonly property bool fadeEnabled: root.fadeMotionAllowed
            readonly property real closedScaleX: Math.max(0.72,
                1 - 44 / Math.max(1, popupBackground.implicitWidth))
            readonly property bool joinedHorizontal: root.attachedToBar
                && !Config.options.bar.vertical
            readonly property bool joinedVertical: root.attachedToBar
                && Config.options.bar.vertical
            readonly property bool joinedBottom: joinedHorizontal
                && Config.options.bar.bottom
            readonly property bool joinedRight: joinedVertical
                && Config.options.bar.bottom
            readonly property real joinedInset: attachedSurface.inset
            readonly property real barEdgeInset: Appearance.sizes.elevationMargin
                + (Config.options.bar.cornerStyle === 1
                    ? Appearance.sizes.hyprlandGapsOut : 0)
            readonly property real closedScaleY: Math.max(0.72,
                1 - 44 / Math.max(1, popupBackground.implicitHeight))
            readonly property real morphScaleX: fadeEnabled && joinedVertical
                ? closedScaleX + (1 - closedScaleX) * revealProgress : 1
            readonly property real morphScaleY: fadeEnabled && joinedHorizontal
                ? closedScaleY + (1 - closedScaleY) * revealProgress : 1
            readonly property real detachedOffset: fadeEnabled && !root.attachedToBar
                ? 12 * (1 - revealProgress) * (Config.options.bar.bottom ? 1 : -1) : 0
            readonly property bool handoff: root.coordinateHandoff
                && !!GlobalStates.queuedBarPopupPresentation
            readonly property bool waitingForHandoff: handoff
                && !(GlobalStates.queuedBarPopupPresentation?.presentationPrepared ?? false)
            readonly property color surfaceFill: root.attachedToBar
                ? Appearance.barVisual.attachedSurfaceFill : root.popupColor
            readonly property bool keepGlassOpacity: root.coordinateHandoff
                && Config.options.appearance.transparency.enable && surfaceFill.a < 1
            // Fade the controls independently to keep the tint and blur eligibility steady.
            readonly property real paintedSurfaceOpacity: keepGlassOpacity
                ? (surfaceOpacity > 0.01 ? 1 : 0) : surfaceOpacity
            property real revealProgress: fadeEnabled ? 0 : 1
            property real surfaceOpacity: fadeEnabled ? 0 : 1
            property real contentOpacity: fadeEnabled ? 0 : 1
            property bool presentedFrame: false
            property bool waitingForFrame: false
            property bool preparedForHandoff: false
            property int exitDuration: 0
            property real exitSurfaceOpacity: 0
            // Swap prepared surfaces through a faint backing while their text stays separate.
            readonly property real handoffSurfaceOpacity: 0.28
            readonly property bool acceptsPopupInput: root.presentationRequested
                && (!fadeEnabled || presentedFrame)

            function duration(milliseconds) {
                return Math.max(1, Math.round(milliseconds * Appearance.motionScale))
            }

            function beginFadeEntrance() {
                handoffDeadline.stop()
                morphOut.stop()
                morphIn.stop()
                if (!fadeEnabled) {
                    waitingForFrame = false
                    firstFrameFallback.stop()
                    revealProgress = 1
                    surfaceOpacity = 1
                    contentOpacity = 1
                    return
                }
                if (presentedFrame) {
                    if (preparedForHandoff) {
                        surfaceOpacity = Math.max(surfaceOpacity, handoffSurfaceOpacity)
                        preparedForHandoff = false
                    }
                    morphIn.start()
                } else
                    prepareFirstFrame()
            }

            function beginFadeExit() {
                handoffDeadline.stop()
                waitingForFrame = false
                firstFrameFallback.stop()
                if (!fadeEnabled)
                    return
                morphIn.stop()
                if (surfaceOpacity < 0.01) {
                    Qt.callLater(root.finishPresentation)
                    return
                }
                morphOut.stop()
                exitDuration = duration(handoff ? 82 : 145)
                exitSurfaceOpacity = handoff && !waitingForHandoff
                    ? Math.min(surfaceOpacity, handoffSurfaceOpacity) : 0
                morphOut.start()
            }

            function syncFadeExit() {
                if (root.presentationRequested || morphOut.running)
                    return
                if (!waitingForHandoff)
                    beginFadeExit()
                else if (!handoffDeadline.running)
                    handoffDeadline.start()
            }

            function prepareFirstFrame() {
                if (presentedFrame || waitingForFrame)
                    return
                waitingForFrame = true
                firstFrameFallback.restart()
            }

            function startAfterFrame() {
                if (!waitingForFrame || (!root.presentationRequested && !root.preparingPresentation))
                    return
                waitingForFrame = false
                firstFrameFallback.stop()
                presentedFrame = true
                preparedForHandoff = !root.presentationRequested && root.preparingPresentation
                root.presentationPrepared = true
                if (root.presentationRequested)
                    morphIn.start()
            }

            Timer {
                id: firstFrameFallback
                interval: 180
                onTriggered: popupWindow.startAfterFrame()
            }

            Timer {
                id: handoffDeadline
                interval: 360
                onTriggered: {
                    if (!root.presentationRequested)
                        popupWindow.beginFadeExit()
                }
            }

            Connections {
                target: popupBackground.Window.window
                enabled: popupWindow.waitingForFrame
                function onFrameSwapped() { Qt.callLater(popupWindow.startAfterFrame) }
            }

            onWaitingForHandoffChanged: {
                if (!waitingForHandoff && root.presentationRetained)
                    Qt.callLater(popupWindow.syncFadeExit)
            }

            ParallelAnimation {
                id: morphIn
                NumberAnimation { target: popupWindow; property: "revealProgress"; to: 1; duration: popupWindow.duration(220); easing.type: Easing.OutCubic }
                NumberAnimation { target: popupWindow; property: "surfaceOpacity"; to: 1; duration: popupWindow.duration(140); easing.type: Easing.OutQuad }
                NumberAnimation { target: popupWindow; property: "contentOpacity"; to: 1; duration: popupWindow.duration(160); easing.type: Easing.OutQuad }
            }
            ParallelAnimation {
                id: morphOut
                NumberAnimation { target: popupWindow; property: "revealProgress"; to: 0; duration: popupWindow.exitDuration; easing.type: Easing.InOutQuad }
                NumberAnimation { target: popupWindow; property: "surfaceOpacity"; to: popupWindow.exitSurfaceOpacity; duration: popupWindow.exitDuration; easing.type: Easing.OutQuad }
                NumberAnimation { target: popupWindow; property: "contentOpacity"; to: 0; duration: Math.round(popupWindow.exitDuration * 0.55); easing.type: Easing.OutQuad }
                onFinished: Qt.callLater(root.finishPresentation)
            }
            Connections {
                target: root
                function onPresentationRequestedChanged() {
                    if (root.presentationRequested)
                        popupWindow.beginFadeEntrance()
                    else
                        Qt.callLater(popupWindow.syncFadeExit)
                }
                function onFadeMotionAllowedChanged() {
                    if (root.presentationRequested)
                        popupWindow.beginFadeEntrance()
                }
            }

            // ----------------------------------------------------
            // Native Hyprland click-away dismissal.
            // Arm shortly after opening so the click which opened the
            // popup cannot immediately count as an outside click.
            // ----------------------------------------------------

            WlrLayershell.keyboardFocus:
                root.dismissOnOutsideClick
                && root.presentationRequested
                && root.forceActive
                    ? WlrKeyboardFocus.OnDemand
                    : WlrKeyboardFocus.None

            property bool dismissArmed: false

            Timer {
                id: dismissArmTimer
                interval: 120
                repeat: false

                onTriggered:
                    popupWindow.dismissArmed =
                        root.dismissOnOutsideClick
                        && root.presentationRequested
                        && root.forceActive
            }

            function syncDismissGrab() {
                popupWindow.dismissArmed = false
                dismissArmTimer.stop()

                if (
                    root.dismissOnOutsideClick
                    && root.presentationRequested
                    && root.forceActive
                ) {
                    dismissArmTimer.restart()
                }
            }

            Component.onCompleted: {
                popupWindow.syncDismissGrab()
                if (root.presentationRequested)
                    popupWindow.beginFadeEntrance()
                else if (root.preparingPresentation)
                    popupWindow.prepareFirstFrame()
            }

            Connections {
                target: root

                function onForceActiveChanged() {
                    popupWindow.syncDismissGrab()
                }

                function onPresentationRequestedChanged() {
                    popupWindow.syncDismissGrab()
                }

                function onDismissOnOutsideClickChanged() {
                    popupWindow.syncDismissGrab()
                }
            }

            HyprlandFocusGrab {
                id: outsideDismissGrab
                // Keep navbar controls clickable while this popup owns focus.
                // Their shared selection closes this panel and opens the next.
                windows: [ popupWindow, root.QsWindow?.window ]
                active: popupWindow.dismissArmed

                onCleared: {
                    if (
                        popupWindow.dismissArmed
                        && root.dismissOnOutsideClick
                        && root.forceActive
                    ) {
                        popupWindow.dismissArmed = false
                        root.dismissRequested()
                    }
                }
            }

            Shortcut {
                sequence: "Esc"
                enabled:
                    root.dismissOnOutsideClick
                    && root.presentationRequested
                    && root.forceActive

                onActivated:
                    root.dismissRequested()
            }

            color: "transparent"

            anchors.left:
                !Config.options.bar.vertical
                || (
                    Config.options.bar.vertical
                    && !Config.options.bar.bottom
                )

            anchors.right:
                Config.options.bar.vertical
                && Config.options.bar.bottom

            anchors.top:
                Config.options.bar.vertical
                || (
                    !Config.options.bar.vertical
                    && !Config.options.bar.bottom
                )

            anchors.bottom:
                !Config.options.bar.vertical
                && Config.options.bar.bottom


            implicitWidth:
                popupBackground.implicitWidth
                + Appearance.sizes.elevationMargin * 2
                + root.popupBackgroundMargin

            implicitHeight:
                popupBackground.implicitHeight
                + Appearance.sizes.elevationMargin * 2
                + root.popupBackgroundMargin


            mask: Region {
                item: popupWindow.acceptsPopupInput && !root.fadeOptIn ? popupBackground : null
                x: root.fadeOptIn ? popupWindow.morphRegionX : 0
                y: root.fadeOptIn ? popupWindow.morphRegionY : 0
                width: popupWindow.acceptsPopupInput && root.fadeOptIn ? popupWindow.morphRegionWidth : 0
                height: popupWindow.acceptsPopupInput && root.fadeOptIn ? popupWindow.morphRegionHeight : 0
            }

            readonly property int morphRegionX: popupWindow.joinedVertical
                ? Math.floor(popupBackground.x)
                : Math.floor(popupBackground.x
                    + (Config.options.bar.vertical ? detachedOffset : 0))
            readonly property int morphRegionY: root.attachedToBar
                ? Math.floor(popupBackground.y)
                : Math.floor(popupBackground.y
                    + (Config.options.bar.vertical ? 0 : detachedOffset))
            readonly property int morphRegionWidth: popupWindow.joinedVertical
                ? Math.ceil(popupBackground.width) + 1
                : Math.ceil(popupBackground.width * morphScaleX) + 1
            readonly property int morphRegionHeight: root.attachedToBar
                ? Math.ceil(popupBackground.height) + 1
                : Math.ceil(popupBackground.height * morphScaleY) + 1

            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0


            margins {
                left: {
                    if (Config.options.bar.vertical)
                        return Math.max(0, Appearance.sizes.verticalBarWidth
                            - popupWindow.barEdgeInset
                            - (root.attachedToBar ? 1 : 0))

                    const mapped =
                        root.QsWindow?.mapFromItem(
                            root.hoverTarget,
                            (
                                root.hoverTarget.width
                                - popupBackground.implicitWidth
                            ) / 2,
                            0
                        )

                    const wantedX = mapped?.x ?? 0

                    const screenWidth =
                        root.QsWindow.window?.screen?.width
                        ?? 0

                    const edgeMargin = 8
                    const popupWidth = popupWindow.implicitWidth

                    if (screenWidth <= 0)
                        return Math.max(edgeMargin, wantedX)

                    const maxX =
                        Math.max(
                            edgeMargin,
                            screenWidth
                            - popupWidth
                            - edgeMargin
                        )

                    return Math.max(
                        edgeMargin,
                        Math.min(wantedX, maxX)
                    )
                }

                top: {
                    if (!Config.options.bar.vertical)
                        return Math.max(0, Appearance.sizes.barHeight
                            - popupWindow.barEdgeInset
                            - (root.attachedToBar ? 1 : 0))

                    const mapped = root.QsWindow?.mapFromItem(
                        root.hoverTarget,
                        0,
                        (root.hoverTarget.height
                            - popupBackground.implicitHeight) / 2)
                    const wantedY = mapped?.y ?? 0
                    const screenHeight = root.QsWindow.window?.screen?.height ?? 0
                    const edgeMargin = 8
                    if (screenHeight <= 0)
                        return Math.max(edgeMargin, wantedY)
                    const maxY = Math.max(edgeMargin,
                        screenHeight - popupWindow.implicitHeight - edgeMargin)
                    return Math.max(edgeMargin, Math.min(wantedY, maxY))
                }

                right:
                    Math.max(0, Appearance.sizes.verticalBarWidth
                        - popupWindow.barEdgeInset
                        - (popupWindow.joinedRight ? 1 : 0))

                bottom:
                    Math.max(0, Appearance.sizes.barHeight
                        - popupWindow.barEdgeInset
                        - (root.attachedToBar ? 1 : 0))
            }


            // glass-system-v2.3b-shape
            Region {
                id: glassPopupVisibleMask
                item: !root.fadeOptIn && popupWindow.paintedSurfaceOpacity > 0.01 ? popupBackground : null
                x: root.fadeOptIn ? popupWindow.morphRegionX : 0
                y: root.fadeOptIn ? popupWindow.morphRegionY : 0
                width: root.fadeOptIn && popupWindow.paintedSurfaceOpacity > 0.01 ? popupWindow.morphRegionWidth : 0
                height: root.fadeOptIn && popupWindow.paintedSurfaceOpacity > 0.01 ? popupWindow.morphRegionHeight : 0
            }
            HyprlandWindow.visibleMask:
                Config.options.appearance.transparency.enable
                    ? glassPopupVisibleMask
                    : null

            // Isolated namespace: the compositor leaves motion to QML.
            WlrLayershell.namespace:
                root.fadeOptIn
                    ? "quickshell:popup-quickfade"
                    : "quickshell:popup"

            WlrLayershell.layer:
                WlrLayer.Overlay


            StyledRectangularShadow {
                visible: !root.attachedToBar
                target: popupBackground
                opacity: popupWindow.surfaceOpacity
                transform: Translate {
                    x: Config.options.bar.vertical ? popupWindow.detachedOffset : 0
                    y: Config.options.bar.vertical ? 0 : popupWindow.detachedOffset
                }
            }



            Rectangle {
                id: popupBackground

                readonly property real margin: root.contentMargin

                anchors {
                    fill: root.attachedToBar ? undefined : parent
                    left: root.attachedToBar && !popupWindow.joinedRight
                        ? parent.left : undefined
                    right: root.attachedToBar && (popupWindow.joinedHorizontal
                        || popupWindow.joinedRight) ? parent.right : undefined
                    top: root.attachedToBar && !popupWindow.joinedBottom
                        ? parent.top : undefined
                    bottom: popupWindow.joinedBottom
                        ? parent.bottom : undefined

                    leftMargin:
                        Appearance.sizes.elevationMargin
                        + root.popupBackgroundMargin
                            * (!popupWindow.anchors.left)

                    rightMargin:
                        Appearance.sizes.elevationMargin
                        + root.popupBackgroundMargin
                            * (!popupWindow.anchors.right)

                    topMargin:
                        Appearance.sizes.elevationMargin
                        + root.popupBackgroundMargin
                            * (!popupWindow.anchors.top)

                    bottomMargin:
                        Appearance.sizes.elevationMargin
                        + root.popupBackgroundMargin
                            * (!popupWindow.anchors.bottom)
                }

                implicitWidth:
                    (root.popupContent?.implicitWidth ?? 0)
                    + margin * 2
                    + (popupWindow.joinedHorizontal
                        ? popupWindow.joinedInset * 2 : 0)

                implicitHeight:
                    (root.popupContent?.implicitHeight ?? 0)
                    + margin * 2
                    + (popupWindow.joinedVertical
                        ? popupWindow.joinedInset * 2 : 0)

                Binding {
                    target: popupBackground
                    property: "height"
                    value: Math.max(1,
                        popupBackground.implicitHeight * popupWindow.morphScaleY)
                    when: popupWindow.joinedHorizontal || popupWindow.joinedVertical
                    restoreMode: Binding.RestoreBinding
                }
                Binding {
                    target: popupBackground
                    property: "width"
                    value: Math.max(1,
                        popupBackground.implicitWidth * popupWindow.morphScaleX)
                    when: popupWindow.joinedVertical
                    restoreMode: Binding.RestoreBinding
                }
                clip: root.attachedToBar

                color: root.attachedToBar ? "transparent" : popupWindow.surfaceFill
                opacity: popupWindow.paintedSurfaceOpacity

                radius:
                    root.attachedToBar ? 0 : root.popupRadius

                border.width:
                    root.attachedToBar ? 0 : 1
                border.color:
                    Appearance.colors.colLayer0Border

                transform: Translate {
                    x: Config.options.bar.vertical ? popupWindow.detachedOffset : 0
                    y: Config.options.bar.vertical ? 0 : popupWindow.detachedOffset
                }

                AttachedBarSurface {
                    id: attachedSurface

                    anchors.fill: parent
                    visible: root.attachedToBar
                    vertical: popupWindow.joinedVertical
                    reverse: popupWindow.joinedRight || popupWindow.joinedBottom
                    cornerRadius: root.popupRadius
                    fillColor: popupWindow.surfaceFill
                    strokeColor: Appearance.colors.colLayer0Border
                }

                Item {
                    enabled: popupWindow.acceptsPopupInput
                    opacity: popupWindow.contentOpacity
                    x: popupWindow.joinedHorizontal
                        ? popupWindow.joinedInset
                        : popupWindow.joinedRight
                            ? popupBackground.width - popupBackground.implicitWidth
                            : 0
                    y: popupWindow.joinedBottom
                        ? popupBackground.height - height
                        : popupWindow.joinedVertical
                            ? popupWindow.joinedInset : 0
                    width: popupWindow.joinedVertical
                        ? popupBackground.implicitWidth
                        : parent.width - (popupWindow.joinedHorizontal
                            ? popupWindow.joinedInset * 2 : 0)
                    height: popupWindow.joinedHorizontal
                        ? popupBackground.implicitHeight
                        : parent.height - (popupWindow.joinedVertical
                            ? popupWindow.joinedInset * 2 : 0)
                    children: root.popupContent ? [root.popupContent] : []
                }
            }
        }
}
