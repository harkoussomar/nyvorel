pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Wayland
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services

PanelWindow {
    id: root

    required property var capture
    property bool shown: false
    readonly property bool pointerInside: hover.hovered
    signal actionRequested(string action)
    signal dismissed()

    readonly property bool video: capture?.kind === "video"
    readonly property string thumbnailPath: video ? capture.thumbnail ?? "" : capture?.path ?? ""
    readonly property string primaryAction: video ? "play" : "annotate"
    readonly property bool saved: video || !!capture?.savedPath

    visible: shown && !!capture?.path
        && (thumbnailPath === "" || thumbnail.status === Image.Ready || thumbnail.status === Image.Error)
    implicitWidth: Math.min(400, Math.max(1, (screen?.width ?? 432) - 32))
    implicitHeight: content.implicitHeight
    anchors { bottom: true; right: true }
    margins { bottom: 16; right: 16 }
    exclusiveZone: 0
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell:capturePreview"

    Timer {
        interval: 13000
        running: root.shown && !hover.hovered
        onTriggered: root.dismissed()
    }

    CaptureSurface {
        id: card
        anchors.fill: parent
        border.width: 0
        layer.enabled: true
        layer.effect: OpacityMask {
            maskSource: Rectangle { width: card.width; height: card.height; radius: card.radius }
        }

        HoverHandler { id: hover }

        ColumnLayout {
            id: content
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: implicitHeight
            spacing: 0

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(248, Math.max(88, Math.round(root.width * aspect)))
                visible: root.video || (root.thumbnailPath !== "" && thumbnail.status !== Image.Error)
                clip: true
                readonly property real aspect: thumbnail.status === Image.Ready && thumbnail.implicitWidth > 0
                    ? thumbnail.implicitHeight / thumbnail.implicitWidth : 9 / 16

                Image {
                    id: thumbnail
                    anchors.fill: parent
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    sourceSize.width: 800
                    sourceSize.height: 500
                    source: FileUtils.localFileUrl(root.thumbnailPath)
                }

                CaptureSurface {
                    visible: root.video
                    anchors.centerIn: parent
                    width: 42
                    height: 42

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "play_arrow"
                        iconSize: 22
                        color: Appearance.material.textPrimary
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.actionRequested(root.primaryAction)
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.margins: Appearance.spacing.sm
                spacing: Appearance.spacing.xxs

                CaptureButton {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 38
                    highlighted: true
                    showLabel: root.width >= 260
                    iconName: root.video ? "play_arrow" : "edit"
                    text: root.video ? Translation.tr("Play recording") : Translation.tr("Open in editor")
                    onClicked: root.actionRequested(root.primaryAction)
                }

                Repeater {
                    model: root.video ? [
                        { key: "folder", icon: "folder_open", label: Translation.tr("Open folder"), available: true },
                        { key: "copyPath", icon: "link", label: Translation.tr("Copy file path"), available: true }
                    ] : [
                        { key: "copy", icon: "content_copy", label: Translation.tr("Copy image"), available: true },
                        { key: "ocr", icon: "text_select_start", label: Translation.tr("Copy text"), available: true },
                        { key: "folder", icon: "folder_open", label: Translation.tr("Open folder"), available: root.saved },
                        { key: "lens", icon: "image_search", label: Translation.tr("Google Lens"), available: true }
                    ]
                    delegate: CaptureButton {
                        required property var modelData
                        Layout.minimumWidth: 32
                        Layout.preferredWidth: root.width < 300 ? 34 : 38
                        visible: modelData.available
                        showLabel: false
                        iconName: modelData.icon
                        text: modelData.label
                        onClicked: root.actionRequested(modelData.key)
                    }
                }
            }
        }
    }

    Rectangle {
        anchors.fill: card
        radius: card.radius
        color: "transparent"
        border.width: 1
        border.color: Appearance.material.chromeBorder
    }
}
