package helper

import "testing"

func TestAlertsPayloadSeverity(t *testing.T) {
	active := func(name, severity string) obj {
		return obj{"labels": obj{"alertname": name, "severity": severity}, "status": obj{"state": "active"}}
	}
	for _, tc := range []struct {
		name     string
		watchdog bool
		alerts   []string
		state    string
		text     string
	}{
		{"healthy", true, nil, "ok", ""},
		{"info only", true, []string{"info", "info"}, "info", ""},
		{"info and warning", true, []string{"info", "warning"}, "warning", " 2"},
		{"info and unknown", true, []string{"info", "unknown"}, "warning", " 2"},
		{"info and error", true, []string{"info", "error"}, "error", " 2"},
		{"info and critical", true, []string{"info", "critical"}, "critical", " 2"},
		{"info without watchdog", false, []string{"info"}, "critical", " 1"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			alerts := []any{active("InfoInhibitor", "info")}
			if tc.watchdog {
				alerts = append(alerts, active("Watchdog", "none"))
			}
			for _, severity := range tc.alerts {
				alerts = append(alerts, active("TestAlert", severity))
			}
			got := alertsPayload(alerts, "", "")
			if got["state"] != tc.state || got["text"] != tc.text {
				t.Errorf("got state %q and text %q, want %q and %q", got["state"], got["text"], tc.state, tc.text)
			}
		})
	}
}
