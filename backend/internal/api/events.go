package api

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Event is one notification in the core event stream. Events are numbered with
// a monotonically increasing Seq so an agent that reconnects can resume from the
// last one it saw ("since" / Last-Event-ID) instead of replaying everything.
type Event struct {
	Seq  int64  `json:"seq"`
	Type string `json:"type"`
	At   string `json:"at"`
	Data any    `json:"data,omitempty"`
}

const (
	eventBufferLimit = 500
	eventWaitMax     = 25 * time.Second
	eventSSEInterval = 15 * time.Second
)

// EventHub keeps a short ring buffer of recent events and fans new ones out to
// SSE subscribers. Publishing never blocks: a slow subscriber only sees the
// wake-up signal and then reads the authoritative buffer.
type EventHub struct {
	mu     sync.Mutex
	seq    int64
	buffer []Event
	limit  int
	subs   map[int64]chan struct{}
	nextID int64
}

func NewEventHub(limit int) *EventHub {
	if limit <= 0 {
		limit = eventBufferLimit
	}
	return &EventHub{limit: limit, subs: map[int64]chan struct{}{}}
}

// Publish appends an event and wakes every subscriber.
func (h *EventHub) Publish(typ string, data any) Event {
	event := Event{
		Type: typ,
		At:   time.Now().UTC().Format(time.RFC3339Nano),
		Data: data,
	}
	h.mu.Lock()
	h.seq++
	event.Seq = h.seq
	h.buffer = append(h.buffer, event)
	if len(h.buffer) > h.limit {
		h.buffer = append([]Event(nil), h.buffer[len(h.buffer)-h.limit:]...)
	}
	for _, wake := range h.subs {
		select {
		case wake <- struct{}{}:
		default:
		}
	}
	h.mu.Unlock()
	return event
}

// Cursor returns the newest sequence number. A client that starts a live
// stream from this value only receives events published after it connected.
func (h *EventHub) Cursor() int64 {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.seq
}

// Since returns buffered events newer than since, optionally filtered. limit
// caps the result; zero means no cap.
func (h *EventHub) Since(since int64, match func(Event) bool, limit int) []Event {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.collectLocked(since, match, limit)
}

func (h *EventHub) collectLocked(since int64, match func(Event) bool, limit int) []Event {
	var out []Event
	for _, event := range h.buffer {
		if event.Seq <= since {
			continue
		}
		if match != nil && !match(event) {
			continue
		}
		out = append(out, event)
		if limit > 0 && len(out) >= limit {
			break
		}
	}
	return out
}

// Wait returns matching events after since, blocking up to timeout for at
// least one to arrive. timedOut reports that the wait expired with no match.
// It re-reads the buffer after every wake-up, so dropped wake-ups cannot lose
// events.
func (h *EventHub) Wait(ctx context.Context, since int64, match func(Event) bool, timeout time.Duration) ([]Event, int64, bool) {
	if timeout < 0 {
		timeout = 0
	}
	if timeout > eventWaitMax {
		timeout = eventWaitMax
	}
	deadline := time.Now().Add(timeout)
	for {
		h.mu.Lock()
		if events := h.collectLocked(since, match, 0); len(events) > 0 {
			cursor := h.seq
			h.mu.Unlock()
			return events, cursor, false
		}
		cursor := h.seq
		if timeout == 0 {
			h.mu.Unlock()
			return nil, cursor, false
		}
		if !time.Now().Before(deadline) {
			h.mu.Unlock()
			return nil, cursor, true
		}
		wake := make(chan struct{}, 1)
		id := h.nextID
		h.nextID++
		h.subs[id] = wake
		h.mu.Unlock()

		remaining := time.Until(deadline)
		if remaining <= 0 {
			h.dropSub(id)
			return nil, h.Cursor(), true
		}
		timer := time.NewTimer(remaining)
		select {
		case <-ctx.Done():
			timer.Stop()
			h.dropSub(id)
			return nil, h.Cursor(), false
		case <-timer.C:
			h.dropSub(id)
			return nil, h.Cursor(), true
		case <-wake:
			timer.Stop()
			h.dropSub(id)
		}
	}
}

func (h *EventHub) dropSub(id int64) {
	h.mu.Lock()
	delete(h.subs, id)
	h.mu.Unlock()
}

// eventMatcher turns "download.done,playback.changed" or "download" into a
// filter. A bare prefix matches its whole namespace; "*" matches everything.
func eventMatcher(raw string) func(Event) bool {
	patterns := splitEventPatterns(raw)
	if len(patterns) == 0 {
		return nil
	}
	return func(event Event) bool {
		for _, pattern := range patterns {
			switch {
			case pattern == "*" || pattern == "all":
				return true
			case pattern == event.Type:
				return true
			case strings.HasSuffix(pattern, ".*") && strings.HasPrefix(event.Type, strings.TrimSuffix(pattern, "*")):
				return true
			case !strings.Contains(pattern, ".") && strings.HasPrefix(event.Type, pattern+"."):
				return true
			}
		}
		return false
	}
}

func splitEventPatterns(raw string) []string {
	var out []string
	for _, part := range strings.Split(raw, ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

// eventTypes reads every repeated "type" (or "types") query parameter.
func eventTypes(values url.Values) string {
	parts := append(append([]string(nil), values["type"]...), values["types"]...)
	return strings.Join(parts, ",")
}

// eventSince reads a cursor from Last-Event-ID or ?since=. The bool reports
// whether the caller asked for replay at all.
func eventSince(values url.Values, header string) (int64, bool) {
	if header != "" {
		if parsed, err := strconv.ParseInt(strings.TrimSpace(header), 10, 64); err == nil && parsed >= 0 {
			return parsed, true
		}
	}
	if raw, ok := values["since"]; ok && len(raw) > 0 {
		if parsed, err := strconv.ParseInt(strings.TrimSpace(raw[0]), 10, 64); err == nil && parsed >= 0 {
			return parsed, true
		}
	}
	return 0, false
}

func (s *Service) handleEvents(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "streaming is not supported by this connection")
		return
	}
	match := eventMatcher(eventTypes(r.URL.Query()))
	since, replay := eventSince(r.URL.Query(), r.Header.Get("Last-Event-ID"))
	if !replay {
		since = s.Events.Cursor()
	}
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))

	w.Header().Set("Content-Type", "text/event-stream; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)
	flusher.Flush()

	sent := 0
	for {
		events, _, timedOut := s.Events.Wait(r.Context(), since, match, eventSSEInterval)
		if r.Context().Err() != nil {
			return
		}
		for _, event := range events {
			payload, err := json.Marshal(event)
			if err != nil {
				continue
			}
			if _, err := fmt.Fprintf(w, "id: %d\nevent: %s\ndata: %s\n\n", event.Seq, event.Type, payload); err != nil {
				return
			}
			since = event.Seq
			sent++
			if limit > 0 && sent >= limit {
				flusher.Flush()
				return
			}
		}
		if len(events) > 0 {
			flusher.Flush()
			continue
		}
		if timedOut {
			if _, err := fmt.Fprint(w, ": ping\n\n"); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}

// handleRecentEvents is the non-streaming companion to /api/v1/events: it returns
// buffered events as JSON and can block for a short while, which fits MCP tools
// and HTTP clients that cannot consume an SSE stream.
func (s *Service) handleRecentEvents(w http.ResponseWriter, r *http.Request) {
	values := r.URL.Query()
	match := eventMatcher(eventTypes(values))
	since, replay := eventSince(values, r.Header.Get("Last-Event-ID"))
	if !replay {
		since = s.Events.Cursor()
	}
	wait, _ := strconv.Atoi(values.Get("wait"))
	events, hubCursor, timedOut := s.Events.Wait(r.Context(), since, match, time.Duration(wait)*time.Second)
	limit, _ := strconv.Atoi(values.Get("limit"))
	if limit <= 0 || limit > eventBufferLimit {
		limit = eventBufferLimit
	}
	cursor := hubCursor
	if len(events) > limit {
		events = events[:limit]
	}
	if len(events) > 0 {
		cursor = events[len(events)-1].Seq
	}
	if events == nil {
		events = []Event{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"events":   events,
		"cursor":   cursor,
		"timedOut": timedOut,
	})
}

// downloadEventPublisher converts task mutations into download.* events. It
// throttles progress so a fast download cannot flood subscribers.
type downloadEventPublisher struct {
	hub  *EventHub
	mu   sync.Mutex
	last map[string]time.Time
}

func newDownloadEventPublisher(hub *EventHub) *downloadEventPublisher {
	return &downloadEventPublisher{hub: hub, last: map[string]time.Time{}}
}

func (p *downloadEventPublisher) handle(change DownloadChange) {
	task := change.After
	switch change.Kind {
	case "queued":
		p.forget(task.ID)
		p.hub.Publish("download.queued", downloadEventData(task))
		return
	case "removed":
		p.forget(task.ID)
		p.hub.Publish("download.canceled", downloadEventData(change.Before))
		return
	}
	if change.Before.Status != task.Status {
		typ := map[string]string{
			"waiting":     "download.queued",
			"downloading": "download.started",
			"done":        "download.done",
			"failed":      "download.failed",
			"canceled":    "download.canceled",
		}[task.Status]
		switch task.Status {
		case "done", "failed", "canceled", "waiting":
			p.forget(task.ID)
		}
		if typ != "" {
			p.hub.Publish(typ, downloadEventData(task))
		}
		return
	}
	if task.Status != "downloading" {
		return
	}
	now := time.Now()
	p.mu.Lock()
	if last, ok := p.last[task.ID]; ok && now.Sub(last) < time.Second {
		p.mu.Unlock()
		return
	}
	p.last[task.ID] = now
	p.mu.Unlock()
	p.hub.Publish("download.progress", downloadEventData(task))
}

func (p *downloadEventPublisher) forget(id string) {
	p.mu.Lock()
	delete(p.last, id)
	p.mu.Unlock()
}

func downloadEventData(task DownloadTask) map[string]any {
	data := map[string]any{"task": task}
	if task.Total > 0 {
		progress := float64(task.Received) / float64(task.Total)
		if progress < 0 {
			progress = 0
		}
		if progress > 1 {
			progress = 1
		}
		data["progress"] = progress
	}
	return data
}

// playbackSignature captures the fields worth notifying about. Position is
// deliberately excluded: it changes every report, and clients can read it from
// GET /api/v1/player when they need fine-grained progress.
func playbackSignature(state PlayerSnapshot) string {
	song := ""
	if state.Song != nil {
		song = historySongKey(state.Song)
	}
	return fmt.Sprintf("%s|%t|%t|%t|%d|%d|%s|%t",
		song, state.Available, state.Playing, state.Loading,
		state.QueueLength, state.Index, state.Loop, state.Shuffle)
}

func playbackChanged(before, after PlayerSnapshot) bool {
	return playbackSignature(before) != playbackSignature(after)
}
