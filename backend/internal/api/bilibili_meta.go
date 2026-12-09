package api

import (
	"html"
	"regexp"
	"strings"
	"unicode"

	"github.com/guohuiyuan/music-lib/model"
)

// Bilibili is a video platform, so the upstream provider fills Name with the
// video title and Artist with the uploader (UP主). Music clients expect the
// real song name and artist. cleanBilibiliSong parses the common title shapes
// back into song/artist/album while keeping the original fields in Extra.
//
// The parser is deliberately heuristic. It never invents metadata: when the
// title does not contain a confident artist it falls back to the uploader, and
// when it cannot isolate a title it keeps the cleaned video title. The
// original title and uploader always remain available via Extra.

var (
	bilibiliTagRE = regexp.MustCompile(`<[^>]*>`)

	// Resolution / quality / codec noise. Word boundaries keep these from
	// matching inside ordinary words; CJK noise is handled separately below.
	bilibiliASCIIWordNoiseRE = regexp.MustCompile(`(?i)\b(?:4k|8k|2k|\d{3,4}p|\d+fps|hi-?res|hi\s+res|hifi|hq|sq|flac|wav|ape|320kbps|320k|hdr|mv|official|remaster(?:ed)?|led)\b`)

	// Marketing, quality and video-production noise. Longer alternatives come
	// first so that e.g. 无损音质 is removed as a whole instead of leaving 音质.
	bilibiliCJKNoiseRE = regexp.MustCompile(`(?:无损音质|无损|高音质|音质|母带|臻品|杜比|全景声|黑胶|超清|高清|蓝光|画质|珍藏画质|修复版|修复|重制版|重制|完整版|纯享版|纯享|动态歌词|歌词版|歌词视频|带歌词|歌词|中文字幕|字幕重置|字幕|官方版|官方|音乐视频|视频|自制|搬运|合集|合辑|精选|歌单|串烧|歌曲|推荐|神作|超治愈|私藏馆|私享馆|收藏|必听|单曲循环|好听|爷青回|开口跪|前方高能|耳机福利|音乐分享|分享|仅供|请支持正版|支持正版|买断谱|动态鼓谱|鼓谱|简谱|视唱|乐谱|琴谱|扒谱|tab\s*谱|乐队改编|试听|背景视频|背景|舞台|混剪|剪辑|饭制|教程|教学|竞速学习|高度还原|完美还原|还原|盘点|九首|戴上耳机|准备听歌|高端局|后台播放|地表最高|地表|经典|神曲|\d+首|\d+帧)`)

	bilibiliTrackNumberRE = regexp.MustCompile(`^\s*\d{1,3}[.、)．]\s*`)

	bilibiliBracketRE = regexp.MustCompile(`[【\[（(〔]([^】\]）)〕]*)[】\]）)〕]`)

	bilibiliTitlePatterns = []*regexp.Regexp{
		regexp.MustCompile(`《([^》]+)》`),
		regexp.MustCompile(`「([^」]+)」`),
		regexp.MustCompile(`『([^』]+)』`),
		regexp.MustCompile(`“([^”]+)”`),
		regexp.MustCompile(`"([^"]+)"`),
	}

	bilibiliAlbumPrefixRE = regexp.MustCompile(`^\s*[｜|]\s*(.+)$`)
	bilibiliAlbumTailRE   = regexp.MustCompile(`\s+[-–—]\s+`)

	// Generic video phrases that are never artist names. They are only
	// rejected as artist candidates, not stripped from song titles.
	bilibiliGenericArtistTokens = map[string]bool{
		"这才是": true, "原版": true, "原曲": true, "完整版": true,
		"高清": true, "无损": true, "高音质": true, "好听": true,
		"超好听": true, "治愈": true, "感人": true, "泪目": true,
		"高燃": true, "宝藏": true, "冷门": true, "神仙": true,
		"戴上耳机": true, "准备听歌": true, "盘点": true, "九首": true,
		"歌曲": true, "音乐": true, "精选": true, "合集": true,
		"单曲循环": true, "循环": true, "原版mv": true, "青春": true,
		"经典": true, "神曲": true, "神作": true, "开口跪": true,
		"爷青回": true, "前方高能": true, "耳机福利": true, "分享": true,
		"推荐": true, "必听": true, "私藏": true, "私享": true,
		"珍藏": true, "收藏": true, "顶级": true, "地表": true,
		"每一首": true, "都是": true, "开拓者": true, "简体": true,
		"有字": true, "重做": true, "高端局": true, "mv": true,
		"live版": true, "现场版": true, "原创": true, "经典神曲": true,
		"视频剪辑": true, "制作": true, "背景": true, "舞台": true,
	}

	// Version markers that usually mean the upload is not the studio
	// recording. The tag is appended to the parsed title so the existing
	// quality=studio ranking keeps down-ranking these videos. Order matters:
	// accompaniment is the strongest signal, then covers, live, remix, etc.
	bilibiliVersionMarkers = []struct {
		tag string
		re  *regexp.Regexp
	}{
		{"伴奏", regexp.MustCompile(`(?i)(纯伴奏|伴奏|instrumental|off[\s-]?vocal|karaoke|カラオケ)`)},
		{"KTV", regexp.MustCompile(`(?i)\bktv\b`)},
		{"Live", regexp.MustCompile(`(?i)(\blive\b|现场|演唱会|\bconcert\b|the\s+first\s+take)`)},
		{"翻唱", regexp.MustCompile(`(?i)(翻唱|\bcover\b|covered|法语版|日语版|粤语版|英文版|中文版|国语版|女声版|男声版|童声版?)`)},
		{"Remix", regexp.MustCompile(`(?i)(\bremix\b|混音|dj版|\bdj\b)`)},
		{"Demo", regexp.MustCompile(`(?i)(\bdemo\b|小样)`)},
		{"钢琴版", regexp.MustCompile(`(?i)(钢琴|piano)`)},
		{"吉他版", regexp.MustCompile(`(?i)(吉他|guitar|指弹|fingerstyle)`)},
		{"8D", regexp.MustCompile(`(?i)\b8d\b`)},
		{"加速版", regexp.MustCompile(`加速`)},
		{"慢速版", regexp.MustCompile(`(慢速|降速)`)},
		{"铃声", regexp.MustCompile(`(铃声|ringtone)`)},
		// Bilibili has no trial-segment concept: a video is the full uploaded
		// file. "试听" in a title is marketing and is stripped as noise instead
		// of being treated as a preview marker.
		{"片段", regexp.MustCompile(`片段`)},
		{"乐谱", regexp.MustCompile(`(?i)(扒谱|tab\s*谱|乐谱|简谱|琴谱|鼓谱|视唱)`)},
		{"纯音乐", regexp.MustCompile(`(?i)(纯音乐|bgm|background\s*music)`)},
		{"抖音", regexp.MustCompile(`抖音`)},
	}
)

// cleanBilibiliSongs cleans every song in place and returns the same slice.
func cleanBilibiliSongs(songs []model.Song, query string) []model.Song {
	for i := range songs {
		cleanBilibiliSong(&songs[i], query)
	}
	return songs
}

// cleanBilibiliSong rewrites one Bilibili song's Name/Artist/Album from its
// video title. It is idempotent: songs that were already cleaned are left
// untouched, which matters because normalizeSongSources may run again after a
// provider wrapper.
func cleanBilibiliSong(song *model.Song, query string) {
	if song == nil {
		return
	}
	if song.Source == "" {
		song.Source = "bilibili"
	}
	if song.Source != "bilibili" {
		return
	}
	if song.Extra != nil && song.Extra["meta_cleaned"] == "true" {
		return
	}

	rawTitle := strings.TrimSpace(song.Name)
	uploader := strings.TrimSpace(song.Artist)
	if rawTitle == "" {
		return
	}

	name, artist, album := parseBilibiliTitle(rawTitle, uploader, query)
	if name == "" {
		name = cleanBilibiliFallbackTitle(rawTitle)
	}
	if name == "" {
		name = rawTitle
	}
	if artist == "" {
		artist = uploader
	}
	if tag := bilibiliVersionTag(rawTitle); tag != "" && !bilibiliNameHasVersion(name) {
		name = name + " (" + tag + ")"
	}

	extra := make(map[string]string, len(song.Extra)+6)
	for key, value := range song.Extra {
		extra[key] = value
	}
	extra["raw_title"] = rawTitle
	if uploader != "" {
		extra["uploader"] = uploader
	}
	extra["meta_cleaned"] = "true"
	if artist != "" && normalizeTitle(artist) != normalizeTitle(uploader) {
		extra["artist_from_title"] = "true"
	}
	if album != "" {
		extra["album_from_title"] = "true"
	}

	song.Name = name
	song.Artist = artist
	// Album used to hold the BVID, which is not an album. The BVID is still
	// available in Extra["bvid"].
	song.Album = album
	song.Extra = extra
}

// parseBilibiliTitle returns the best-effort song name, artist and album.
func parseBilibiliTitle(rawTitle, uploader, query string) (name, artist, album string) {
	text := normalizeBilibiliText(rawTitle)
	if text == "" {
		return "", "", ""
	}
	qTokens := splitBilibiliTokens(query)

	title, before, after := extractBilibiliQuotedTitle(text, qTokens)
	if after != "" {
		after, album = splitBilibiliAlbum(after)
	}

	before = resolveBilibiliBrackets(before, qTokens, uploader)
	after = resolveBilibiliBrackets(after, qTokens, uploader)

	if title != "" {
		name = trimBilibiliToken(title)
		// A second title marker means the video is a compilation or a
		// lyric list, not "artist - song". Do not infer an artist from it.
		if strings.ContainsAny(before, "《「『") {
			before = ""
		}
		if strings.ContainsAny(after, "《「『") {
			after = ""
		}
		beforeTokens := splitBilibiliTokens(stripBilibiliVersionWords(stripBilibiliNoise(before)))
		afterTokens := splitBilibiliTokens(stripBilibiliVersionWords(stripBilibiliNoise(after)))
		artist = pickBilibiliArtist(beforeTokens, afterTokens, name, uploader, qTokens)
		return name, artist, album
	}

	// No 《》/「」 title marker: clean the whole string and split it into
	// candidate tokens.
	text = resolveBilibiliBrackets(text, qTokens, uploader)
	text = stripBilibiliVersionWords(stripBilibiliNoise(text))
	tokens := splitBilibiliTokens(text)
	tokens = filterBilibiliTokens(tokens)
	if len(tokens) == 0 {
		return cleanBilibiliFallbackTitle(rawTitle), "", album
	}
	name, artist = chooseBilibiliTitleArtist(tokens, uploader, qTokens)
	return trimBilibiliToken(name), artist, album
}

func normalizeBilibiliText(s string) string {
	s = html.UnescapeString(s)
	s = bilibiliTagRE.ReplaceAllString(s, " ")
	s = strings.ReplaceAll(s, "\u3000", " ")
	s = strings.ReplaceAll(s, "\u00a0", " ")
	return strings.TrimSpace(s)
}

func stripBilibiliNoise(s string) string {
	s = bilibiliASCIIWordNoiseRE.ReplaceAllString(s, " ")
	s = bilibiliCJKNoiseRE.ReplaceAllString(s, " ")
	return strings.TrimSpace(s)
}

// stripBilibiliVersionWords removes version words from text that is used only
// to find the artist. The marker itself is appended to the song name later, so
// dropping it here prevents tokens such as 周杰伦伴奏 from swallowing the
// artist name.
func stripBilibiliVersionWords(s string) string {
	for _, marker := range bilibiliVersionMarkers {
		s = marker.re.ReplaceAllString(s, " ")
	}
	return strings.TrimSpace(s)
}

func cleanBilibiliFallbackTitle(rawTitle string) string {
	return trimBilibiliToken(stripBilibiliNoise(normalizeBilibiliText(rawTitle)))
}

// extractBilibiliQuotedTitle finds the first explicit title marker and returns
// the text around it. 《》 is the conventional song-title marker. Other quote
// styles are often used for lyrics or marketing, so they only count when the
// quoted text also appears in the query.
func extractBilibiliQuotedTitle(text string, qTokens []string) (title, before, after string) {
	for i, re := range bilibiliTitlePatterns {
		loc := re.FindStringSubmatchIndex(text)
		if loc == nil {
			continue
		}
		groupStart, groupEnd := loc[2], loc[3]
		candidate := text[groupStart:groupEnd]
		if i > 0 && !bilibiliTokenInQuery(candidate, qTokens) {
			continue
		}
		start, end := loc[0], loc[1]
		return candidate, text[:start], text[end:]
	}
	return "", "", ""
}

// splitBilibiliAlbum consumes an album written as 《song》｜album.
func splitBilibiliAlbum(after string) (rest, album string) {
	m := bilibiliAlbumPrefixRE.FindStringSubmatch(after)
	if m == nil {
		return after, ""
	}
	candidate := m[1]
	// A spaced dash usually starts artist/extra text, e.g.
	// 《稻香》｜魔杰座 - 周杰伦-稻香.
	if loc := bilibiliAlbumTailRE.FindStringIndex(candidate); loc != nil {
		rest = candidate[loc[1]:]
		candidate = candidate[:loc[0]]
	}
	album = trimBilibiliToken(stripBilibiliNoise(candidate))
	if album == "" || bilibiliVersionTag(album) != "" {
		return after, ""
	}
	if len([]rune(album)) > 24 {
		return after, ""
	}
	return rest, album
}

// resolveBilibiliBrackets removes bracket groups that are only quality or
// marketing noise. Groups that name the artist (or repeat the query) are kept
// as plain text so they can participate in artist selection.
func resolveBilibiliBrackets(text string, qTokens []string, uploader string) string {
	if text == "" {
		return ""
	}
	locs := bilibiliBracketRE.FindAllStringSubmatchIndex(text, -1)
	if len(locs) == 0 {
		return text
	}
	out := make([]byte, 0, len(text))
	last := 0
	for _, loc := range locs {
		start, end := loc[0], loc[1]
		out = append(out, text[last:start]...)
		raw := text[start:end]
		content := ""
		if len(loc) >= 4 && loc[2] >= 0 {
			content = trimBilibiliToken(stripBilibiliNoise(text[loc[2]:loc[3]]))
		}
		replacement := " "
		if content != "" {
			lower := strings.ToLower(content)
			switch {
			case strings.HasPrefix(lower, "feat") || strings.HasPrefix(lower, "ft.") || strings.HasPrefix(lower, "with "):
				replacement = " " + content + " "
			case bilibiliVersionTag(content) != "" && !bilibiliTokenInQuery(content, qTokens):
				replacement = " "
			case bilibiliTokenInQuery(content, qTokens) || bilibiliTokenMatchesUploader(content, uploader):
				replacement = " " + content + " "
			case bilibiliAliasBracket(raw, text[:start], content):
				// Keep a translation alias attached to the preceding token,
				// so "カタオモイ (单相思)" stays one title instead of losing
				// the alias or splitting it into a separate candidate.
				for len(out) > 0 && (out[len(out)-1] == ' ' || out[len(out)-1] == '\t') {
					out = out[:len(out)-1]
				}
				replacement = raw
			}
		}
		out = append(out, replacement...)
		last = end
	}
	out = append(out, text[last:]...)
	return string(out)
}

// bilibiliAliasBracket reports whether a bracket is a short foreign-language
// translation of the preceding token, e.g. カタオモイ（单相思）. Such aliases are
// part of the song identity and must survive cleaning. Marketing and version
// brackets are handled before this check.
func bilibiliAliasBracket(raw, before, content string) bool {
	runes := []rune(raw)
	if len(runes) < 3 || (runes[0] != '（' && runes[0] != '(') {
		return false
	}
	if containsASCII(content) {
		return false
	}
	n := len([]rune(content))
	if n < 2 || n > 10 {
		return false
	}
	trimmed := strings.TrimRight(before, " \t")
	if trimmed == "" {
		return false
	}
	prev := []rune(trimmed)
	return containsCJK(string(prev[len(prev)-1]))
}

func containsASCII(s string) bool {
	for _, r := range s {
		if r < 128 {
			return true
		}
	}
	return false
}

func filterBilibiliTokens(tokens []string) []string {
	out := make([]string, 0, len(tokens))
	seen := make(map[string]bool, len(tokens))
	for _, token := range tokens {
		token = trimBilibiliToken(token)
		if token == "" {
			continue
		}
		if bilibiliOnlyVersionMarker(token) {
			continue
		}
		key := normalizeTitle(token)
		if key == "" || seen[key] {
			continue
		}
		seen[key] = true
		out = append(out, token)
	}
	return out
}

func bilibiliOnlyVersionMarker(token string) bool {
	remaining := token
	for _, marker := range bilibiliVersionMarkers {
		remaining = marker.re.ReplaceAllString(remaining, "")
	}
	return strings.TrimSpace(remaining) == ""
}

func chooseBilibiliTitleArtist(tokens []string, uploader string, qTokens []string) (title, artist string) {
	if len(tokens) == 1 {
		return tokens[0], ""
	}
	if len(tokens) == 2 {
		return assignBilibiliPair(tokens[0], tokens[1], uploader, qTokens)
	}

	candidates := tokens
	if len(qTokens) > 0 {
		exact := make([]string, 0, len(tokens))
		for _, token := range tokens {
			if bilibiliTokenIsQueryToken(token, qTokens) {
				exact = append(exact, token)
			}
		}
		if len(exact) >= 2 {
			candidates = exact
		} else {
			matched := make([]string, 0, len(tokens))
			for _, token := range tokens {
				if bilibiliTokenInQuery(token, qTokens) {
					matched = append(matched, token)
				}
			}
			switch len(matched) {
			case 0:
				// Keep all tokens and fall through to the generic picker.
			case 1:
				// The user usually searches "artist song". If the only exact
				// match is the artist, a lone remaining token is the song.
				if len(qTokens) > 1 && normalizeTitle(matched[0]) == normalizeTitle(qTokens[0]) {
					if song, ok := bilibiliSingleSongCandidate(tokens, matched[0], uploader); ok {
						return song, matched[0]
					}
				}
				return matched[0], bestBilibiliArtist(tokens, matched[0], uploader, qTokens)
			default:
				candidates = matched
			}
		}
	}
	if len(candidates) == 2 {
		return assignBilibiliPair(candidates[0], candidates[1], uploader, qTokens)
	}

	titleIdx := -1
	bestTitle := -1 << 30
	for i, token := range candidates {
		score := 0
		if bilibiliTokenInQuery(token, qTokens) {
			score += 60
		}
		if bilibiliVersionTag(token) != "" {
			score += 40
		}
		n := len([]rune(token))
		switch {
		case n >= 2 && n <= 12:
			score += 20
		case n > 20:
			score -= 40
		}
		if bilibiliTokenMatchesUploader(token, uploader) {
			score -= 100
		}
		if score > bestTitle {
			bestTitle, titleIdx = score, i
		}
	}
	if titleIdx < 0 {
		titleIdx = 0
	}
	title = candidates[titleIdx]
	return title, bestBilibiliArtist(tokens, title, uploader, qTokens)
}

// bilibiliSingleSongCandidate returns the only plausible song token besides
// the artist. It is used when the query starts with the artist and exactly one
// title token matched, e.g. "周杰伦-夜曲" with query "周杰伦 稻香".
func bilibiliSingleSongCandidate(tokens []string, title, uploader string) (string, bool) {
	seen := make(map[string]bool, len(tokens))
	found := make([]string, 0, 1)
	for _, token := range tokens {
		token = trimBilibiliToken(token)
		if token == "" || normalizeTitle(token) == normalizeTitle(title) {
			continue
		}
		if bilibiliOnlyVersionMarker(token) || !bilibiliLooksLikeArtistToken(token) {
			continue
		}
		if bilibiliTokenMatchesUploader(token, uploader) {
			continue
		}
		n := len([]rune(token))
		if n < 2 || n > 16 {
			continue
		}
		key := normalizeTitle(token)
		if seen[key] {
			continue
		}
		seen[key] = true
		found = append(found, token)
	}
	if len(found) == 1 {
		return found[0], true
	}
	return "", false
}

// assignBilibiliPair decides which of two candidates is the song and which is
// the artist.
func assignBilibiliPair(a, b, uploader string, qTokens []string) (title, artist string) {
	defer func() {
		if !bilibiliLooksLikeArtistToken(artist) {
			artist = ""
		}
	}()
	aUploader := bilibiliTokenMatchesUploader(a, uploader)
	bUploader := bilibiliTokenMatchesUploader(b, uploader)
	switch {
	case aUploader && !bUploader:
		return b, a
	case bUploader && !aUploader:
		return a, b
	}

	aTag := bilibiliVersionTag(a)
	bTag := bilibiliVersionTag(b)
	switch {
	case aTag != "" && bTag == "":
		return a, b
	case bTag != "" && aTag == "":
		return b, a
	}

	// A kana title next to a Latin artist is almost always the song, e.g.
	// "Aimer - カタオモイ" or "夜に駆ける / YOASOBI". Kana is a stronger
	// signal than the query order, because Latin artist names are common.
	aKana, bKana := bilibiliHasKana(a), bilibiliHasKana(b)
	if aKana != bKana {
		if aKana {
			return a, b
		}
		return b, a
	}
	// Latin vs Han without kana: foreign uploads commonly write
	// "Song - Artist" (Lemon - 米津玄師), while the reverse pair usually
	// follows the same convention. Decide before the query-order rule.
	if containsCJK(a) != containsCJK(b) {
		return a, b
	}

	if len(qTokens) > 0 {
		aIn := bilibiliTokenInQuery(a, qTokens)
		bIn := bilibiliTokenInQuery(b, qTokens)
		if aIn != bIn {
			if aIn {
				return a, b
			}
			return b, a
		}
		if aIn && bIn {
			// Same script: the query order is the strongest signal. Users
			// type "artist song" far more often than "song artist".
			first := normalizeTitle(qTokens[0])
			na, nb := normalizeTitle(a), normalizeTitle(b)
			if first == na {
				return b, a
			}
			if first == nb {
				return a, b
			}
			if strings.Contains(first, na) && !strings.Contains(first, nb) {
				return b, a
			}
			if strings.Contains(first, nb) && !strings.Contains(first, na) {
				return a, b
			}
		}
	}
	// Default to the common "Artist - Song" upload convention.
	return b, a
}

// pickBilibiliArtist chooses the artist for a song with an explicit title.
func pickBilibiliArtist(before, after []string, title, uploader string, qTokens []string) string {
	best := ""
	bestScore := -1 << 30
	consider := func(token string, adjacency int) {
		score := bilibiliArtistScore(token, title, uploader, qTokens, adjacency)
		if score > bestScore {
			bestScore, best = score, trimBilibiliToken(token)
		}
	}
	for i := len(before) - 1; i >= 0; i-- {
		adjacency := 0
		if i == len(before)-1 {
			adjacency = 40
		} else if i == len(before)-2 {
			adjacency = 20
		}
		consider(before[i], adjacency)
	}
	for i := 0; i < len(after); i++ {
		adjacency := 0
		if i == 0 {
			adjacency = 40
		} else if i == 1 {
			adjacency = 20
		}
		consider(after[i], adjacency)
	}
	// A query token may be embedded in a longer lyric phrase that the
	// tokenizer kept as one piece (e.g. 我们和五月天一起…).
	surrounding := normalizeTitle(strings.Join(append(append([]string{}, before...), after...), " "))
	for _, q := range qTokens {
		nq := normalizeTitle(q)
		if len([]rune(nq)) < 2 {
			continue
		}
		if strings.Contains(surrounding, nq) {
			consider(q, 0)
		}
	}
	if bestScore < 60 {
		return ""
	}
	return best
}

// bestBilibiliArtist picks an artist when the title has already been chosen.
func bestBilibiliArtist(tokens []string, title, uploader string, qTokens []string) string {
	titleIdx := -1
	for i, token := range tokens {
		if normalizeTitle(token) == normalizeTitle(title) {
			titleIdx = i
			break
		}
	}
	best := ""
	bestScore := -1 << 30
	for i, token := range tokens {
		adjacency := 0
		if titleIdx >= 0 {
			switch absInt(i - titleIdx) {
			case 1:
				adjacency = 40
			case 2:
				adjacency = 20
			}
		}
		score := bilibiliArtistScore(token, title, uploader, qTokens, adjacency)
		if score > bestScore {
			bestScore, best = score, trimBilibiliToken(token)
		}
	}
	if bestScore < 60 {
		return ""
	}
	return best
}

func bilibiliArtistScore(token, title, uploader string, qTokens []string, adjacency int) int {
	token = trimBilibiliToken(token)
	if token == "" || normalizeTitle(token) == normalizeTitle(title) {
		return -1 << 30
	}
	if bilibiliOnlyVersionMarker(token) || !bilibiliLooksLikeArtistToken(token) {
		return -1 << 30
	}
	score := adjacency
	if bilibiliTokenMatchesUploader(token, uploader) {
		if normalizeTitle(token) == normalizeTitle(uploader) {
			score += 140
		} else {
			score += 110
		}
	}
	if bilibiliTokenIsQueryToken(token, qTokens) {
		score += 80
	}
	n := len([]rune(token))
	switch {
	case n <= 8:
		score += 20
	case n > 16:
		score -= 60
	case n > 12:
		score -= 30
	}
	if containsCJK(token) {
		score += 5
	}
	return score
}

func bilibiliLooksLikeArtistToken(token string) bool {
	if strings.ContainsAny(token, "~～") {
		return false
	}
	key := normalizeTitle(token)
	if key == "" || bilibiliGenericArtistTokens[key] {
		return false
	}
	for _, r := range token {
		if unicode.IsLetter(r) {
			return true
		}
	}
	return false
}

func bilibiliVersionTag(title string) string {
	for _, marker := range bilibiliVersionMarkers {
		if marker.re.MatchString(title) {
			return marker.tag
		}
	}
	return ""
}

func bilibiliNameHasVersion(name string) bool {
	return bilibiliVersionTag(name) != ""
}

func bilibiliTokenIsQueryToken(token string, qTokens []string) bool {
	nt := normalizeTitle(token)
	if nt == "" {
		return false
	}
	for _, q := range qTokens {
		if nt == normalizeTitle(q) {
			return true
		}
	}
	return false
}

func bilibiliTokenInQuery(token string, qTokens []string) bool {
	nt := normalizeTitle(token)
	if nt == "" {
		return false
	}
	for _, q := range qTokens {
		nq := normalizeTitle(q)
		if nq == "" {
			continue
		}
		if nt == nq {
			return true
		}
		if len([]rune(nq)) >= 2 && strings.Contains(nt, nq) {
			return true
		}
		if len([]rune(nt)) >= 2 && strings.Contains(nq, nt) {
			return true
		}
	}
	return false
}

func bilibiliTokenMatchesUploader(token, uploader string) bool {
	nt := normalizeTitle(token)
	nu := normalizeTitle(uploader)
	if nt == "" || nu == "" {
		return false
	}
	if nt == nu {
		return true
	}
	if len([]rune(nt)) >= 3 && strings.Contains(nu, nt) {
		return true
	}
	if len([]rune(nu)) >= 3 && strings.Contains(nt, nu) {
		return true
	}
	return false
}

// splitBilibiliTokens splits on separators while keeping spaces inside Latin
// names ("Taylor Swift") and hyphens inside Latin words ("A-Lin").
func splitBilibiliTokens(s string) []string {
	runes := []rune(s)
	var out []string
	var b strings.Builder
	flush := func() {
		token := trimBilibiliToken(b.String())
		b.Reset()
		if token != "" {
			out = append(out, token)
		}
	}
	for i, r := range runes {
		if bilibiliSeparator(r, runes, i) {
			flush()
			continue
		}
		b.WriteRune(r)
	}
	flush()
	return out
}

func bilibiliSeparator(r rune, runes []rune, i int) bool {
	switch r {
	case ' ', '\t', '\n', '\r', '\u3000', '\u00a0':
		if i > 0 && i+1 < len(runes) && isASCIILetterOrDigit(runes[i-1]) && isASCIILetterOrDigit(runes[i+1]) {
			return false
		}
		return true
	case '|', '｜', '/', '\\', '_', ':', '：', '×', 'х',
		'，', ',', '、', '。', '；', ';', '！', '!', '？', '?',
		'“', '”', '‘', '’', '"', '《', '》', '「', '」', '『', '』', '〈', '〉', '…':
		return true
	case '-', '–', '—', '－':
		if r == '-' && i > 0 && i+1 < len(runes) &&
			isASCIILetterOrDigit(runes[i-1]) && isASCIILetterOrDigit(runes[i+1]) {
			return false
		}
		return true
	}
	return false
}

func trimBilibiliToken(s string) string {
	s = strings.TrimSpace(s)
	s = bilibiliTrackNumberRE.ReplaceAllString(s, "")
	// Trim punctuation but keep parentheses/brackets: `カタオモイ（单相思）`
	// must not lose its closing `）`. Unmatched edge brackets are removed by
	// the loop below.
	s = strings.Trim(s, `"'“”‘’…—-–—|｜/\\_·•:：，,、。；;！!？?`)
	runes := []rune(s)
	for len(runes) > 0 {
		first, last := runes[0], runes[len(runes)-1]
		switch {
		case bilibiliOpener(first) != 0 && bilibiliRuneIndex(runes[1:], bilibiliOpener(first)) < 0:
			runes = runes[1:]
		case bilibiliCloser(first) != 0 && bilibiliRuneIndex(runes[1:], bilibiliCloser(first)) < 0:
			runes = runes[1:]
		case bilibiliOpener(last) != 0 && bilibiliRuneIndex(runes[:len(runes)-1], bilibiliOpener(last)) < 0:
			runes = runes[:len(runes)-1]
		case bilibiliCloser(last) != 0 && bilibiliRuneIndex(runes[:len(runes)-1], bilibiliCloser(last)) < 0:
			runes = runes[:len(runes)-1]
		default:
			return strings.TrimSpace(string(runes))
		}
	}
	return ""
}

// bilibiliOpener returns the matching closer for an opening bracket, or 0.
func bilibiliOpener(r rune) rune {
	switch r {
	case '（':
		return '）'
	case '(':
		return ')'
	case '【':
		return '】'
	case '[':
		return ']'
	case '《':
		return '》'
	case '「':
		return '」'
	case '『':
		return '』'
	case '〈':
		return '〉'
	case '<':
		return '>'
	}
	return 0
}

// bilibiliCloser returns the matching opener for a closing bracket, or 0.
func bilibiliCloser(r rune) rune {
	switch r {
	case '）':
		return '（'
	case ')':
		return '('
	case '】':
		return '【'
	case ']':
		return '['
	case '》':
		return '《'
	case '」':
		return '「'
	case '』':
		return '『'
	case '〉':
		return '〈'
	case '>':
		return '<'
	}
	return 0
}

func bilibiliRuneIndex(runes []rune, target rune) int {
	for i, r := range runes {
		if r == target {
			return i
		}
	}
	return -1
}

func isASCIILetterOrDigit(r rune) bool {
	return (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9')
}

func containsCJK(s string) bool {
	for _, r := range s {
		if unicode.In(r, unicode.Han, unicode.Hiragana, unicode.Katakana, unicode.Hangul) {
			return true
		}
	}
	return false
}

func bilibiliHasKana(s string) bool {
	for _, r := range s {
		if unicode.In(r, unicode.Hiragana, unicode.Katakana) {
			return true
		}
	}
	return false
}
