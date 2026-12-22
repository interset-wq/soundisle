package api

import (
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

// Export statuses. Item statuses additionally use planned/pending and the
// per-stage resolving/downloading/transcoding/writing values.
const (
	ExportStatusPlanned  = "planned"
	ExportStatusQueued   = "queued"
	ExportStatusRunning  = "running"
	ExportStatusDone     = "done"
	ExportStatusPartial  = "partial"
	ExportStatusFailed   = "failed"
	ExportStatusCanceled = "canceled"
)

// ExportRequest is the POST /api/v1/exports body. It accepts the batch
// selectors shared by the action layer plus export-only selectors (local
// library, downloads, queue, history, pasted lists, M3U files and URLs).
type ExportRequest struct {
	Preset      string `json:"preset,omitempty"`
	Target      string `json:"target,omitempty"` // alias for preset (CLI --target)
	To          string `json:"to,omitempty"`
	Destination string `json:"destination,omitempty"` // alias for to
	Name        string `json:"name,omitempty"`
	Bitrate     int    `json:"bitrate,omitempty"`
	Layout      string `json:"layout,omitempty"` // flat | artist_album | playlist

	EmbedCover     *bool  `json:"embedCover,omitempty"`
	SidecarLyrics  *bool  `json:"sidecarLyrics,omitempty"`
	PlaylistFile   *bool  `json:"playlistFile,omitempty"`
	AsciiFilenames *bool  `json:"asciiFilenames,omitempty"`
	FilenameTempl  string `json:"filenameTemplate,omitempty"`

	DryRun                 bool   `json:"dryRun,omitempty"`
	Wait                   bool   `json:"wait,omitempty"`
	TimeoutSeconds         int    `json:"timeoutSeconds,omitempty"`
	AllowInsufficientSpace bool   `json:"allowInsufficientSpace,omitempty"`
	IdempotencyKey         string `json:"idempotencyKey,omitempty"`

	// Shared action selectors.
	Songs    []model.Song    `json:"songs,omitempty"`
	Refs     []string        `json:"refs,omitempty"`
	Query    string          `json:"query,omitempty"`
	Queries  []string        `json:"queries,omitempty"`
	Playlist string          `json:"playlist,omitempty"`
	Toplist  *ActionSelector `json:"toplist,omitempty"`
	Album    *ActionSelector `json:"album,omitempty"`

	// Export-only selectors.
	Playlists       []string         `json:"playlists,omitempty"`
	Toplists        []ActionSelector `json:"toplists,omitempty"`
	Albums          []ActionSelector `json:"albums,omitempty"`
	OnlinePlaylists []ActionSelector `json:"onlinePlaylists,omitempty"`
	Library         bool             `json:"library,omitempty"`
	LibraryQuery    string           `json:"libraryQuery,omitempty"`
	LocalPaths      []string         `json:"localPaths,omitempty"`
	DownloadIDs     []string         `json:"downloadIds,omitempty"`
	Downloads       bool             `json:"downloads,omitempty"`
	Queue           bool             `json:"queue,omitempty"`
	History         bool             `json:"history,omitempty"`
	HistoryLimit    int              `json:"historyLimit,omitempty"`
	Text            string           `json:"text,omitempty"`
	M3UPath         string           `json:"m3uPath,omitempty"`
	M3UPaths        []string         `json:"m3uPaths,omitempty"`
	M3UContent      string           `json:"m3uContent,omitempty"`
	URLs            []string         `json:"urls,omitempty"`

	Sources       []string `json:"sources,omitempty"`
	Quality       string   `json:"quality,omitempty"`
	Limit         int      `json:"limit,omitempty"`
	ContinueOnErr *bool    `json:"continueOnError,omitempty"`
}

// ExportOptions is the validated, resolved policy stored on an export job.
type ExportOptions struct {
	Preset           string `json:"preset"`
	PresetName       string `json:"presetName,omitempty"`
	Format           string `json:"format"`
	Lossy            bool   `json:"lossy"`
	QualityProfile   string `json:"qualityProfile,omitempty"`
	BitrateKbps      int    `json:"bitrateKbps,omitempty"`
	SampleRate       int    `json:"sampleRate,omitempty"`
	Channels         string `json:"channels,omitempty"`
	TagVersion       string `json:"tagVersion,omitempty"`
	EmbedCover       bool   `json:"embedCover"`
	SidecarLyrics    bool   `json:"sidecarLyrics"`
	PlaylistFile     bool   `json:"playlistFile"`
	Layout           string `json:"layout"`
	FilenameTemplate string `json:"filenameTemplate"`
	AsciiFilenames   bool   `json:"asciiFilenames,omitempty"`
	Universal        bool   `json:"universal"`
	Warning          string `json:"warning,omitempty"`
}

// ExportItem is one track in an export plan/job.
type ExportItem struct {
	Index           int               `json:"index"`
	Input           string            `json:"input,omitempty"`
	Kind            string            `json:"kind,omitempty"`
	Ref             string            `json:"ref,omitempty"`
	Song            *model.Song       `json:"song,omitempty"`
	Folder          string            `json:"folder,omitempty"`
	SourcePath      string            `json:"sourcePath,omitempty"`
	DownloadTaskID  string            `json:"downloadTaskId,omitempty"`
	DownloadQuality *ResolutionReport `json:"downloadQuality,omitempty"`
	Status          string            `json:"status"`
	Decision        string            `json:"decision,omitempty"`
	DecisionReason  string            `json:"reason,omitempty"`
	SourceFormat    string            `json:"sourceFormat,omitempty"`
	SourceBitrate   int               `json:"sourceBitrate,omitempty"`
	TargetFormat    string            `json:"targetFormat,omitempty"`
	OutputPath      string            `json:"outputPath,omitempty"`
	OutputRel       string            `json:"outputRel,omitempty"`
	OutputBytes     int64             `json:"outputBytes,omitempty"`
	LyricsBytes     int64             `json:"lyricsBytes,omitempty"`
	EstimatedBytes  int64             `json:"estimatedBytes,omitempty"`
	LyricsRel       string            `json:"lyricsRel,omitempty"`
	CoverEmbedded   bool              `json:"coverEmbedded,omitempty"`
	Progress        float64           `json:"progress"`
	Error           string            `json:"error,omitempty"`
	Code            string            `json:"code,omitempty"`
	Hint            string            `json:"hint,omitempty"`
	Attempts        int               `json:"attempts,omitempty"`
}

// ExportSummary aggregates item counts and byte totals.
type ExportSummary struct {
	Requested      int   `json:"requested"`
	Resolved       int   `json:"resolved"`
	Duplicates     int   `json:"duplicates"`
	Planned        int   `json:"planned"`
	Pending        int   `json:"pending"`
	Active         int   `json:"active"`
	Done           int   `json:"done"`
	Skipped        int   `json:"skipped"`
	Failed         int   `json:"failed"`
	Canceled       int   `json:"canceled"`
	EstimatedBytes int64 `json:"estimatedBytes"`
	OutputBytes    int64 `json:"outputBytes"`
}

// ExportJob is a persistent export job (and also the dry-run preview shape
// with status "planned").
type ExportJob struct {
	ID              string        `json:"id"`
	Status          string        `json:"status"`
	Options         ExportOptions `json:"options"`
	Destination     string        `json:"destination"`
	Name            string        `json:"name,omitempty"`
	Items           []ExportItem  `json:"items"`
	Summary         ExportSummary `json:"summary"`
	EstimatedBytes  int64         `json:"estimatedBytes,omitempty"`
	ActualBytes     int64         `json:"actualBytes,omitempty"`
	FreeSpaceBytes  int64         `json:"freeSpaceBytes,omitempty"`
	FreeSpaceKnown  bool          `json:"freeSpaceKnown"`
	SufficientSpace bool          `json:"sufficientSpace"`
	Blocked         bool          `json:"blocked,omitempty"`
	Warnings        []string      `json:"warnings,omitempty"`
	ManifestPath    string        `json:"manifestPath,omitempty"`
	ManifestRel     string        `json:"manifestRel,omitempty"`
	ManifestTxtPath string        `json:"manifestTxtPath,omitempty"`
	ManifestTxtRel  string        `json:"manifestTxtRel,omitempty"`
	PlaylistPath    string        `json:"playlistPath,omitempty"`
	PlaylistRel     string        `json:"playlistRel,omitempty"`
	Progress        float64       `json:"progress"`
	Error           string        `json:"error,omitempty"`
	CreatedAt       time.Time     `json:"createdAt"`
	UpdatedAt       time.Time     `json:"updatedAt"`
	FinishedAt      *time.Time    `json:"finishedAt,omitempty"`
	DryRun          bool          `json:"dryRun,omitempty"`
	TimedOut        bool          `json:"timedOut,omitempty"`
}

func copyExportJob(job *ExportJob) *ExportJob {
	if job == nil {
		return nil
	}
	clone := *job
	clone.Items = make([]ExportItem, len(job.Items))
	for i, item := range job.Items {
		clone.Items[i] = item
		if item.Song != nil {
			song := *item.Song
			if item.Song.Extra != nil {
				song.Extra = make(map[string]string, len(item.Song.Extra))
				for k, v := range item.Song.Extra {
					song.Extra[k] = v
				}
			}
			clone.Items[i].Song = &song
		}
		if item.DownloadQuality != nil {
			q := *item.DownloadQuality
			q.FallbackSteps = append([]string(nil), item.DownloadQuality.FallbackSteps...)
			clone.Items[i].DownloadQuality = &q
		}
	}
	clone.Warnings = append([]string(nil), job.Warnings...)
	if job.FinishedAt != nil {
		t := *job.FinishedAt
		clone.FinishedAt = &t
	}
	return &clone
}
