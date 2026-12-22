package helper

import "testing"

func TestUnnamedIdleInhibitors(t *testing.T) {
	locks, _ := parseIdleJournal(`ScreenSaver inhibit: true dbus message from  (owner: :1.28) with content Discord voice call
ScreenSaver inhibit: true dbus message from  (owner: :1.29) with content Playing video`)
	entries := groupIdleLocks(locks)
	if len(entries) != 2 || entries[0] != (idleEntry{Title: "Discord voice call"}) ||
		entries[1] != (idleEntry{Title: "Unknown application", Body: "Playing video"}) {
		t.Fatalf("unexpected idle entries: %+v", entries)
	}
}
