package helper

import (
	"os"
	"path/filepath"
	"testing"
)

func TestSteamControllerNameIn(t *testing.T) {
	root := t.TempDir()
	config := filepath.Join(root, "steamapps", "common", "Steam Controller Configs", "123456", "config")
	if err := os.MkdirAll(config, 0700); err != nil {
		t.Fatal(err)
	}
	prefs := `"ControllerPersonalization"
{
	"name" "My \"Controller\""
	"triton_gyro_hw_cal" "50"
}
`
	write := func(dir, fileName, contents string) string {
		t.Helper()
		path := filepath.Join(dir, fileName)
		if err := os.WriteFile(path, []byte(contents), 0600); err != nil {
			t.Fatal(err)
		}
		return path
	}
	outside := write(t.TempDir(), "outside.vdf", prefs)
	if err := os.Symlink(outside, filepath.Join(config, "preferences_link.vdf")); err != nil {
		t.Fatal(err)
	}
	write(config, "preferences_other.vdf", `"ControllerPersonalization"
{
	"name" "Other Gamepad"
}
`)
	if name, found := steamControllerNameIn(root); name != "" || found {
		t.Fatalf("symlink and other gamepad: got %q, found=%v", name, found)
	}
	write(config, "preferences_first.vdf", prefs)
	alias := filepath.Join(t.TempDir(), "Steam")
	if err := os.Symlink(root, alias); err != nil {
		t.Fatal(err)
	}
	if name, found := steamControllerNameIn(alias); name != `My "Controller"` || !found {
		t.Fatalf("single Triton via an install alias: got %q, found=%v", name, found)
	}
	write(config, "preferences_second.vdf", prefs)
	if name, found := steamControllerNameIn(root); name != "" || !found {
		t.Errorf("multiple Triton profiles: got %q, found=%v", name, found)
	}
}
