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
