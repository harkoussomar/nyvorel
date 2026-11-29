pragma ComponentBehavior: Bound
import qs
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.utils
import qs.services
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Scope {
    id: root

    property var latestCapture: null
    property string priorPreviewPath: ""
    property var queuedCaptures: []
    property bool previewShown: false
    readonly property string screenshotPreviewDir: (Quickshell.env("XDG_RUNTIME_DIR") || Directories.screenshotTemp) + "/nyvorel-snips"

    function screenByName(name) {
        return Array.from(Quickshell.screens).find(screen => screen.name === name) ?? null;
    }

    function takeCapture(request) {
        const screen = screenByName(request.screenName);
        if (!screen) {
            if (request.source)
                Quickshell.execDetached(["rm", "-f", "--", request.source]);
            Quickshell.execDetached(["notify-send", "-a", "Nyvorel", Translation.tr("The selected display is unavailable")]);
            return;
        }
        const scale = Hyprland.monitorFor(screen)?.scale || screen.devicePixelRatio || 1;
        const x = Math.max(0, Math.min(screen.width - 1, request.x));
        const y = Math.max(0, Math.min(screen.height - 1, request.y));
        const width = Math.min(screen.width - x, request.width);
        const height = Math.min(screen.height - y, request.height);
        if (width < 1 || height < 1) {
            if (request.source)
                Quickshell.execDetached(["rm", "-f", "--", request.source]);
            return;
        }
        const token = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
        const source = request.source;
        const previewPath = `${screenshotPreviewDir}/${token}.png`;
        const command = ScreenshotAction.getCommand(x * scale, y * scale, width * scale, height * scale,
            source, ScreenshotAction.Action.Copy, Config.options.screenSnip.savePath, request.radius * scale,
            { previewPath, delay: request.delay, refreshScreen: request.delay ? screen.name : "" });
        previewShown = false;
        queuedCaptures = [...queuedCaptures, { command, previewPath, screenName: screen.name }];
        Qt.callLater(processNext);
    }

    function processNext() {
        if (captureProcess.running || !queuedCaptures.length)
            return;
        captureProcess.job = queuedCaptures[0];
        queuedCaptures = queuedCaptures.slice(1);
        captureProcess.exec(captureProcess.job.command);
    }

    function previewAction(action) {
        if (!latestCapture)
            return;
        const path = action === "folder" && latestCapture.kind !== "video" ? latestCapture.savedPath : latestCapture.path;
        if (!path)
            return;
        const command = ScreenshotAction.fileAction(path, action);
        if (command.length)
            Quickshell.execDetached(command);
        previewShown = false;
    }

    function presentCapture(result) {
        if (priorPreviewPath)
            Quickshell.execDetached(["rm", "-f", "--", priorPreviewPath]);
        priorPreviewPath = latestCapture?.kind === "video" ? "" : latestCapture?.path ?? "";
        latestCapture = result;
        previewShown = !GlobalStates.regionSelectorOpen;
    }

    Process {
        id: captureProcess
        property var job: null
        stdout: StdioCollector { id: output }
        onExited: (code, status) => {
            let result = null;
            try {
                result = code === 0 && status === 0 ? JSON.parse(output.text) : null;
            } catch (error) {}
            if (result && job && result.path === job.previewPath) {
                root.presentCapture(Object.assign(result, { screenName: job.screenName }));
            } else if (job) {
                Quickshell.execDetached(["rm", "-f", "--", job.previewPath]);
            }
            job = null;
            Qt.callLater(root.processNext);
        }
    }

    Component.onDestruction: {
        const files = [priorPreviewPath, latestCapture?.kind === "video" ? "" : latestCapture?.path,
            captureProcess.job?.previewPath].filter(Boolean);
        if (files.length)
            Quickshell.execDetached(["rm", "-f", "--", ...files]);
    }

    LazyLoader {
        id: capturePreview
        active: root.previewShown
        component: CapturePreview {
            screen: root.screenByName(root.latestCapture?.screenName) ?? Quickshell.screens[0]
            capture: root.latestCapture
            shown: root.previewShown
            onActionRequested: action => root.previewAction(action)
            onDismissed: root.previewShown = false
        }
    }

    GlobalShortcut {
        name: "capturePreviewClick"
        description: "Dismiss the capture preview when clicking outside"
        onPressed: {
            if (root.previewShown)
                Qt.callLater(root.dismissPreviewOutside);
        }
    }

    function dismissPreviewOutside() {
        if (previewShown && capturePreview.item && !capturePreview.item.pointerInside)
            previewShown = false;
    }

    function dismiss() {
        GlobalStates.regionSelectorOpen = false
    }

    property var action: RegionSelection.SnipAction.Copy
    property string selectionMode: "region"
    property bool systemAudio: true
    property bool microphone: false

    RecordingSession {
        id: recording
        onSaved: result => root.presentCapture(result)
    }
    
    Variants {
        model: Quickshell.screens
        delegate: Loader {
            id: regionSelectorLoader
            required property var modelData
            active: GlobalStates.regionSelectorOpen

            sourceComponent: RegionSelection {
                screen: regionSelectorLoader.modelData
                onDismiss: root.dismiss()
                onCaptureRequested: request => root.takeCapture(request)
                onModeSelected: mode => root.selectionMode = mode
                recordingAvailable: !recording.active
                onRecordingRequested: (args, delay, screenName, bounds) => recording.start(args, delay, screenName, bounds)
                onRecordingModeRequested: enabled => root.selectRecordingMode(enabled)
                onTextModeRequested: root.toggleTextMode()
                onColorModeRequested: root.toggleColorMode()
                systemAudio: root.systemAudio
                microphone: root.microphone
                onSystemAudioToggled: root.systemAudio = !root.systemAudio
                onMicrophoneToggled: root.microphone = !root.microphone
                action: root.action
                selectionMode: root.selectionMode
            }
        }
    }

    function screenshot() {
        root.previewShown = false
        root.systemAudio = true
        root.microphone = false
        root.action = RegionSelection.SnipAction.Copy
        root.selectionMode = "region"
        GlobalStates.regionSelectorOpen = true
    }

    function search() {
        root.previewShown = false
        root.action = RegionSelection.SnipAction.Search
        root.selectionMode = "region"
        GlobalStates.regionSelectorOpen = true
    }

    function ocr() {
        root.previewShown = false
        root.action = RegionSelection.SnipAction.CharRecognition
        root.selectionMode = "region"
        GlobalStates.regionSelectorOpen = true
    }

    function selectRecordingMode(enabled) {
        if (enabled && recording.active)
            return;
        if (enabled && root.selectionMode === "window")
            root.selectionMode = "region";
        root.action = enabled ? RegionSelection.SnipAction.Record : RegionSelection.SnipAction.Copy;
    }

    function toggleTextMode() {
        if (root.action === RegionSelection.SnipAction.CharRecognition)
            root.selectRecordingMode(false);
        else
            root.ocr();
    }

    function toggleColorMode() {
        if (root.action === RegionSelection.SnipAction.PickColor) {
            root.selectRecordingMode(false);
        } else {
            root.action = RegionSelection.SnipAction.PickColor;
            root.selectionMode = "region";
        }
    }

    function record(withAudio) {
        if (recording.active) {
            recording.control("stop");
            return;
        }
        root.systemAudio = withAudio;
        root.microphone = false;
        root.action = RegionSelection.SnipAction.Record;
        root.selectionMode = "region";
        root.previewShown = false;
        GlobalStates.regionSelectorOpen = true;
    }

    IpcHandler {
        target: "region"

        function screenshot() {
            root.screenshot()
        }
        function search() {
            root.search()
        }
        function ocr() {
            root.ocr()
        }
        function record() {
            root.record(false)
        }
        function recordWithSound() {
            root.record(true)
        }
    }

    GlobalShortcut {
        name: "regionScreenshot"
        description: "Open screenshot and video controls"
        onPressed: root.screenshot()
    }
    GlobalShortcut {
        name: "regionSearch"
        description: "Searches the selected region"
        onPressed: root.search()
    }
    GlobalShortcut {
        name: "regionOcr"
        description: "Recognizes text in the selected region"
        onPressed: root.ocr()
    }
    GlobalShortcut {
        name: "regionRecord"
        description: "Records the selected region"
        onPressed: root.record(false)
    }
    GlobalShortcut {
        name: "regionRecordWithSound"
        description: "Records the selected region with sound"
        onPressed: root.record(true)
    }
}
