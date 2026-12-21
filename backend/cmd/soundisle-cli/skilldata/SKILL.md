---
name: soundisle
description: 用声屿（Soundisle）搜索、下载、整理和播放音乐时使用，适用于 soundisle MCP tools 或 soundisle-cli。包含工具选择、song 对象传递、严格下载校验、播放/队列前提、B 站元信息与失败处理。
---

# 声屿 Soundisle 操作指南

## 先选入口

- 已配置 MCP `soundisle`：优先用 MCP tools，参数结构化、错误信息清楚。
- 只有 CLI：用 `soundisle-cli`（发布包内为 `bundle/soundisle-cli`，下文简称 `soundisle`）。
- 只控制桌面播放且 App 正在运行：MPRIS/媒体键也可，但 agent 优先用 `player_control`。
- 不要手读 `core.json`、猜端口或 token；CLI/MCP 会自动发现或启动 core。

## 用户意图 → 工具

| 用户想要 | MCP | CLI |
| --- | --- | --- |
| 搜歌、找版本 | `search` | `soundisle-cli search "..."` |
| 下载 | `download` | `soundisle-cli download "..."` |
| 看/等下载 | `downloads`、`wait_downloads` | `soundisle-cli downloads` |
| 取消/重试/补资源 | `download_manage` | `soundisle-cli downloads cancel/retry/repair` |
| 播放控制 | `player_status` → `player_control` | `soundisle-cli player ...` |
| 队列 | `queue_status`、`queue_control` | `soundisle-cli queue ...` |
| 工具箱 | `tools` | `soundisle-cli tools ...` |
| 本地曲库 | `library`、`library_edit`、`library_cleanup` | `soundisle-cli library ...` |
| 歌单/收藏 | `playlists` | `soundisle-cli playlists ...` |
| 首页发现/榜单 | `discover` | `soundisle-cli discover ...` |
| 设置 | `settings` | `soundisle-cli settings ...` |
| 事件/进度 | `events` | `soundisle-cli events` |
| 最近播放统计 | `history` | `soundisle-cli history ...` |
| 导出 m3u | `export_m3u` | `soundisle-cli export m3u --collection <id\|名字>` |
| 导入 m3u | `import_m3u` | `soundisle-cli import m3u <文件> [--create <歌单名>]` |
| 导入文本列表 | `import_list` | `soundisle-cli import list <文件> [--create <歌单名>]` |
| 排障/自检 | `doctor` | `soundisle-cli doctor --json` |

## 铁律

1. **song 对象必须原样传递。** `search` 返回的对象至少含 `id`、`source`、`name`、`artist`，还可能含 `extra`（B 站需要 `bvid`/`cid`）。不要根据歌名/歌手重新拼一个对象，否则下载或播放会找不到音源。
2. **搜索默认不带 `quality`，会返回 Live/翻唱等所有版本；`download` 与 `library complete` 才默认 `studio`。** 搜歌时如需排除，显式传 `quality=studio`；不要为了“多几个结果”改成 `any`，只有用户明确要 Live、伴奏、翻唱或 Remix 时才放宽。
3. **`extra.preview="true"` 的结果永远不要下载**，那是试听片段。只有 Apple Music、Spotify 这类只提供试听 URL 的音源会出现；B 站是视频站，上传的视频就是完整音频，永远不会是试听。标题里的「试听」只是营销词，已被清洗，不代表 `preview`。
4. **下载后必须验证。** 用 `wait:true` 或 `wait_downloads`，确认 `status=done`、`preview=false`，并检查 `fallback`、`actualSource`、`actualBitrate`、`lossless`。失败就报告原因，不要静默换版本重试。
5. **播放/队列控制前先看 `player_status`。** `desktop app is not connected` 表示没有播放器在跑（桌面 App 未打开，core 也没带 `--headless`），让用户开 App 或用 `soundisle-core --headless` 启动；不要循环重试。
6. **队列索引从 0 开始。** `remove`/`jump`/`insert` 的 `index` 都是位置，不是歌曲 id。`replace` 在播放器为空时也能用，可以从零开始播放。
7. **破坏性操作先确认。** 删除歌单、`library_cleanup apply=true`、取消下载任务等，必须先得到用户明确同意；`library_cleanup` 默认只做 dry run。移除本地歌曲优先用 `library_cleanup {action:"trash", paths:[...], apply:true}`：它把文件改名为 `*.trash`，不会硬删除，也不处理音乐目录外的路径。
8. **先自检再猜。** 连接、播放、登录或下载目录异常时先调 `doctor`（CLI `soundisle-cli doctor --json`）；它逐项报告 health、discovery、目录写入、App 连接、音源与 cookie，不要把 warning 当失败。
9. **不要轮询。** 用 `wait_downloads` 或 `events` 的 `since` 游标等待，不要反复调用 `downloads`。
10. **工具箱是桌面前提。** 调 `tools` 前先 `action:"capabilities"` 确认 ffmpeg 可用和输出格式；转换/剪辑/转音频带 `wait:true` 一次拿到结果，不要循环查 `jobs`。`repair_preview` 只预览，`repair_apply` 会改名/改 `.lrc`/改 `local_meta`，必须先给用户看预览并得到确认再应用；需要撤销时用 `repair_rollback` 加记录 id。工具箱永远不会覆盖原文件，也永远不改写音频字节。

## 标准流程

### 搜索并下载

1. `search {query, quality:"studio", limit:5}`；B 站结果的 `artist` 是 UP 主，不是歌手。
2. 选结果时优先：歌手匹配、非试听。B 站结果没有可靠的版本标记，需要人工判断标题；不要因为标题出现过「试听」就跳过。
3. 把选中的完整 song 对象传回：
   - MCP：`download {songs:[song], wait:true}`
   - CLI：`soundisle-cli download --song-json '<song>' --wait`
4. 需要无损或码率下限时再加参数：
   - `minBitrate` / `--min-bitrate` 是硬下限，不达标会失败并删除本次文件；
   - `preferLossless` / `--prefer-lossless` 只影响排序，没有无损仍会用最佳有损版本。
5. 校验任务结果；失败时把 `error`/`message` 原样告诉用户。

### 从零播放

- MCP：`queue_control {action:"replace", songs:[...], startIndex:0, loop:"playlist"}`
- CLI：`soundisle-cli queue replace --song-json '<song>'` 或 `soundisle-cli play "周杰伦 七里香"`
- 编辑命令会返回 `{command, applied, queue}`（CLI 回显一行摘要），默认已经带结果，**不要再补一次 `queue_status`**；只有需要重新读盘时才用它。

### 队列编辑（索引从 0 开始）

`queue` 列表每行带 `[N]`，那就是命令接受的位置。换歌用一条 `set`，不要 insert+remove：

```bash
soundisle-cli queue set 9 "夜曲"                 # 原位替换第 10 首
soundisle-cli queue set 9 --song-json '<song>'   # 用 search 的完整对象
soundisle-cli queue remove 2 5                   # 一次删多个位置
soundisle-cli queue remove --song-id qq:1234     # 按 id 删
soundisle-cli queue replace --songs-json batch.json        # 整批灌入（数组）
soundisle-cli search "周杰伦" --json | soundisle-cli queue replace --songs-json -
```

- `--songs-json` 接受数组、`-`（stdin）或文件，也能吃 `search --json` 的 `results`/`groups`。
- 越界会明确报错；不要用「-1」或显示序号直接猜。

### 播放控制

1. `player_status` 确认有播放器在线（桌面 App 或 `--headless` 的 core）、当前歌曲与音量。
2. `player_control {action:"play"|"pause"|"toggle"|"next"|"previous"|"stop"|"seek"|"volume", position?, volumePercent?}`。
3. 队列为空时 `play` 会失败（`nothing is loaded...`），先 `queue_control replace` 装歌。
4. `player_status` 的 `error` 非空表示上一首没能播放（缺少 ffmpeg、音频设备不可用等）；把原因告诉用户，不要反复重试。

### 歌单与本地库

- 歌单：先 `playlists {action:"list"}` 拿完整 id，再 `add`（可传 `query` 或 `songs`）；`favorites` 是内置收藏歌单。`query` 的每个词都必须出现在结果的歌名/歌手/专辑里，对不上会报错，此时用 `search` 返回的完整 song 对象走 `songs`，不要换关键词硬猜。
- **普通歌单只收本地音乐**：`add` 只加 `source=local` 的曲目；找不到本地文件时先 `download` 再 `add`，不要把在线 song 对象硬塞进歌单（core 会拒绝）。`favorites` 例外，可收在线歌曲。
- 本地库：`library` 查看/`scan=true` 重扫；`library_edit {action:"meta"|"complete"}` 修标签或补封面歌词。
- 去重：`library_cleanup {action:"duplicates"}` 预览，得到用户确认后才 `action:"dedupe", apply:true`。
- 隔离删除：先 `library` 拿到 `path`（或 `local:` id），再 `library_cleanup {action:"trash", paths:[...]}` 预览；用户确认后才加 `apply:true`。文件改名为 `*.trash`，可手动恢复。
- 命令行等价：`soundisle-cli library trash <path|local:id>... [--apply]`。

### 浏览发现

`discover` 的 `recommend`/`toplists`/`category`/`hot`/`user` 返回的 song/playlist 对象可直接用于 `download`、`queue_control` 或 `playlists add`。需要登录的音源未登录时会明确报错，不要伪造结果。

### 媒体工具箱（桌面端）

MCP 统一使用 `tools` 工具，`action` 枚举：`capabilities`、`inspect`、`jobs`、`convert`、`trim`、`extract`、`repair_preview`、`repair_apply`、`repairs`、`repair_rollback`、`cancel`、`retry`、`remove`、`clear`。CLI 等价命令为 `soundisle-cli tools <子命令>`。

1. 先 `tools {action:"capabilities"}`（CLI `soundisle-cli tools capabilities`）确认 `ffmpegAvailable`、各输出格式与默认输出目录；缺少 ffmpeg 时把 `message` 原样告诉用户，不要重试。
2. 转换：`tools {action:"convert", inputs:["/music/a.flac"], format:"mp3", bitrateKbps:320, wait:true}`；可选 `sampleRate`、`channels`（`keep`/`mono`/`stereo`）、`outputDir`。输出写到新文件，同名自动编号，原文件与已有文件都不覆盖。
3. 剪辑：`tools {action:"trim", inputs:["/music/a.mp3"], start:"00:30.000", end:"01:15.000", fadeInMs:500, fadeOutMs:1000, wait:true}`（也可用 `startMs`/`endMs`）；输出名为 `<原名> - 剪辑.<格式>`。
4. 视频转音频：先 `tools {action:"inspect", path:"/video/live.mkv"}` 看 `audioTracks` 与容器标题，再 `tools {action:"extract", inputs:["/video/live.mkv"], format:"mp3", track:1, title:"演唱会 现场", wait:true}`。
5. 编码修复：`repair_preview` 展示原始 → 修复后的逐项列表（`ops` 可选 `rename`、`lrc`、`meta`，`conflict` 为 `skip`/`number`/`abort`）；**把预览摘要给用户确认后**再 `repair_apply`。应用会返回 `record.id`，用 `repairs` 查看记录、`repair_rollback {id:"..."}` 回滚。
6. 任务字段统一为 `id / status / progress / error / input / output`；`jobs` 可加 `status` 过滤。事件与下载一样有 `tools.queued|started|progress|done|failed|canceled`。取消/重试/移除任务前先看 `jobs` 拿 id。

CLI 示例：

```bash
soundisle-cli tools capabilities
soundisle-cli tools convert a.flac --format mp3 --bitrate 320 --wait
soundisle-cli tools trim a.mp3 --start 00:30.000 --end 01:15.000 --fade-in 0.5 --wait
soundisle-cli tools extract live.mkv --format mp3 --track 1 --title "演唱会 现场" --wait
soundisle-cli tools repair "music/..."           # 只预览
soundisle-cli tools repair "music/..." --apply   # 确认后应用
soundisle-cli tools repairs
soundisle-cli tools rollback <record-id>
```

## 无头模式（没有桌面 App）

`player_status` 报 `desktop app is not connected` 时说明没有播放器在跑。机器没有显示器
（NAS、服务器）或用户只通过 agent 使用声屿时，让用户运行：

```bash
soundisle-core --headless
```

- core 自己解码播放，CLI/MCP 的 `player_*`、`queue_*` 与 HTTP 接口完全不变，启动后
  会自动被发现，不要手读 `core.json` 或猜端口/token。
- mp3/flac/wav/ogg 原生支持；m4a/aac/wma 等需要系统 `ffmpeg`，缺少时该曲目在
  `player_status` 的 `error` 里报原因，其余工具照常可用。
- 没有声卡也能启动：搜索、下载、歌单、曲库正常，播放命令返回错误原因。
- 无头模式由 core 独占播放，桌面 App 上报状态会收到 409；要切回 UI 必须先停掉
  `--headless` 的 core。

## B 站结果怎么读

- `name` 是原始视频标题，`artist` 与 `extra.uploader` 是 UP 主，`extra.needs_metadata` 为 `"true"`。B 站标题风格因 UP 主而异，**不再尝试从标题解析歌曲名/歌手**，避免把错误信息当成真实元数据。
- **下载前必须让用户填写真实歌曲名和歌手**，然后用 `--song-json`/song 对象重建一首歌并设置 `extra.meta_confirmed="true"`；否则核心会拒绝下载。App 内点「下载到本地」会弹窗要求先完善信息。
- 视频标题通常很长，直接当文件名不可用，所以不允许用未修改的标题下载。
- **B 站没有试听片段。** 视频本身就是完整音频，`extra.preview` 恒为 `"false"`；标题中的「试听」「录音棚试听」只是营销词，不代表试听。
- 播放页会标注「UP 主：xxx」，并可通过「原始标题」回看视频信息。不要把 UP 主当成真实歌手，也不要用标题覆盖用户填写的歌名。

## 常见错误

| 报错/状态 | 含义 | 正确做法 |
| --- | --- | --- |
| `desktop app is not connected` | 没有播放器在跑（App 未开、core 也未带 `--headless`） | 请用户开 App 或用 `--headless` 启动 core，不要重试刷屏 |
| `nothing is loaded in the desktop player` | 队列为空 | 先 `queue_control replace` |
| `no trustworthy match` / `已停止下载` | 严格回退拒绝了不可信版本 | 报告原因；仅当用户明确同意时才用 `quality=any` |
| `min bitrate` 失败 | 音源达不到硬下限 | 报告实际码率；不要擅自降低 `minBitrate` |
| `not found` | id 写错或任务已清理 | 重新 `downloads` / `playlists list` 取 id |
| `该平台不支持` | 音源无此能力 | 换音源或改动作，不要假设空结果 |
| `preview=true` | 试听片段（仅 Apple/Spotify 等） | 换一个完整版结果；B 站不会出现 |
| 目录不可写 / `cookies: 没有登录凭证` | 环境未就绪 | 先运行 `doctor`；按 hint 修目录或在 App 扫码登录 |

## 示例

MCP 下载：

```json
{"query":"周杰伦 七里香","quality":"studio","limit":5}
{"songs":[{"id":"...","source":"qq","name":"七里香","artist":"周杰伦","extra":{}}],"wait":true}
```

CLI 下载并等待：

```bash
soundisle-cli search "周杰伦 七里香" --quality studio --limit 5 --json
soundisle-cli download --song-json '<search 返回的 song>' --wait
```

CLI 从零播放：

```bash
soundisle-cli queue replace "周杰伦 七里香" --loop playlist
soundisle-cli queue
```
排障：

```bash
soundisle-cli doctor           # 人类可读
soundisle-cli doctor --json    # agent 读取 checks[].status 与 hint
```

如果只配置了 MCP、PATH 里没有 CLI，仍可通过 MCP `resources/list` 发现
`soundisle://skill`，再用 `resources/read` 读取本指南。

安装本 skill（路径按 agent 调整）：

```bash
soundisle-cli skill install --agent opencode   # ~/.config/opencode/skills/soundisle/SKILL.md
soundisle-cli skill install --agent claude     # ~/.claude/skills/soundisle/SKILL.md
soundisle-cli skill install --dir ~/some/skills
```
