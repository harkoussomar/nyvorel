import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common.functions

StyledImage {
    id: image

    property string wallpaperPath: ""
    property int fallbackResolution: 512
    property bool prepareForDisplay: false
    property size displayPixels: Qt.size(0, 0)
    readonly property bool failed: wallpaperPath.length > 0 && failedPath === wallpaperPath
    property string resizedPath: ""
    property string failedPath: ""
    property string displayPath: ""
    property string displayWallpaper: ""
    property string preparedKey: ""
    property string failedDisplayKey: ""
    property int wallpaperRevision: 0
    readonly property string displayKey: prepareForDisplay && wallpaperPath && displayPixels.width > 0 && displayPixels.height > 0
        ? JSON.stringify([wallpaperPath, displayPixels.width, displayPixels.height, wallpaperRevision]) : ""
    readonly property bool useDisplayCopy: prepareForDisplay && (!displayKey || failedDisplayKey !== displayKey)

    source: !wallpaperPath ? ""
        : useDisplayCopy
            ? (displayWallpaper === wallpaperPath ? FileUtils.localFileUrl(displayPath) : "")
        : FileUtils.localFileUrl(resizedPath || wallpaperPath)

    onWallpaperPathChanged: {
        resizedPath = ""
        failedPath = ""
        if (!wallpaperPath) {
            preparedKey = ""
            displayWallpaper = ""
            displayPath = ""
        }
        Qt.callLater(checkFallback)
    }
    onDisplayKeyChanged: Qt.callLater(prepareDisplayImage)
    onStatusChanged: {
        if (status === Image.Error && displayKey && preparedKey === displayKey)
            failedDisplayKey = displayKey
        Qt.callLater(checkFallback)
    }

    function prepareDisplayImage(): void {
        if (!displayKey || displayKey === preparedKey || displayKey === failedDisplayKey || displayResize.running)
            return

        displayResize.requestedKey = displayKey
        displayResize.exec([
            FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/system/nyvorel-wallpaper-image")),
            "--display", String(displayPixels.width), String(displayPixels.height), wallpaperPath
        ])
    }

    FileView {
        path: image.prepareForDisplay && image.wallpaperPath ? FileUtils.localFileUrl(image.wallpaperPath) : ""
        preload: false
        watchChanges: true
        printErrors: false
        onFileChanged: image.wallpaperRevision += 1
    }

    function checkFallback(): void {
        if (status !== Image.Error || !wallpaperPath || failed || resizeImage.running || useDisplayCopy)
            return
        if (resizedPath) {
            failedPath = wallpaperPath
            return
        }

        resizeImage.requestedPath = wallpaperPath
        resizeImage.exec([
            FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/system/nyvorel-wallpaper-image")),
            String(fallbackResolution), wallpaperPath
        ])
    }

    Process {
        id: displayResize
        property string requestedKey: ""
        stdout: StdioCollector { id: displayOutput }

        onExited: exitCode => {
            if (requestedKey !== image.displayKey) {
                Qt.callLater(image.prepareDisplayImage)
                return
            }
            const path = displayOutput.text.trim()
            if (exitCode === 0 && path.startsWith("/")) {
                image.preparedKey = requestedKey
                image.displayPath = path
                image.displayWallpaper = image.wallpaperPath
            } else {
                image.failedDisplayKey = requestedKey
            }
        }
    }

    Process {
        id: resizeImage
        property string requestedPath: ""
        stdout: StdioCollector { id: resizeOutput }

        onExited: exitCode => {
            if (requestedPath !== image.wallpaperPath) {
                Qt.callLater(image.checkFallback)
                return
            }
            const result = resizeOutput.text.trim()
            if (exitCode === 0 && result.startsWith("/"))
                image.resizedPath = result
            else
                image.failedPath = requestedPath
        }
    }
}
