import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: screenCorners
    function isLeftCorner(corner) {
        return (
            corner === RoundCorner.CornerEnum.TopLeft
            || corner === RoundCorner.CornerEnum.BottomLeft
        )
    }

    function openCorner(corner) {
        if (screenCorners.isLeftCorner(corner))
            GlobalStates.sidebarLeftOpen = true
        else
            GlobalStates.sidebarRightOpen = true
    }

    function toggleCorner(corner) {
        if (screenCorners.isLeftCorner(corner))
            GlobalStates.sidebarLeftOpen =
                !GlobalStates.sidebarLeftOpen
        else
            GlobalStates.sidebarRightOpen =
                !GlobalStates.sidebarRightOpen
    }

    component CornerItem: Item {
        id: cornerItem

        required property var targetScreen
        required property bool atBottom
        required property bool atRight
        required property bool drawCorner
        required property bool interactive

        readonly property int rounding: drawCorner ? Appearance.rounding.screenRounding : 0
        readonly property int corner: atBottom
            ? (atRight ? RoundCorner.CornerEnum.BottomRight : RoundCorner.CornerEnum.BottomLeft)
            : (atRight ? RoundCorner.CornerEnum.TopRight : RoundCorner.CornerEnum.TopLeft)
        readonly property bool deadPixel: Config.options.interactions.deadPixelWorkaround.enable
        readonly property Item hitArea: interactionLoader.active ? interactionLoader : null

        width: Math.max(rounding + (drawCorner && atRight && deadPixel ? 1 : 0),
            interactive ? Config.options.sidebar.cornerOpen.cornerRegionWidth : 0)
        height: Math.max(rounding + (drawCorner && atBottom && deadPixel ? 1 : 0),
            interactive ? Config.options.sidebar.cornerOpen.cornerRegionHeight : 0)

        Loader {
            active: cornerItem.drawCorner
            anchors {
                top: cornerItem.atBottom ? undefined : parent.top
                bottom: cornerItem.atBottom ? parent.bottom : undefined
                left: cornerItem.atRight ? undefined : parent.left
                right: cornerItem.atRight ? parent.right : undefined
            }
            width: cornerItem.rounding + (cornerItem.atRight && cornerItem.deadPixel ? 1 : 0)
            height: cornerItem.rounding + (cornerItem.atBottom && cornerItem.deadPixel ? 1 : 0)

            sourceComponent: RoundCorner {
                corner: cornerItem.corner
                implicitSize: cornerItem.rounding
                rightVisualMargin: cornerItem.atRight && cornerItem.deadPixel ? 1 : 0
                bottomVisualMargin: cornerItem.atBottom && cornerItem.deadPixel ? 1 : 0
                renderToLayer: false
            }
        }

        Loader {
            id: interactionLoader
            active: cornerItem.interactive
            anchors {
                top: cornerItem.atBottom ? undefined : parent.top
                bottom: cornerItem.atBottom ? parent.bottom : undefined
                left: cornerItem.atRight ? undefined : parent.left
                right: cornerItem.atRight ? parent.right : undefined
            }
            width: Config.options.sidebar.cornerOpen.cornerRegionWidth
            height: Config.options.sidebar.cornerOpen.cornerRegionHeight

            sourceComponent: FocusedScrollMouseArea {
                id: mouseArea

                property bool exactCornerTriggered: false

                hoverEnabled: true

                // In click-to-open mode, the absolute corner can still
                // behave as a small hover fallback. Trigger it once per
                // entry instead of toggling repeatedly while the pointer
                // moves inside the 2 px edge.
                function updateExactCorner(): void {
                    if (
                        Config.options.sidebar.cornerOpen.clickless
                        || !Config.options.sidebar.cornerOpen.clicklessCornerEnd
                    ) {
                        mouseArea.exactCornerTriggered = false
                        return
                    }

                    const verticalOffset =
                        Config.options.sidebar.cornerOpen
                            .clicklessCornerVerticalOffset

                    const correctX =
                        (
                            cornerItem.atRight
                            && mouseArea.mouseX >= mouseArea.width - 2
                        )
                        || (
                            !cornerItem.atRight
                            && mouseArea.mouseX <= 2
                        )

                    const edgeDistance = !cornerItem.atBottom
                        ? mouseArea.mouseY : mouseArea.height - 1 - mouseArea.mouseY
                    const correctY = edgeDistance <= verticalOffset

                    const inExactCorner = correctX && correctY

                    if (
                        inExactCorner
                        && !mouseArea.exactCornerTriggered
                    ) {
                        screenCorners.openCorner(
                            cornerItem.corner
                        )
                        mouseArea.exactCornerTriggered = true
                    } else if (!inExactCorner) {
                        mouseArea.exactCornerTriggered = false
                    }
                }

                onPositionChanged: updateExactCorner()
                onExited: mouseArea.exactCornerTriggered = false

                // Hover means OPEN. It must never close a sidebar simply
                // because the pointer entered the activation region.
                onEntered: {
                    if (Config.options.sidebar.cornerOpen.clickless) {
                        screenCorners.openCorner(
                            cornerItem.corner
                        )
                    } else {
                        mouseArea.updateExactCorner()
                    }
                }

                // Click mode remains a real toggle. If the exact-corner
                // hover fallback already opened it, the following click
                // must not immediately close it again.
                onPressed: {
                    if (
                        Config.options.sidebar.cornerOpen.clickless
                        || mouseArea.exactCornerTriggered
                    ) {
                        screenCorners.openCorner(
                            cornerItem.corner
                        )
                        return
                    }

                    screenCorners.toggleCorner(
                        cornerItem.corner
                    )
                }

                function adjustValue(direction): void {
                    if (!Config.options.sidebar.cornerOpen.valueScroll)
                        return

                    if (!cornerItem.atRight) {
                        const monitor = Brightness.getMonitorForScreen(cornerItem.targetScreen)
                        if (!monitor?.ready)
                            return
                        monitor.setBrightness(Math.max(0, Math.min(1, (monitor.brightness ?? 0) + direction * 0.05)))
                        GlobalStates.osdBrightnessOpen = true
                        return
                    }

                    const audio = Audio.sink?.audio
                    if (!audio)
                        return
                    const volume = audio.volume
                    const nextVolume = volume + direction * (volume < 0.1 ? 0.01 : 0.02)
                    audio.volume = Math.max(0, Math.min(1, nextVolume))
                    GlobalStates.osdVolumeOpen = true
                }

                onScrollDown: adjustValue(-1)
                onScrollUp: adjustValue(1)

                onMovedAway: {
                    mouseArea.exactCornerTriggered = false

                    if (!Config.options.sidebar.cornerOpen.valueScroll)
                        return

                    if (!cornerItem.atRight)
                        GlobalStates.osdBrightnessOpen = false
                    else
                        GlobalStates.osdVolumeOpen = false
                }

                Loader {
                    active: Config.options.sidebar.cornerOpen.visualize
                    anchors.fill: parent
                    sourceComponent: Rectangle {
                        color: Appearance.colors.colPrimary
                    }
                }
            }
        }
    }

    // Both corners on an edge can share a shallow surface. The mask exposes
    // the two hotspots only, so the space between them remains click-through.
    component CornerEdge: PanelWindow {
        id: edge

        required property bool atBottom
        required property bool drawCorners
        required property bool interactive
        required property bool paired
        property bool rightOnly: false

        readonly property bool deadPixel: Config.options.interactions.deadPixelWorkaround.enable
        implicitWidth: Math.max(leftCorner.width, rightCorner.width)
        implicitHeight: Math.max(leftCorner.height, rightCorner.height)
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "quickshell:screenCorners"
        WlrLayershell.layer: WlrLayer.Overlay
        color: "transparent"

        anchors {
            left: edge.paired || !edge.rightOnly
            right: edge.paired || edge.rightOnly
            top: !edge.atBottom
            bottom: edge.atBottom
        }
        margins {
            right: edge.deadPixel && anchors.right ? -1 : 0
            bottom: edge.atBottom && edge.deadPixel ? -1 : 0
        }
        mask: Region {
            Region { item: leftCorner.hitArea }
            Region { item: rightCorner.hitArea }
        }

        CornerItem {
            id: leftCorner
            anchors.left: parent.left
            anchors.top: edge.atBottom ? undefined : parent.top
            anchors.bottom: edge.atBottom ? parent.bottom : undefined
            targetScreen: edge.screen
            atBottom: edge.atBottom
            atRight: false
            drawCorner: edge.drawCorners && (edge.paired || !edge.rightOnly)
            interactive: edge.interactive && (edge.paired || !edge.rightOnly)
        }

        CornerItem {
            id: rightCorner
            anchors.right: parent.right
            anchors.top: edge.atBottom ? undefined : parent.top
            anchors.bottom: edge.atBottom ? parent.bottom : undefined
            targetScreen: edge.screen
            atBottom: edge.atBottom
            atRight: true
            drawCorner: edge.drawCorners && (edge.paired || edge.rightOnly)
            interactive: edge.interactive && (edge.paired || edge.rightOnly)
        }
    }

    component EdgeGroup: Scope {
        id: edgeGroup

        required property var targetScreen
        required property real scale
        required property bool atBottom
        required property bool drawCorners
        required property bool interactive

        readonly property bool enabled: drawCorners || interactive
        readonly property int edgeHeight: Math.max(
            drawCorners ? Appearance.rounding.screenRounding + (atBottom && Config.options.interactions.deadPixelWorkaround.enable ? 1 : 0) : 0,
            interactive ? Config.options.sidebar.cornerOpen.cornerRegionHeight : 0)
        // Keep shared strips under 1 MiB per RGBA buffer. Two small surfaces
        // are cheaper when a tall hotspot spans a wide or high-DPI display.
        readonly property bool paired: targetScreen.width * edgeHeight * scale * scale <= 262144

        LazyLoader {
            active: edgeGroup.enabled
            component: CornerEdge {
                screen: edgeGroup.targetScreen
                atBottom: edgeGroup.atBottom
                drawCorners: edgeGroup.drawCorners
                interactive: edgeGroup.interactive
                paired: edgeGroup.paired
            }
        }

        LazyLoader {
            active: edgeGroup.enabled && !edgeGroup.paired
            component: CornerEdge {
                screen: edgeGroup.targetScreen
                atBottom: edgeGroup.atBottom
                drawCorners: edgeGroup.drawCorners
                interactive: edgeGroup.interactive
                paired: false
                rightOnly: true
            }
        }
    }

    Variants {
        model: Quickshell.screens

        Scope {
            id: monitorScope
            required property var modelData

            readonly property HyprlandMonitor monitor: Hyprland.monitorFor(modelData)
            readonly property bool fullscreen: !!monitor && Hyprland.workspaces.values.some(workspace =>
                workspace.active && workspace.monitor?.name === monitor.name
                && workspace.toplevels.values.some(window => window.wayland?.fullscreen))
            readonly property bool drawCorners: Appearance.rounding.screenRounding > 0
                && (Config.options.appearance.fakeScreenRounding === 1
                    || (Config.options.appearance.fakeScreenRounding === 2 && !fullscreen))
            readonly property bool interactionEnabled: Config.options.sidebar.cornerOpen.enable
                && !fullscreen && !GlobalStates.screenLocked

            EdgeGroup {
                targetScreen: monitorScope.modelData
                scale: monitorScope.monitor?.scale ?? 1
                atBottom: false
                drawCorners: monitorScope.drawCorners
                interactive: monitorScope.interactionEnabled && !Config.options.sidebar.cornerOpen.bottom
            }

            EdgeGroup {
                targetScreen: monitorScope.modelData
                scale: monitorScope.monitor?.scale ?? 1
                atBottom: true
                drawCorners: monitorScope.drawCorners
                interactive: monitorScope.interactionEnabled && Config.options.sidebar.cornerOpen.bottom
            }
        }
    }
}
