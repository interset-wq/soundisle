package main

import (
	"context"
	_ "embed"
	"flag"
	"fmt"
	"os"
	"path/filepath"
)

// skillMarkdown is the agent-facing operating guide shipped with the CLI. It
// is embedded so `soundisle-cli skill` works even when only the binary is present,
// and so the release bundle always matches the binary.
//
//go:embed skilldata/SKILL.md
var skillMarkdown []byte

func cmdSkill(_ context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("skill", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	agent := fs.String("agent", "opencode", "target agent: opencode or claude")
	dir := fs.String("dir", "", "skills directory to install into (overrides --agent)")
	force := fs.Bool("force", false, "overwrite an existing SKILL.md")
	fs.Usage = func() {
		fmt.Fprint(os.Stderr, `Usage:
  soundisle skill                   Print the embedded agent skill
  soundisle skill show              Print the embedded agent skill
  soundisle skill path              Print the default install path
  soundisle skill install           Install for an agent
  soundisle skill install --agent claude
  soundisle skill install --dir ~/skills

Flags:
  --agent opencode|claude  Target agent (default opencode)
  --dir <path>             Skills root to install into; SKILL.md goes in <path>/soundisle/
  --force                  Overwrite an existing skill file
`)
	}
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	rest := fs.Args()
	action := "show"
	if len(rest) > 0 {
		action = rest[0]
	}

	switch action {
	case "show", "print":
		fmt.Print(string(skillMarkdown))
		return 0

	case "path":
		root, err := skillRoot(*agent, *dir)
		if err != nil {
			return fail(err)
		}
		path := filepath.Join(root, "soundisle", "SKILL.md")
		if opts.json {
			return printJSON(map[string]any{"agent": *agent, "path": path})
		}
		fmt.Println(path)
		return 0

	case "install":
		root, err := skillRoot(*agent, *dir)
		if err != nil {
			return fail(err)
		}
		path := filepath.Join(root, "soundisle", "SKILL.md")
		if _, err := os.Stat(path); err == nil && !*force {
			return fail(fmt.Errorf("%s already exists; pass --force to overwrite", path))
		}
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			return fail(err)
		}
		if err := os.WriteFile(path, skillMarkdown, 0o644); err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{
				"agent": *agent, "path": path, "installed": true,
			})
		}
		fmt.Printf("installed %s\n", path)
		fmt.Println("Restart the agent (or start a new session) so it can discover the skill.")
		return 0

	default:
		fmt.Fprintf(os.Stderr, "unknown skill action %q\n\n", action)
		fs.Usage()
		return 2
	}
}

// skillRoot resolves the skills directory for the selected agent. --dir wins
// so users can target any tool that expects a skills folder.
func skillRoot(agent, dir string) (string, error) {
	if dir != "" {
		abs, err := filepath.Abs(dir)
		if err != nil {
			return "", err
		}
		return abs, nil
	}
	switch agent {
	case "opencode":
		base, err := os.UserConfigDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(base, "opencode", "skills"), nil
	case "claude":
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, ".claude", "skills"), nil
	default:
		return "", fmt.Errorf("unknown agent %q; use opencode, claude or --dir", agent)
	}
}
