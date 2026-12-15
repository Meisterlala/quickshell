package helper

import (
	"testing"
	"time"

	"golang.org/x/sys/unix"
)

func TestSteamControllerPowerReport(t *testing.T) {
	sample := []byte{0x43, 0x02, 46, 0x54, 0x0f, 0x40, 0x10, 0, 0, 0, 0, 0, 0, 0xf5, 0x6d}
	if got, want := steamControllerPowerReport(sample), (controllerPower{percentage: 46, charging: true}); got != want {
		t.Errorf("live report: got %+v, want %+v", got, want)
	}
	if got := steamControllerPowerReport(sample[:3]); got != (controllerPower{percentage: -1}) {
		t.Errorf("truncated report: got %+v, want disconnected", got)
	}
	for _, tc := range []struct {
		id, state, battery byte
		want               controllerPower
	}{
		{0x43, 0x01, 0, controllerPower{percentage: 0}},
		{0x43, 0x02, 9, controllerPower{percentage: 9, charging: true}},
		{0x43, 0x04, 100, controllerPower{percentage: 100}},
		{0x43, 0x02, 101, controllerPower{percentage: -1}},
		{0x42, 0x02, 46, controllerPower{percentage: -1}},
	} {
		sample[0], sample[1], sample[2] = tc.id, tc.state, tc.battery
		if got := steamControllerPowerReport(sample); got != tc.want {
			t.Errorf("report %#x, state %#x, battery byte %d: got %+v, want %+v", tc.id, tc.state, tc.battery, got, tc.want)
		}
	}
}

func TestSteamControllerSilentPuck(t *testing.T) {
	var pipe [2]int
	if err := unix.Pipe(pipe[:]); err != nil {
		t.Fatal(err)
	}
	defer unix.Close(pipe[0])
	defer unix.Close(pipe[1])
	devices := []unix.PollFd{{Fd: int32(pipe[0]), Events: unix.POLLIN}}
	if got := readSteamControllerBattery(devices, 10*time.Millisecond); got != (controllerPower{percentage: -1}) {
		t.Errorf("silent puck: got %+v, want disconnected", got)
	}
}
