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

func TestParseClock(t *testing.T) {
	valid := map[string]float64{
		"0":        0,
		"90":       90,
		"90.5":     90.5,
		"1:30":     90,
		"01:02:03": 3723,
		"0:00.5":   0.5,
	}
	for input, want := range valid {
		got, err := parseClock(input)
		if err != nil {
			t.Errorf("parseClock(%q): %v", input, err)
			continue
		}
		if got != want {
			t.Errorf("parseClock(%q) = %v, want %v", input, got, want)
		}
	}
	for _, input := range []string{"", "-1", "1:xx", "1:2:3:4", "1.5:30"} {
		if _, err := parseClock(input); err == nil {
			t.Errorf("parseClock(%q) should fail", input)
		}
	}
}

func TestFormatClock(t *testing.T) {
	cases := map[float64]string{
		0:    "0:00",
		59.6: "1:00",
		90:   "1:30",
		3723: "1:02:03",
	}
	for input, want := range cases {
		if got := formatClock(input); got != want {
			t.Errorf("formatClock(%v) = %q, want %q", input, got, want)
		}
	}
}
