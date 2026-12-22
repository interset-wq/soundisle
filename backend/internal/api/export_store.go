package api

import (
	"database/sql"
	"encoding/json"
	"sort"
	"time"
)

func (m *ExportManager) loadExportJobRows() []ExportJob {
	if m.db == nil {
		return nil
	}
	var records []ExportJob
	_ = m.db.with(func(db *sql.DB) error {
		rows, err := db.Query(`SELECT data FROM export_jobs ORDER BY position, id`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var raw string
			if err := rows.Scan(&raw); err != nil {
				return err
			}
			var job ExportJob
			if json.Unmarshal([]byte(raw), &job) == nil && job.ID != "" {
				records = append(records, job)
			}
		}
		return rows.Err()
	})
	return records
}

func (m *ExportManager) writeExportJobRow(job *ExportJob, position int) {
	if m.db == nil || job == nil {
		return
	}
	raw, err := json.Marshal(*job)
	if err != nil {
		return
	}
	_ = m.db.with(func(db *sql.DB) error {
		_, err := db.Exec(
			`INSERT INTO export_jobs(id, position, data) VALUES(?, ?, ?)
			 ON CONFLICT(id) DO UPDATE SET position = excluded.position, data = excluded.data`,
			job.ID, position, string(raw),
		)
		return err
	})
}

func (m *ExportManager) deleteExportJobRow(id string) {
	if m.db == nil {
		return
	}
	_ = m.db.with(func(db *sql.DB) error {
		_, err := db.Exec(`DELETE FROM export_jobs WHERE id = ?`, id)
		return err
	})
}

func (m *ExportManager) loadExportPresetRows() []ExportPreset {
	if m.db == nil {
		return nil
	}
	var records []ExportPreset
	_ = m.db.with(func(db *sql.DB) error {
		rows, err := db.Query(`SELECT data FROM export_presets ORDER BY created_at, id`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var raw string
			if err := rows.Scan(&raw); err != nil {
				return err
			}
			var preset ExportPreset
			if json.Unmarshal([]byte(raw), &preset) == nil && preset.ID != "" {
				preset.Custom = true
				records = append(records, preset)
			}
		}
		return rows.Err()
	})
	sort.SliceStable(records, func(i, j int) bool { return records[i].Name < records[j].Name })
	return records
}

func (m *ExportManager) saveExportPresetRow(preset *ExportPreset) error {
	if m.db == nil || preset == nil {
		return nil
	}
	raw, err := json.Marshal(*preset)
	if err != nil {
		return err
	}
	return m.db.with(func(db *sql.DB) error {
		_, err := db.Exec(
			`INSERT INTO export_presets(id, created_at, data) VALUES(?, ?, ?)
			 ON CONFLICT(id) DO UPDATE SET data = excluded.data`,
			preset.ID, time.Now().Unix(), string(raw),
		)
		return err
	})
}

func (m *ExportManager) deleteExportPresetRow(id string) error {
	if m.db == nil {
		return nil
	}
	return m.db.with(func(db *sql.DB) error {
		_, err := db.Exec(`DELETE FROM export_presets WHERE id = ?`, id)
		return err
	})
}
