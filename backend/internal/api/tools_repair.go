package api

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/guohuiyuan/music-lib/model"
)

// Repair operations. Each one can be selected on its own; the preview lists
// every change before anything is written.
const (
	repairOpRename = "rename"
	repairOpLRC    = "lrc"
	repairOpMeta   = "meta"
	// repairOpInput marks an input that was refused before planning.
	repairOpInput = "input"
)

const (
	repairConflictSkip   = "skip"
	repairConflictNumber = "number"
	repairConflictAbort  = "abort"
	repairBatchLimit     = 500
)

// RepairRequest selects files and operations. An empty Ops list runs all of
// them; Conflict defaults to skip.
type RepairRequest struct {
	Paths    []string `json:"paths"`
	Ops      []string `json:"ops,omitempty"`
	Conflict string   `json:"conflict,omitempty"`
}

// RepairChange is one planned or applied step, shown as original → repaired.
type RepairChange struct {
	Op      string `json:"op"`
	Field   string `json:"field,omitempty"`
	Path    string `json:"path"`
	Before  string `json:"before"`
	After   string `json:"after"`
	Target  string `json:"target,omitempty"`
	Skipped bool   `json:"skipped,omitempty"`
	Reason  string `json:"reason,omitempty"`
}

// RepairPlan is the preview returned before any write happens.
type RepairPlan struct {
	Changes   []RepairChange `json:"changes"`
	Pending   int            `json:"pending"`
	Conflicts int            `json:"conflicts"`
	Aborted   bool           `json:"aborted"`
}

// ToolRepairRecord is one applied repair. Undo keeps the original .lrc bytes,
// the previous local_meta and the original names so the batch can be reversed.
type ToolRepairRecord struct {
	ID         string         `json:"id"`
	CreatedAt  time.Time      `json:"createdAt"`
	Ops        []string       `json:"ops"`
	Changes    []RepairChange `json:"changes"`
	Undo       []repairUndo   `json:"undo,omitempty"`
	RolledBack bool           `json:"rolledBack"`
}

type repairUndo struct {
	Op       string     `json:"op"`
	Path     string     `json:"path"`
	Target   string     `json:"target,omitempty"`
	Original []byte     `json:"original,omitempty"`
	Prev     *localMeta `json:"prev,omitempty"`
}

type repairRename struct {
	src string
	dst string
}

type repairLRC struct {
	path     string
	text     []byte
	original []byte
}

// repairGroup holds the writes for one audio file. Renames run first (audio
// before its sidecars), then local_meta moves and updates, then the .lrc.
type repairGroup struct {
	orig       string
	audio      string
	renames    []repairRename
	metaFields map[string]string
	lrc        *repairLRC
}

func normalizeRepairOps(ops []string) (map[string]bool, []string, error) {
	if len(ops) == 0 {
		all := []string{repairOpRename, repairOpLRC, repairOpMeta}
		return map[string]bool{repairOpRename: true, repairOpLRC: true, repairOpMeta: true}, all, nil
	}
	set := map[string]bool{}
	list := []string{}
	for _, raw := range ops {
		op := strings.ToLower(strings.TrimSpace(raw))
		switch op {
		case repairOpRename, repairOpLRC, repairOpMeta:
			if !set[op] {
				list = append(list, op)
			}
			set[op] = true
		default:
			return nil, nil, errors.New("不支持的修复操作：" + raw)
		}
	}
	return set, list, nil
}

// repairSidecars lists the existing .lrc and cover files that belong to an
// audio file. They are renamed together with the audio.
func repairSidecars(audio string) []string {
	base := strings.TrimSuffix(audio, filepath.Ext(audio))
	out := []string{}
	if lrc := lyricSidecarPath(audio); fileExists(lrc) {
		out = append(out, lrc)
	}
	candidates := make([]string, 0, len(sidecarCoverExts)*2)
	for _, ext := range sidecarCoverExts {
		candidates = append(candidates, base+".cover"+ext)
	}
	for _, ext := range []string{".jpg", ".jpeg", ".png", ".webp"} {
		candidates = append(candidates, base+ext)
	}
	for _, path := range candidates {
		if fileExists(path) {
			out = append(out, path)
		}
	}
	return out
}

// chooseRepairBase picks a base name whose audio and sidecar targets are all
// free. Under the number policy it tries "name (1)", "name (2)", …
func chooseRepairBase(dir, fixed string, suffixes []string, planned map[string]bool, policy string) (string, bool) {
	for i := 0; i < 1000; i++ {
		name := fixed
		if i > 0 {
			name = fmt.Sprintf("%s (%d)", fixed, i)
		}
		free := true
		for _, suffix := range suffixes {
			target := filepath.Join(dir, name+suffix)
			if planned[target] || fileExists(target) {
				free = false
				break
			}
		}
		if free {
			for _, suffix := range suffixes {
				planned[filepath.Join(dir, name+suffix)] = true
			}
			return name, true
		}
		if policy != repairConflictNumber {
			return "", false
		}
	}
	return "", false
}

func (l *Library) songAt(path string) model.Song {
	l.mu.RLock()
	defer l.mu.RUnlock()
	if entry := l.entries[path]; entry != nil {
		return entry.song
	}
	return model.Song{}
}

func (l *Library) setMeta(path string, meta localMeta) error {
	l.mu.Lock()
	l.meta[path] = meta
	l.mu.Unlock()
	return l.saveMetaEntry(path, &meta)
}

func (l *Library) clearMeta(path string) error {
	l.mu.Lock()
	_, had := l.meta[path]
	delete(l.meta, path)
	l.mu.Unlock()
	if !had {
		return nil
	}
	return l.saveMetaEntry(path, nil)
}

// moveMeta carries a local_meta override to a new path after a rename.
func (l *Library) moveMeta(from, to string) {
	l.mu.Lock()
	meta, ok := l.meta[from]
	if ok {
		delete(l.meta, from)
		l.meta[to] = meta
	}
	l.mu.Unlock()
	if ok {
		_ = l.saveMetaEntry(from, nil)
		_ = l.saveMetaEntry(to, &meta)
	}
}

func renameNoOverwrite(src, dst string) error {
	if fileExists(dst) {
		return errors.New("目标文件已存在")
	}
	return os.Rename(src, dst)
}

var utf8BOM = []byte{0xEF, 0xBB, 0xBF}

// planRepair reads the library state and produces the preview plus the write
// groups. Preview and apply both call it, so what the user confirms is what
// runs, as long as the files did not change in between.
func (m *ToolJobManager) planRepair(req RepairRequest) (RepairPlan, []repairGroup, error) {
	plan := RepairPlan{Changes: []RepairChange{}}
	if m.library == nil {
		return plan, nil, errors.New("音乐库不可用")
	}
	want, _, err := normalizeRepairOps(req.Ops)
	if err != nil {
		return plan, nil, err
	}
	policy := strings.ToLower(strings.TrimSpace(req.Conflict))
	switch policy {
	case "":
		policy = repairConflictSkip
	case repairConflictSkip, repairConflictNumber, repairConflictAbort:
	default:
		return plan, nil, errors.New("冲突处理方式无效")
	}
	paths := []string{}
	seen := map[string]bool{}
	for _, raw := range req.Paths {
		path := strings.TrimSpace(strings.TrimPrefix(strings.TrimSpace(raw), "local:"))
		if path == "" {
			continue
		}
		path = filepath.Clean(path)
		if !seen[path] {
			seen[path] = true
			paths = append(paths, path)
		}
	}
	if len(paths) == 0 {
		return plan, nil, errors.New("请先选择文件")
	}
	if len(paths) > repairBatchLimit {
		return plan, nil, errors.New("一次最多处理 500 首")
	}

	planned := map[string]bool{}
	groups := []repairGroup{}
	for _, path := range paths {
		if !m.library.within(path) {
			plan.Changes = append(plan.Changes, RepairChange{Op: repairOpInput, Path: path, Skipped: true, Reason: "只能处理音乐目录内的文件"})
			continue
		}
		ext := filepath.Ext(path)
		if !audioExtensions[strings.ToLower(ext)] {
			plan.Changes = append(plan.Changes, RepairChange{Op: repairOpInput, Path: path, Skipped: true, Reason: "不是受支持的音乐文件"})
			continue
		}
		if !fileExists(path) {
			plan.Changes = append(plan.Changes, RepairChange{Op: repairOpInput, Path: path, Skipped: true, Reason: "文件不存在"})
			continue
		}
		group := repairGroup{orig: path, audio: path}
		dir := filepath.Dir(path)
		stem := strings.TrimSuffix(filepath.Base(path), ext)
		base := strings.TrimSuffix(path, ext)
		sidecars := repairSidecars(path)

		if want[repairOpRename] {
			fixed := fixMojibakeText(stem)
			if fixed != "" && fixed != stem {
				if siblingAudioExists(path) {
					plan.Changes = append(plan.Changes, RepairChange{Op: repairOpRename, Path: path, Before: stem + ext, Skipped: true, Reason: "同名的其他格式文件存在，请先手动整理"})
				} else {
					suffixes := []string{ext}
					for _, sc := range sidecars {
						suffixes = append(suffixes, strings.TrimPrefix(sc, base))
					}
					name, ok := chooseRepairBase(dir, fixed, suffixes, planned, policy)
					if !ok {
						plan.Conflicts++
						if policy == repairConflictAbort {
							plan.Aborted = true
						}
						plan.Changes = append(plan.Changes, RepairChange{Op: repairOpRename, Path: path, Before: stem + ext, After: fixed + ext, Skipped: true, Reason: "目标文件名已存在"})
					} else {
						target := filepath.Join(dir, name+ext)
						group.audio = target
						group.renames = append(group.renames, repairRename{src: path, dst: target})
						plan.Changes = append(plan.Changes, RepairChange{Op: repairOpRename, Path: path, Before: stem + ext, After: name + ext, Target: target})
						for i, sc := range sidecars {
							suffix := suffixes[i+1]
							dst := filepath.Join(dir, name+suffix)
							group.renames = append(group.renames, repairRename{src: sc, dst: dst})
							plan.Changes = append(plan.Changes, RepairChange{Op: repairOpRename, Path: sc, Before: filepath.Base(sc), After: name + suffix, Target: dst})
						}
					}
				}
			}
		}

		if want[repairOpMeta] {
			song := m.library.songAt(path)
			override, _ := m.library.metaFor(path)
			fields := []struct{ key, current string }{
				{"name", firstNonEmpty(override.Name, song.Name)},
				{"artist", firstNonEmpty(override.Artist, song.Artist)},
				{"album", firstNonEmpty(override.Album, song.Album)},
			}
			for _, f := range fields {
				current := strings.TrimSpace(f.current)
				fixed := fixMojibakeText(current)
				if current == "" || fixed == current {
					continue
				}
				if group.metaFields == nil {
					group.metaFields = map[string]string{}
				}
				group.metaFields[f.key] = fixed
				plan.Changes = append(plan.Changes, RepairChange{Op: repairOpMeta, Field: f.key, Path: path, Before: current, After: fixed})
			}
		}

		if want[repairOpLRC] {
			lrcSrc := lyricSidecarPath(path)
			if fileExists(lrcSrc) {
				raw, err := os.ReadFile(lrcSrc)
				if err == nil && !utf8.Valid(bytes.TrimPrefix(raw, utf8BOM)) {
					text := decodeTextBytes(raw)
					if utf8.ValidString(text) && text != string(raw) {
						group.lrc = &repairLRC{path: lyricSidecarPath(group.audio), text: []byte(text), original: raw}
						plan.Changes = append(plan.Changes, RepairChange{Op: repairOpLRC, Path: lrcSrc, Target: group.lrc.path, Before: "非 UTF-8（GBK/Big5）", After: "UTF-8"})
					} else {
						plan.Changes = append(plan.Changes, RepairChange{Op: repairOpLRC, Path: lrcSrc, Skipped: true, Reason: "无法识别 .lrc 编码"})
					}
				}
			}
		}

		if len(group.renames) > 0 || len(group.metaFields) > 0 || group.lrc != nil {
			groups = append(groups, group)
		}
	}
	for _, change := range plan.Changes {
		if !change.Skipped {
			plan.Pending++
		}
	}
	if policy == repairConflictAbort && plan.Conflicts > 0 {
		plan.Aborted = true
	}
	return plan, groups, nil
}

// RepairPreview returns the planned changes without writing anything.
func (m *ToolJobManager) RepairPreview(req RepairRequest) (RepairPlan, error) {
	plan, _, err := m.planRepair(req)
	return plan, err
}

// RepairApply runs the planned writes and stores a record for rollback.
// Aborted batches and empty plans write nothing.
func (m *ToolJobManager) RepairApply(req RepairRequest) (ToolRepairRecord, RepairPlan, error) {
	plan, groups, err := m.planRepair(req)
	if err != nil {
		return ToolRepairRecord{}, plan, err
	}
	if plan.Aborted {
		return ToolRepairRecord{}, plan, errors.New("存在文件名冲突，已按“中止整批”取消全部修复")
	}
	if plan.Pending == 0 {
		return ToolRepairRecord{}, plan, errors.New("没有需要修复的内容")
	}
	_, ops, _ := normalizeRepairOps(req.Ops)
	record := ToolRepairRecord{ID: newToolID("repair-"), CreatedAt: time.Now(), Ops: ops}
	changes := append([]RepairChange(nil), plan.Changes...)
	for _, group := range groups {
		undo, failed := m.applyRepairGroup(group)
		record.Undo = append(record.Undo, undo...)
		changes = append(changes, failed...)
	}
	record.Changes = changes
	_, _ = m.library.Scan()
	if err := m.saveRepairRecord(&record); err != nil {
		return record, plan, fmt.Errorf("无法保存修复记录：%w", err)
	}
	return record, plan, nil
}

func (m *ToolJobManager) applyRepairGroup(group repairGroup) ([]repairUndo, []RepairChange) {
	undo := []repairUndo{}
	failed := []RepairChange{}
	for i, r := range group.renames {
		if err := renameNoOverwrite(r.src, r.dst); err != nil {
			failed = append(failed, RepairChange{Op: repairOpRename, Path: r.src, Before: filepath.Base(r.src), Skipped: true, Reason: err.Error()})
			if i == 0 {
				return undo, failed
			}
			continue
		}
		undo = append(undo, repairUndo{Op: repairOpRename, Path: r.src, Target: r.dst})
		m.library.moveMeta(r.src, r.dst)
		removeCachedAssets(m.library.assetRoot(), r.src)
	}
	if len(group.metaFields) > 0 {
		prev, had := m.library.metaFor(group.audio)
		next := prev
		for field, value := range group.metaFields {
			switch field {
			case "name":
				next.Name = value
			case "artist":
				next.Artist = value
			case "album":
				next.Album = value
			}
		}
		if err := m.library.setMeta(group.audio, next); err != nil {
			failed = append(failed, RepairChange{Op: repairOpMeta, Path: group.audio, Skipped: true, Reason: err.Error()})
		} else {
			entry := repairUndo{Op: repairOpMeta, Path: group.audio}
			if had {
				entry.Prev = &prev
			}
			undo = append(undo, entry)
		}
	}
	if group.lrc != nil {
		if err := writeFileAtomic(group.lrc.path, group.lrc.text); err != nil {
			failed = append(failed, RepairChange{Op: repairOpLRC, Path: group.lrc.path, Skipped: true, Reason: err.Error()})
		} else {
			undo = append(undo, repairUndo{Op: repairOpLRC, Path: group.lrc.path, Original: group.lrc.original})
		}
	}
	return undo, failed
}

// RepairRollback reverses a record in reverse order. Nothing is overwritten:
// a rename back onto an occupied name is reported instead.
func (m *ToolJobManager) RepairRollback(id string) (ToolRepairRecord, error) {
	record, ok := m.loadRepairRecord(id)
	if !ok {
		return ToolRepairRecord{}, errors.New("修复记录不存在")
	}
	if record.RolledBack {
		return record, errors.New("该修复已经回滚")
	}
	failed := []string{}
	for i := len(record.Undo) - 1; i >= 0; i-- {
		u := record.Undo[i]
		switch u.Op {
		case repairOpRename:
			if err := renameNoOverwrite(u.Target, u.Path); err != nil {
				failed = append(failed, filepath.Base(u.Target)+"："+err.Error())
				continue
			}
			m.library.moveMeta(u.Target, u.Path)
		case repairOpLRC:
			if err := writeFileAtomic(u.Path, u.Original); err != nil {
				failed = append(failed, filepath.Base(u.Path)+"："+err.Error())
			}
		case repairOpMeta:
			var err error
			if u.Prev == nil {
				err = m.library.clearMeta(u.Path)
			} else {
				err = m.library.setMeta(u.Path, *u.Prev)
			}
			if err != nil {
				failed = append(failed, filepath.Base(u.Path)+"："+err.Error())
			}
		}
	}
	_, _ = m.library.Scan()
	if len(failed) > 0 {
		return record, fmt.Errorf("部分内容无法回滚：%s", strings.Join(failed, "；"))
	}
	record.RolledBack = true
	if err := m.saveRepairRecord(&record); err != nil {
		return record, err
	}
	return record, nil
}

// RepairRecords lists stored repairs newest first without the undo payloads.
func (m *ToolJobManager) RepairRecords() []ToolRepairRecord {
	records := m.loadRepairRecords()
	for i := range records {
		records[i].Undo = nil
	}
	return records
}
