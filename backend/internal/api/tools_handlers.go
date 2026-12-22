package api

import (
	"errors"
	"io"
	"net/http"
	"strings"
)

// handleToolCapabilities reports ffmpeg availability, codecs and the default
// output directory. ?refresh=1 bypasses the short probe cache.
func (s *Service) handleToolCapabilities(w http.ResponseWriter, r *http.Request) {
	refresh := r.URL.Query().Get("refresh") == "1"
	caps := s.Tools.Capabilities(refresh)
	if s.Exports != nil {
		caps.ExportPresets = s.Exports.Presets(caps)
	}
	writeJSON(w, http.StatusOK, caps)
}

func (s *Service) handleToolInspect(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Path string `json:"path"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if strings.TrimSpace(payload.Path) == "" {
		writeError(w, http.StatusBadRequest, "path is required")
		return
	}
	media, err := s.Tools.Inspect(payload.Path)
	if err != nil {
		writeError(w, http.StatusUnprocessableEntity, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, media)
}

func (s *Service) handleToolJobs(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, http.StatusOK, map[string]any{"jobs": s.Tools.List()})
	case http.MethodPost:
		var req ToolEnqueueRequest
		if err := decodeJSON(r, &req); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		result, err := s.Tools.Enqueue(req)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		if len(result.Jobs) == 0 {
			message := "所选文件都无法处理"
			if len(result.Rejected) > 0 {
				message += "：" + result.Rejected[0].Reason
			}
			writeJSON(w, http.StatusUnprocessableEntity, map[string]any{
				"error": message, "jobs": result.Jobs, "rejected": result.Rejected,
			})
			return
		}
		writeJSON(w, http.StatusAccepted, result)
	}
}

func (s *Service) handleToolJobClear(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]int{"removed": s.Tools.ClearFinished()})
}

func (s *Service) handleToolJob(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if r.Method == http.MethodDelete {
		if !s.Tools.Remove(id) {
			writeError(w, http.StatusNotFound, "任务不存在")
			return
		}
		writeJSON(w, http.StatusOK, map[string]bool{"removed": true})
		return
	}
	writeError(w, http.StatusMethodNotAllowed, "method not allowed")
}

func (s *Service) handleToolJobAction(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var (
		job ToolJob
		err error
	)
	switch r.PathValue("action") {
	case "cancel":
		job, err = s.Tools.Cancel(id)
	case "retry":
		job, err = s.Tools.Retry(id)
	default:
		writeError(w, http.StatusNotFound, "unknown action")
		return
	}
	if err != nil {
		writeError(w, http.StatusConflict, err.Error())
		return
	}
	writeJSON(w, http.StatusAccepted, job)
}

func (s *Service) handleToolRepairPreview(w http.ResponseWriter, r *http.Request) {
	var req RepairRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	_, _ = s.Library.Scan()
	plan, err := s.Tools.RepairPreview(req)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, plan)
}

func (s *Service) handleToolRepairApply(w http.ResponseWriter, r *http.Request) {
	var req RepairRequest
	if err := decodeJSON(r, &req); err != nil && !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	_, _ = s.Library.Scan()
	record, plan, err := s.Tools.RepairApply(req)
	if err != nil {
		status := http.StatusBadRequest
		if plan.Aborted {
			status = http.StatusConflict
		}
		writeJSON(w, status, map[string]any{"error": err.Error(), "plan": plan})
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"record": record, "plan": plan})
}

func (s *Service) handleToolRepairs(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"records": s.Tools.RepairRecords()})
}

func (s *Service) handleToolRepairRollback(w http.ResponseWriter, r *http.Request) {
	record, err := s.Tools.RepairRollback(r.PathValue("id"))
	if err != nil {
		status := http.StatusConflict
		if record.ID == "" {
			status = http.StatusNotFound
		}
		writeError(w, status, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"record": record})
}
