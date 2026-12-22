package helper

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"regexp"
	"sort"
	"strings"
	"time"
)

var upgradeRE = regexp.MustCompile(`^(\S+)\s+(\S+)\s+->\s+(\S+)(?:\s+\[([^\]]+)\])?$`)

func parseUpgrades(raw string) []obj {
	result := []obj{}
	for _, line := range strings.Split(raw, "\n") {
		m := upgradeRE.FindStringSubmatch(strings.TrimSpace(line))
		if m == nil || strings.Contains(strings.ToLower(m[4]), "ignored") {
			continue
		}
		result = append(result, obj{"name": m[1], "old": m[2], "new": m[3]})
	}
	return result
}

// Preview the same transaction as pacman-offline without downloading or installing.
func offlineUpdatePackages() map[string]string {
	config, err := os.ReadFile("/etc/pacman.conf")
	if err != nil {
		return nil
	}
	lines := strings.Split(string(config), "\n")
	exclude := regexp.MustCompile(`^Include *= */etc/pacman\.d/offline\.conf$`)
	include := regexp.MustCompile(`^#Include *= */etc/pacman\.d/offline-include\.conf$`)
	for i, line := range lines {
		if exclude.MatchString(line) {
			lines[i] = "#" + line
		} else if include.MatchString(line) {
			lines[i] = strings.TrimPrefix(line, "#")
		}
	}
	file, err := os.CreateTemp("", "quickshell-offline-*.conf")
	if err != nil {
		return nil
	}
	defer os.Remove(file.Name())
	_, err = file.WriteString(strings.Join(lines, "\n"))
	closeErr := file.Close()
	if err != nil || closeErr != nil {
		return nil
	}
	code, out, _ := command(30*time.Second, []string{"LC_ALL=C"}, "pacman", "--config", file.Name(), "--sync", "--sysupgrade", "--print", "--print-format", "%n %v")
	if code != 0 {
		return nil
	}
	packages := map[string]string{}
	for _, line := range strings.Split(out, "\n") {
		fields := strings.Fields(line)
		if len(fields) == 2 {
			packages[fields[0]] = fields[1]
		}
	}
	return packages
}

type updateSnapshot struct {
	Items     []obj     `json:"items"`
	CheckedAt time.Time `json:"checkedAt"`
	Attempted time.Time `json:"attempted"`
	Error     string    `json:"error,omitempty"`
}

type updateSource struct {
	id, label string
	interval  time.Duration
	check     func() ([]obj, error)
}

func (source updateSource) snapshot(mode string, now func() time.Time) updateSnapshot {
	path := cachePath("updates-v2-" + source.id + ".json")
	var snapshot updateSnapshot
	if data, err := os.ReadFile(path); err == nil {
		if err := json.Unmarshal(data, &snapshot); err != nil {
			snapshot = updateSnapshot{}
		}
	}
	recent := func(at time.Time, interval time.Duration) bool {
		age := now().Sub(at)
		return !at.IsZero() && age >= 0 && age < interval
	}
	fresh := snapshot.Error == "" && recent(snapshot.CheckedAt, source.interval)
	backingOff := snapshot.Error != "" && recent(snapshot.Attempted, 15*time.Minute)
	if mode == "--cached" || (mode != "--force" && (fresh || backingOff)) {
		return snapshot
	}
	items, err := source.check()
	snapshot.Attempted = now()
	if err != nil {
		snapshot.Error = err.Error()
	} else {
		snapshot.CheckedAt = snapshot.Attempted
		snapshot.Items = items
		snapshot.Error = ""
	}
	saveJSON(path, snapshot, 0600)
	return snapshot
}

func updateOutput(code int, stderr string) error {
	if code == 0 {
		return nil
	}
	message := strings.TrimSpace(stderr)
	if message == "" {
		message = fmt.Sprintf("exit %d", code)
	}
	return errors.New(message)
}

func repositoryUpdates(timeout time.Duration) ([]obj, error) {
	args := []string{"checkupdates"}
	if !existsCommand("checkupdates") {
		args = []string{"paru", "-Qu", "--repo", "--color", "never"}
	}
	code, out, stderr := command(timeout, []string{"LC_ALL=C"}, args...)
	if code == 2 && strings.TrimSpace(out) == "" && strings.TrimSpace(stderr) == "" {
		return []obj{}, nil
	}
	if err := updateOutput(code, stderr); err != nil {
		return nil, err
	}
	repos := parseUpgrades(out)
	mapping := map[string]string{}
	if len(repos) > 0 {
		args := []string{"pacman", "-Si"}
		for _, it := range repos {
			args = append(args, text(it, "name"))
		}
		c, out, _ := command(min(timeout, 10*time.Second), []string{"LC_ALL=C"}, args...)
		if c == 0 {
			name, repo := "", "repo"
			for _, line := range append(strings.Split(out, "\n"), "") {
				line = strings.TrimSpace(line)
				if line == "" {
					if name != "" {
						mapping[name] = repo
					}
					name, repo = "", "repo"
					continue
				}
				parts := strings.SplitN(line, ":", 2)
				if len(parts) != 2 {
					continue
				}
				if strings.HasPrefix(line, "Name") {
					name = strings.TrimSpace(parts[1])
				} else if strings.HasPrefix(line, "Repository") {
					repo = strings.TrimSpace(parts[1])
				}
			}
		}
	}
	for _, it := range repos {
		source := mapping[text(it, "name")]
		if source == "" {
			source = "repo"
		}
		it["source"] = strings.ToLower(source)
	}
	return repos, nil
}

func aurUpdates(timeout time.Duration) ([]obj, error) {
	code, out, stderr := command(timeout, []string{"LC_ALL=C"}, "paru", "-Qua", "--devel", "--color", "never")
	if err := updateOutput(code, stderr); err != nil {
		return nil, err
	}
	aur := parseUpgrades(out)
	for _, it := range aur {
		source := "aur"
		if it["new"] == "latest-commit" {
			source = "devel"
		}
		it["source"] = source
	}
	return aur, nil
}

func flatpakUpdates(timeout time.Duration, scope string) ([]obj, error) {
	// Ref and commit only: asking for versions makes Flatpak load AppStream
	// metadata and can show a version unrelated to the update commit.
	code, out, stderr := command(timeout, []string{"LC_ALL=C"}, "flatpak", "remote-ls", "--"+scope, "--updates", "--columns=ref,commit")
	if err := updateOutput(code, stderr); err != nil {
		return nil, err
	}
	return parseFlatpakUpdates(out, scope)
}

func parseFlatpakUpdates(out, scope string) ([]obj, error) {
	items := []obj{}
	seen := map[string]bool{}
	for _, line := range strings.Split(out, "\n") {
		fields := strings.Fields(line)
		if len(fields) == 0 {
			continue
		}
		ref := strings.Split(fields[0], "/")
		if len(fields) != 2 || len(ref) != 4 || (ref[0] != "app" && ref[0] != "runtime") || ref[1] == "" || ref[2] == "" || ref[3] == "" {
			return nil, fmt.Errorf("unexpected Flatpak update output: %q", line)
		}
		if seen[fields[0]] {
			continue
		}
		seen[fields[0]] = true
		source := "flatpak"
		if ref[0] == "runtime" {
			source = "flatpak-runtime"
		}
		items = append(items, obj{"name": ref[1], "source": source, "new": fields[1], "scope": scope, "branch": ref[3], "arch": ref[2]})
	}
	return items, nil
}

func updates(mode string) obj {
	timeout := time.Duration(envFloat("QUICKSHELL_UPDATES_TIMEOUT", 120) * float64(time.Second))
	maxItems := int(envFloat("QUICKSHELL_UPDATES_MAX_ITEMS", 160))
	sources := []updateSource{
		{"repo", "Arch repository", time.Hour, func() ([]obj, error) { return repositoryUpdates(timeout) }},
		{"aur", "AUR", 2 * time.Hour, func() ([]obj, error) { return aurUpdates(timeout) }},
	}
	if existsCommand("flatpak") {
		for _, scope := range []string{"user", "system"} {
			sources = append(sources, updateSource{"flatpak-" + scope, "Flatpak (" + scope + ")", time.Hour, func() ([]obj, error) {
				return flatpakUpdates(min(timeout, 30*time.Second), scope)
			}})
		}
	}
	results := make([]chan updateSnapshot, len(sources))
	for i, source := range sources {
		results[i] = make(chan updateSnapshot, 1)
		go func(result chan<- updateSnapshot, source updateSource) {
			result <- source.snapshot(mode, time.Now)
		}(results[i], source)
	}
	items := []obj{}
	errors := []string{}
	checked := 0
	stale := false
	for i, result := range results {
		snapshot := <-result
		if !snapshot.CheckedAt.IsZero() {
			checked++
			stale = stale || snapshot.Error != "" || time.Since(snapshot.CheckedAt) >= sources[i].interval
		}
		items = append(items, snapshot.Items...)
		if snapshot.Error != "" {
			errors = append(errors, sources[i].label+": "+snapshot.Error)
		}
	}
	order := map[string]int{"core": 0, "extra": 1, "multilib": 2, "repo": 3, "aur": 4, "devel": 5, "flatpak": 6, "flatpak-runtime": 7}
	rank := func(s string) int {
		n, ok := order[s]
		if !ok {
			return 9
		}
		return n
	}
	sort.SliceStable(items, func(i, j int) bool {
		a, b := items[i], items[j]
		as, bs := text(a, "source"), text(b, "source")
		if rank(as) != rank(bs) {
			return rank(as) < rank(bs)
		}
		if as != bs {
			return as < bs
		}
		return text(a, "name") < text(b, "name")
	})
	counts := map[string]int{}
	for _, it := range items {
		counts[text(it, "source")]++
	}
	count := len(items)
	state := "normal"
	if count == 0 {
		state = "updated"
	} else if count >= 50 {
		state = "critical"
	} else if count >= 15 {
		state = "warning"
	}
	// Preserve Python slicing, including a negative configured item limit.
	stop := maxItems
	if stop < 0 {
		stop = count + stop
	}
	stop = max(0, min(count, stop))
	payload := obj{"count": count, "state": state, "counts": counts, "items": items[:stop], "truncated": count - stop, "stale": stale, "status": "ok"}
	if len(errors) > 0 {
		payload["error"] = strings.Join(errors, "\n")
		payload["status"] = "partial"
		if checked == 0 {
			payload["state"] = "error"
			payload["status"] = "error"
		}
	}
	// Read after cache handling so queued state never comes from a stale check.
	target, _ := os.Readlink("/system-update")
	payload["offlineQueued"] = target == "/var/cache/pacman/pkg"
	payload["offlineCount"] = -1
	payload["offlinePackages"] = map[string]string{}
	if mode != "--cached" && payload["offlineQueued"] == true {
		if packages := offlineUpdatePackages(); packages != nil {
			payload["offlineCount"] = len(packages)
			payload["offlinePackages"] = packages
		}
	}
	return payload
}
