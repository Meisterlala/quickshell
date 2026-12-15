package helper

import (
	"os"
	"path/filepath"
	"strings"
	"time"

	"golang.org/x/sys/unix"
)

type controllerPower struct {
	percentage int
	charging   bool
}

func steamControllerBattery() controllerPower {
	paths, _ := filepath.Glob("/sys/class/hidraw/hidraw*/device/uevent")
	var devices []unix.PollFd
	for _, path := range paths {
		uevent, err := os.ReadFile(path)
		if err != nil || !isSteamControllerUSB(string(uevent)) {
			continue
		}
		name := filepath.Base(filepath.Dir(filepath.Dir(path)))
		fd, err := unix.Open(filepath.Join("/dev", name), unix.O_RDONLY|unix.O_NONBLOCK|unix.O_CLOEXEC, 0)
		if err == nil {
			defer unix.Close(fd)
			devices = append(devices, unix.PollFd{Fd: int32(fd), Events: unix.POLLIN})
		}
	}

	// The puck stays on the USB bus even with the controller off. Only a
	// fresh input report establishes that a controller is actually connected.
	// Power reports normally come roughly every 3.5 seconds.
	return readSteamControllerBattery(devices, 5*time.Second)
}

func isSteamControllerUSB(uevent string) bool {
	for _, line := range strings.Split(uevent, "\n") {
		switch line {
		case "HID_ID=0003:000028DE:00001302", "HID_ID=0003:000028DE:00001304": // USB cable, USB puck
			return true
		}
	}
	return false
}

func readSteamControllerBattery(devices []unix.PollFd, timeout time.Duration) controllerPower {
	deadline := time.Now().Add(timeout)
	var report [64]byte
	for len(devices) > 0 {
		remaining := time.Until(deadline)
		if remaining <= 0 {
			break
		}
		ready, err := unix.Poll(devices, int(remaining.Milliseconds())+1)
		if err == unix.EINTR {
			continue
		}
		if err != nil || ready == 0 {
			break
		}
		for i := len(devices) - 1; i >= 0; i-- {
			device := devices[i]
			if device.Revents&(unix.POLLERR|unix.POLLHUP|unix.POLLNVAL) != 0 {
				devices = append(devices[:i], devices[i+1:]...)
				continue
			}
			if device.Revents&unix.POLLIN == 0 {
				continue
			}
			n, err := unix.Read(int(device.Fd), report[:])
			if err == nil {
				if power := steamControllerPowerReport(report[:n]); power.percentage >= 0 {
					return power
				}
			}
		}
	}
	return controllerPower{percentage: -1}
}

func steamControllerPowerReport(report []byte) controllerPower {
	// The 2026 controller's 0x43 input report carries the power state at
	// byte 1 (0x01 discharging, 0x02 charging, 0x04 charged) and percentage at byte 2.
	// https://github.com/fraustiz/steam-controller-battery#readme
	if len(report) < 15 || report[0] != 0x43 || report[2] > 100 {
		return controllerPower{percentage: -1}
	}
	return controllerPower{percentage: int(report[2]), charging: report[1] == 0x02}
}
