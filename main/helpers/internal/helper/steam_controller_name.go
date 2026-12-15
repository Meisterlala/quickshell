package helper

import (
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"

	"golang.org/x/sys/unix"
)

var (
	controllerPersonalization = regexp.MustCompile(`(?ms)^[\t ]*"ControllerPersonalization"\s*\{(.*?)^[\t ]*\}`)
	tritonPreference          = regexp.MustCompile(`(?m)^[\t ]*"triton_gyro_hw_cal"[\t ]`)
	controllerPreferenceName  = regexp.MustCompile(`(?m)^[\t ]*"name"[\t ]+"((?:\\.|[^"\\\r\n])*)"`)
)

func steamControllerName() string {
	home, _ := os.UserHomeDir()
	dataHome := os.Getenv("XDG_DATA_HOME")
	if !filepath.IsAbs(dataHome) {
		dataHome = filepath.Join(home, ".local", "share")
	}
	roots := []string{filepath.Join(dataHome, "Steam")}
	if home != "" {
		roots = append(roots, filepath.Join(home, ".steam", "root"), filepath.Join(home, ".steam", "steam"),
			filepath.Join(home, ".var", "app", "com.valvesoftware.Steam", "data", "Steam"))
	}
	for _, root := range roots {
		if !filepath.IsAbs(root) {
			continue
		}
		if name, found := steamControllerNameIn(root); found {
			return name
		}
	}
	return ""
}

// found means this installation had at least one Triton profile. An empty
// name with found=true means we couldn't safely choose a nickname.
func steamControllerNameIn(root string) (name string, found bool) {
	// Standard install aliases may themselves be symlinks, but must lead to a directory.
	fd, err := unix.Open(root, unix.O_DIRECTORY|unix.O_RDONLY|unix.O_CLOEXEC, 0)
	if err != nil {
		return "", false
	}
	steam := os.NewFile(uintptr(fd), root)
	defer steam.Close()
	profiles := openSteamPath(steam, "steamapps/common/Steam Controller Configs", unix.O_DIRECTORY)
	if profiles == nil {
		return "", false
	}
	defer profiles.Close()
	accounts, err := profiles.ReadDir(65)
	if err != nil && err != io.EOF || len(accounts) > 64 {
		return "", true
	}
	var serial string
	for _, account := range accounts {
		if !account.IsDir() || strings.Trim(account.Name(), "0123456789") != "" {
			continue
		}
		config := openSteamPath(profiles, filepath.Join(account.Name(), "config"), unix.O_DIRECTORY)
		if config == nil {
			continue
		}
		candidate, device, ok := readSteamControllerPrefs(config)
		config.Close()
		if !ok {
			return "", true
		}
		if device == "" {
			continue
		}
		if serial != "" && (serial != device || name != candidate) {
			return "", true
		}
		serial, name = device, candidate
	}
	return name, serial != ""
}

func openSteamPath(dir *os.File, path string, flags int) *os.File {
	// Never follow a symlink underneath the install root or open a FIFO in
	// blocking mode. If the kernel can't enforce this, skip personalization.
	fd, err := unix.Openat2(int(dir.Fd()), path, &unix.OpenHow{
		Flags:   uint64(flags | unix.O_RDONLY | unix.O_CLOEXEC | unix.O_NONBLOCK),
		Resolve: unix.RESOLVE_BENEATH | unix.RESOLVE_NO_SYMLINKS,
	})
	if err != nil {
		return nil
	}
	return os.NewFile(uintptr(fd), path)
}

func readSteamControllerPrefs(config *os.File) (name, device string, ok bool) {
	entries, err := config.ReadDir(257)
	if err != nil && err != io.EOF || len(entries) > 256 {
		return "", "", false
	}
	for _, entry := range entries {
		fileName := entry.Name()
		if !entry.Type().IsRegular() || !strings.HasPrefix(fileName, "preferences_") || !strings.HasSuffix(fileName, ".vdf") {
			continue
		}
		candidate, triton := readSteamControllerPref(config, fileName)
		if !triton {
			continue
		}
		if device != "" {
			return "", "", false // The puck battery report doesn't identify the controller serial.
		}
		name, device = candidate, fileName
	}
	return name, device, true
}

func readSteamControllerPref(config *os.File, fileName string) (name string, triton bool) {
	const maxSize = 32 * 1024
	file := openSteamPath(config, fileName, 0)
	if file == nil {
		return "", false
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() > maxSize {
		return "", false
	}
	data, err := io.ReadAll(io.LimitReader(file, maxSize+1))
	if err != nil || len(data) > maxSize {
		return "", false
	}
	block := controllerPersonalization.FindSubmatch(data)
	if len(block) != 2 || !tritonPreference.Match(block[1]) {
		return "", false
	}
	match := controllerPreferenceName.FindSubmatch(block[1])
	if len(match) != 2 {
		return "", true
	}
	name = strings.TrimSpace(strings.NewReplacer(`\\`, `\`, `\"`, `"`).Replace(string(match[1])))
	if !utf8.ValidString(name) || utf8.RuneCountInString(name) > 64 || strings.ContainsFunc(name, unicode.IsControl) {
		return "", true
	}
	return name, true
}
