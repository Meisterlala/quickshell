pragma ComponentBehavior: Bound

import ".."
import "../components"
import "../services"
import QtQuick
import QtQuick.Controls.impl as Controls
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import Quickshell.Widgets

Rectangle {
    id: root

    required property var barWindow
    required property bool moduleVisible
    readonly property bool present: moduleVisible && SystemTray.items.values.some(item => item.id === "obs")
    property var status: ({})
    property string frame: ""
    property bool pinned: false
    property bool preview: false
    property bool floating: false
    property bool floatPositioned: false
    property bool interacting: false
    property string interactionMode: ""
    property point interactionLastGlobal: Qt.point(0, 0)
    property real interactionDx: 0
    property real interactionDy: 0
    property int interactionStartWidth: 0
    property int interactionStartHeight: 0
    property int interactionStartX: 0
    property int interactionStartY: 0
    property int floatX: 0
    property int floatY: 0
    property int floatWidth: 480
    property int floatHeight: 270
    property bool floatingVideo: false
    property var floatingVideoScreens: ({})
    property bool floatingCameraReady: false
    property var floatingCameraScreens: ({})
    readonly property var targetScreen: barWindow && barWindow.screen ? barWindow.screen : Quickshell.screens.length ? Quickshell.screens[0] : null
    readonly property int screenX: targetScreen ? targetScreen.x : 0
    readonly property int screenY: targetScreen ? targetScreen.y : 0
    readonly property int screenWidth: targetScreen ? targetScreen.width : 1920
    readonly property int screenHeight: targetScreen ? targetScreen.height : 1080
    readonly property string floatScreenName: {
        if (!floating)
            return "";
        const centerX = floatX + floatWidth / 2;
        const centerY = floatY + floatHeight / 2;
        for (let i = 0; i < Quickshell.screens.length; ++i) {
            const screen = Quickshell.screens[i];
            if (centerX >= screen.x && centerX < screen.x + screen.width && centerY >= screen.y && centerY < screen.y + screen.height)
                return screen.name;
        }
        return targetScreen ? targetScreen.name : "";
    }
    readonly property var projector: preview || floating ? ToplevelManager.toplevels.values.find(window =>
        (window.appId === "obs" || window.appId === "com.obsproject.Studio") && window.title === "Projector - Program") ?? null : null
    readonly property bool video: preview && !!projector && stream.hasContent && !stream.failed
    readonly property bool cameraReady: cameraLoader.active && !!cameraLoader.item && cameraLoader.item.ready
    readonly property string cameraError: cameraLoader.active && cameraLoader.item ? cameraLoader.item.error : ""
    readonly property bool screenshots: connected && ((preview && !video && !cameraReady) || (floating && !floatingVideo && !floatingCameraReady))
    readonly property bool connected: status.scene !== undefined
    property string pendingCommand: ""
    property string commandError: ""
    readonly property real pixelRatio: barWindow && barWindow.screen && barWindow.screen.devicePixelRatio > 0 ? barWindow.screen.devicePixelRatio : 1
    readonly property var captureSize: root.computeCaptureSize()
    readonly property int captureWidth: captureSize.width
    readonly property int captureHeight: captureSize.height
    readonly property var outputs: [
        { label: status.paused ? "Paused" : "Recording", active: !!status.recording, tint: status.paused ? theme.yellow : theme.red },
        { label: "Streaming", active: !!status.streaming, tint: theme.green },
        { label: "Live Cam", active: !!status.camera, tint: theme.sky }
    ]
    readonly property var activeOutputs: outputs.filter(output => output.active)
    readonly property color accent: activeOutputs.length ? activeOutputs[0].tint : connected ? theme.text : theme.overlay1

    function computeCaptureSize() {
        const aspect = previewAspect();
        const ratio = Math.max(1, root.pixelRatio);
        const maxLong = Math.min(960, 640 * ratio);
        const maxPixels = maxLong * maxLong * 9 / 16;
        let width = Math.sqrt(maxPixels * aspect);
        let height = width / aspect;
        if (width > maxLong) {
            width = maxLong;
            height = width / aspect;
        }
        if (height > maxLong) {
            height = maxLong;
            width = height * aspect;
        }
        return {
            width: Math.max(2, Math.min(maxLong, Math.round(width / 2) * 2)),
            height: Math.max(2, Math.min(maxLong, Math.round(height / 2) * 2))
        };
    }

    function hoverPreviewHeight(width) {
        return Math.round(Math.max(120, Math.min(360, width / previewAspect())));
    }

    function initialFloatSize() {
        const aspect = previewAspect();
        let width = 480;
        let height = width / aspect;
        if (height > 480) {
            height = 480;
            width = height * aspect;
        }
        if (height < 112) {
            height = 112;
            width = height * aspect;
        }
        return {
            width: Math.max(2, Math.round(width / 2) * 2),
            height: Math.max(2, Math.round(height / 2) * 2)
        };
    }

    function formatDuration(milliseconds) {
        const seconds = Math.max(0, Math.floor((Number(milliseconds) || 0) / 1000));
        const hours = Math.floor(seconds / 3600);
        const minutes = Math.floor((seconds % 3600) / 60);
        const remainder = seconds % 60;
        const tail = String(minutes).padStart(2, "0") + ":" + String(remainder).padStart(2, "0");
        return hours > 0 ? hours + ":" + tail : tail;
    }

    function formatBytes(bytes) {
        const value = Number(bytes) || 0;
        if (value >= 1073741824)
            return (value / 1073741824).toFixed(2) + " GB";
        if (value >= 1048576)
            return Math.round(value / 1048576) + " MB";
        if (value > 0)
            return Math.round(value / 1024) + " KB";
        return "";
    }

    function streamBitrate() {
        const duration = Number(root.status.streamingDuration) || 0;
        const bytes = Number(root.status.streamingBytes) || 0;
        if (duration < 1000 || bytes <= 0)
            return "";
        const kbps = Math.round(bytes * 8 / (duration / 1000) / 1000);
        return kbps >= 1000 ? (kbps / 1000).toFixed(1) + " Mb/s" : kbps + " kb/s";
    }

    function outputKeyFor(command) {
        const output = command.startsWith("Start") ? command.slice(5) : command.startsWith("Stop") ? command.slice(4) : "";
        if (output === "Record")
            return "recording";
        if (output === "Stream")
            return "streaming";
        if (output === "VirtualCam")
            return "camera";
        return "";
    }

    function finishPending() {
        pendingCommand = "";
        commandTimer.stop();
    }

    function reconcilePending() {
        if (pendingCommand.length === 0)
            return;
        const key = outputKeyFor(pendingCommand);
        const expected = pendingCommand.startsWith("Start");
        if (key.length > 0 && status[key] === expected)
            finishPending();
    }

    function desktopBounds() {
        let minX = 0;
        let minY = 0;
        let maxX = screenWidth;
        let maxY = screenHeight;
        let found = false;
        for (let i = 0; i < Quickshell.screens.length; ++i) {
            const screen = Quickshell.screens[i];
            if (!found) {
                minX = screen.x;
                minY = screen.y;
                maxX = screen.x + screen.width;
                maxY = screen.y + screen.height;
                found = true;
            } else {
                minX = Math.min(minX, screen.x);
                minY = Math.min(minY, screen.y);
                maxX = Math.max(maxX, screen.x + screen.width);
                maxY = Math.max(maxY, screen.y + screen.height);
            }
        }
        return { minX, minY, maxX, maxY };
    }

    function clampFloat() {
        const bounds = desktopBounds();
        const availableWidth = Math.max(2, bounds.maxX - bounds.minX);
        const availableHeight = Math.max(2, bounds.maxY - bounds.minY);
        if (floatWidth > availableWidth || floatHeight > availableHeight) {
            const scale = Math.min(availableWidth / floatWidth, availableHeight / floatHeight);
            floatWidth = Math.max(2, Math.round(floatWidth * scale));
            floatHeight = Math.max(2, Math.round(floatHeight * scale));
        }
        if (!floatPositioned && targetScreen) {
            floatX = targetScreen.x + targetScreen.width - floatWidth - 24;
            floatY = targetScreen.y + Math.min(54, Math.max(0, targetScreen.height - floatHeight));
            floatPositioned = true;
        }
        floatX = Math.max(bounds.minX, Math.min(bounds.maxX - floatWidth, floatX));
        floatY = Math.max(bounds.minY, Math.min(bounds.maxY - floatHeight, floatY));
    }

    function toggleFloating() {
        if (!present)
            return;
        floating = !floating;
        if (!floating)
            return;
        if (!floatPositioned) {
            const size = initialFloatSize();
            floatWidth = size.width;
            floatHeight = size.height;
        }
        clampFloat();
    }

    function previewAspect() {
        const outputWidth = Number(root.status.outputWidth) || 0;
        const outputHeight = Number(root.status.outputHeight) || 0;
        if (outputWidth > 0 && outputHeight > 0)
            return outputWidth / outputHeight;
        return 16 / 9;
    }

    function commitFloatSize() {
        clampFloat();
    }

    function setFloatingVideo(owner, ready) {
        const next = Object.assign({}, floatingVideoScreens);
        if (ready)
            next[owner] = true;
        else
            delete next[owner];
        floatingVideoScreens = next;
        floatingVideo = Object.keys(next).length > 0;
    }

    function setFloatingCamera(owner, ready) {
        const next = Object.assign({}, floatingCameraScreens);
        if (ready)
            next[owner] = true;
        else
            delete next[owner];
        floatingCameraScreens = next;
        floatingCameraReady = Object.keys(next).length > 0;
    }

    function resizeFloat(dx, dy, edges, startWidth, startHeight, startX, startY) {
        const aspect = previewAspect();
        const bounds = desktopBounds();
        const horizontal = edges.includes("left") || edges.includes("right");
        const vertical = edges.includes("top") || edges.includes("bottom");
        let width = startWidth;
        if (horizontal && vertical) {
            const widthFromX = edges.includes("right") ? startWidth + dx : startWidth - dx;
            const heightFromY = edges.includes("bottom") ? startHeight + dy : startHeight - dy;
            width = Math.abs(dx) / startWidth >= Math.abs(dy) / startHeight ? widthFromX : heightFromY * aspect;
        } else if (horizontal) {
            width = edges.includes("right") ? startWidth + dx : startWidth - dx;
        } else if (vertical) {
            width = (edges.includes("bottom") ? startHeight + dy : startHeight - dy) * aspect;
        }
        const minWidth = Math.max(200, 112 * aspect);
        let maxWidth = Infinity;
        if (edges.includes("right"))
            maxWidth = Math.min(maxWidth, bounds.maxX - startX);
        if (edges.includes("left"))
            maxWidth = Math.min(maxWidth, startX + startWidth - bounds.minX);
        if (edges.includes("bottom"))
            maxWidth = Math.min(maxWidth, (bounds.maxY - startY) * aspect);
        if (edges.includes("top"))
            maxWidth = Math.min(maxWidth, (startY + startHeight - bounds.minY) * aspect);
        if (!horizontal) {
            const centerX = startX + startWidth / 2;
            maxWidth = Math.min(maxWidth, 2 * (centerX - bounds.minX), 2 * (bounds.maxX - centerX));
        }
        if (!vertical) {
            const centerY = startY + startHeight / 2;
            maxWidth = Math.min(maxWidth, 2 * (centerY - bounds.minY) * aspect, 2 * (bounds.maxY - centerY) * aspect);
        }
        width = Math.max(minWidth, Math.min(maxWidth, width));
        const height = width / aspect;
        let x = startX;
        let y = startY;
        if (edges.includes("left"))
            x = startX + startWidth - width;
        else if (!edges.includes("right"))
            x = startX + (startWidth - width) / 2;
        if (edges.includes("top"))
            y = startY + startHeight - height;
        else if (!edges.includes("bottom"))
            y = startY + (startHeight - height) / 2;
        floatX = Math.round(x);
        floatY = Math.round(y);
        floatWidth = Math.round(width);
        floatHeight = Math.round(height);
    }

    function beginInteraction(mode, globalPoint) {
        interacting = true;
        interactionMode = mode;
        interactionLastGlobal = globalPoint;
        interactionDx = 0;
        interactionDy = 0;
        interactionStartWidth = floatWidth;
        interactionStartHeight = floatHeight;
        interactionStartX = floatX;
        interactionStartY = floatY;
    }

    function continueInteraction(globalPoint) {
        if (!interacting)
            return;
        const dx = globalPoint.x - interactionLastGlobal.x;
        const dy = globalPoint.y - interactionLastGlobal.y;
        interactionLastGlobal = globalPoint;
        if (interactionMode === "move") {
            const bounds = desktopBounds();
            floatX = Math.max(bounds.minX, Math.min(bounds.maxX - floatWidth, floatX + dx));
            floatY = Math.max(bounds.minY, Math.min(bounds.maxY - floatHeight, floatY + dy));
        } else {
            interactionDx += dx;
            interactionDy += dy;
            resizeFloat(interactionDx, interactionDy, interactionMode, interactionStartWidth, interactionStartHeight, interactionStartX, interactionStartY);
        }
    }

    function endInteraction() {
        if (!interacting)
            return;
        if (interactionMode !== "" && interactionMode !== "move")
            commitFloatSize();
        interacting = false;
        interactionMode = "";
    }

    function writeClient(command) {
        if (client.running)
            client.write(command + "\n");
    }

    function syncClient() {
        root.writeClient("size " + root.captureWidth + " " + root.captureHeight);
        root.writeClient("visible " + (root.preview ? 1 : 0));
        root.writeClient("capture " + (root.screenshots ? 1 : 0));
    }

    Theme { id: theme }
    visible: present
    implicitWidth: 42
    implicitHeight: 34
    radius: 8
    color: theme.alpha(accent, hover.hovered ? 0.22 : 0.09)
    border.color: theme.alpha(accent, 0.25)

    Controls.IconImage {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: root.activeOutputs.length ? -2 : 0
        width: 24
        height: 24
        source: "../assets/obs.svg"
        color: root.accent
    }

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 3
        spacing: 3
        Repeater {
            model: root.activeOutputs
            Rectangle {
                required property var modelData
                width: 6
                height: 3
                radius: 1.5
                color: modelData.tint
            }
        }
    }

    Process {
        id: client
        command: HelperBuild.command("obs")
        running: root.present && HelperBuild.ready
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => {
                const message = JSON.parse(line);
                if (message.command !== undefined) {
                    if (!message.success) {
                        root.finishPending();
                        root.commandError = message.comment && message.comment.length > 0 ? message.comment : "OBS rejected " + message.command;
                        clearError.restart();
                    }
                } else if (message.status !== undefined) {
                    if (message.status.scene === undefined)
                        root.finishPending();
                    if (message.status.scene !== root.status.scene)
                        root.frame = "";
                    root.status = message.status;
                    root.reconcilePending();
                } else if (root.screenshots && message.frame) {
                    root.frame = message.frame;
                }
            }
        }
        onStarted: root.syncClient()
        onExited: {
            root.finishPending();
            root.status = ({});
        }
    }

    Timer {
        id: clearError
        interval: 4000
        onTriggered: root.commandError = ""
    }

    Timer {
        id: commandTimer
        interval: 10000
        onTriggered: {
            if (root.pendingCommand.length === 0)
                return;
            root.commandError = "OBS did not confirm " + root.pendingCommand;
            clearError.restart();
            root.finishPending();
        }
    }

    function updateHover() {
        if (present && (hover.hovered || popupHover.hovered || pinned)) {
            hideDelay.stop();
            preview = true;
        } else {
            hideDelay.restart();
        }
    }

    HoverHandler {
        id: hover
        onHoveredChanged: root.updateHover()
    }
    TapHandler {
        acceptedButtons: Qt.LeftButton
        onTapped: {
            root.pinned = !root.pinned;
            root.updateHover();
        }
    }
    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: root.toggleFloating()
    }
    Timer {
        id: hideDelay
        interval: 300
        onTriggered: {
            if (!hover.hovered && !popupHover.hovered && !root.pinned)
                root.preview = false;
        }
    }
    onPresentChanged: {
        if (!present) {
            pinned = false;
            preview = false;
            floating = false;
            interacting = false;
            floatingVideo = false;
            floatingVideoScreens = ({});
            floatingCameraReady = false;
            floatingCameraScreens = ({});
            finishPending();
        }
    }
    onScreenXChanged: if (floating) clampFloat()
    onScreenYChanged: if (floating) clampFloat()
    onScreenWidthChanged: if (floating) clampFloat()
    onScreenHeightChanged: if (floating) clampFloat()
    onPreviewChanged: root.writeClient("visible " + (preview ? 1 : 0))
    onScreenshotsChanged: {
        root.writeClient("capture " + (screenshots ? 1 : 0));
        if (!screenshots)
            frame = "";
    }
    onCaptureWidthChanged: root.writeClient("size " + captureWidth + " " + captureHeight)
    onCaptureHeightChanged: root.writeClient("size " + captureWidth + " " + captureHeight)

    BarPopup {
        barWindow: root.barWindow
        anchorItem: root
        shown: root.preview
        onVisibleChanged: {
            if (!visible) {
                root.preview = false;
                root.pinned = false;
            }
        }
        implicitWidth: content.width + 28
        implicitHeight: content.implicitHeight + 28

        PopupSurface {
            anchors.fill: parent
            HoverHandler {
                id: popupHover
                onHoveredChanged: root.updateHover()
            }

            Column {
                id: content
                x: 14
                y: 14
                width: 480
                spacing: 12

                Item {
                    width: parent.width
                    height: 26

                    Rectangle {
                        id: flipButton
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 26
                        height: 26
                        radius: 8
                        color: ObsSettings.flipHorizontal ? theme.alpha(theme.sky, flipHover.hovered ? 0.36 : 0.26) : flipHover.hovered ? theme.surface2 : theme.alpha(theme.surface0, 0.75)
                        border.width: 1
                        border.color: ObsSettings.flipHorizontal ? theme.alpha(theme.sky, 0.55) : theme.alpha(theme.text, flipHover.hovered ? 0.16 : 0.08)
                        Behavior on color {
                            ColorAnimation { duration: 120 }
                        }
                        Behavior on border.color {
                            ColorAnimation { duration: 120 }
                        }

                        Controls.IconImage {
                            anchors.centerIn: parent
                            width: 16
                            height: 16
                            source: "../assets/flip-horizontal.svg"
                            color: ObsSettings.flipHorizontal ? theme.sky : theme.subtext0
                        }
                        HoverHandler {
                            id: flipHover
                            cursorShape: Qt.PointingHandCursor
                        }
                        TapHandler {
                            onTapped: ObsSettings.toggleFlip()
                        }
                        ThemeTooltip {
                            visible: flipHover.hovered
                            text: ObsSettings.flipHorizontal ? "Disable horizontal flip" : "Flip preview horizontally"
                        }
                    }
                    Rectangle {
                        id: cameraButton
                        anchors.left: flipButton.right
                        anchors.leftMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: 26
                        height: 26
                        radius: 8
                        color: root.floating ? theme.alpha(theme.sky, cameraHover.hovered ? 0.36 : 0.26) : cameraHover.hovered ? theme.surface2 : theme.alpha(theme.surface0, 0.75)
                        border.width: 1
                        border.color: root.floating ? theme.alpha(theme.sky, 0.55) : theme.alpha(theme.text, cameraHover.hovered ? 0.16 : 0.08)
                        Behavior on color {
                            ColorAnimation { duration: 120 }
                        }
                        Behavior on border.color {
                            ColorAnimation { duration: 120 }
                        }

                        Controls.IconImage {
                            anchors.centerIn: parent
                            width: 16
                            height: 16
                            source: "../assets/camera-video.svg"
                            color: root.floating ? theme.sky : theme.subtext0
                        }
                        HoverHandler {
                            id: cameraHover
                            cursorShape: Qt.PointingHandCursor
                        }
                        TapHandler {
                            onTapped: root.toggleFloating()
                        }
                        ThemeTooltip {
                            visible: cameraHover.hovered
                            text: root.floating ? "Close floating preview" : "Open floating preview"
                        }
                    }
                    Text {
                        id: videoSettings
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.connected && root.status.video ? "Out: " + root.status.video : ""
                        color: theme.subtext0
                        font.family: theme.fontFamily
                        font.pixelSize: 12
                    }
                    Text {
                        anchors.left: cameraButton.right
                        anchors.leftMargin: 12
                        anchors.right: videoSettings.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.connected ? root.status.scene || "No program scene" : "WebSocket disconnected"
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: theme.text
                        font.family: theme.fontFamily
                        font.bold: true
                        font.pixelSize: 15
                    }
                }

                Rectangle {
                    width: parent.width
                    height: root.connected || root.video ? root.hoverPreviewHeight(width) : 66
                    radius: 8
                    color: theme.alpha(theme.crust, 0.3)
                    border.color: root.activeOutputs.length ? theme.alpha(root.accent, 0.9) : theme.alpha(theme.text, 0.1)
                    Behavior on border.color {
                        ColorAnimation { duration: 120 }
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: !root.frame && !root.video && !root.cameraReady
                        text: root.connected ? "Waiting for preview…" : "OBS → Tools → WebSocket Server Settings\nEnable WebSocket server"
                        horizontalAlignment: Text.AlignHCenter
                        color: theme.subtext0
                        font.family: theme.fontFamily
                        font.pixelSize: 12
                    }
                    Item {
                        id: popupPreviewContent
                        anchors.fill: parent
                        transform: Scale {
                            origin.x: popupPreviewContent.width / 2
                            origin.y: popupPreviewContent.height / 2
                            xScale: ObsSettings.flipHorizontal ? -1 : 1
                        }

                        Image {
                            anchors.fill: parent
                            source: root.frame
                            cache: false
                            asynchronous: true
                            retainWhileLoading: true
                            fillMode: Image.PreserveAspectFit
                        }
                        Loader {
                            id: cameraLoader
                            anchors.fill: parent
                            active: root.preview && !root.video && root.status.camera === true
                            visible: root.cameraReady
                            sourceComponent: ObsCamera {
                                captureWidth: root.captureWidth
                                captureHeight: root.captureHeight
                            }
                        }
                        ScreencopyView {
                            id: stream
                            property bool failed: false
                            anchors.centerIn: parent
                            constraintSize: Qt.size(parent.width, parent.height)
                            captureSource: root.preview ? root.projector : null
                            live: !!root.projector && root.preview
                            onCaptureSourceChanged: failed = false
                            onStopped: failed = true
                            visible: root.video
                        }
                    }
                }

                Row {
                    visible: root.connected
                    spacing: 9
                    Repeater {
                        model: ["Record", "Stream", "VirtualCam"]
                        Rectangle {
                            id: chip
                            required property string modelData
                            required property int index
                            readonly property var output: root.outputs[index]
                            readonly property string command: (output.active ? "Stop" : "Start") + modelData
                            readonly property bool pending: root.pendingCommand.endsWith(modelData)
                            readonly property bool locked: root.pendingCommand.length > 0
                            width: (content.width - 2 * parent.spacing) / 3
                            height: 28
                            radius: 7
                            opacity: locked && !pending ? 0.4 : 1
                            color: button.pressed ? theme.alpha(output.tint, 0.36) : pending ? theme.alpha(output.tint, 0.24) : output.active ? theme.alpha(output.tint, 0.16) : button.containsMouse && !locked ? theme.surface2 : theme.surface0
                            border.color: pending ? output.tint : button.containsMouse && !locked ? output.tint : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: chip.pending ? (root.pendingCommand.startsWith("Start") ? "Starting" : "Stopping") : chip.output.label
                                opacity: chip.pending ? 0.85 : 1
                                color: chip.pending ? chip.output.tint : chip.output.active || button.containsMouse ? chip.output.tint : theme.overlay1
                                font.family: theme.fontFamily
                                font.pixelSize: 12
                            }
                            MouseArea {
                                id: button
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                enabled: root.connected && !root.pendingCommand && root.status.recording !== undefined && root.status.streaming !== undefined && root.status.camera !== undefined
                                onClicked: {
                                    root.commandError = "";
                                    root.pendingCommand = chip.command;
                                    commandTimer.restart();
                                    client.write(chip.command + "\n");
                                }
                            }
                            ThemeTooltip {
                                visible: button.containsMouse && !button.pressed
                                text: (chip.output.active ? "Stop " : "Start ") + (chip.index === 2 ? "virtual camera" : chip.output.label.toLowerCase())
                            }
                        }
                    }
                }
                Column {
                    width: parent.width
                    spacing: 4
                    visible: root.connected && (root.status.recording === true || root.status.streaming === true)
                    Item {
                        width: parent.width
                        height: 16
                        visible: root.status.recording === true
                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Recording"
                            color: root.status.paused ? theme.yellow : theme.red
                            font.family: theme.fontFamily
                            font.pixelSize: 12
                        }
                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 14
                            Text {
                                text: root.status.paused ? "Paused" : root.formatDuration(root.status.recordingDuration)
                                color: root.status.paused ? theme.yellow : theme.text
                                font.family: theme.fontFamily
                                font.pixelSize: 12
                            }
                            Text {
                                text: root.formatBytes(root.status.recordingBytes)
                                color: theme.subtext0
                                font.family: theme.fontFamily
                                font.pixelSize: 12
                                visible: text.length > 0
                            }
                        }
                    }
                    Item {
                        width: parent.width
                        height: 16
                        visible: root.status.streaming === true
                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Streaming"
                            color: root.status.reconnecting ? theme.yellow : theme.green
                            font.family: theme.fontFamily
                            font.pixelSize: 12
                        }
                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 14
                            Text {
                                text: root.status.reconnecting ? "Reconnecting" : root.formatDuration(root.status.streamingDuration)
                                color: root.status.reconnecting ? theme.yellow : theme.text
                                font.family: theme.fontFamily
                                font.pixelSize: 12
                            }
                            Text {
                                text: root.streamBitrate()
                                color: theme.subtext0
                                font.family: theme.fontFamily
                                font.pixelSize: 12
                                visible: text.length > 0
                            }
                            Text {
                                text: (Number(root.status.streamingSkipped) || 0) + " skipped"
                                color: theme.subtext0
                                font.family: theme.fontFamily
                                font.pixelSize: 12
                            }
                        }
                    }
                }
                Text {
                    visible: root.commandError !== "" || root.cameraError !== ""
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: root.commandError || root.cameraError
                    color: theme.red
                    font.family: theme.fontFamily
                    font.pixelSize: 12
                }
            }
        }
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: floatingWindow
            required property var modelData
            readonly property int localX: root.floatX - modelData.x
            readonly property int localY: root.floatY - modelData.y
            readonly property int clipX: Math.max(0, localX)
            readonly property int clipY: Math.max(0, localY)
            readonly property int clipWidth: Math.max(0, Math.min(modelData.width, localX + root.floatWidth) - clipX)
            readonly property int clipHeight: Math.max(0, Math.min(modelData.height, localY + root.floatHeight) - clipY)
            readonly property bool touchesScreen: root.floating && clipWidth > 0 && clipHeight > 0

            screen: modelData
            visible: root.floating
            color: "transparent"
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusionMode: ExclusionMode.Ignore
            mask: Region {
                x: root.interacting ? 0 : clipX
                y: root.interacting ? 0 : clipY
                width: root.interacting ? modelData.width : clipWidth
                height: root.interacting ? modelData.height : clipHeight
                radius: 6
            }
        // Reuse the existing screen-share-excluded layer namespace so the preview cannot recurse into OBS captures.
        WlrLayershell.namespace: "quickshell-notifications"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.aboveWindows: true
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        ClippingRectangle {
            id: floatingFrame
            visible: root.floating
            x: localX
            y: localY
            width: root.floatWidth
            height: root.floatHeight
            radius: 6
            color: theme.alpha(theme.crust, 0.97)
            border.width: 2
            border.color: theme.alpha(root.accent, 0.9)
            contentUnderBorder: true

            Item {
                id: floatingPreviewContent
                anchors.fill: parent
                transform: Scale {
                    origin.x: floatingPreviewContent.width / 2
                    origin.y: floatingPreviewContent.height / 2
                    xScale: ObsSettings.flipHorizontal ? -1 : 1
                }

                Loader {
                    id: floatingCameraLoader
                    property bool cameraReady: active && !!item && item.ready
                    anchors.fill: parent
                    active: root.floating && !root.floatingVideo && root.status.camera === true && (touchesScreen || root.interacting)
                    visible: touchesScreen && cameraReady
                    sourceComponent: ObsCamera {
                        crop: true
                        captureWidth: root.captureWidth
                        captureHeight: root.captureHeight
                    }
                    onCameraReadyChanged: root.setFloatingCamera(modelData.name, active && cameraReady)
                }

                ScreencopyView {
                    id: floatStream
                    property bool failed: false
                    readonly property bool streamActive: root.floating && !!root.projector && (touchesScreen || root.interacting)
                    property bool streamReady: streamActive && hasContent && !failed
                    anchors.centerIn: parent
                    constraintSize: Qt.size(parent.width, parent.height)
                    captureSource: streamActive ? root.projector : null
                    live: streamActive
                    onCaptureSourceChanged: failed = false
                    onStopped: failed = true
                    onStreamReadyChanged: root.setFloatingVideo(modelData.name, streamReady)
                    Component.onCompleted: root.setFloatingVideo(modelData.name, streamReady)
                    visible: touchesScreen && streamReady
                }

                Image {
                    anchors.fill: parent
                    source: root.frame
                    cache: false
                    asynchronous: true
                    retainWhileLoading: true
                    fillMode: Image.PreserveAspectCrop
                    visible: touchesScreen && !floatStream.streamReady && !floatingCameraLoader.cameraReady
                }

            }

        }

        MouseArea {
            id: floatingInput
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            hoverEnabled: true
            z: 10

            function surfacePoint(mouse) {
                return floatingInput.mapToItem(floatingWindow.contentItem, mouse.x, mouse.y);
            }
            function edgeAt(point) {
                const left = point.x - localX;
                const top = point.y - localY;
                const right = localX + root.floatWidth - point.x;
                const bottom = localY + root.floatHeight - point.y;
                const edges = [];
                if (left <= 8)
                    edges.push("left");
                if (right <= 8)
                    edges.push("right");
                if (top <= 8)
                    edges.push("top");
                if (bottom <= 8)
                    edges.push("bottom");
                return edges.length ? edges.join(" ") : "move";
            }
            function cursorFor(mode) {
                switch (mode) {
                case "left":
                case "right":
                    return Qt.SizeHorCursor;
                case "top":
                case "bottom":
                    return Qt.SizeVerCursor;
                case "left top":
                case "right bottom":
                    return Qt.SizeFDiagCursor;
                case "right top":
                case "left bottom":
                    return Qt.SizeBDiagCursor;
                case "move":
                    return Qt.SizeAllCursor;
                default:
                    return Qt.ArrowCursor;
                }
            }
            function globalPoint(point) {
                return Qt.point(modelData.x + point.x, modelData.y + point.y);
            }
            onPositionChanged: mouse => {
                const point = surfacePoint(mouse);
                if (root.interacting) {
                    root.continueInteraction(globalPoint(point));
                    cursorShape = cursorFor(root.interactionMode);
                    return;
                }
                cursorShape = cursorFor(edgeAt(point));
            }
            onPressed: mouse => {
                const point = surfacePoint(mouse);
                const mode = edgeAt(point);
                root.beginInteraction(mode, globalPoint(point));
                cursorShape = cursorFor(mode);
            }
            onReleased: mouse => {
                root.endInteraction();
                cursorShape = cursorFor(edgeAt(surfacePoint(mouse)));
            }
            onCanceled: {
                root.endInteraction();
                cursorShape = Qt.ArrowCursor;
            }
        }

        HoverHandler {
            blocking: false
            onPointChanged: {
                if (root.interacting && point && (point.pressedButtons & Qt.LeftButton) === 0)
                    root.endInteraction();
            }
        }
    }
}
}
