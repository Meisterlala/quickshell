package helper

import (
	"errors"
	"strings"
	"testing"
)

func TestOBSViewCommands(t *testing.T) {
	view := newOBSView()
	view.apply("size 720 406")
	view.apply("visible 1")
	view.apply("capture 1")
	if view.width != 720 || view.height != 406 || !view.visible || !view.capture {
		t.Fatalf("unexpected view after commands: %+v", view)
	}
	view.apply("size 99999 0")
	if view.width != 720 || view.height != 406 {
		t.Fatalf("invalid size changed view: %+v", view)
	}
	view.apply("capture 0")
	view.apply("visible 0")
	if view.capture || view.visible {
		t.Fatalf("view did not hide: %+v", view)
	}
}

func TestOBSEventOutput(t *testing.T) {
	for _, tc := range []struct{ event, want string }{
		{"RecordStateChanged", "Record"},
		{"StreamStateChanged", "Stream"},
		{"VirtualcamStateChanged", "VirtualCam"},
		{"VirtualCamStateChanged", "VirtualCam"},
		{"CurrentProgramSceneChanged", ""},
		{"SceneListChanged", ""},
		{"RecordFileChanged", ""},
		{"", ""},
	} {
		if got := obsEventOutput(tc.event); got != tc.want {
			t.Errorf("obsEventOutput(%q) = %q, want %q", tc.event, got, tc.want)
		}
	}
}

func TestOBSCameraDimensions(t *testing.T) {
	width, height := obsCameraDimensions([]string{"682", "383"})
	if width != 682 || height != 382 {
		t.Fatalf("odd dimensions not rounded: %d x %d", width, height)
	}
	width, height = obsCameraDimensions(nil)
	if width != 480 || height != 270 {
		t.Fatalf("unexpected defaults: %d x %d", width, height)
	}
	width, height = obsCameraDimensions([]string{"1", "100"})
	if width != 480 || height != 270 {
		t.Fatalf("invalid dimensions not rejected: %d x %d", width, height)
	}
}

func TestOBSCameraMissing(t *testing.T) {
	installed := map[string]bool{"pw-dump": true, "pw-v4l2": true, "v4l2-ctl": true, "ffmpeg": true}
	look := func(name string) (string, error) {
		if installed[name] {
			return "/usr/bin/" + name, nil
		}
		return "", errors.New("not found")
	}
	if got := obsCameraMissing(look); got != "" {
		t.Fatalf("no missing dependencies: got %q", got)
	}
	installed["ffmpeg"] = false
	if got := obsCameraMissing(look); !strings.Contains(got, "ffmpeg (ffmpeg)") || strings.Contains(got, "pw-dump") {
		t.Fatalf("unexpected missing dependencies: %q", got)
	}
}

func TestOBSCameraPath(t *testing.T) {
	for _, tc := range []struct{ listing, want string }{
		{"UVC Camera (usb):\n\t/dev/video0\n", ""},
		{"OBS Virtual Camera (platform:PipeWire-211):\n\t/dev/video12\n", "/dev/video12"},
		{"OBS Virtual Camera (platform:PipeWire-211):\n\t/dev/media0\n", ""},
		{"", ""},
	} {
		if got := obsCameraPath(tc.listing); got != tc.want {
			t.Errorf("obsCameraPath(%q) = %q, want %q", tc.listing, got, tc.want)
		}
	}
}

func TestOBSCameraSerial(t *testing.T) {
	for _, tc := range []struct{ dump, want string }{
		{`[{"info":{"props":{"node.name":"webcam","media.class":"Video/Source","object.serial":42}}}]`, ""},
		{`[{"info":{"props":{"node.name":"obs_virtual_camera","media.class":"Video/Source","object.serial":12345678}}}]`, "12345678"},
		{`[{"info":{"props":{"node.name":"obs_virtual_camera","media.class":"Video/Source","object.serial":"invalid"}}}]`, ""},
		{`[]`, ""},
	} {
		if got := obsCameraSerial(tc.dump); got != tc.want {
			t.Errorf("obsCameraSerial(%s) = %q, want %q", tc.dump, got, tc.want)
		}
	}
}
