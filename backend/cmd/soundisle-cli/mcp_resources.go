package main

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
)

const (
	sourcesResourceURI  = "soundisle://sources"
	playerResourceURI   = "soundisle://player"
	jobsResourceURI     = "soundisle://jobs"
	settingsResourceURI = "soundisle://settings"
)

// mcpResources exposes the embedded skill plus live read-only snapshots of the
// core. An agent can inspect the guide and current state without spending tool
// calls on polling-style reads.
func mcpResources() []map[string]any {
	return []map[string]any{
		{
			"uri":         skillResourceURI,
			"name":        "soundisle-skill",
			"title":       "Soundisle agent guide",
			"description": "Tool selection, batch inputs, refs, strict download verification, playback/queue prerequisites, media toolbox and failure handling.",
			"mimeType":    "text/markdown",
		},
		{
			"uri":         sourcesResourceURI,
			"name":        "soundisle-sources",
			"title":       "Music sources",
			"description": "Available sources and configured default search sources.",
			"mimeType":    "application/json",
		},
		{
			"uri":         playerResourceURI,
			"name":        "soundisle-player",
			"title":       "Player and queue snapshot",
			"description": "Current player state and playback queue.",
			"mimeType":    "application/json",
		},
		{
			"uri":         jobsResourceURI,
			"name":        "soundisle-jobs",
			"title":       "Download and toolbox jobs",
			"description": "Current download and media toolbox jobs.",
			"mimeType":    "application/json",
		},
		{
			"uri":         settingsResourceURI,
			"name":        "soundisle-settings",
			"title":       "Settings",
			"description": "Current download, quality, theme and search preferences.",
			"mimeType":    "application/json",
		},
	}
}

func jsonResource(uri string, payload any) (any, *rpcError) {
	data, err := json.MarshalIndent(payload, "", "  ")
	if err != nil {
		return nil, &rpcError{Code: -32603, Message: err.Error()}
	}
	return map[string]any{
		"contents": []map[string]any{{
			"uri":      uri,
			"mimeType": "application/json",
			"text":     string(data),
		}},
	}, nil
}

func (s *mcpServer) readResource(ctx context.Context, uri string) (any, *rpcError) {
	if uri == skillResourceURI {
		return map[string]any{
			"contents": []map[string]any{{
				"uri":      uri,
				"mimeType": "text/markdown",
				"text":     string(skillMarkdown),
			}},
		}, nil
	}
	switch uri {
	case sourcesResourceURI:
		value, err := s.api.Sources(ctx)
		if err != nil {
			return nil, &rpcError{Code: -32603, Message: err.Error()}
		}
		return jsonResource(uri, value)
	case playerResourceURI:
		state, err := s.api.PlayerState(ctx)
		if err != nil {
			return nil, &rpcError{Code: -32603, Message: err.Error()}
		}
		queue, err := s.api.Queue(ctx)
		if err != nil {
			return nil, &rpcError{Code: -32603, Message: err.Error()}
		}
		return jsonResource(uri, map[string]any{"player": state, "queue": queue})
	case jobsResourceURI:
		downloads, err := s.api.Downloads(ctx)
		if err != nil {
			return nil, &rpcError{Code: -32603, Message: err.Error()}
		}
		tools, err := s.api.ToolJobs(ctx)
		if err != nil {
			return nil, &rpcError{Code: -32603, Message: err.Error()}
		}
		exports, err := s.api.ExportJobs(ctx)
		if err != nil {
			return nil, &rpcError{Code: -32603, Message: err.Error()}
		}
		return jsonResource(uri, map[string]any{"downloads": downloads, "tools": tools, "exports": exports})
	case settingsResourceURI:
		value, err := s.api.Settings(ctx)
		if err != nil {
			return nil, &rpcError{Code: -32603, Message: err.Error()}
		}
		return jsonResource(uri, value)
	default:
		return nil, &rpcError{Code: -32602, Message: "unknown resource: " + uri}
	}
}

func mcpPrompts() []map[string]any {
	return []map[string]any{
		{
			"name":        "play_music",
			"title":       "Play music",
			"description": "Find and play a song or a list of songs, then report what is playing.",
			"arguments": []map[string]any{{
				"name": "request", "description": "What the user wants to hear", "required": true,
			}},
		},
		{
			"name":        "download_music",
			"title":       "Download music",
			"description": "Download one or a batch of songs and verify final files and actual quality.",
			"arguments": []map[string]any{
				{"name": "request", "description": "Songs or list description", "required": true},
				{"name": "quality", "description": "studio (default) or any", "required": false},
			},
		},
		{
			"name":        "import_playlist",
			"title":       "Import a playlist",
			"description": "Preview an import from pasted text or an M3U file, then create the playlist after confirmation.",
			"arguments": []map[string]any{{
				"name": "request", "description": "Playlist source and intended name", "required": true,
			}},
		},
		{
			"name":        "organize_local_library",
			"title":       "Organize local library",
			"description": "Inspect the local library, fix metadata or fill missing cover/lyrics, and preview safe cleanup.",
			"arguments": []map[string]any{{
				"name": "request", "description": "What the user wants organized", "required": true,
			}},
		},
		{
			"name":        "convert_media",
			"title":       "Convert or trim media",
			"description": "Use the desktop media toolbox for conversion, trimming, extraction or repair.",
			"arguments": []map[string]any{{
				"name": "request", "description": "Input files and desired output", "required": true,
			}},
		},
		{
			"name":        "diagnose_setup",
			"title":       "Diagnose a broken setup",
			"description": "Run doctor and inspect relevant state before suggesting fixes.",
			"arguments":   []map[string]any{},
		},
	}
}

func promptArgument(args map[string]any, key string) string {
	if args == nil {
		return ""
	}
	if value, ok := args[key].(string); ok {
		return strings.TrimSpace(value)
	}
	return ""
}

func (s *mcpServer) getPrompt(name string, args map[string]any) (any, *rpcError) {
	request := promptArgument(args, "request")
	if request == "" && name != "diagnose_setup" {
		return nil, &rpcError{Code: -32602, Message: "argument request is required"}
	}
	var body string
	switch name {
	case "play_music":
		body = fmt.Sprintf("Use the Soundisle MCP tools to play: %s.\nStart with find (quality studio) if you need candidates, then call play once with the chosen songs or refs. If the player is not connected, report the doctor hint instead of looping.", request)
	case "download_music":
		quality := promptArgument(args, "quality")
		if quality == "" {
			quality = "studio"
		}
		body = fmt.Sprintf("Use Soundisle MCP to download: %s.\nResolve with find (quality %s) if needed, then call download once with songs/refs/queries and wait:true. Report per-item failures and verify status, path, preview, fallback and actualBitrate.", request, quality)
	case "import_playlist":
		body = fmt.Sprintf("Use Soundisle MCP to import a playlist: %s.\nUse playlists action=import_list or import_m3u for a dry run first, show the match report and wait for user confirmation before creating the playlist.", request)
	case "organize_local_library":
		body = fmt.Sprintf("Use Soundisle MCP to organize the local library: %s.\nUse library action=list/duplicates for inspection; prefer library complete or meta for edits. Dedupe/trash are dry runs until the user confirms apply:true.", request)
	case "convert_media":
		body = fmt.Sprintf("Use Soundisle MCP media toolbox for: %s.\nCheck tools action=capabilities first, then convert/trim/extract with inputs and wait:true. Show repair previews and ask before repair_apply.", request)
	case "diagnose_setup":
		body = "Use Soundisle MCP system action=doctor to check the setup. Read checks item by item, explain failures separately from warnings, and inspect sources/player/jobs only when relevant. Do not guess the port or token."
	default:
		return nil, &rpcError{Code: -32602, Message: "unknown prompt: " + name}
	}
	return map[string]any{
		"description": "Soundisle MCP workflow prompt",
		"messages": []map[string]any{{
			"role":    "user",
			"content": map[string]any{"type": "text", "text": body},
		}},
	}, nil
}
