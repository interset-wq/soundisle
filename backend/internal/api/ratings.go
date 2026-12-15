package api

import (
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"sync"
)

// ratingMax is the top of the star scale. MP2 stops at five and so do we; the
// value 0 means "not rated" and is never stored.
const ratingMax = 5

// RatingStore keeps a 1–5 star rating per song. Ratings belong to the library
// rather than to a playlist, so the key is the same `source\0id` identity the
// download index and the play history already use: editing a file's tags or
// moving it inside the music folder keeps the rating, a new file gets a new id.
type RatingStore struct {
	mu     sync.Mutex
	path   string
	values map[string]int
}

// NewRatingStore loads ratings.json from the data directory.
func NewRatingStore(dataDir string) *RatingStore {
	r := &RatingStore{
		path:   filepath.Join(dataDir, "ratings.json"),
		values: map[string]int{},
	}
	if raw, err := os.ReadFile(r.path); err == nil && len(raw) > 0 {
		loaded := map[string]int{}
		if err := json.Unmarshal(raw, &loaded); err == nil {
			for key, value := range loaded {
				if value >= 1 && value <= ratingMax {
					r.values[key] = value
				}
			}
		}
	}
	return r
}

// All returns a copy of every stored rating so a client can decorate rows
// without one request per song.
func (r *RatingStore) All() map[string]int {
	r.mu.Lock()
	defer r.mu.Unlock()
	out := make(map[string]int, len(r.values))
	for key, value := range r.values {
		out[key] = value
	}
	return out
}

// Set stores one rating. A value of 0 clears it: keeping zeroes on disk would
// make an unrated library look different from one that was never rated.
func (r *RatingStore) Set(key string, value int) error {
	if key == "" {
		return os.ErrInvalid
	}
	if value < 0 {
		value = 0
	}
	if value > ratingMax {
		value = ratingMax
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if value == 0 {
		if _, ok := r.values[key]; !ok {
			return nil
		}
		delete(r.values, key)
	} else {
		if r.values[key] == value {
			return nil
		}
		r.values[key] = value
	}
	return r.persistLocked()
}

func (r *RatingStore) persistLocked() error {
	raw, err := json.MarshalIndent(r.values, "", "  ")
	if err != nil {
		return err
	}
	tmp := r.path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, r.path)
}

// handleRatings lists every rating: GET /api/ratings
func (s *Service) handleRatings(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"ratings": s.Ratings.All()})
}

// handleSetRating stores one rating: PUT /api/ratings {"key":"...","rating":3}
func (s *Service) handleSetRating(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Key    string `json:"key"`
		Rating int    `json:"rating"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "参数无效")
		return
	}
	if body.Key == "" {
		writeError(w, http.StatusBadRequest, "缺少歌曲标识")
		return
	}
	if err := s.Ratings.Set(body.Key, body.Rating); err != nil {
		writeError(w, http.StatusInternalServerError, "保存评分失败")
		return
	}
	rating := 0
	if body.Rating > 0 {
		rating = body.Rating
		if rating > ratingMax {
			rating = ratingMax
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"key": body.Key, "rating": rating})
}