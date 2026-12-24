package helper

import (
	"bufio"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/gorilla/websocket"
)

var obsOutputs = map[string]string{"Record": "recording", "Stream": "streaming", "VirtualCam": "camera"}

func obsSettings() obj {
	value, _ := readJSON(cachePath("obs-settings.json"))
	settings := dict(value)
	return obj{"flipHorizontal": truth(settings["flipHorizontal"])}
}

func setOBSFlip(value bool) obj {
	settings := obj{"flipHorizontal": value}
	saveJSON(cachePath("obs-settings.json"), settings, 0600)
	return settings
}

type obsMessage struct {
	Op   int `json:"op"`
	Data obj `json:"d"`
}

type obsView struct {
	capture       bool
	visible       bool
	width, height int
}

func newOBSView() obsView {
	return obsView{width: 480, height: 270}
}

func (v *obsView) apply(command string) {
	switch command {
	case "0", "1":
		v.capture = command == "1"
	case "capture 0", "capture 1":
		v.capture = command == "capture 1"
	case "visible 0", "visible 1":
		v.visible = command == "visible 1"
	default:
		fields := strings.Fields(command)
		if len(fields) != 3 || fields[0] != "size" {
			return
		}
		width, widthErr := strconv.Atoi(fields[1])
		height, heightErr := strconv.Atoi(fields[2])
		if widthErr == nil && heightErr == nil && width >= 16 && height >= 16 && width <= 4096 && height <= 4096 {
			v.width, v.height = width, height
		}
	}
}

func (v obsView) dimensions() (int, int) {
	if v.width <= 0 || v.height <= 0 {
		return 480, 270
	}
	return v.width, v.height
}

func obsDigest(s string) string {
	sum := sha256.Sum256([]byte(s))
	return base64.StdEncoding.EncodeToString(sum[:])
}

func connectOBS() (*websocket.Conn, error) {
	dir, err := os.UserConfigDir()
	if err != nil {
		return nil, err
	}
	file, err := os.ReadFile(filepath.Join(dir, "obs-studio/plugin_config/obs-websocket/config.json"))
	if err != nil {
		return nil, err
	}
	var config struct {
		Port     int    `json:"server_port"`
		Password string `json:"server_password"`
	}
	if err := json.Unmarshal(file, &config); err != nil {
		return nil, err
	}
	dialer := websocket.Dialer{HandshakeTimeout: 3 * time.Second}
	ws, _, err := dialer.Dial(fmt.Sprintf("ws://127.0.0.1:%d", config.Port), nil)
	if err != nil {
		return nil, err
	}
	ws.SetReadDeadline(time.Now().Add(3 * time.Second))
	var msg obsMessage
	if err := ws.ReadJSON(&msg); err != nil || msg.Op != 0 {
		ws.Close()
		return nil, fmt.Errorf("missing OBS hello")
	}
	// Subscribe only to scene and output changes.
	identify := obj{"rpcVersion": 1, "eventSubscriptions": 4 | 64}
	if auth, ok := msg.Data["authentication"].(obj); ok {
		secret := obsDigest(config.Password + text(auth, "salt"))
		identify["authentication"] = obsDigest(secret + text(auth, "challenge"))
	}
	ws.SetWriteDeadline(time.Now().Add(3 * time.Second))
	if ws.WriteJSON(obsMessage{1, identify}) != nil || ws.ReadJSON(&msg) != nil || msg.Op != 2 {
		ws.Close()
		return nil, fmt.Errorf("OBS identification failed")
	}
	ws.SetReadDeadline(time.Time{})
	ws.SetWriteDeadline(time.Time{})
	return ws, nil
}

// Only explicit start/stop commands are accepted; never replay one after reconnecting.
func obsControl(command string) string {
	for output := range obsOutputs {
		if command == "Start"+output || command == "Stop"+output {
			return output
		}
	}
	return ""
}

// OBS uses inconsistent casing between request and event names
// (GetVirtualCamStatus vs VirtualcamStateChanged), so match case-insensitively.
func obsEventOutput(event string) string {
	prefix, ok := strings.CutSuffix(event, "StateChanged")
	if !ok {
		return ""
	}
	for output := range obsOutputs {
		if strings.EqualFold(prefix, output) {
			return output
		}
	}
	return ""
}

func obsRequestID(name string, sequence int) string {
	return name + ":" + strconv.Itoa(sequence)
}

func obsRequestName(id string) string {
	if index := strings.LastIndexByte(id, ':'); index > 0 {
		if _, err := strconv.Atoi(id[index+1:]); err == nil {
			return id[:index]
		}
	}
	return id
}

func obs() int {
	commands := make(chan string, 64)
	done := make(chan struct{})
	defer close(done)
	go func() {
		defer close(commands)
		scanner := bufio.NewScanner(os.Stdin)
		for scanner.Scan() {
			select {
			case commands <- scanner.Text():
			case <-done:
				return
			}
		}
	}()
	view := newOBSView()
	delay := 500 * time.Millisecond
	for {
		if ws, err := connectOBS(); err == nil {
			delay = 500 * time.Millisecond
			quit := watchOBS(ws, commands, &view)
			ws.Close()
			if quit {
				return 0
			}
		}
		// Report the disconnect promptly, then retry quickly at first so an OBS
		// restart does not leave the module disconnected for up to 10 seconds.
		emit(obj{"status": obj{}})
		select {
		case command, ok := <-commands:
			if !ok {
				return 0
			}
			view.apply(command)
			delay = 500 * time.Millisecond
			continue
		case <-time.After(delay):
		}
		delay = min(delay*2, 5*time.Second)
	}
}

func watchOBS(ws *websocket.Conn, commands <-chan string, view *obsView) bool {
	messages := make(chan obsMessage)
	done := make(chan struct{})
	defer close(done)
	go func() {
		defer close(messages)
		for {
			var msg obsMessage
			if ws.ReadJSON(&msg) != nil {
				return
			}
			select {
			case messages <- msg:
			case <-done:
				return
			}
		}
	}()
	var writeErr error
	sequence := 0
	request := func(name string, args obj) string {
		if writeErr != nil {
			return ""
		}
		sequence++
		id := obsRequestID(name, sequence)
		data := obj{"requestType": name, "requestId": id}
		if args != nil {
			data["requestData"] = args
		}
		ws.SetWriteDeadline(time.Now().Add(3 * time.Second))
		writeErr = ws.WriteJSON(obsMessage{6, data})
		if writeErr == nil {
			ws.SetWriteDeadline(time.Time{})
			return id
		}
		return ""
	}
	for output := range obsOutputs {
		request("Get"+output+"Status", nil)
	}
	request("GetCurrentProgramScene", nil)
	request("GetVideoSettings", nil)
	state := obj{}
	var nextFrame <-chan time.Time
	var nextStats <-chan time.Time
	pendingID := ""
	for writeErr == nil {
		// No timers when hidden. Never queue another frame while OBS is busy.
		if view.capture && text(state, "scene") != "" && pendingID == "" && nextFrame == nil {
			nextFrame = time.After(0)
		}
		if view.visible && nextStats == nil && (truth(state["recording"]) || truth(state["streaming"])) {
			nextStats = time.After(time.Second)
		}
		select {
		case command, ok := <-commands:
			if !ok {
				return true
			}
			wasCapture, oldWidth, oldHeight := view.capture, view.width, view.height
			view.apply(command)
			if view.capture && !wasCapture {
				request("GetVideoSettings", nil)
			}
			if view.capture && (view.width != oldWidth || view.height != oldHeight) {
				nextFrame = nil
			}
			if !view.capture {
				nextFrame = nil
				pendingID = ""
			}
			if !view.visible {
				nextStats = nil
			}
			if obsControl(command) != "" {
				request(command, nil)
			}
		case <-nextFrame:
			nextFrame = nil
			width, height := view.dimensions()
			pendingID = request("GetSourceScreenshot", obj{"sourceName": state["scene"], "imageFormat": "jpg", "imageWidth": width, "imageHeight": height, "imageCompressionQuality": 75})
		case <-nextStats:
			nextStats = nil
			if view.visible {
				if truth(state["recording"]) {
					request("GetRecordStatus", nil)
				}
				if truth(state["streaming"]) {
					request("GetStreamStatus", nil)
				}
			}
		case msg, ok := <-messages:
			if !ok {
				return false
			}
			d := msg.Data
			if msg.Op == 5 {
				event := text(d, "eventType")
				switch event {
				case "CurrentProgramSceneChanged", "SceneNameChanged", "SceneListChanged":
					request("GetCurrentProgramScene", nil)
				default:
					if output := obsEventOutput(event); output != "" {
						request("Get"+output+"Status", nil)
					}
				}
				continue
			}
			if msg.Op != 7 {
				continue
			}
			name := text(d, "requestType")
			id := text(d, "requestId")
			if name == "" && pendingID != "" && id == pendingID {
				name = "GetSourceScreenshot"
			}
			if name == "" {
				name = obsRequestName(id)
			}
			result := dict(d["responseData"])
			requestStatus := dict(d["requestStatus"])
			success := truth(requestStatus["result"])
			if output := obsControl(name); output != "" {
				emit(obj{"command": name, "success": success, "comment": strings.TrimSpace(text(requestStatus, "comment"))})
				request("Get"+output+"Status", nil)
				continue
			}
			if !success {
				if (name == "GetSourceScreenshot" || (name == "" && pendingID != "")) && (id == "" || pendingID == "" || id == pendingID) {
					pendingID = ""
					if view.capture && text(state, "scene") != "" {
						nextFrame = time.After(time.Second)
					}
				}
				continue
			}
			switch name {
			case "GetSourceScreenshot":
				if pendingID != "" && (id == "" || id == pendingID) {
					pendingID = ""
					if view.capture {
						if image := text(result, "imageData"); image != "" {
							emit(obj{"frame": image})
							nextFrame = time.After(500 * time.Millisecond)
						} else {
							nextFrame = time.After(time.Second)
						}
					}
				}
				continue
			case "GetVideoSettings":
				state["outputWidth"] = num(result["outputWidth"])
				state["outputHeight"] = num(result["outputHeight"])
				if den := num(result["fpsDenominator"]); den > 0 {
					state["video"] = fmt.Sprintf("%v×%v %.4g fps", result["outputWidth"], result["outputHeight"], num(result["fpsNumerator"])/den)
				}
			case "GetCurrentProgramScene":
				state["scene"] = text(result, "currentProgramSceneName")
			default:
				output := strings.TrimSuffix(strings.TrimPrefix(name, "Get"), "Status")
				if key := obsOutputs[output]; key != "" {
					state[key] = truth(result["outputActive"])
				}
				switch output {
				case "Record":
					state["paused"] = truth(result["outputPaused"])
					state["recordingDuration"] = num(result["outputDuration"])
					state["recordingBytes"] = num(result["outputBytes"])
				case "Stream":
					state["streamingDuration"] = num(result["outputDuration"])
					state["streamingBytes"] = num(result["outputBytes"])
					state["streamingSkipped"] = num(result["outputSkippedFrames"])
					state["streamingTotal"] = num(result["outputTotalFrames"])
					state["reconnecting"] = truth(result["outputReconnecting"])
				}
			}
			emit(obj{"status": state})
		}
	}
	return false
}
