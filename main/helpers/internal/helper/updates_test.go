package helper

import (
	"errors"
	"os"
	"testing"
	"time"
)

func TestFlatpakUpdates(t *testing.T) {
	out := "app/org.example.App/x86_64/stable\t123456789abc\n" +
		"runtime/org.example.Runtime/x86_64/25.08\tabcdef123456\n" +
		"app/org.example.App/x86_64/stable\t123456789abc\n"
	items, err := parseFlatpakUpdates(out, "user")
	if err != nil || len(items) != 2 {
		t.Fatalf("expected two distinct refs: %v, %v", items, err)
	}
	if items[0]["source"] != "flatpak" || items[0]["scope"] != "user" || items[0]["new"] != "123456789abc" || items[1]["source"] != "flatpak-runtime" || items[1]["branch"] != "25.08" {
		t.Fatalf("unexpected rows: %v", items)
	}
	if items, err := parseFlatpakUpdates("", "system"); err != nil || len(items) != 0 {
		t.Fatalf("empty output should be a successful check: %v, %v", items, err)
	}
	if _, err := parseFlatpakUpdates(out+"not a ref\n", "user"); err == nil {
		t.Fatal("malformed output must not overwrite the last successful result")
	}
}

func TestUpdateSourceCache(t *testing.T) {
	t.Setenv("XDG_CACHE_HOME", t.TempDir())
	now := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	clock := func() time.Time { return now }
	calls := 0
	var checkErr error
	items := []obj{{"name": "one"}}
	source := updateSource{"test", "Test", time.Hour, func() ([]obj, error) {
		calls++
		return items, checkErr
	}}
	if cached := source.snapshot("--cached", clock); !cached.CheckedAt.IsZero() || calls != 0 {
		t.Fatal("cache-only check hit the provider")
	}
	first := source.snapshot("", clock)
	if first.CheckedAt != now || len(first.Items) != 1 || calls != 1 {
		t.Fatalf("first refresh: %+v, calls=%d", first, calls)
	}
	now = now.Add(30 * time.Minute)
	if cached := source.snapshot("", clock); !cached.CheckedAt.Equal(first.CheckedAt) || calls != 1 {
		t.Fatal("fresh data should not be fetched again")
	}
	checkErr = errors.New("offline")
	failed := source.snapshot("--force", clock)
	if failed.Error != "offline" || len(failed.Items) != 1 || !failed.CheckedAt.Equal(first.CheckedAt) || calls != 2 {
		t.Fatalf("forced failure did not preserve the last good result: %+v, calls=%d", failed, calls)
	}
	now = now.Add(10 * time.Minute)
	if cached := source.snapshot("", clock); cached.Error != "offline" || calls != 2 {
		t.Fatal("failed check should be backed off")
	}
	now = now.Add(5 * time.Minute)
	items, checkErr = nil, nil
	if recovered := source.snapshot("", clock); recovered.Error != "" || len(recovered.Items) != 0 || !recovered.CheckedAt.Equal(now) || calls != 3 {
		t.Fatalf("a successful empty refresh should replace stale rows: %+v, calls=%d", recovered, calls)
	}
	if err := writeAtomic(cachePath("updates-v2-test.json"), []byte(`{"items":[{"name":"bad"}],"checkedAt": []}`), os.FileMode(0600)); err != nil {
		t.Fatal(err)
	}
	if cached := source.snapshot("--cached", clock); !cached.CheckedAt.IsZero() || len(cached.Items) != 0 || calls != 3 {
		t.Fatalf("corrupt cache was not ignored: %+v, calls=%d", cached, calls)
	}
}
