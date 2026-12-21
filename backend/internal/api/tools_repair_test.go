package api

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"golang.org/x/text/encoding/simplifiedchinese"
)

// mojibake renders text as the Latin-1 runes a GBK-encoded name produces when
// it is read back as ISO-8859-1, which is the broken state repair must fix.
func mojibake(t *testing.T, text string) string {
	t.Helper()
	raw, err := simplifiedchinese.GB18030.NewEncoder().Bytes([]byte(text))
	if err != nil {
		t.Fatal(err)
	}
	runes := make([]rune, len(raw))
	for i, b := range raw {
		runes[i] = rune(b)
	}
	return string(runes)
}

func newRepairTestManager(t *testing.T) (*ToolJobManager, *Library, string) {
	t.Helper()
	lib, root := newTestLibrary(t)
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	return NewToolJobManager(lib.store, lib, nil), lib, root
}

func TestRepairRenamesMojibakeAndRollsBack(t *testing.T) {
	m, lib, root := newRepairTestManager(t)
	stem := mojibake(t, "断桥残雪")
	audio := filepath.Join(root, stem+".mp3")
	writeFakeAudio(t, audio, 64)
	lrcOriginal, err := simplifiedchinese.GB18030.NewEncoder().Bytes([]byte("[00:01.00]断桥残雪\n"))
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, stem+".lrc"), lrcOriginal, 0o644); err != nil {
		t.Fatal(err)
	}
	_, _ = lib.Scan()

	req := RepairRequest{Paths: []string{audio}}
	plan, err := m.RepairPreview(req)
	if err != nil {
		t.Fatal(err)
	}
	if plan.Pending < 2 || plan.Conflicts != 0 {
		t.Fatalf("preview = %+v", plan)
	}
	if _, err := os.Stat(audio); err != nil {
		t.Fatalf("preview wrote to disk: %v", err)
	}

	record, _, err := m.RepairApply(req)
	if err != nil {
		t.Fatal(err)
	}
	repaired := filepath.Join(root, "断桥残雪.mp3")
	if _, err := os.Stat(repaired); err != nil {
		t.Fatalf("audio not renamed: %v", err)
	}
	lrcRaw, err := os.ReadFile(filepath.Join(root, "断桥残雪.lrc"))
	if err != nil {
		t.Fatalf("lrc not renamed: %v", err)
	}
	if !strings.Contains(string(lrcRaw), "断桥残雪") {
		t.Fatalf("lrc not rewritten as UTF-8: %q", lrcRaw)
	}

	if _, err := m.RepairRollback(record.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(audio); err != nil {
		t.Fatalf("rollback did not restore audio name: %v", err)
	}
	restored, err := os.ReadFile(filepath.Join(root, stem+".lrc"))
	if err != nil {
		t.Fatalf("rollback did not restore lrc name: %v", err)
	}
	if string(restored) != string(lrcOriginal) {
		t.Fatalf("rollback changed lrc bytes")
	}
	if _, err := m.RepairRollback(record.ID); err == nil {
		t.Fatal("second rollback must be refused")
	}
}

func TestRepairConflictPolicies(t *testing.T) {
	m, lib, root := newRepairTestManager(t)
	stem := mojibake(t, "断桥残雪")
	audio := filepath.Join(root, stem+".mp3")
	writeFakeAudio(t, audio, 64)
	writeFakeAudio(t, filepath.Join(root, "断桥残雪.mp3"), 32)
	_, _ = lib.Scan()

	plan, err := m.RepairPreview(RepairRequest{Paths: []string{audio}, Ops: []string{"rename"}})
	if err != nil {
		t.Fatal(err)
	}
	if plan.Conflicts != 1 || plan.Pending != 0 {
		t.Fatalf("skip preview = %+v", plan)
	}

	if _, _, err := m.RepairApply(RepairRequest{Paths: []string{audio}, Ops: []string{"rename"}, Conflict: "abort"}); err == nil {
		t.Fatal("abort policy must refuse the batch")
	}
	if _, err := os.Stat(audio); err != nil {
		t.Fatalf("abort changed the file: %v", err)
	}

	if _, _, err := m.RepairApply(RepairRequest{Paths: []string{audio}, Ops: []string{"rename"}, Conflict: "number"}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(root, "断桥残雪 (1).mp3")); err != nil {
		t.Fatalf("number policy did not pick a free name: %v", err)
	}
}

func TestRepairSkipsSiblingFormatsAndRejectsOutsidePaths(t *testing.T) {
	m, lib, root := newRepairTestManager(t)
	stem := mojibake(t, "断桥残雪")
	audio := filepath.Join(root, stem+".flac")
	writeFakeAudio(t, audio, 64)
	writeFakeAudio(t, filepath.Join(root, stem+".mp3"), 64)
	_, _ = lib.Scan()

	plan, err := m.RepairPreview(RepairRequest{Paths: []string{audio, filepath.Join(t.TempDir(), "x.mp3")}, Ops: []string{"rename"}})
	if err != nil {
		t.Fatal(err)
	}
	if plan.Pending != 0 {
		t.Fatalf("sibling twin must not be renamed: %+v", plan)
	}
	var sawSibling, sawOutside bool
	for _, change := range plan.Changes {
		if strings.Contains(change.Reason, "同名") {
			sawSibling = true
		}
		if strings.Contains(change.Reason, "音乐目录") {
			sawOutside = true
		}
	}
	if !sawSibling || !sawOutside {
		t.Fatalf("missing reasons: %+v", plan.Changes)
	}
}

func TestRepairRejectsUnknownOperation(t *testing.T) {
	m, _, _ := newRepairTestManager(t)
	if _, err := m.RepairPreview(RepairRequest{Paths: []string{"x.mp3"}, Ops: []string{"explode"}}); err == nil {
		t.Fatal("unknown op must be rejected")
	}
}

func TestRepairFixesLocalMetaAndRollsBack(t *testing.T) {
	m, lib, root := newRepairTestManager(t)
	audio := filepath.Join(root, "song.mp3")
	writeFakeAudio(t, audio, 64)
	if _, err := lib.Scan(); err != nil {
		t.Fatal(err)
	}
	brokenName := mojibake(t, "断桥残雪")
	brokenArtist := mojibake(t, "许嵩")
	brokenAlbum := mojibake(t, "自定义")
	if _, err := lib.UpdateMeta(audio, brokenName, brokenArtist, brokenAlbum); err != nil {
		t.Fatal(err)
	}
	before, err := os.ReadFile(audio)
	if err != nil {
		t.Fatal(err)
	}

	req := RepairRequest{Paths: []string{audio}, Ops: []string{"meta"}}
	plan, err := m.RepairPreview(req)
	if err != nil {
		t.Fatal(err)
	}
	if plan.Pending != 3 {
		t.Fatalf("meta preview = %+v", plan)
	}
	record, _, err := m.RepairApply(req)
	if err != nil {
		t.Fatal(err)
	}
	meta, ok := lib.metaFor(audio)
	if !ok || meta.Name != "断桥残雪" || meta.Artist != "许嵩" || meta.Album != "自定义" {
		t.Fatalf("meta after repair = %+v (ok=%v)", meta, ok)
	}
	after, err := os.ReadFile(audio)
	if err != nil {
		t.Fatal(err)
	}
	if string(before) != string(after) {
		t.Fatal("meta repair must not rewrite audio bytes")
	}

	if _, err := m.RepairRollback(record.ID); err != nil {
		t.Fatal(err)
	}
	restored, ok := lib.metaFor(audio)
	if !ok || restored.Name != brokenName || restored.Artist != brokenArtist || restored.Album != brokenAlbum {
		t.Fatalf("meta after rollback = %+v (ok=%v)", restored, ok)
	}
}
