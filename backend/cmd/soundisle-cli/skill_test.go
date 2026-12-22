package main

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestEmbeddedSkill(t *testing.T) {
	// Git may check the embedded markdown out with CRLF line endings on
	// Windows; normalize before validating the frontmatter.
	text := strings.ReplaceAll(string(skillMarkdown), "\r\n", "\n")
	if !strings.HasPrefix(text, "---\n") {
		t.Fatal("skill must start with YAML frontmatter")
	}
	if !strings.Contains(text, "\nname: soundisle\n") {
		t.Error("skill frontmatter must name the skill soundisle")
	}
	if !strings.Contains(text, "\ndescription: ") {
		t.Error("skill frontmatter must have a description")
	}
	for _, want := range []string{
		"find", "play", "download", "queries", "refs", "player", "jobs", "system",
		"export", "tf-card-mp3", "flac-lossless", "insufficient_space",
		"minBitrate", "extra.preview", "quality", "extra.uploader", "tools",
		"repair_preview", "repair_apply", "repair_rollback", "confirm:true",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("skill should mention %q", want)
		}
	}
}

func TestSkillInstall(t *testing.T) {
	dir := t.TempDir()
	opts := globalOptions{}
	ctx := context.Background()

	if code := cmdSkill(ctx, opts, []string{"install", "--dir", dir}); code != 0 {
		t.Fatalf("install returned %d", code)
	}
	path := filepath.Join(dir, "soundisle", "SKILL.md")
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != string(skillMarkdown) {
		t.Fatal("installed skill does not match the embedded skill")
	}

	if code := cmdSkill(ctx, opts, []string{"install", "--dir", dir}); code == 0 {
		t.Fatal("second install without --force should fail")
	}
	if code := cmdSkill(ctx, opts, []string{"install", "--dir", dir, "--force"}); code != 0 {
		t.Fatalf("forced install returned %d", code)
	}
}

func TestSkillPathUnknownAgent(t *testing.T) {
	if code := cmdSkill(context.Background(), globalOptions{}, []string{"path", "--agent", "nope"}); code == 0 {
		t.Fatal("unknown agent should fail")
	}
}
