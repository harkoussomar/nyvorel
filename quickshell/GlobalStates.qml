import qs.modules.common
import qs.services
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
pragma Singleton
pragma ComponentBehavior: Bound

Singleton {
    id: root
    property bool barOpen: true
    property string searchAttachedScreen: ""
    property bool crosshairOpen: false
    property bool sidebarLeftOpen: false
    property bool sidebarRightOpen: false
    property string activeBarPopup: ""
    property string activeBarPopupScreenName: ""
    property bool syncingBarPopup: false
    property var barPopupPresentation: null
    property var queuedBarPopupPresentation: null

    function requestBarPopupPresentation(popup) {
        if (!root.barPopupPresentation || root.barPopupPresentation === popup) {
            root.queuedBarPopupPresentation = null
            root.barPopupPresentation = popup
        } else {
            root.queuedBarPopupPresentation = popup
        }
    }

    function releaseBarPopupPresentation(popup) {
        if (root.queuedBarPopupPresentation === popup)
            root.queuedBarPopupPresentation = null
        if (root.barPopupPresentation === popup) {
            const next = root.queuedBarPopupPresentation
            root.barPopupPresentation = next
            root.queuedBarPopupPresentation = null
        }
    }

    function barPopupScreen(screenName) {
        return screenName || Hyprland.focusedMonitor?.name || ""
    }
    function isBarPopupOpen(id, screenName) {
        return root.activeBarPopup === id && root.activeBarPopupScreenName === screenName
    }
    IpcHandler {
        target: "networkOperations"
        function open(): void { root.openBarPopup("network") }
        function close(): void { root.closeBarPopup("network") }
        function toggle(): void { root.toggleBarPopup("network") }
    }
    function openBarPopup(id, screenName) {
        const owner = root.barPopupScreen(screenName)
        if (root.isBarPopupOpen(id, owner)) return
        root.syncingBarPopup = true
        root.activeBarPopupScreenName = owner
        root.activeBarPopup = id
        root.sidebarLeftOpen = id === "operations"
        root.sidebarRightOpen = id === "controls"
        root.syncingBarPopup = false
    }
    function closeBarPopup(id, screenName) {
        if (root.activeBarPopup !== id ||
            (screenName && root.activeBarPopupScreenName !== screenName)) return
        root.syncingBarPopup = true
        root.activeBarPopup = ""
        root.activeBarPopupScreenName = ""
        if (id === "operations") root.sidebarLeftOpen = false
        if (id === "controls") root.sidebarRightOpen = false
        root.syncingBarPopup = false
    }
    function toggleBarPopup(id, screenName) {
        const owner = root.barPopupScreen(screenName)
        if (root.isBarPopupOpen(id, owner)) root.closeBarPopup(id, owner)
        else root.openBarPopup(id, owner)
    }
    onSidebarLeftOpenChanged: {
        if (root.syncingBarPopup) return
        if (root.sidebarLeftOpen) root.openBarPopup("operations")
        else root.closeBarPopup("operations")
    }
    property bool mediaControlsOpen: false
    property string mediaControlsScreenName: ""
    property bool osdBrightnessOpen: false
    property bool osdVolumeOpen: false
    property bool oskOpen: false
    property bool overlayOpen: false
    property bool overviewOpen: false
    property bool regionSelectorOpen: false
    property bool searchOpen: false
    property bool screenLocked: false
    property bool screenLockContainsCharacters: false
    property bool screenUnlockFailed: false
    property bool sessionOpen: false
    property bool superDown: false
    property bool superReleaseMightTrigger: true
    property bool wallpaperPickerOpen: false
    property bool archRemoteOpen: false
    property bool backupRecoveryOpen: false

    // Arch Remote is a full-screen layer-shell surface, but region snipping
    // should see only the centered visible modal card.
    property string archRemoteScreenName: ""
    property real archRemoteRegionX: 0
    property real archRemoteRegionY: 0
    property real archRemoteRegionWidth: 0
    property real archRemoteRegionHeight: 0

    // Track the wallpaper preview as a shell-owned capture surface.
    property string wallpaperPickerScreenName: ""
    property string wallpaperPreviewPath: ""
    property real wallpaperPickerRegionX: 0
    property real wallpaperPickerRegionY: 0
    property real wallpaperPickerRegionWidth: 0
    property real wallpaperPickerRegionHeight: 0
    property bool workspaceShowNumbers: false

    onSidebarRightOpenChanged: {
        if (!root.syncingBarPopup) {
            if (root.sidebarRightOpen) root.openBarPopup("controls")
            else root.closeBarPopup("controls")
        }
        if (GlobalStates.sidebarRightOpen) {
            Notifications.timeoutAll();
            Notifications.markAllRead();
        }
    }

    GlobalShortcut {
        name: "workspaceNumber"
        description: "Hold to show workspace numbers, release to show icons"

        onPressed: {
            root.superDown = true
        }
        onReleased: {
            root.superDown = false
        }
    }

    // >>> SHELL-SURFACE-MANAGER-V1 >>>
    //
    // One source of truth for major user-facing shell surfaces.
    // Settings is a native ApplicationWindow and is intentionally excluded.
    // Polkit is a system-blocking surface and is intentionally excluded.
    readonly property var exclusiveSurfaceIds: [
        "wallpaperPicker",
        "archRemote",
        "backupRecovery",
        "cheatsheet",
        "overview",
        "session"
    ]

    property string activeExclusiveSurface: ""
    property bool exclusiveSurfaceSyncing: false

    // Exact monitor-local rectangles exported by shell-owned surfaces.
    property var captureRegions: ({})

    function exclusiveSurfaceActive(id) {
        return root.activeExclusiveSurface === id
    }

    function exclusiveSurfaceLabel(id) {
        switch (id) {
        case "wallpaperPicker": return "Wallpaper picker"
        case "archRemote": return "Arch Remote"
        case "backupRecovery": return "Backup & Recovery"
        case "cheatsheet": return "Cheatsheet"
        case "overview": return "Overview / Search"
        case "session": return "Session"
        default: return id
        }
    }

    function hasExclusiveBoolean(id) {
        return [
            "wallpaperPicker",
            "archRemote",
            "backupRecovery",
            "overview",
            "session"
        ].includes(id)
    }

    function setExclusiveBoolean(id, value) {
        switch (id) {
        case "wallpaperPicker":
            root.wallpaperPickerOpen = value
            break
        case "archRemote":
            root.archRemoteOpen = value
            break
        case "backupRecovery":
            root.backupRecoveryOpen = value
            break
        case "overview":
            root.overviewOpen = value
            break
        case "session":
            root.sessionOpen = value
            break
        }
    }

    function openExclusiveSurface(id) {
        if (!root.exclusiveSurfaceIds.includes(id))
            return
        if ((id === "archRemote" && !OptionalServices.archRemote.enabled)
            || (id === "backupRecovery" && !OptionalServices.backupRecovery.enabled))
            return

        root.exclusiveSurfaceSyncing = true

        for (const candidate of root.exclusiveSurfaceIds) {
            if (
                candidate !== id
                && root.hasExclusiveBoolean(candidate)
            ) {
                root.setExclusiveBoolean(candidate, false)
            }
        }

        root.activeExclusiveSurface = id

        if (root.hasExclusiveBoolean(id))
            root.setExclusiveBoolean(id, true)

        root.exclusiveSurfaceSyncing = false
    }

    function closeExclusiveSurface(id, force) {
        const forced = force === true

        // Region Selector is a capture overlay, not a competing primary
        // surface. Keep the current modal rendered during capture.
        if (
            !forced
            && root.regionSelectorOpen
            && root.activeExclusiveSurface === id
        ) {
            return
        }

        root.exclusiveSurfaceSyncing = true

        if (root.hasExclusiveBoolean(id))
            root.setExclusiveBoolean(id, false)

        if (root.activeExclusiveSurface === id)
            root.activeExclusiveSurface = ""

        root.exclusiveSurfaceSyncing = false
        root.clearCaptureRegion(id)
    }

    function toggleExclusiveSurface(id) {
        if (root.activeExclusiveSurface === id)
            root.closeExclusiveSurface(id, false)
        else
            root.openExclusiveSurface(id)
    }

    function closeAllExclusiveSurfaces(force) {
        root.exclusiveSurfaceSyncing = true

        for (const candidate of root.exclusiveSurfaceIds) {
            if (root.hasExclusiveBoolean(candidate))
                root.setExclusiveBoolean(candidate, false)
        }

        root.activeExclusiveSurface = ""
        root.exclusiveSurfaceSyncing = false

        if (force === true)
            root.captureRegions = ({})
    }

    function handleExclusiveBooleanChanged(id, value) {
        if (root.exclusiveSurfaceSyncing)
            return

        // Focus can move to Region Selector while the source modal is still
        // supposed to be captured. Undo focus-loss closes during that window.
        if (
            !value
            && root.regionSelectorOpen
            && root.activeExclusiveSurface === id
        ) {
            root.exclusiveSurfaceSyncing = true
            root.setExclusiveBoolean(id, true)
            root.exclusiveSurfaceSyncing = false
            return
        }

        if (value) {
            root.openExclusiveSurface(id)
            return
        }

        if (root.activeExclusiveSurface === id)
            root.activeExclusiveSurface = ""

        root.clearCaptureRegion(id)
    }

    // >>> SNIP-GEOMETRY-V2.3-LIVE >>>
    function registerCaptureRegion(
        id,
        screenName,
        x,
        y,
        width,
        height,
        priority,
        label,
        captureOutset
    ) {
        if (
            !screenName
            || width <= 0
            || height <= 0
        ) {
            root.clearCaptureRegion(id)
            return
        }

        const previous = root.captureRegions[id]
        if (
            previous
            && previous.screenName === screenName
            && previous.x === x
            && previous.y === y
            && previous.width === width
            && previous.height === height
            && previous.priority === (priority ?? 100)
            && previous.label === (label || root.exclusiveSurfaceLabel(id))
            && previous.captureOutset === Math.max(0, captureOutset ?? 0)
        ) return

        const next = ({})

        for (const key in root.captureRegions)
            next[key] = root.captureRegions[key]

        next[id] = {
            id: id,
            screenName: screenName,
            x: x,
            y: y,
            width: width,
            height: height,
            priority: priority ?? 100,
            label: label || root.exclusiveSurfaceLabel(id),
            captureOutset: Math.max(0, captureOutset ?? 0)
        }

        root.captureRegions = next
    }

    function clearCaptureRegion(id) {
        if (!root.captureRegions[id])
            return

        const next = ({})

        for (const key in root.captureRegions) {
            if (key !== id)
                next[key] = root.captureRegions[key]
        }

        root.captureRegions = next
    }

    function syncWallpaperPickerCaptureRegion() {
        if (
            root.wallpaperPickerOpen
            && root.wallpaperPickerScreenName.length > 0
            && root.wallpaperPickerRegionWidth > 0
            && root.wallpaperPickerRegionHeight > 0
        ) {
            root.registerCaptureRegion(
                "wallpaperPicker",
                root.wallpaperPickerScreenName,
                root.wallpaperPickerRegionX,
                root.wallpaperPickerRegionY,
                root.wallpaperPickerRegionWidth,
                root.wallpaperPickerRegionHeight,
                160,
                "Wallpaper picker",
                4
            )
        } else {
            root.clearCaptureRegion("wallpaperPicker")
        }
    }

    function syncArchRemoteCaptureRegion() {
        if (
            root.archRemoteOpen
            && root.archRemoteScreenName.length > 0
            && root.archRemoteRegionWidth > 0
            && root.archRemoteRegionHeight > 0
        ) {
            root.registerCaptureRegion(
                "archRemote",
                root.archRemoteScreenName,
                root.archRemoteRegionX,
                root.archRemoteRegionY,
                root.archRemoteRegionWidth,
                root.archRemoteRegionHeight,
                160,
                "Arch Remote",
                4
            )
        } else {
            root.clearCaptureRegion("archRemote")
        }
    }

    onWallpaperPickerOpenChanged: {
        root.handleExclusiveBooleanChanged(
            "wallpaperPicker",
            root.wallpaperPickerOpen
        )
        root.syncWallpaperPickerCaptureRegion()
    }

    onArchRemoteOpenChanged: {
        root.handleExclusiveBooleanChanged(
            "archRemote",
            root.archRemoteOpen
        )
        root.syncArchRemoteCaptureRegion()
    }

    onBackupRecoveryOpenChanged:
        root.handleExclusiveBooleanChanged(
            "backupRecovery",
            root.backupRecoveryOpen
        )


    onOverviewOpenChanged:
        root.handleExclusiveBooleanChanged(
            "overview",
            root.overviewOpen
        )

    onSessionOpenChanged:
        root.handleExclusiveBooleanChanged(
            "session",
            root.sessionOpen
        )

    onWallpaperPickerScreenNameChanged:
        root.syncWallpaperPickerCaptureRegion()
    onWallpaperPickerRegionXChanged:
        root.syncWallpaperPickerCaptureRegion()
    onWallpaperPickerRegionYChanged:
        root.syncWallpaperPickerCaptureRegion()
    onWallpaperPickerRegionWidthChanged:
        root.syncWallpaperPickerCaptureRegion()
    onWallpaperPickerRegionHeightChanged:
        root.syncWallpaperPickerCaptureRegion()

    onArchRemoteScreenNameChanged:
        root.syncArchRemoteCaptureRegion()
    onArchRemoteRegionXChanged:
        root.syncArchRemoteCaptureRegion()
    onArchRemoteRegionYChanged:
        root.syncArchRemoteCaptureRegion()
    onArchRemoteRegionWidthChanged:
        root.syncArchRemoteCaptureRegion()
    onArchRemoteRegionHeightChanged:
        root.syncArchRemoteCaptureRegion()

    IpcHandler {
        target: "shellSurfaceManagerV1"

        function ping(): void {}

        function closeAll(): void {
            root.closeAllExclusiveSurfaces(true)
        }
    }
    // <<< SHELL-SURFACE-MANAGER-V1 <<<

}
