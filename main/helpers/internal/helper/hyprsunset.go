package helper

import (
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const nightLightDropIn = `[Service]
Environment=XDG_CONFIG_HOME=%t/quickshell/hyprsunset-config
EnvironmentFile=%t/quickshell/hyprsunset.env
ExecStart=
ExecStart=/usr/bin/hyprsunset $QUICKSHELL_HYPRSUNSET_ARGS
`

type nightLightSettings struct {
	Temperature int     `json:"temperature"`
	Gamma       float64 `json:"gamma"`
	Neutral     bool    `json:"neutral"`
}

type nightLightPaths struct{ dropIn, settings, config string }

func hyprsunsetIPC(args ...string) (string, error) {
	res := runCommand(time.Second, nil, append([]string{"hyprctl", "hyprsunset"}, args...)...)
	if res.Code != 0 {
		return "", fmt.Errorf("Hyprsunset is not responding")
	}
	out := strings.TrimSpace(res.Stdout)
	if len(args) > 1 && args[1] != "get" && out != "ok" {
		return "", fmt.Errorf("Hyprsunset: %s", fallback(out, "change failed"))
	}
	return out, nil
}

func readNightLight() (settings nightLightSettings, err error) {
	t, err := hyprsunsetIPC("temperature")
	if err != nil {
		return settings, err
	}
	g, err := hyprsunsetIPC("gamma")
	if err != nil {
		return settings, err
	}
	n, err := hyprsunsetIPC("identity", "get")
	if err != nil {
		return settings, err
	}
	temperature, et := strconv.Atoi(t)
	gamma, eg := strconv.ParseFloat(g, 64)
	neutral, en := strconv.ParseBool(n)
	if et != nil || temperature < 1000 || temperature > 20000 || eg != nil || en != nil || !(gamma >= 0 && gamma <= 1000) {
		return settings, fmt.Errorf("Could not read Hyprsunset temperature, gamma or tint")
	}
	return nightLightSettings{temperature, gamma, neutral}, nil
}

func nightLightMaxGamma() int {
	// Use the configured headroom for the normal Hyprsunset config, if set.
	config := filepath.Join(env("XDG_CONFIG_HOME", filepath.Join(home(), ".config")), "hypr", "hyprsunset.conf")
	data, _ := os.ReadFile(config)
	maxGamma := 100
	for _, line := range strings.Split(string(data), "\n") {
		line, _, _ = strings.Cut(line, "#")
		key, value, _ := strings.Cut(line, "=")
		if strings.TrimSpace(key) == "max-gamma" {
			if maxValue, err := strconv.Atoi(strings.TrimSpace(value)); err == nil {
				maxGamma = max(100, min(200, maxValue))
			}
		}
	}
	return maxGamma
}

func (p nightLightPaths) mode() (string, error) {
	if _, err := os.Stat(p.dropIn); os.IsNotExist(err) {
		return "auto", nil
	} else if err != nil {
		return "", err
	}
	data, err := os.ReadFile(p.settings)
	if err != nil {
		return "", err
	}
	line, _, _ := strings.Cut(string(data), "\n")
	switch line {
	case "# manual":
		return "manual", nil
	case "# off":
		return "off", nil
	default:
		return "", fmt.Errorf("Could not read the saved Night Light mode")
	}
}

func (s nightLightSettings) envFile(mode string, maxGamma int) string {
	args := fmt.Sprintf("--temperature %d --gamma %s --gamma_max %d", s.Temperature, strconv.FormatFloat(s.Gamma, 'f', 3, 64), maxGamma)
	if s.Neutral {
		args += " --identity"
	}
	return fmt.Sprintf("# %s\nQUICKSHELL_HYPRSUNSET_ARGS=\"%s\"\n", mode, args)
}

func writeNightLightFile(path, contents string) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	file, err := os.CreateTemp(dir, ".night-light-*")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	_, err = file.WriteString(contents)
	if closeErr := file.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(file.Name(), path)
}

func restartNightLight(reload bool) (nightLightSettings, error) {
	commands := [][]string{{"reset-failed", "hyprsunset.service"}, {"restart", "hyprsunset.service"}}
	if reload {
		commands = append([][]string{{"daemon-reload"}}, commands...)
	}
	for _, args := range commands {
		res := runCommand(5*time.Second, nil, append([]string{"systemctl", "--user"}, args...)...)
		// A unit that hasn't started yet can have nothing to reset.
		if res.Code != 0 && args[0] != "reset-failed" {
			return nightLightSettings{}, fmt.Errorf("Hyprsunset: %s", fallback(strings.TrimSpace(res.Stderr), "could not restart the user service"))
		}
	}
	// Type=simple can report success just before the new IPC socket is ready.
	deadline := time.Now().Add(time.Second)
	for {
		state, err := readNightLight()
		if err == nil || time.Now().After(deadline) {
			return state, err
		}
		time.Sleep(25 * time.Millisecond)
	}
}

func restoreNightLightFile(path string, contents []byte) error {
	if contents != nil {
		return writeNightLightFile(path, string(contents))
	}
	err := os.Remove(path)
	if os.IsNotExist(err) {
		return nil
	}
	return err
}

func (p nightLightPaths) setMode(mode string, state nightLightSettings, maxGamma int) (nightLightSettings, error) {
	oldDropIn, err := os.ReadFile(p.dropIn)
	if err != nil && !os.IsNotExist(err) {
		return state, err
	}
	oldSettings, err := os.ReadFile(p.settings)
	if err != nil && !os.IsNotExist(err) {
		return state, err
	}
	// No schedule profiles in the override daemon. Do not edit hyprsunset.conf
	// or disable the unit: the user's suspend hooks can still restart it.
	if mode == "auto" {
		err = restoreNightLightFile(p.dropIn, nil)
	} else {
		if err = writeNightLightFile(p.config, "# Quickshell's unscheduled Hyprsunset instance.\n"); err == nil {
			err = writeNightLightFile(p.settings, state.envFile(mode, maxGamma))
		}
		if err == nil && oldDropIn == nil {
			err = writeNightLightFile(p.dropIn, nightLightDropIn)
		}
	}
	reload := (oldDropIn == nil) != (mode == "auto")
	if err == nil {
		var live nightLightSettings
		live, err = restartNightLight(reload)
		if err == nil {
			return live, nil
		}
	}
	// Failed changes should not leave a broken override in place on resume.
	rollbackErr := errors.Join(restoreNightLightFile(p.dropIn, oldDropIn), restoreNightLightFile(p.settings, oldSettings))
	if rollbackErr == nil {
		_, rollbackErr = restartNightLight(reload)
	}
	return state, errors.Join(err, rollbackErr)
}

// Change an already-unscheduled daemon in place. The environment file is
// picked up on its next restart, so suspend/resume doesn't lose the settings.
func (p nightLightPaths) apply(mode string, live, next nightLightSettings, maxGamma int) error {
	if !next.Neutral && (live.Temperature != next.Temperature || live.Neutral) {
		if _, err := hyprsunsetIPC("temperature", strconv.Itoa(next.Temperature)); err != nil {
			return err
		}
	}
	if next.Neutral && !live.Neutral {
		if _, err := hyprsunsetIPC("identity", "true"); err != nil {
			return err
		}
	}
	if math.Abs(next.Gamma-live.Gamma) >= 0.001 {
		if _, err := hyprsunsetIPC("gamma", strconv.FormatFloat(next.Gamma, 'f', 3, 64)); err != nil {
			return err
		}
	}
	return writeNightLightFile(p.settings, next.envFile(mode, maxGamma))
}

func hyprsunset(args []string) (obj, int) {
	fail := func(err error) (obj, int) { return obj{"error": err.Error()}, 1 }
	if os.Getenv("HYPRLAND_INSTANCE_SIGNATURE") == "" {
		return fail(fmt.Errorf("Night Light requires Hyprland"))
	}
	runtime := env("XDG_RUNTIME_DIR", fmt.Sprintf("/run/user/%d", os.Getuid()))
	paths := nightLightPaths{
		dropIn:   filepath.Join(runtime, "systemd/user/hyprsunset.service.d/90-quickshell-night-light.conf"),
		settings: filepath.Join(runtime, "quickshell/hyprsunset.env"),
		config:   filepath.Join(runtime, "quickshell/hyprsunset-config/hypr/hyprsunset.conf"),
	}
	action := "status"
	if len(args) > 0 {
		action = args[0]
	}
	mode, modeErr := paths.mode()
	maxGamma := nightLightMaxGamma()
	live, liveErr := readNightLight()
	if liveErr == nil {
		maxGamma = max(maxGamma, min(200, int(math.Ceil(live.Gamma-0.001))))
	}
	result := func(mode string, state nightLightSettings) (obj, int) {
		return obj{"mode": mode, "settings": state, "maxGamma": maxGamma}, 0
	}
	if liveErr != nil && action != "auto" && action != "off" {
		return fail(liveErr)
	}
	if modeErr != nil && action != "auto" && action != "off" {
		return fail(modeErr)
	}
	if action == "status" {
		return result(mode, live)
	}

	next, nextMode := live, "manual"
	switch action {
	case "auto", "manual":
		nextMode = action
	case "off":
		nextMode = "off"
		if liveErr != nil {
			next.Temperature = 6000
		}
		next.Gamma, next.Neutral = 100, true
	case "temperature", "gamma":
		if len(args) != 2 {
			return fail(fmt.Errorf("Night Light adjustment requires a value"))
		}
		if action == "temperature" {
			value, err := strconv.Atoi(args[1])
			if err != nil || value < 1000 || value > 20000 {
				return fail(fmt.Errorf("Temperature must be between 1000 and 20000 K"))
			}
			next.Temperature, next.Neutral = value, false
		} else {
			value, err := strconv.ParseFloat(args[1], 64)
			if err != nil || !(value >= 5 && value <= float64(maxGamma)) {
				return fail(fmt.Errorf("Gamma must be between 5%% and %d%%", maxGamma))
			}
			next.Gamma = value
		}
	case "neutral":
		next.Neutral = true
	default:
		return fail(fmt.Errorf("Unknown Night Light action: %s", action))
	}
	if liveErr != nil || modeErr != nil || (mode == "auto") != (nextMode == "auto") {
		state, err := paths.setMode(nextMode, next, maxGamma)
		if err != nil {
			return fail(err)
		}
		return result(nextMode, state)
	}
	if next != live || nextMode != mode {
		if err := paths.apply(nextMode, live, next, maxGamma); err != nil {
			return fail(err)
		}
	}
	return result(nextMode, next)
}
