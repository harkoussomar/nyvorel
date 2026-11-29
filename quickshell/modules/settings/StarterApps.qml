pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

ColumnLayout {
    id: root

    signal backRequested()
    property bool embedded: false
    property bool active: false
    property bool requested: false
    property var apps: []
    property var selected: []
    property bool initialized: false
    property bool canInstall: false
    property bool hasIndex: true
    property bool terminalOpened: false
    property var plan: null
    property string notice: ""
    property bool requestFailed: false
    property string query: ""
    property string filter: "all"
    readonly property bool windowActive: Window.window?.active ?? false
    readonly property bool busy: request.running
    readonly property bool reviewing: plan !== null
    readonly property bool actionable: !busy && canInstall && hasIndex && selected.length > 0
    readonly property var categories: [
        { id: "all", label: "All apps", icon: "apps" },
        { id: "recommended", label: "Recommended", icon: "star" },
        { id: "everyday", label: "Everyday", icon: "home" },
        { id: "documents", label: "Documents", icon: "description" },
        { id: "development", label: "Development", icon: "code" },
        { id: "system", label: "System & audio", icon: "tune" },
        { id: "media", label: "Creative & media", icon: "movie" },
        { id: "capture", label: "Capture", icon: "screen_record" },
        { id: "installed", label: "Installed", icon: "check_circle" }
    ]
    readonly property var visibleApps: apps.filter(app => {
        const term = query.trim().toLowerCase()
        if (term.length) {
            const text = [app.name, Translation.tr(app.description), ...app.packages].join(" ").toLowerCase()
            return text.includes(term)
        }
        if (filter === "recommended")
            return !!app.recommended
        if (filter === "installed")
            return app.installed
        if (filter === "all")
            return app.category !== "base"
        return app.category === filter
    })

    spacing: 12

    function focusEntry(): void {
        if (embedded)
            backButton.forceActiveFocus()
    }

    function run(action, selection = []) {
        if (busy)
            return
        if (action !== "status")
            notice = ""
        requestFailed = false
        request.action = action
        request.resultText = ""
        request.command = ["/usr/bin/python3", FileUtils.trimFileProtocol(
            Quickshell.shellPath("scripts/system/nyvorel-starter")), action, ...selection]
        request.running = true
    }

    function primaryAction() {
        if (!actionable)
            return
        if (reviewing)
            run("launch", selected)
        else
            run("plan", selected)
    }

    function selectRecommended() {
        selected = apps.filter(app => app.recommended && app.available && !app.installed).map(app => app.id)
        plan = null
    }

    function toggleApp(appId) {
        selected = selected.includes(appId)
            ? selected.filter(id => id !== appId) : [...selected, appId]
        plan = null
    }

    function iconFor(app) {
        if (app.iconSource)
            return app.iconSource
        const entry = app.installed && app.desktop
            ? DesktopEntries.byId(app.desktop) ?? DesktopEntries.byId(app.desktop + ".desktop")
            : null
        if (entry?.icon) {
            const source = entry.icon.startsWith("/") ? "file://" + entry.icon
                : Quickshell.iconPath(entry.icon, true)
            if (source)
                return source
        }
        return ""
    }

    function fallbackFor(app) {
        return app.fallback ?? categories.find(category => category.id === app.category)?.icon ?? "apps"
    }

    function downloadLabel(bytes) {
        return bytes === null ? Translation.tr("Download size unavailable")
            : Translation.tr("%1 MiB estimated download").arg((bytes / 1048576).toFixed(1))
    }

    onActiveChanged: {
        if (active && !requested) {
            requested = true
            run("status")
        } else if (active && terminalOpened) {
            statusRefresh.restart()
        }
    }

    onWindowActiveChanged: if (windowActive && active && terminalOpened) statusRefresh.restart()

    Timer {
        id: statusRefresh
        interval: 350
        onTriggered: {
            if (!root.active)
                return
            if (root.busy)
                restart()
            else
                root.run("status")
        }
    }

    Process {
        id: request

        property string action: ""
        property string resultText: ""
        stdout: StdioCollector {
            onStreamFinished: request.resultText = text
        }
        onExited: (exitCode, exitStatus) => {
            try {
                const result = JSON.parse(resultText)
                if (exitCode !== 0)
                    throw new Error(result.error || Translation.tr("Starter could not complete this step."))
                if (action === "status") {
                    root.apps = result.apps
                    root.canInstall = result.canInstall
                    root.hasIndex = result.hasIndex
                    if (!root.initialized) {
                        root.initialized = true
                        root.selectRecommended()
                    } else {
                        const selectable = new Set(result.apps.filter(app => app.available && !app.installed).map(app => app.id))
                        const remaining = root.selected.filter(id => selectable.has(id))
                        if (remaining.length !== root.selected.length) {
                            root.selected = remaining
                            root.plan = null
                            root.notice = remaining.length ? "" : Translation.tr("Your selection is no longer pending. Check Installed to see your apps.")
                        }
                    }
                } else if (action === "plan") {
                    if (!result.targets.length)
                        Qt.callLater(() => root.run("status"))
                    else
                        root.plan = result
                } else {
                    root.plan = null
                    root.terminalOpened = true
                    root.notice = Translation.tr("Continue in Kitty. Installed apps update here when you return.")
                }
            } catch (error) {
                root.requestFailed = true
                root.notice = String(error.message ?? error)
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        visible: root.embedded
        spacing: 10

        StarterButton {
            id: backButton
            text: Translation.tr("Back to About")
            iconName: "arrow_back"
            onClicked: root.backRequested()
        }

        Item { Layout.fillWidth: true }

        StyledText {
            text: Translation.tr("Nyvorel Starter")
            color: Appearance.colors.colSubtext
            font.pixelSize: Appearance.font.pixelSize.smaller
            font.weight: Font.Medium
        }
    }

    StyledText {
        Layout.fillWidth: true
        visible: root.reviewing
        text: Translation.tr("Review your selection")
        color: Appearance.colors.colOnLayer0
        font.pixelSize: Appearance.font.pixelSize.larger
        font.weight: Font.DemiBold
        wrapMode: Text.WordWrap
    }

    RowLayout {
        Layout.fillWidth: true
        visible: !root.reviewing && root.initialized
        spacing: 8

        TextField {
            id: search
            Layout.fillWidth: true
            Layout.minimumWidth: 90
            implicitHeight: 40
            selectByMouse: true
            placeholderText: Translation.tr("Search apps")
            Accessible.name: placeholderText
            color: Appearance.colors.colOnLayer1
            placeholderTextColor: Appearance.colors.colSubtext
            selectionColor: Appearance.colors.colPrimary
            selectedTextColor: Appearance.colors.colOnPrimary
            font.family: Appearance.font.family.main
            leftPadding: 36
            rightPadding: 10
            onTextChanged: root.query = text
            background: Rectangle {
                radius: Appearance.radius.control
                color: Appearance.colors.colLayer1
                border.width: search.activeFocus ? 2 : 1
                border.color: search.activeFocus ? Appearance.colors.colPrimary : Appearance.colors.colLayer0Border

                MaterialSymbol {
                    anchors.left: parent.left
                    anchors.leftMargin: 11
                    anchors.verticalCenter: parent.verticalCenter
                    iconSize: 17
                    text: "search"
                    color: Appearance.colors.colSubtext
                }
            }
        }

        StyledComboBox {
            Layout.fillWidth: false
            Layout.preferredWidth: Math.min(174, root.width * 0.44)
            buttonRadius: Appearance.radius.control
            colBackground: Appearance.colors.colLayer1
            colBackgroundHover: Appearance.colors.colLayer1Hover
            colBackgroundActive: Appearance.colors.colLayer1Active
            outlined: true
            model: root.categories.map(category => Translation.tr(category.label))
            displayText: root.query.trim().length ? Translation.tr("All apps") : currentText
            Accessible.name: Translation.tr("App category")
            onActivated: index => {
                search.clear()
                root.filter = root.categories[index].id
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        visible: !root.reviewing && root.initialized
        spacing: 4

        StyledText {
            Layout.fillWidth: true
            text: Translation.tr("%1 selected").arg(root.selected.length)
            color: Appearance.colors.colOnLayer0
            font.pixelSize: Appearance.font.pixelSize.smaller
            font.weight: Font.DemiBold
        }

        StarterButton {
            text: Translation.tr("Reset picks")
            enabled: !root.busy
            onClicked: root.selectRecommended()
        }

        StarterButton {
            text: Translation.tr("Clear")
            enabled: root.selected.length > 0 && !root.busy
            onClicked: root.selected = []
        }
    }

    Text {
        Layout.fillWidth: true
        visible: text.length > 0
        text: root.notice || (!root.hasIndex
            ? Translation.tr("Arch package lists are unavailable. Update Arch and try again.")
            : root.initialized && !root.canInstall
                ? Translation.tr("Installing apps requires pacman, Kitty, and sudo.")
                : "")
        color: Appearance.colors.colSubtext
        font.family: Appearance.font.family.main
        font.pixelSize: 12
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        Accessible.role: Accessible.StaticText
    }

    GridView {
        id: appList

        readonly property int columns: width >= 620 ? 2 : 1

        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !root.reviewing && root.initialized
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        cellWidth: Math.floor((width - 4) / columns)
        cellHeight: 64
        model: root.visibleApps
        onModelChanged: positionViewAtBeginning()
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        delegate: ItemDelegate {
            id: appRow

            required property var modelData
            required property int index
            readonly property var app: modelData
            readonly property bool picked: root.selected.includes(app.id)
            width: appList.cellWidth - 6
            height: appList.cellHeight - 4
            leftPadding: 12
            rightPadding: 12
            hoverEnabled: true
            activeFocusOnTab: enabled
            enabled: app.available && !app.installed && app.category !== "base" && !root.busy
            Accessible.role: Accessible.CheckBox
            Accessible.name: app.name
            Accessible.description: Translation.tr(app.description)
            Accessible.checkable: true
            Accessible.checked: picked
            onClicked: root.toggleApp(app.id)
            Keys.onReturnPressed: if (enabled) clicked()
            onActiveFocusChanged: if (activeFocus) appList.positionViewAtIndex(index, GridView.Contain)

            background: Rectangle {
                radius: Appearance.radius.control
                color: appRow.picked ? ColorUtils.transparentize(Appearance.colors.colPrimaryContainer, 0.40)
                    : appRow.hovered ? Appearance.colors.colLayer1Hover : Appearance.colors.colLayer1
                border.width: appRow.activeFocus ? 2 : 0
                border.color: Appearance.colors.colPrimary
            }

            contentItem: RowLayout {
                spacing: 10
                Item {
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    MaterialSymbol {
                        anchors.centerIn: parent
                        visible: appIcon.status !== Image.Ready
                        text: root.fallbackFor(appRow.app)
                        color: Appearance.colors.colPrimary
                        iconSize: 21
                    }
                    IconImage {
                        id: appIcon
                        anchors.fill: parent
                        source: root.iconFor(appRow.app)
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    StyledText {
                        Layout.fillWidth: true
                        text: appRow.app.name
                        color: Appearance.colors.colOnLayer0
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: Translation.tr(appRow.app.description)
                        color: Appearance.colors.colSubtext
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                }
                Text {
                    visible: appRow.app.installed || !appRow.app.available || appRow.app.category === "base"
                    text: appRow.app.installed ? Translation.tr("Installed")
                        : appRow.app.category === "base" ? Translation.tr("Base app") : Translation.tr("Unavailable")
                    color: Appearance.colors.colSubtext
                    font.family: Appearance.font.family.main
                    font.pixelSize: 11
                }
                MaterialSymbol {
                    visible: appRow.app.available && !appRow.app.installed && appRow.app.category !== "base"
                    text: appRow.picked ? "check_box" : "check_box_outline_blank"
                    fill: appRow.picked ? 1 : 0
                    color: appRow.picked ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
                    iconSize: 22
                }
            }
        }

        Text {
            anchors.centerIn: parent
            width: parent.width - 16
            horizontalAlignment: Text.AlignHCenter
            visible: appList.count === 0
            text: root.query.trim().length
                ? Translation.tr("No matching apps. Try a different search.")
                : Translation.tr("No apps in this view. Choose another category.")
            color: Appearance.colors.colSubtext
            wrapMode: Text.WordWrap
            font.family: Appearance.font.family.main
        }
    }

    ScrollView {
        id: reviewScroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: root.reviewing
        contentWidth: availableWidth
        clip: true

        ColumnLayout {
            width: reviewScroll.availableWidth
            spacing: 8

            Text {
                Layout.fillWidth: true
                text: root.downloadLabel(root.plan?.downloadBytes ?? null)
                font.family: Appearance.font.family.main
                color: Appearance.colors.colPrimary
                font.pixelSize: 16
                font.weight: Font.DemiBold
                wrapMode: Text.WordWrap
            }
            Text {
                Layout.fillWidth: true
                text: Translation.tr("Arch refreshes its package lists and may upgrade other packages. The estimate uses your current lists; pacman shows the final transaction before you confirm.")
                color: Appearance.colors.colSubtext
                font.family: Appearance.font.family.main
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }
            Repeater {
                model: root.reviewing ? root.apps.filter(app => root.selected.includes(app.id)) : []
                delegate: Text {
                    required property var modelData
                    Layout.fillWidth: true
                    color: Appearance.colors.colOnLayer0
                    font.family: Appearance.font.family.main
                    font.pixelSize: 13
                    text: "✓  " + modelData.name
                    wrapMode: Text.WordWrap
                }
            }
        }
    }

    Text {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !root.initialized
        text: root.busy ? Translation.tr("Checking your installed apps…") : ""
        color: Appearance.colors.colSubtext
        font.family: Appearance.font.family.main
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.WordWrap
    }

    RowLayout {
        Layout.fillWidth: true
        visible: root.embedded || root.reviewing || root.requestFailed || !root.hasIndex
        spacing: 8
        StarterButton {
            visible: root.reviewing || root.requestFailed || !root.hasIndex
            text: root.reviewing ? Translation.tr("Edit selection")
                : Translation.tr("Retry")
            enabled: !root.busy
            onClicked: {
                if (root.reviewing) {
                    root.plan = null
                } else {
                    root.notice = ""
                    root.run("status")
                }
            }
        }
        Item { Layout.fillWidth: true }
        StarterButton {
            visible: root.embedded
            primary: true
            text: Translation.tr(root.reviewing ? "Open installer" : "Review selection")
            iconName: root.reviewing ? "terminal" : "arrow_forward"
            enabled: root.actionable
            onClicked: root.primaryAction()
        }
    }

    component StarterButton: Button {
        id: actionButton
        property string iconName: ""
        property bool primary: false
        readonly property color foreground: primary ? Appearance.colors.colOnPrimary : Appearance.colors.colOnLayer0
        implicitHeight: primary ? 40 : 36
        leftPadding: 12
        rightPadding: 12
        opacity: enabled ? 1 : 0.55
        contentItem: RowLayout {
            spacing: 6
            MaterialSymbol {
                visible: actionButton.iconName.length > 0
                text: actionButton.iconName
                iconSize: 17
                color: actionButton.foreground
            }
            StyledText {
                text: actionButton.text
                color: actionButton.foreground
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.Medium
                horizontalAlignment: Text.AlignHCenter
            }
        }
        background: Rectangle {
            radius: Appearance.radius.control
            color: actionButton.primary
                ? (actionButton.hovered ? Appearance.colors.colPrimaryHover : Appearance.colors.colPrimary)
                : actionButton.down || actionButton.hovered ? Appearance.colors.colLayer1Hover : Appearance.colors.colLayer1
            border.width: actionButton.activeFocus ? 2 : 0
            border.color: actionButton.primary ? Appearance.colors.colOnPrimary : Appearance.colors.colPrimary
        }
    }
}
