package api

import (
	"strings"
	"testing"

	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/transform"
)

// gbkLatin1 reproduces what dhowden/tag returns for a GBK frame that claims
// ISO-8859-1: the UTF-8 text is encoded as GB18030 and every byte is then read
// back as a Latin-1 rune.
func gbkLatin1(t *testing.T, text string) string {
	t.Helper()
	raw, _, err := transform.Bytes(simplifiedchinese.GB18030.NewEncoder(), []byte(text))
	if err != nil {
		t.Fatalf("encode %q: %v", text, err)
	}
	var b strings.Builder
	for _, by := range raw {
		b.WriteRune(rune(by))
	}
	return b.String()
}

func TestFixMojibakeTextRepairsGbkTagValues(t *testing.T) {
	cases := []struct{ raw, want string }{
		{gbkLatin1(t, "断桥残雪"), "断桥残雪"},
		// Artists often mix an ASCII prefix with the broken Chinese part.
		{"Vae " + gbkLatin1(t, "许嵩"), "Vae 许嵩"},
		{gbkLatin1(t, "天使的翅膀"), "天使的翅膀"},
	}
	for _, tc := range cases {
		if got := fixMojibakeText(tc.raw); got != tc.want {
			t.Errorf("fixMojibakeText(%q) = %q, want %q", tc.raw, got, tc.want)
		}
	}
}

func TestFixMojibakeTextLeavesHealthyTextAlone(t *testing.T) {
	for _, value := range []string{
		"",
		"Let It Be",
		"断桥残雪",
		"Café",
		"Motörhead",
		"RADWIMPS",
		"グランドエスケープ",
	} {
		if got := fixMojibakeText(value); got != value {
			t.Errorf("fixMojibakeText(%q) = %q, want it unchanged", value, got)
		}
	}
}

func TestDecodeTextBytesHandlesLegacyLrc(t *testing.T) {
	lrc := "[00:01.00]断桥残雪\n[00:05.00]许嵩\n"
	gbk, _, err := transform.Bytes(simplifiedchinese.GB18030.NewEncoder(), []byte(lrc))
	if err != nil {
		t.Fatalf("encode lrc: %v", err)
	}
	if got := decodeTextBytes(gbk); got != lrc {
		t.Errorf("decodeTextBytes(gbk) = %q, want %q", got, lrc)
	}

	if got := decodeTextBytes([]byte("\ufeff" + lrc)); got != lrc {
		t.Errorf("BOM was not stripped: %q", got)
	}
	if got := decodeTextBytes(nil); got != "" {
		t.Errorf("decodeTextBytes(nil) = %q, want empty", got)
	}
	if got := decodeTextBytes([]byte{0xFF, 0x00, 0x7F}); got == "" {
		t.Error("undecodable input should fall back to raw text, not empty")
	}
}
