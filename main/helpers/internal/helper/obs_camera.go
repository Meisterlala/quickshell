package helper

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// pw-v4l2 uses the serial, not the node ID. Never use an unfiltered device:
// PipeWire's virtual device numbers can change when devices reconnect.
func obsCameraSerial(dump string) string {
	var nodes []struct {
		Info struct {
			Props obj `json:"props"`
		} `json:"info"`
	}
	decoder := json.NewDecoder(strings.NewReader(dump))
	decoder.UseNumber()
	if decoder.Decode(&nodes) != nil {
		return ""
	}
	for _, node := range nodes {
		p := node.Info.Props
		if p["media.class"] == "Video/Source" && p["node.name"] == "obs_virtual_camera" {
			serial, err := strconv.ParseUint(text(p, "object.serial"), 10, 32)
			if err == nil && serial > 0 {
				return strconv.FormatUint(serial, 10)
			}
		}
	}
	return ""
}

// Resolve the virtual path in the same serial-filtered namespace as FFmpeg.
func obsCameraPath(listing string) string {
	obs := false
	for _, line := range strings.Split(listing, "\n") {
		if !strings.HasPrefix(line, "\t") {
			obs = strings.HasPrefix(line, "OBS Virtual Camera (platform:PipeWire-")
			continue
		}
		path := strings.TrimSpace(line)
		if number, ok := strings.CutPrefix(path, "/dev/video"); obs && ok {
			if _, err := strconv.ParseUint(number, 10, 32); err == nil {
				return path
			}
		}
	}
	return ""
}

func obsCameraMissing(look func(string) (string, error)) string {
	deps := []struct{ command, packageName string }{
		{"pw-dump", "pipewire"},
		{"pw-v4l2", "pipewire-v4l2"},
		{"v4l2-ctl", "v4l-utils"},
		{"ffmpeg", "ffmpeg"},
	}
	var missing []string
	for _, dep := range deps {
		if _, err := look(dep.command); err != nil {
			missing = append(missing, dep.command+" ("+dep.packageName+")")
		}
	}
	return strings.Join(missing, ", ")
}

func obsCameraDimensions(args []string) (int, int) {
	width, height := 480, 270
	if len(args) == 2 {
		w, widthErr := strconv.Atoi(args[0])
		h, heightErr := strconv.Atoi(args[1])
		if widthErr == nil && heightErr == nil && w >= 16 && h >= 16 && w <= 4096 && h <= 4096 {
			width, height = w, h
		}
	}
	width, height = width-(width%2), height-(height%2)
	if width < 2 {
		width = 2
	}
	if height < 2 {
		height = 2
	}
	return width, height
}

func obsCamera(args []string) int {
	if missing := obsCameraMissing(exec.LookPath); missing != "" {
		fmt.Fprintln(os.Stderr, "Camera unavailable — install: "+missing)
		return 2
	}
	dump := runCommand(2*time.Second, nil, "pw-dump")
	if dump.Err != nil {
		fmt.Fprintln(os.Stderr, "Camera unavailable: cannot read PipeWire devices")
		return 1
	}
	serial := obsCameraSerial(dump.Stdout)
	if serial == "" {
		fmt.Fprintln(os.Stderr, "Camera unavailable: OBS Virtual Camera is not visible in PipeWire")
		return 1
	}
	env := []string{"PIPEWIRE_V4L2_TARGET=" + serial}
	listing := runCommand(2*time.Second, env, "pw-v4l2", "v4l2-ctl", "--list-devices")
	path := obsCameraPath(listing.Stdout)
	if listing.Err != nil {
		fmt.Fprintln(os.Stderr, "Camera unavailable: cannot list PipeWire camera devices")
		return 1
	}
	if path == "" {
		fmt.Fprintln(os.Stderr, "Camera unavailable: OBS Virtual Camera device not found")
		return 1
	}
	// Let Qt read YUV frames directly from FFmpeg. Only the URL crosses QML's
	// line parser. The anonymous pipe disappears when the preview closes.
	reader, writer, err := os.Pipe()
	if err != nil {
		fmt.Fprintln(os.Stderr, "Camera unavailable: cannot create video pipe")
		return 1
	}
	defer reader.Close()
	width, height := obsCameraDimensions(args)
	cmd := exec.Command("pw-v4l2", "ffmpeg", "-nostdin", "-loglevel", "error",
		"-filter_threads", "1", "-filter_complex_threads", "1", "-f", "v4l2", "-i", path,
		"-threads", "1", "-vf", fmt.Sprintf("fps=30,scale=%d:%d:flags=fast_bilinear,format=yuv420p", width, height), "-f", "yuv4mpegpipe", "-")
	cmd.Env = append(os.Environ(), env...)
	cmd.Stdout = writer
	cmd.SysProcAttr = &syscall.SysProcAttr{Pdeathsig: syscall.SIGKILL}
	err = cmd.Start()
	writer.Close()
	if err != nil {
		fmt.Fprintln(os.Stderr, "Camera unavailable: cannot start video capture")
		return 1
	}
	fmt.Printf("file:///proc/%d/fd/%d\n", os.Getpid(), reader.Fd())
	if cmd.Wait() != nil {
		fmt.Fprintln(os.Stderr, "Camera preview stopped unexpectedly")
		return 1
	}
	return 0
}
