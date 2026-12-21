package api

import (
	"database/sql"
	"encoding/json"
)

// loadJobRows reads persisted tool jobs in queue order.
func (m *ToolJobManager) loadJobRows() []ToolJob {
	if m.db == nil {
		return nil
	}
	var records []ToolJob
	_ = m.db.with(func(db *sql.DB) error {
		rows, err := db.Query(`SELECT data FROM tool_jobs ORDER BY position, id`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var raw string
			if err := rows.Scan(&raw); err != nil {
				return err
			}
			var job ToolJob
			if json.Unmarshal([]byte(raw), &job) == nil {
				records = append(records, job)
			}
		}
		return rows.Err()
	})
	return records
}

func (m *ToolJobManager) saveJob(job *ToolJob) {
	if m.db == nil || job == nil {
		return
	}
	m.mu.RLock()
	position := m.positionLocked(job.ID)
	m.mu.RUnlock()
	m.writeJobRow(job, position)
}

// positionLocked returns the queue index of a job; the caller holds m.mu.
func (m *ToolJobManager) positionLocked(id string) int {
	for i, current := range m.order {
		if current == id {
			return i
		}
	}
	return 0
}

// writeJobRow persists one job. Terminal states are written while the caller
// still holds m.mu so a reader can never see a finished job that is not yet on
// disk.
func (m *ToolJobManager) writeJobRow(job *ToolJob, position int) {
	if m.db == nil || job == nil {
		return
	}
	raw, err := json.Marshal(*job)
	if err != nil {
		return
	}
	_ = m.db.with(func(db *sql.DB) error {
		_, err := db.Exec(
			`INSERT INTO tool_jobs(id, position, data) VALUES(?, ?, ?)
			 ON CONFLICT(id) DO UPDATE SET position = excluded.position, data = excluded.data`,
			job.ID, position, string(raw),
		)
		return err
	})
}

func (m *ToolJobManager) deleteJobRow(id string) {
	if m.db == nil {
		return
	}
	_ = m.db.with(func(db *sql.DB) error {
		_, err := db.Exec(`DELETE FROM tool_jobs WHERE id = ?`, id)
		return err
	})
}

// flushAll rewrites every job row after interrupted tasks were marked failed
// during startup loading.
func (m *ToolJobManager) flushAll() {
	if m.db == nil {
		return
	}
	m.mu.RLock()
	rows := make([]struct {
		job      ToolJob
		position int
	}, 0, len(m.order))
	for i, id := range m.order {
		if job := m.jobs[id]; job != nil {
			rows = append(rows, struct {
				job      ToolJob
				position int
			}{*copyToolJob(job), i})
		}
	}
	m.mu.RUnlock()
	_ = m.db.tx(func(tx *sql.Tx) error {
		if _, err := tx.Exec(`DELETE FROM tool_jobs`); err != nil {
			return err
		}
		for _, row := range rows {
			raw, err := json.Marshal(row.job)
			if err != nil {
				continue
			}
			if _, err := tx.Exec(
				`INSERT INTO tool_jobs(id, position, data) VALUES(?, ?, ?)`,
				row.job.ID, row.position, string(raw),
			); err != nil {
				return err
			}
		}
		return nil
	})
}

func (m *ToolJobManager) saveRepairRecord(record *ToolRepairRecord) error {
	if m.db == nil || record == nil {
		return nil
	}
	raw, err := json.Marshal(*record)
	if err != nil {
		return err
	}
	return m.db.with(func(db *sql.DB) error {
		_, err := db.Exec(
			`INSERT INTO tool_repairs(id, created_at, data) VALUES(?, ?, ?)
			 ON CONFLICT(id) DO UPDATE SET created_at = excluded.created_at, data = excluded.data`,
			record.ID, record.CreatedAt.Unix(), string(raw),
		)
		return err
	})
}

func (m *ToolJobManager) loadRepairRecords() []ToolRepairRecord {
	if m.db == nil {
		return nil
	}
	var records []ToolRepairRecord
	_ = m.db.with(func(db *sql.DB) error {
		rows, err := db.Query(`SELECT data FROM tool_repairs ORDER BY created_at DESC, id DESC`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var raw string
			if err := rows.Scan(&raw); err != nil {
				return err
			}
			var record ToolRepairRecord
			if json.Unmarshal([]byte(raw), &record) == nil {
				records = append(records, record)
			}
		}
		return rows.Err()
	})
	return records
}

func (m *ToolJobManager) loadRepairRecord(id string) (ToolRepairRecord, bool) {
	if m.db == nil {
		return ToolRepairRecord{}, false
	}
	var record ToolRepairRecord
	found := false
	_ = m.db.with(func(db *sql.DB) error {
		var raw string
		if err := db.QueryRow(`SELECT data FROM tool_repairs WHERE id = ?`, id).Scan(&raw); err != nil {
			return err
		}
		if json.Unmarshal([]byte(raw), &record) == nil {
			found = true
		}
		return nil
	})
	return record, found
}
