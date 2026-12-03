package main

import (
	"flag"
	"reflect"
	"testing"
)

func TestParseInterspersed(t *testing.T) {
	fs := flag.NewFlagSet("search", flag.ContinueOnError)
	var source, quality string
	var limit int
	fs.StringVar(&source, "source", "", "")
	fs.StringVar(&quality, "quality", "", "")
	fs.IntVar(&limit, "limit", 20, "")

	args := []string{"周杰伦 七里香", "--source", "qq", "--limit", "5", "--quality=studio"}
	if err := parseInterspersed(fs, args); err != nil {
		t.Fatalf("parse: %v", err)
	}
	if source != "qq" || quality != "studio" || limit != 5 {
		t.Fatalf("flags not parsed: source=%q quality=%q limit=%d", source, quality, limit)
	}
	if want := []string{"周杰伦 七里香"}; !reflect.DeepEqual(fs.Args(), want) {
		t.Fatalf("positional args = %#v, want %#v", fs.Args(), want)
	}
}

func TestParseInterspersedKeepsMultipleQueries(t *testing.T) {
	fs := flag.NewFlagSet("download", flag.ContinueOnError)
	var wait bool
	fs.BoolVar(&wait, "wait", false, "")

	if err := parseInterspersed(fs, []string{"七里香", "稻香", "--wait"}); err != nil {
		t.Fatalf("parse: %v", err)
	}
	if !wait {
		t.Fatal("--wait should be parsed after positional queries")
	}
	if want := []string{"七里香", "稻香"}; !reflect.DeepEqual(fs.Args(), want) {
		t.Fatalf("positional args = %#v, want %#v", fs.Args(), want)
	}
}
