package api

import (
	"net/http"
	"strings"
)

// handleExports lists persistent export jobs newest first.
func (s *Service) handleExports(w http.ResponseWriter, r *http.Request) {
	jobs := s.Exports.List()
	writeJSON(w, http.StatusOK, map[string]any{"jobs": jobs, "total": len(jobs)})
}

func (s *Service) handleExportCreate(w http.ResponseWriter, r *http.Request) {
	var req ExportRequest
	if err := decodeJSON(r, &req); err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments",
			"invalid request: "+err.Error(),
			"Pass a JSON body with selectors and to/preset options"))
		return
	}
	s.serveActionWithIdempotency(w, r, req.IdempotencyKey, func() (int, any) {
		job, err := s.Exports.CreateExport(r.Context(), req)
		if err != nil {
			ae := asActionError(err)
			return ae.Status, actionErrorPayload(ae)
		}
		if job != nil && job.Status == ExportStatusQueued && !req.Wait {
			return http.StatusAccepted, job
		}
		return http.StatusOK, job
	})
}

func (s *Service) handleExportPreview(w http.ResponseWriter, r *http.Request) {
	var req ExportRequest
	if err := decodeJSON(r, &req); err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments",
			"invalid request: "+err.Error(),
			"Pass a JSON body with selectors and to/preset options"))
		return
	}
	plan, err := s.Exports.PreviewExport(r.Context(), req)
	if err != nil {
		writeActionError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, plan)
}

func (s *Service) handleExportPresets(w http.ResponseWriter, r *http.Request) {
	refresh := r.URL.Query().Get("refresh") == "1"
	caps := s.Tools.Capabilities(refresh)
	presets := s.Exports.Presets(caps)
	writeJSON(w, http.StatusOK, map[string]any{"presets": presets, "total": len(presets)})
}

func (s *Service) handleExportPresetSave(w http.ResponseWriter, r *http.Request) {
	var preset ExportPreset
	if err := decodeJSON(r, &preset); err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments",
			"invalid request: "+err.Error(),
			"Pass a preset object with name, format and bitrate options"))
		return
	}
	saved, err := s.Exports.SaveCustomPreset(preset)
	if err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", err.Error(),
			"Use a supported format (mp3, m4a, flac, wav, ogg), valid bitrate options and a non-empty name"))
		return
	}
	caps := s.Tools.Capabilities(false)
	saved = applyExportPresetAvailability(saved, caps)
	writeJSON(w, http.StatusCreated, saved)
}

func (s *Service) handleExportPresetDelete(w http.ResponseWriter, r *http.Request) {
	id := strings.TrimSpace(r.PathValue("id"))
	if err := s.Exports.DeleteCustomPreset(id); err != nil {
		writeActionError(w, newActionError(http.StatusNotFound, "not_found", err.Error(),
			"List custom presets from GET /api/v1/exports/presets; built-in presets cannot be deleted"))
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "id": id})
}

func (s *Service) handleExportJob(w http.ResponseWriter, r *http.Request) {
	job, ok := s.Exports.Get(r.PathValue("id"))
	if !ok {
		writeActionError(w, newActionError(http.StatusNotFound, "not_found", "export job not found",
			"List export jobs with GET /api/v1/exports"))
		return
	}
	writeJSON(w, http.StatusOK, job)
}

func (s *Service) handleExportCancel(w http.ResponseWriter, r *http.Request) {
	job, err := s.Exports.Cancel(r.PathValue("id"))
	if err != nil {
		status := http.StatusConflict
		code := "conflict"
		if strings.Contains(strings.ToLower(err.Error()), "not found") {
			status, code = http.StatusNotFound, "not_found"
		}
		writeActionError(w, newActionError(status, code, err.Error(),
			"List export jobs to get a valid id"))
		return
	}
	writeJSON(w, http.StatusOK, job)
}

func (s *Service) handleExportRetry(w http.ResponseWriter, r *http.Request) {
	job, err := s.Exports.Retry(r.PathValue("id"))
	if err != nil {
		status := http.StatusConflict
		code := "conflict"
		if strings.Contains(strings.ToLower(err.Error()), "not found") {
			status, code = http.StatusNotFound, "not_found"
		}
		writeActionError(w, newActionError(status, code, err.Error(),
			"Retry only failed/canceled export items after the active job finishes"))
		return
	}
	writeJSON(w, http.StatusAccepted, job)
}
