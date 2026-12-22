package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestClientParsesAdditiveRawErrorFields(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusBadRequest)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"error":      "source and id are required",
			"code":       "invalid_arguments",
			"hint":       "Pass source and id",
			"nextAction": "fix_request",
		})
	}))
	defer server.Close()
	client := &Client{BaseURL: server.URL, Token: "t"}
	var out map[string]any
	err := client.getJSON(context.Background(), "/api/v1/playlist", nil, &out)
	if err == nil {
		t.Fatal("expected error")
	}
	apiErr, ok := err.(*APIError)
	if !ok {
		t.Fatalf("error type = %T %v", err, err)
	}
	if apiErr.Status != http.StatusBadRequest || apiErr.Code != "invalid_arguments" ||
		apiErr.Message != "source and id are required" || apiErr.Hint != "Pass source and id" ||
		apiErr.NextAction != "fix_request" {
		t.Fatalf("parsed error = %+v", apiErr)
	}
}
