package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"strings"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// BackupExport fetches the portable backup document from the core.
func (a *API) BackupExport(ctx context.Context) (coreapi.BackupBundle, error) {
	var out coreapi.BackupBundle
	err := a.client.getJSON(ctx, "/api/v1/backup", nil, &out)
	return out, err
}

// BackupImport posts a raw backup document and returns the merge summary.
func (a *API) BackupImport(ctx context.Context, raw json.RawMessage) (coreapi.BackupImportSummary, error) {
	var out coreapi.BackupImportSummary
	err := a.client.postJSON(ctx, "/api/v1/backup", raw, &out)
	return out, err
}

func cmdBackup(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) == 0 {
		fmt.Fprintln(os.Stderr, "usage: soundisle-cli backup export [--out FILE] | backup import <FILE|->")
		return 2
	}
	mode := args[0]
	switch mode {
	case "export":
		return cmdBackupExport(ctx, opts, args[1:])
	case "import":
		return cmdBackupImport(ctx, opts, args[1:])
	default:
		fmt.Fprintf(os.Stderr, "unknown backup action %q\nusage: soundisle-cli backup export [--out FILE] | backup import <FILE|->\n", mode)
		return 2
	}
}

func cmdBackupExport(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("backup export", flag.ContinueOnError)
	var outPath string
	fs.StringVar(&outPath, "out", "", "write the backup JSON to this file instead of stdout")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	if len(fs.Args()) > 0 {
		fmt.Fprintln(os.Stderr, "usage: soundisle-cli backup export [--out FILE]")
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	api := newAPI(client)
	bundle, err := api.BackupExport(ctx)
	if err != nil {
		return failJSON(err, opts.json)
	}
	raw, err := json.MarshalIndent(bundle, "", "  ")
	if err != nil {
		return failJSON(err, opts.json)
	}
	raw = append(raw, '\n')
	if strings.TrimSpace(outPath) == "" {
		// Exporting to stdout stays a pure JSON document so it can be piped or
		// redirected into a file without extra cleanup.
		_, _ = os.Stdout.Write(raw)
		return 0
	}
	if err := os.WriteFile(outPath, raw, 0o600); err != nil {
		return failJSON(fmt.Errorf("write backup: %w", err), opts.json)
	}
	songs := 0
	for _, c := range bundle.Collections {
		songs += len(c.Songs)
	}
	if opts.json {
		return printJSON(map[string]any{
			"ok":          true,
			"path":        outPath,
			"collections": len(bundle.Collections),
			"songs":       songs,
			"history":     len(bundle.History),
		})
	}
	fmt.Printf("已导出备份到 %s（%d 个歌单/收藏，%d 首歌曲，%d 条播放记录）\n",
		outPath, len(bundle.Collections), songs, len(bundle.History))
	return 0
}

func cmdBackupImport(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("backup import", flag.ContinueOnError)
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	rest := fs.Args()
	if len(rest) != 1 {
		fmt.Fprintln(os.Stderr, "usage: soundisle-cli backup import <FILE|->")
		return 2
	}
	var raw []byte
	var err error
	if rest[0] == "-" {
		raw, err = io.ReadAll(os.Stdin)
	} else {
		raw, err = os.ReadFile(rest[0])
	}
	if err != nil {
		return failJSON(fmt.Errorf("read backup: %w", err), opts.json)
	}
	if !json.Valid(raw) {
		return failJSON(fmt.Errorf("backup file is not valid JSON"), opts.json)
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	api := newAPI(client)
	summary, err := api.BackupImport(ctx, raw)
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(summary)
	}
	fmt.Printf("恢复完成：歌单/收藏 新建 %d、合并 %d；歌曲 新增 %d、跳过 %d；播放记录 新增 %d、跳过 %d；设置已%s\n",
		summary.CollectionsCreated, summary.CollectionsMerged,
		summary.SongsAdded, summary.SongsSkipped,
		summary.HistoryAdded, summary.HistorySkipped,
		map[bool]string{true: "应用", false: "保留"}[summary.SettingsApplied])
	return 0
}
