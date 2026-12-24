import "../services"
import QtQuick
import QtMultimedia
import Quickshell.Io

// Instantiated only when the popup needs the active OBS virtual camera.
VideoOutput {
    id: root

    property int captureWidth: 480
    property int captureHeight: 270
    property bool crop: false
    property bool ready: false
    property bool processRunning: true
    property string error: ""
    fillMode: root.crop ? VideoOutput.PreserveAspectCrop : VideoOutput.PreserveAspectFit

    function restartCapture() {
        if (!camera.running)
            return;
        retryTimer.stop();
        stale.stop();
        processRunning = false;
        Qt.callLater(() => {
            root.processRunning = true;
        });
    }

    onCaptureWidthChanged: restartCapture()
    onCaptureHeightChanged: restartCapture()

    Process {
        id: camera
        command: HelperBuild.command("obs", ["camera", String(root.captureWidth), String(root.captureHeight)])
        running: HelperBuild.ready && root.processRunning
        stdout: SplitParser {
            onRead: url => {
                root.error = "";
                player.source = url;
                stale.restart();
            }
        }
        stderr: SplitParser {
            onRead: line => {
                const message = line.trim();
                if (message.length > 0)
                    root.error = message;
            }
        }
        onExited: code => {
            root.ready = false;
            player.source = "";
            stale.stop();
            // Exit 2 means a missing dependency; retrying cannot fix that.
            if (code === 2) {
                root.processRunning = false;
            } else if (code === 1) {
                root.processRunning = false;
                retryTimer.restart();
            }
        }
    }

    MediaPlayer {
        id: player
        videoOutput: root
        autoPlay: true
        onErrorOccurred: {
            root.ready = false;
            root.processRunning = false;
        }
    }

    Connections {
        target: root.videoSink
        function onVideoFrameChanged() {
            const nowReady = camera.running && root.sourceRect.width > 0;
            if (root.ready !== nowReady)
                root.ready = nowReady;
            stale.restart();
        }
    }

    Timer {
        id: retryTimer
        interval: 750
        onTriggered: {
            if (!camera.running)
                root.processRunning = true;
        }
    }

    // Fall back to screenshots if the source disappears or stops producing frames.
    Timer {
        id: stale
        interval: 2500
        onTriggered: {
            root.ready = false;
            if (root.processRunning) {
                root.processRunning = false;
                if (!root.error)
                    root.error = "Camera preview stopped responding";
            }
        }
    }
}
