package api

import (
	"bytes"
	"strings"
	"unicode"
	"unicode/utf8"

	"golang.org/x/text/encoding"
	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/encoding/traditionalchinese"
	"golang.org/x/text/transform"
)

// Some Chinese taggers write ID3v2.3 text frames as GBK while the frame claims
// ISO-8859-1. dhowden/tag then maps every byte to a Latin-1 rune, so a title
// like 断桥残雪 (B6 CF C7 C5 B2 D0 D1 A9) arrives as "¶ÏÇÅ²ÐÑ©" and the
// library shows mojibake for those files only. Repairs are applied to tag
// values and file names before they reach the UI.
func fixMojibakeText(value string) string {
	value = strings.TrimSpace(value)
	if value == "" {
		return value
	}
	raw, high, ok := latin1Bytes(value)
	if !ok {
		return value
	}
	for _, enc := range []encoding.Encoding{
		simplifiedchinese.GB18030,
		traditionalchinese.Big5,
	} {
		decoded, _, err := transform.Bytes(enc.NewDecoder(), raw)
		if err != nil {
			continue
		}
		text := string(decoded)
		// A legacy two-byte pair maps to one rune, so a genuine repair yields
		// about high/2 CJK runes. This keeps ASCII prefixes ("Vae " + GBK name)
		// working while rejecting decodes that turn into control characters.
		// A short accented Latin word can still be misread as one CJK rune;
		// that trade-off is deliberate, broken Chinese titles are far more
		// common in these libraries than two-accent words.
		if cjkRunes(text) > 0 && cjkRunes(text)*2 >= high && printableRunes(text) > 0 {
			return text
		}
	}
	return value
}

// latin1Bytes reports whether value looks like UTF-8 text that was decoded as
// Latin-1: every rune fits in a byte and at least two of them are non-ASCII.
// Such strings carry no CJK runes by construction. The second result is the
// number of non-ASCII bytes, which estimates how many legacy two-byte
// characters the original string held.
func latin1Bytes(value string) ([]byte, int, bool) {
	high := 0
	raw := make([]byte, 0, len(value))
	for _, r := range value {
		if r > 0xFF {
			return nil, 0, false
		}
		if r >= 0x80 {
			high++
		}
		raw = append(raw, byte(r))
	}
	if high < 2 {
		return nil, 0, false
	}
	return raw, high, true
}

func cjkRunes(value string) int {
	count := 0
	for _, r := range value {
		if unicode.Is(unicode.Han, r) || unicode.Is(unicode.Hiragana, r) ||
			unicode.Is(unicode.Katakana, r) || unicode.Is(unicode.Hangul, r) {
			count++
		}
	}
	return count
}

func printableRunes(value string) int {
	count := 0
	for _, r := range value {
		if !unicode.IsSpace(r) && unicode.IsPrint(r) {
			count++
		}
	}
	return count
}

// decodeTextBytes turns a sidecar file into UTF-8 text. UTF-8 (with or without
// a BOM) passes through untouched; anything else is assumed to be legacy
// Chinese encoding, which is what most old `.lrc` files use. The returned text
// never fails: when no candidate decodes into plausible text the raw bytes are
// kept so the caller still shows something.
func decodeTextBytes(raw []byte) string {
	if len(raw) == 0 {
		return ""
	}
	raw = bytes.TrimPrefix(raw, []byte{0xEF, 0xBB, 0xBF})
	if utf8.Valid(raw) {
		return string(raw)
	}
	high := nonASCIIBytes(raw)
	for _, enc := range []encoding.Encoding{
		simplifiedchinese.GB18030,
		traditionalchinese.Big5,
	} {
		decoded, _, err := transform.Bytes(enc.NewDecoder(), raw)
		if err != nil {
			continue
		}
		text := string(decoded)
		// Lyrics are mostly ASCII timestamps, so the CJK share of the whole
		// text is low. Instead compare against the non-ASCII byte count: each
		// legacy two-byte character must yield roughly one CJK rune.
		if cjkRunes(text) > 0 && cjkRunes(text)*2 >= high {
			return text
		}
	}
	return string(raw)
}

// nonASCIIBytes counts bytes above 0x7F, the ones a legacy decoder consumes in
// pairs.
func nonASCIIBytes(raw []byte) int {
	count := 0
	for _, by := range raw {
		if by >= 0x80 {
			count++
		}
	}
	return count
}
