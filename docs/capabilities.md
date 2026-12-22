# Source capabilities and runtime status

Soundisle derives its source capability truth from the pinned `music-lib`
version in `backend/go.mod` (currently `v1.1.2`) and the provider functions
wired in `backend/internal/api/provider.go`. There is no hand-maintained UI
matrix: HTTP, CLI JSON, MCP resources and Flutter models all read the same
registry.

## Static vs runtime

- **Static capability** — what a provider adapter implements. It never changes
  because of a transient network failure. Exposed on `GET /api/v1/sources`
  (and the bundled `/api/sources`), as detailed boolean keys on every source
  plus the `capabilities` matrix (`source -> feature -> bool`).
- **Runtime status** — current credentials, preview-only policy, probe
  freshness and the last classified failure. Exposed on
  `GET /api/v1/sources/status` (`/api/sources/status`). A rate limit or timeout
  sets `status: "degraded"` with `lastErrorKind` (`timeout`, `rate_limit`,
  `auth`, `network`) and leaves every capability boolean untouched.

Stable feature names accepted by the core `Supports(source, feature)` helper
and the `capabilities` matrix:

`search_song`, `search_playlist`, `search_album`, `playlist`, `album`,
`parse_link`, `toplists`, `toplist_songs`, `hot_songs`, `categories`,
`category_playlists`, `recommend`, `user_playlists`, `qr_login`, `lyrics`,
`quality_tiers`, `login`.

## Matrix (music-lib v1.1.2)

Legend: `S/P/A` = song / playlist / album search; `PL/AL` = playlist / album
detail; `Cat` = categories + category playlists; `UserPL` = account playlists;
`Quality` = runtime selectable quality tiers (`preview_only` on Apple/Spotify).

| Source | S/P/A | PL/AL | Parse | Charts | Hot | Cat | Recommend | UserPL | QR | Lyrics | Quality | Login |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `netease` | ✓/✓/✓ | ✓/✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | qr | ✓ | tiers | QR/cookie |
| `qq` | ✓/✓/✓ | ✓/✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | qq,wx | ✓ | tiers | QR/cookie |
| `kugou` | ✓/✓/✓ | ✓/✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | qr | ✓ | tiers | QR/cookie |
| `kuwo` | ✓/✓/✓ | ✓/✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | — | ✓ | tiers | cookie |
| `migu` | ✓/✓/✓ | ✓/✓ | ✓ | ✓ | ✓ | ✓ | — | — | — | ✓ | tiers | cookie |
| `qianqian` | ✓/✓/✓ | ✓/✓ | ✓ | — | — | ✓ | — | — | — | ✓ | tiers | — |
| `soda` | ✓/✓/✓ | ✓/✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | — | ✓ | tiers | cookie |
| `bilibili` | ✓/✓/— | ✓/— | ✓ | — | — | — | — | — | qr | ✓ | tiers | QR/cookie |
| `joox` | ✓/✓/✓ | ✓/✓ | ✓ | — | — | ✓ | — | — | — | ✓ | tiers | — |
| `jamendo` | ✓/✓/✓ | ✓/✓ | ✓ | — | — | — | — | — | — | ✓ | tiers | — |
| `fivesing` | ✓/✓/— | ✓/— | ✓ | — | — | — | — | — | — | ✓ | tiers | — |
| `apple` | ✓/✓/✓ | ✓/✓ | ✓ | ✓ | ✓ | ✓ | — | — | — | ✓ | preview_only | cookie (needs config) |
| `spotify` | ✓/✓/✓ | ✓/✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | — | ✓ | preview_only | cookie (needs config) |

## Provider notes and caveats

Caveats are returned in `caveats` (array), `credentialHint`, `note`,
`previewOnly`, `needsConfig`, `cookieLogin`, `qrLogin`, `qrLoginTypes` and
`qualitySummary` on each source.

- **Preview-only**: Apple and Spotify are `previewOnly: true`,
  `needsConfig: true`, `qualitySummary: "preview_only"`. They return preview
  clips unless credentials/subscription are configured; the core refuses to
  download preview results and reports them honestly in quality/status.
- **VIP / credentials**: NetEase, QQ, Kugou, Kuwo, Migu, Soda, Bilibili, Apple
  and Spotify expose credential instructions. Soda also needs the local
  signer for member tracks; Bilibili requires confirming real title/artist and
  setting `extra.meta_confirmed=true` before download.
- **QR vs cookie-only**: NetEase/Kugou/Bilibili support `qr`; QQ supports both
  `qq` and `wx`; Kuwo/Migu/Soda are cookie-only; Qianqian, JOOX, Jamendo and
  5sing are public/no-login. The UI disables login affordances when no login
  method exists.
- **Region / direct**: JOOX and some overseas endpoints may be unreachable or
  region-limited from mainland networks; settings retains direct-connect
  quick controls.
- **Empty-but-implemented** endpoints: Qianqian advertises categories from
  its adapter, though category/list payloads can be empty and playlist search
  may be empty. Localized empty states explain this instead of hiding the
  feature.

## Endpoints

### `GET /api/v1/sources` (`GET /api/sources`)

Returns `sources` (rich `SourceInfo` objects with legacy booleans and detailed
keys), `defaults` (default search ids) and `capabilities` (matrix by source).
All original fields survive untouched.

### `GET /api/v1/sources/status` (`GET /api/sources/status`)

Query: `source` and/or `sources` (ids; omitted returns all known sources),
`probe=true` to probe runtime quality tiers through the provider facade,
`refresh=true` to bypass the quality probe cache. Response:

```json
{
  "sources": [
    {
      "source": "apple",
      "name": "Apple Music",
      "status": "preview_only",
      "needsLogin": false,
      "needsConfig": true,
      "previewOnly": true,
      "cookieConfigured": false,
      "credentialHint": "需要 Apple Music 凭据/订阅；未配置时仅返回试听片段",
      "caveats": ["仅提供试听片段，不能作为完整下载来源；完整播放需凭据/订阅"],
      "capabilities": { "search_song": true, "toplists": true },
      "probedAt": "2026-12-22T05:00:00Z",
      "probeFreshForSeconds": 600,
      "quality": { "source": "apple", "status": "preview_only", "supported": true, "previewOnly": true, "tiers": [] }
    }
  ],
  "total": 1,
  "probedAt": "2026-12-22T05:00:00Z",
  "probeFreshForSeconds": 600
}
```

Status values are `ready`, `needs_login`, `needs_config`, `preview_only` and
`degraded`. Probe results are cached for 600 seconds; freshness is reported by
`probedAt`/`probeFreshForSeconds`.

## Capability gating and skip semantics

Single-feature endpoints return HTTP **422** with a structured
`unsupported_feature` error and supported `alternatives`; the provider is not
called:

```json
{
  "error": {
    "code": "unsupported_feature",
    "message": "千千音乐 does not support charts",
    "hint": "Choose a source that supports chart songs; supported sources: ...",
    "nextAction": "...",
    "source": "qianqian",
    "feature": "toplists",
    "alternatives": ["apple", "kugou", "kuwo", "migu", "netease", "qq", "soda", "spotify"]
  }
}
```

Gated endpoints: `/api/toplist`, `/api/category`, `/api/album`, `/api/playlist`,
`/api/recommend`, `/api/hot`, `/api/user_playlists`, `/api/parse`,
`/api/lyric`, `/api/login/{source}/create` and `/api/login/{source}/check`.

Batch endpoints (`/api/toplists`, `/api/categories`, `/api/recommend`,
`/api/hot`, `/api/user_playlists`, and typed `/api/search` with
`type=song|playlist|album`) never query unsupported sources. Their group keeps
`source`/`name`, sets `skipped: true` and `skipReason`, and carries no
provider error. When no sources are specified, discovery endpoints query only
sources supporting the feature. Raw rows for supported sources keep provider
order, count and fields unchanged.

## Client and agent usage

- **CLI**: `soundisle-cli sources` prints a compact capability summary per
  source; `--json` includes the full rich source objects and `capabilities`
  matrix. `soundisle-cli doctor` checks core connectivity and sources.
- **MCP**: `soundisle://sources` resource returns the rich source response;
  source-scoped tools can rely on `skipped`/`skipReason` instead of provider
  errors.
- **Flutter**: `SourceInfo.capabilities` (`SourceCapabilities`) exposes
  `searchSong`/`searchPlaylist`/`searchAlbum`, `topLists`, `topListSongs`,
  `hotSongs`, `categories`, `categoryPlaylists`, `recommend`, `userPlaylists`,
  `parseLink`, `lyrics`, `qualityTiers`, `qrLogin` and `login`, plus
  `previewOnly`, `needsConfig`, `caveats` and `credentialHint`. Home, Toplists,
  Playlists, Search, source switch, song actions, settings source/account rows
  and download/quality surfaces derive pickers, tabs, chips and sections from
  these fields; unsupported features are absent rather than dead controls.
  Search shows per-type source filters and a runtime capability/status panel.
