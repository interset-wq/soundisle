package main

import (
	"strings"
	"testing"
)

func TestValidateEventTypes(t *testing.T) {
	valid := [][]string{
		nil,
		{"download.done"},
		{"download"},
		{"download.*"},
		{"playback.changed"},
		{"settings.changed"},
		{"collection"},
		{"download", "playback.changed"},
	}
	for _, types := range valid {
		if err := validateEventTypes(types); err != nil {
			t.Errorf("validateEventTypes(%v) = %v, want nil", types, err)
		}
	}

	err := validateEventTypes([]string{"download.done", "nonexistent.type"})
	if err == nil {
		t.Fatal("unknown event type must be rejected")
	}
	if !strings.Contains(err.Error(), "nonexistent.type") {
		t.Errorf("error should name the bad type: %v", err)
	}
	if !strings.Contains(err.Error(), "download.done") {
		t.Errorf("error should list the available types: %v", err)
	}
}
