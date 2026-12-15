package api

import (
	"strings"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

func TestPlaylistsRejectOnlineSongs(t *testing.T) {
	store, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	mix, err := store.CreateCollection("Mix")
	if err != nil {
		t.Fatalf("create collection: %v", err)
	}
	online := model.Song{ID: "1", Source: "qq", Name: "Online"}
	if _, err := store.AddSongs(mix.ID, []model.Song{online}); err == nil {
		t.Fatal("a normal playlist must reject online songs")
	} else if !strings.Contains(err.Error(), "local") {
		t.Fatalf("error should explain the local-only rule: %v", err)
	}

	local := model.Song{ID: "local:/music/a.mp3", Source: "local", Name: "Local"}
	if _, err := store.AddSongs(mix.ID, []model.Song{local}); err != nil {
		t.Fatalf("local song rejected: %v", err)
	}

	if _, err := store.AddSongs("favorites", []model.Song{online}); err != nil {
		t.Fatalf("favorites must still accept online songs: %v", err)
	}
}

func TestEnabledSourcesDefaultAndPersist(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	got := store.EnabledSources()
	want := defaultEnabledSources
	if len(got) != len(want) {
		t.Fatalf("fresh install should enable %v, got %v", want, got)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("fresh install should enable %v, got %v", want, got)
		}
	}

	next := store.Settings()
	next.EnabledSources = []string{"qq"}
	if _, err := store.UpdateSettings(next); err != nil {
		t.Fatalf("update settings: %v", err)
	}

	// A patch without the field must not silently re-enable everything.
	partial := store.Settings()
	partial.EnabledSources = nil
	if _, err := store.UpdateSettings(partial); err != nil {
		t.Fatalf("update settings: %v", err)
	}
	if enabled := store.EnabledSources(); len(enabled) != 1 || enabled[0] != "qq" {
		t.Fatalf("empty list should keep the saved switches, got %v", enabled)
	}

	// The list survives a restart.
	reopened, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	if enabled := reopened.EnabledSources(); len(enabled) != 1 || enabled[0] != "qq" {
		t.Fatalf("enabled sources should persist, got %v", enabled)
	}
}
