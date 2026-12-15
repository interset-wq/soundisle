package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadSongsJSONAcceptsArrayAndWrappers(t *testing.T) {
	array := `[{"id":"1","source":"qq","name":"晴天"}]`
	songs, err := loadSongsJSON(array)
	if err != nil || len(songs) != 1 || songs[0].Name != "晴天" {
		t.Fatalf("array: %v %+v", err, songs)
	}

	search := `{"results":[{"id":"2","source":"kugou","name":"稻香"}],"groups":[]}`
	songs, err = loadSongsJSON(search)
	if err != nil || len(songs) != 1 || songs[0].ID != "2" {
		t.Fatalf("results wrapper: %v %+v", err, songs)
	}

	grouped := `{"groups":[{"songs":[{"id":"3","source":"netease"}]},{"songs":[{"id":"4","source":"qq"}]}]}`
	songs, err = loadSongsJSON(grouped)
	if err != nil || len(songs) != 2 {
		t.Fatalf("groups wrapper: %v %+v", err, songs)
	}

	path := filepath.Join(t.TempDir(), "songs.json")
	if err := os.WriteFile(path, []byte(array), 0o600); err != nil {
		t.Fatal(err)
	}
	songs, err = loadSongsJSON(path)
	if err != nil || len(songs) != 1 {
		t.Fatalf("file: %v %+v", err, songs)
	}
}

func TestLoadSongsJSONRejectsBadInput(t *testing.T) {
	cases := map[string]string{
		"empty array":    `[]`,
		"missing id":     `[{"source":"qq"}]`,
		"missing source": `[{"id":"1"}]`,
		"not json":       `not-json`,
	}
	for name, input := range cases {
		if _, err := loadSongsJSON(input); err == nil {
			t.Errorf("%s: expected an error", name)
		}
	}
}

func TestParseQueueIndexRejectsNegativeAndText(t *testing.T) {
	if index, err := parseQueueIndex("0"); err != nil || index != 0 {
		t.Fatalf("zero index: %d %v", index, err)
	}
	for _, raw := range []string{"-1", "abc", ""} {
		if _, err := parseQueueIndex(raw); err == nil {
			t.Errorf("%q: expected an error", raw)
		}
	}
}
