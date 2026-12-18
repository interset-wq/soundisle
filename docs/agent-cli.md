# 命令行、MCP 与 agent 接入

声屿的核心能力现在有三层入口：

1. **HTTP/JSON**：`soundisle-core` 的回环接口，桌面 App 与 CLI 共用；
2. **CLI**：`soundisle-cli`，覆盖搜索、下载、任务、本地库、状态与播放控制；
3. **MCP**：`soundisle-cli mcp`，把同样的能力暴露成 agent 可直接调用的 tool。

三层都通过同一个发现文件定位 core，不需要再执行 `ss -tlnp` 或从 `ps` 里
抠 token。

## 发现文件

core 启动后写入：

```text
Linux:   $XDG_STATE_HOME/soundisle/core.json   # 默认 ~/.local/state/soundisle/core.json
Windows: %APPDATA%\soundisle\core.json
```

内容示例：

```json
{
  "port": 35871,
  "token": "…",
  "pid": 12345,
  "baseUrl": "http://127.0.0.1:35871",
  "dataDir": "/home/user/.local/share/soundisle/cli",
  "version": "0.1.0",
  "managedBy": "cli",
  "startedAt": "2026-12-03T10:00:00Z"
}
```

这里的 `version` 是 core/CLI 的版本（当前 `0.1.0`），与桌面 App 的
`1.0.13+14` 分属不同组件，不要拿它判断 App 版本；App 版本看 `app/pubspec.yaml`
或 `doctor` 的 App 信息。

- POSIX 下文件权限为 `0600`，目录为 `0700`，因为里面包含 API token。
- core 正常退出时会删除文件；写入/删除都带 pid 校验，旧进程不会误删新实例。
- 桌面 App 启动 core 时会传 `--parent-pid`；App 退出（包括 Windows 直接结束进程）后
  core 会在 2 秒内自行退出并清理发现文件。
- `managedBy` 为 `app`、`cli` 或 `core`，用于区分桌面 App、CLI 托管和手动启动的 core。

可用 `SOUNDISLE_STATE_DIR` 覆盖目录，便于测试或隔离多个实例。

## 安装位置

桌面发布包会把两个可执行文件与 App 放在一起：

```text
Linux:   bundle/soundisle、bundle/soundisle-core、bundle/soundisle-cli
Windows: soundisle.exe、soundisle-core.exe、soundisle-cli.exe
```

开发时先执行 `./scripts/build_backend.sh`（或 Windows 的
`.\scripts\build_windows.ps1`），产物在 `backend/bin/`。

## 基本用法

```bash
soundisle-cli search "周杰伦 七里香" --source qq,kugou --limit 5
soundisle-cli download "周杰伦 七里香" --wait
soundisle-cli download "七里香" "稻香" --source kugou --wait
soundisle-cli downloads --status done
soundisle-cli downloads --json
soundisle-cli downloads retry <id>
soundisle-cli status
soundisle-cli doctor
soundisle-cli doctor --json
soundisle-cli settings
soundisle-cli settings --theme dark --sources netease,qq
soundisle-cli discover toplists --source qq,kugou
soundisle-cli library --scan
soundisle-cli playlists
soundisle-cli playlists create "通勤"
soundisle-cli playlists add pl_xxx "周杰伦 七里香"
soundisle-cli playlists show pl_xxx
soundisle-cli sources
soundisle-cli resolve "周杰伦 七里香"
soundisle-cli player
soundisle-cli player play
soundisle-cli player next
soundisle-cli player volume 60
soundisle-cli stop
```

`library --json` 默认只返回前 50 首（响应里的 `total` 是曲库总量）；
需要全量时加 `--limit 0`，或配合 `--offset` 分页，别只数 `songs` 数组。

全局参数可以放在子命令前：

| 参数 | 说明 |
| --- | --- |
| `--json` | 输出结构化 JSON，便于脚本解析 |
| `--core <url>` | 直接连接指定 core，跳过发现文件 |
| `--token <token>` | `--core` 模式下的 token，默认读 `SOUNDISLE_TOKEN` |
| `--core-bin <path>` | 需要启动 core 时使用的可执行文件 |
| `--data-dir <dir>` | CLI 托管 core 的数据目录 |
| `--state-dir <dir>` | 发现文件目录 |

子命令参数可以放在关键词前后，例如下面两种写法等价：

```bash
soundisle-cli search --source qq "七里香"
soundisle-cli search "七里香" --source qq
```

### search

```text
--source qq,kugou      指定音源，默认使用 App 设置
--type song|playlist|album
--limit N              返回数量
--quality studio       过滤 Live / Remix / Demo / 铃声 / 翻唱 / 乐谱等版本
```

跨音源结果按“歌手匹配度 → 版本类型 → 时长 → 码率”稳定排序。相同输入多次执行，
顺序不会随音源返回顺序漂移。每条结果还会写回 `extra.preview`：Apple Music 与
Spotify 的试听源为 `"true"`，完整版本为 `"false"`；CLI 会显示「试听」，下载严格模式
会直接拒绝这类片段。B 站是视频站，上传的视频本身就是完整音频，因此 B 站结果的
`extra.preview` 恒为 `"false"`。

B 站结果的 `name` 是视频标题、`artist` 是 UP 主，并带 `extra.needs_metadata="true"`。
标题风格因 UP 主而异，核心不再解析标题猜歌曲名/歌手；下载前必须由用户填写真实
歌曲名和歌手，并在 song 对象里设置 `extra.meta_confirmed="true"`，否则 `/api/download`
会返回「B站视频标题不是可靠的歌曲信息」并拒绝。App 内下载会弹出完善信息窗口。

### download

```text
--source qq,kugou      搜索音源
--limit N              每个关键词取前 N 个候选
--quality studio       默认值；传 any 允许非录音室版本
--wait                 同步等待完成
--timeout 600          --wait 的超时秒数
--song-json '<json>'   直接提交一首 search 返回的歌曲对象
--min-bitrate 320      硬下限：低于该码率的版本不保存
--prefer-lossless      优先 flac/wav/ape，找不到无损仍用有损最佳版本
```

`download` 默认先搜索并选择排名最高的录音室版本，再交给核心下载。核心的跨音源
回退是**严格模式**：

- 歌手必须匹配（精确或包含，空歌手不放行）；
- 标题必须匹配，且不能出现请求标题里没有的 Live / 现场 / Remix / DJ / Demo /
  片段 / 铃声 / 翻唱 / cover / 伴奏 / Instrumental 等标记；
- 时长差超过 20 秒、试听片段、无效条目直接拒绝；
- 找不到可信版本时任务失败，并提示“已停止下载（避免写入错误版本）”。

回退成功时，任务记录会带上：

```json
{
  "fallback": true,
  "actualSource": "kugou",
  "actualName": "七里香",
  "actualArtist": "周杰伦",
  "actualExt": "flac",
  "actualBitrate": 892,
  "lossless": true,
  "preview": false
}
```

`--min-bitrate` 是硬下限：候选在搜索阶段已知码率时立即过滤；音源未提供码率时，
下载完成后按文件大小与歌曲时长计算实际平均码率，低于下限（约 10% 容差）会删除刚写入
的文件并让任务失败，不会静默保留低质版本。`--prefer-lossless` 只影响选择顺序，没有
无损版本时仍会保存有损最佳版本。试听片段在下载严格模式下无条件拒绝。

`download` 不带 `--wait` 时，如果 CLI 自己启动了 core，会把它留在后台继续下载；
下次任意命令会通过发现文件复用它。用 `soundisle-cli stop` 关闭。CLI 托管的 core 日志写在
数据目录的 `core.log`，不会占用调用方的 stdout/stderr。

### downloads 管理

`downloads` 默认列出任务；加上动作可以直接处理失败任务，不需要再回 App：

```bash
soundisle-cli downloads --status failed
soundisle-cli downloads cancel <id>       # 停止并移除任务，清理 .part；不删除已完成文件
soundisle-cli downloads retry <id>        # 重新入队失败/中断的任务
soundisle-cli downloads repair <id>       # 补该任务的歌词与封面
soundisle-cli downloads repair --all      # 补所有缺歌词/封面的已完成任务
```

`cancel` 会先确认任务存在，id 写错会明确报 `not found`，不会静默成功。`retry`
只接受失败或中断的任务，正在下载或已完成的任务会报错。

### settings

设置与桌面 App 共用同一份数据。命令不带参数时只读取，带参数时先读取再合并，
不会把未指定的字段清空：

```bash
soundisle-cli settings                                      # 查看
soundisle-cli settings --download-dir ~/Music/声屿
soundisle-cli settings --filename-template '{artist} - {name}'
soundisle-cli settings --sources netease,qq --theme dark
soundisle-cli settings --embed-lyrics=false
soundisle-cli settings --export-assets
soundisle-cli settings --preferred-quality best
soundisle-cli settings --loudness-mode track --loudness-target -14
```

`--theme` 只接受 `system` / `light` / `dark`。`--download-dir` 会在核心侧创建目录并
校验它位于允许的音乐根目录下。`--sources` 至少需要一个音源。
`--embed-lyrics=false` 关闭歌词/封面下载（只存音频）；`--export-assets` 让资源
同时以 `.lrc`/`.cover.*` 写到音频旁，默认只进应用缓存；`--asset-cache-dir` 可改缓存目录。
`--loudness-mode` 只接受 `off` / `track` / `album`，`--loudness-target` 以 LUFS 为单位、
限定 -18 ~ -12；两者与 App 设置页共用，播放端按「只衰减」补偿音量。

### discover

`discover` 对应桌面首页的发现区，让 agent 不只会关键词搜索：

```bash
soundisle-cli discover recommend --source netease
soundisle-cli discover toplists --source qq,kugou
soundisle-cli discover toplist --source qq --id <chart-id>
soundisle-cli discover hot --source netease --limit 50
soundisle-cli discover categories --source netease
soundisle-cli discover category --source qq --id <category-id> --page 1 --limit 30
soundisle-cli discover user --source netease
```

返回的 playlist / song 对象可以直接传给 `download --song-json`、`playlists add`
或 `queue replace`。榜单、分类和「我的歌单」依赖对应音源的登录状态；未登录时核心会
返回该音源的错误，而不是伪造空结果。

### playlists

本地歌单直接复用 App 的「收藏 / 歌单」数据，下载完成后可以让 agent 把歌曲归档，
也可以先建歌单再逐步添加。`favorites` 是内置的「我喜欢的音乐」。

```text
soundisle-cli playlists                      列出歌单（完整 id、名称、歌曲数）
soundisle-cli playlists show <id>            查看歌曲
soundisle-cli playlists create <name>        新建
soundisle-cli playlists rename <id> <name>   重命名
soundisle-cli playlists delete <id>          删除
soundisle-cli playlists add <id> <query...>  搜索并加入最匹配的录音室版本
soundisle-cli playlists add <id> --song-json '<json>'
soundisle-cli playlists remove <id> <song-id> [--source qq]
```

`add` 支持 `--source`、`--limit` 与 `--quality`，行为与 `download` 的选曲一致。
搜索结果的歌名/歌手/专辑必须覆盖查询里的每个词才会被加入；对不上时明确报错并提示
改用 `--song-json`，不会把无关歌曲塞进歌单。

**普通歌单只收录本地音乐**（`source=local`）。在线 URL 会过期，歌单里塞在线结果
最终只会播回退版本，所以 `add` 在找不到本地文件时会提示先 `soundisle-cli download`，
core 也会拒绝在线来源。内置的 `favorites`（我喜欢的音乐）不受此限制，仍可收录
在线歌曲。MCP 的 `playlists add` 与 App 的「添加到歌单」遵循同一规则。

`remove` 不传 `--source` 时会先在该歌单内查找；同一 id 出现在多个音源时会明确报错，
要求补 `--source`，不会猜一个删除。`--json` 输出与 HTTP 的 collection 结构一致。

### HTTP API 与版本

CLI/MCP 之外也可以直接走 HTTP。外部客户端应使用稳定的 `/api/v1` 前缀：

```text
GET /api/v1/version        # {name, version, apiVersion}，无需 token
GET /api/v1/openapi.json   # OpenAPI 3.1 文档，无需 token
GET /api/v1/health         # 运行状态与 apiVersion，无需 token
```

`/api/v1/<path>` 与 `/api/<path>` 行为完全一致；后者供随包分发的 App 使用，
前者是给脚本和 agent 的兼容承诺。鉴权仍用 `X-Music-Token` 或 `?token=`，
公开路径只有 health、version、OpenAPI、音频流和本地文件流。

### player

播放控制通过 core 中转，真正的音频仍由桌面 App 的播放器输出，所以队列、媒体键、
音频焦点和通知都保持不变。用 `soundisle-core --headless` 启动时改由 core 自己解码
出声（详见下文「无头模式」），命令与状态字段完全一致；
此时 App 不能再上报播放状态，`PUT /api/player` 会返回 409。

```bash
soundisle-cli player                 # 当前歌曲、播放状态、进度、音量、队列位置
soundisle-cli player play
soundisle-cli player pause
soundisle-cli player toggle
soundisle-cli player next
soundisle-cli player previous
soundisle-cli player stop
soundisle-cli player seek 1:30       # 也接受纯秒数：90
soundisle-cli player volume 60       # 0-100
soundisle-cli play                   # player 子命令的快捷写法
```

- `play/pause/toggle/next/previous/seek/volume` 也可以直接作为顶层命令。
- `player --json` 输出与 HTTP 接口一致的结构，便于脚本判断。
- 这些命令要求有播放器在运行：桌面 App，或 `--headless` 的 core；两者都没有时返回
  `desktop app is not connected`，不会静默成功。
- `--headless` 下若某首歌无法解码（缺少 ffmpeg、音频设备不可用），命令仍会入队成功，
  失败原因出现在 `player` 的 `error` 字段里。
- Linux 端同时注册 MPRIS，桌面媒体键与 `playerctl` 直接驱动同一个播放器，
  不需要经过 CLI。
- `play` / `next` 等需要已有歌曲：播放器为空时返回
  `nothing is loaded in the desktop player`；`volume` 与 `stop` 仍可用。
- 命令只在 App 轮询窗口内有效，App 重启后不会重放旧的 toggle/next。
- `soundisle-cli player stop` 停止播放；`soundisle-cli stop` 仍然只用于关闭 CLI 托管的 core。

对应 HTTP 接口：

```text
GET    /api/player                 读取状态
PUT    /api/player                 App 上报状态（含 clientId）
DELETE /api/player                  App 退出时断开
GET    /api/player/commands        App 长轮询命令（since / timeout）
POST   /api/player/commands        入队 play/pause/toggle/next/previous/stop/seek/volume
```

### queue

队列同样由 App 持有，CLI/MCP 只发送命令。与播放控制不同，替换或追加队列在 App
空闲、没有当前歌曲时也能用，因此 agent 可以从零开始播放指定歌曲或专辑。

**索引一律从 0 开始**，与 `queue` 列表里的 `[N]` 列一致；`set`/`remove`/`jump`/
`insert --index` 使用的都是这个数字。

```bash
soundisle-cli queue                          # 列表：每行 [N]，当前曲目带 >
soundisle-cli queue replace "周杰伦 七里香"   # 整体替换并从第 1 首开始播放
soundisle-cli play "周杰伦 七里香"            # queue replace 的快捷写法
soundisle-cli queue add "稻香"                # 追加到队尾
soundisle-cli queue insert "晴天"             # 插入到当前曲目之后
soundisle-cli queue insert "夜曲" --index 0   # 插入到指定位置
soundisle-cli queue set 2 "夜曲"              # 原位替换第 3 首，一条命令完成
soundisle-cli queue remove 2 5                # 一次移除多个位置
soundisle-cli queue remove --song-id qq:1234     # 按 song id 移除
soundisle-cli queue jump 1                    # 跳到第 2 首播放
soundisle-cli queue next                      # 切到下一首
soundisle-cli queue prev                      # 切到上一首
soundisle-cli queue shuffle on|off|toggle
soundisle-cli queue clear
```

- 编辑类命令默认等待 App 落地，并回显一行队列摘要（歌曲数、播放状态、当前曲目）；
  超时只在 stderr 提示仍在排队，不当作失败。
- `--song-json '<json>'` 接受单个 song 对象；`--songs-json` 接受 JSON 数组、`-`（stdin）
  或文件路径，也能直接吃 `search --json` 的 `results`/`groups` 包装对象，用于把一整批
  歌曲灌入 `replace`/`add`/`insert`/`set`。两者不能与位置查询混用。
- `--loop none|playlist|track` 只在 `replace` 时应用。
- `--start N` 指定 `replace` 的起始位置；`--index N` 指定 `insert` 的位置，
  省略时插入到当前曲目之后。
- `--json` 输出 `{command, applied, queue}`，`queue` 是命令落地后的完整队列；
  `--no-wait` 时只输出 `command`。
- 队列为空时 `next`/`prev` 不做事；`jump`/`remove`/`set` 越界会明确报错，不会假装成功。

对应 HTTP 接口（`/api/v1` 前缀行为相同）：

```text
GET    /api/queue                    读取队列，含 lastCommandId
POST   /api/queue/replace            整体替换 {songs, startIndex, loop}
POST   /api/queue/append             追加 {songs}
POST   /api/queue/insert             插入 {songs, index?}
POST   /api/queue/jump/{index}       跳到第 N 首
POST   /api/queue/next|previous      切歌
DELETE /api/queue/{index}            移除第 N 首
```

批量与原地编辑走 App 长轮询的命令通道 `POST /api/player/commands`：`queue_set`
（`songs` 一条 + `index`）、`queue_remove`（`indices` 数组）、`queue_insert` 等与 CLI
同名。`GET /api/queue` 的 `lastCommandId` 表示 App 已落地的最新命令 id，CLI/MCP
用它确认编辑是否生效。

MPRIS 也补齐了 `OpenUri`、`TrackList` 与 `LoopStatus=Playlist`：桌面环境可以直接把
`file://`、`http(s)` 或 core 的 `/api/...` 地址交给播放器，并通过 `playerctl` 管理队列。

### events

下载与播放状态可以通过事件流订阅，不用反复轮询 `downloads` 或 `player`。事件带单调
递增的 `seq`，断线后从上次的 `seq` 继续即可，不会漏事件。

```bash
soundisle-cli events                                  # 实时输出下载与播放事件
soundisle-cli events --type download                  # 只看下载
soundisle-cli events --type download.done,download.failed
soundisle-cli events --since 0 --limit 50             # 回放缓冲区后退出
soundisle-cli events --timeout 30                     # 最多监听 30 秒
soundisle-cli events --json                           # 每行一个完整事件对象
```

```text
download.started     started    <下载任务>
download.progress    progress   <任务> 42%
download.done        done       <任务> 320kbps
playback.changed     playing    周杰伦 - 稻香
```

`--since` 省略时只收新事件；传 `0` 会先回放核心缓冲区（最多 500 条）再转入实时。
事件类型：`download.queued`、`download.started`、`download.progress`、
`download.done`、`download.failed`、`download.canceled`、`playback.changed`、
`settings.changed`、`collection.changed`。
`settings.changed` 在下载目录、响度等设置被 App/CLI/MCP 修改时发布，
`collection.changed` 在歌单被创建、重命名、删除或增删歌曲时发布。
`playback.changed` 只在歌曲、播放/暂停、加载状态、队列位置或循环/随机变化时发布，
不会因为每秒的进度上报而刷屏；需要精确进度时仍读 `player_status`。

对应 HTTP 接口（`/api/v1` 前缀行为相同）：

```text
GET /api/events             SSE 事件流，支持 since / Last-Event-ID / type / limit
GET /api/events/recent      JSON 长轮询，支持 since / type / wait / limit
```

SSE 示例：

```bash
curl -N -H "X-Music-Token: $TOKEN" \
  "http://127.0.0.1:35871/api/v1/events?type=download.done"
```

### doctor

连接、播放、下载或登录异常时，先运行一次自检，而不是让 agent 反复猜：

```bash
soundisle-cli doctor
soundisle-cli doctor --json
```

检查项：discovery 文件与 core health、数据目录和下载目录写入权限、曲库数量、桌面 App
是否已连接、可用音源与默认音源、已登录 cookie 的音源（只报告来源，不打印 cookie 值）。
只有 `fail` 会让命令返回非零；`warn` 表示功能可用但需要用户处理，例如 App 未启动、
曲库为空或尚未登录。MCP 侧对应 `doctor` tool。

### library dedupe

同一首歌从不同音源下载多次后，曲库会出现重复文件。`library dedupe` 按**归一化歌手 +
歌名**分组（忽略大小写与多余空白），默认只做 dry run：

```bash
soundisle-cli library dedupe                 # 只列出重复组，不移动文件
soundisle-cli library dedupe --apply         # 把多余副本改名为 *.dup
soundisle-cli library dedupe --json          # 机器可读结果
```

保留顺序是：无损优先 → 文件更大优先（码率代理）→ 路径字典序，保证多次运行结果稳定。
`--apply` 采用原地重命名而不是删除，`*.dup` 会被扫描器忽略，需要时可以手动改回。
文件被占用或权限不足时会记录在 `skipped` 中，不会静默丢文件。

对应 HTTP 接口（`/api/v1` 前缀行为相同）：

```text
GET  /api/library/duplicates     列出重复组与建议保留项
POST /api/library/dedupe         默认 dry run；{"apply":true} 执行隔离
```

### library trash

需要移除本地歌曲时，不要把 `POST /api/library/delete` 的硬删除直接交给 agent。
`library trash` 采用可恢复隔离：默认只预览，`--apply` 后才把文件原地改名为
`*.trash`，扫描器会忽略它，用户也可以手动改回。

```bash
soundisle-cli library trash "/music/周杰伦 - 七里香.mp3"            # dry run
soundisle-cli library trash "local:/music/周杰伦 - 七里香.mp3" --apply
soundisle-cli library trash path1 path2 --json                     # 批量，机器可读
```

安全边界：只接受音乐根目录内、扩展名受支持的文件；目录外的路径、`soundisle.db` 等
非音频文件、不存在的文件都会进入 `skipped`。目标名已存在时自动改用 `*.trash2`，
不会覆盖旧隔离文件。

对应 HTTP 接口：

```text
POST /api/library/trash    {paths, apply}  默认 dry run；apply=true 改名隔离
```

### library meta / complete

`library` 还可以修正单个本地文件的显示元数据，或从在线匹配补全缺失的封面与歌词。
两者都不改写音频本身：元数据保存在数据目录的 `soundisle.db` 中，封面/歌词写成同名 sidecar。

```bash
soundisle-cli library meta "/music/周杰伦 - 七里香.mp3" --artist 周杰伦 --album 七里香
soundisle-cli library meta "local:/music/song.mp3" --name "七里香"
soundisle-cli library complete "/music/song.mp3"                 # 用本地歌手+歌名搜索
soundisle-cli library complete "/music/song.mp3" --query "周杰伦 七里香"
soundisle-cli library complete "/music/song.mp3" --song-json '<search 返回的对象>'
```

`meta` 会先读取当前条目，只覆盖显式传入的字段；未传的标题/歌手/专辑保持不变。
`complete` 默认按本地标签搜索，`--quality studio` 会避开 Live/翻唱；也可以用
`--song-json` 指定精确的在线来源。文件不在音乐目录内、路径不存在或找不到可用
封面/歌词时会明确失败。

对应 HTTP 接口：

```text
PATCH /api/library/meta      {path, name, artist, album}
POST  /api/library/assets    {path, song}
```

## 无头模式（headless）

没有桌面会话的机器（NAS、迷你主机、只跑 agent 的服务器）可以让 core 自己解码出声，
不需要打开 Flutter App：

```bash
soundisle-core --headless
```

- core 照常写入发现文件，CLI、MCP 与 HTTP 客户端无需任何改动；队列、循环、随机、
  `lastCommandId` 与桌面 App 是同一套语义，`player_*` / `queue_*` 等工具照常使用。
- mp3/flac/wav/ogg 由纯 Go 解码；m4a/aac/wma/ape/opus 等容器交给系统 `ffmpeg`
  转成 PCM 再播放。未安装 ffmpeg 时该曲目会在 player 状态的 `error` 字段报告原因，
  搜索、下载等其余功能不受影响。
- 没有声卡时 core 仍会启动：搜索、下载、歌单、本地库照常可用，播放命令会返回错误原因。
- 无头模式由 core 独占播放，桌面 App 上报播放状态会收到 `409`；要切回 UI，先停掉
  `--headless` 的 core，再打开 App 或用普通方式启动 core。
- 退出用 `Ctrl+C`（SIGINT/SIGTERM），core 会清理发现文件。
- 用 `soundisle-cli status` 或 `soundisle-cli player --json` 确认播放器在线，并读取
  `error` 字段排查解码或声卡问题。
- Linux 的 ALSA 输出后端通过 cgo 编译，构建时需要 `libasound2-dev`；Windows 使用
  系统默认输出设备。

## MCP server

```bash
soundisle-cli mcp
```

MCP 使用 stdio 传输：每行一个 JSON-RPC 消息，日志全部走 stderr，不会污染协议输出。
客户端配置示例（路径按实际解压位置调整；Windows 用
`C:\\path\\to\\soundisle-cli.exe`，参数仍为 `["mcp"]`）：

```json
{
  "mcpServers": {
    "soundisle": {
      "command": "/path/to/bundle/soundisle-cli",
      "args": ["mcp"]
    }
  }
}
```

MCP server 启动时同样会发现或启动 core；MCP 进程退出时，如果 core 是它启动的，
会一并关闭。

### Tools

| Tool | 说明 |
| --- | --- |
| `search` | 跨音源搜索，支持 `quality=studio` |
| `download` | 按关键词或显式 song 对象下载；`wait` 可同步等待；支持 `minBitrate` / `preferLossless` |
| `downloads` | 任务列表，包含 `fallback`、`actualSource`、`actualBitrate`、`lossless` 与 `preview` |
| `download_manage` | 管理任务：`cancel`/`retry`/`repair`/`repair_all`，不删除已完成音频 |
| `wait_downloads` | 等待指定任务（或全部进行中任务）结束，返回最终状态与 `timedOut` |
| `events` | 读取或长轮询事件流；`since` 续传，`types` 过滤，`waitSeconds` 最多 25 秒 |
| `settings` | 读取或合并更新下载目录、命名模板、资源缓存与导出、默认音源、音质、主题与响度 |
| `discover` | 首页发现：`recommend`/`toplists`/`categories`/`category`/`hot`/`user` |
| `library` | 本地曲库列表；`scan=true` 重新扫描；`limit` 默认 50，全量用 `limit=0` |
| `library_cleanup` | 查找重复或隔离指定文件：`action=dedupe` 隔离为 `*.dup`，`action=trash` 把 `paths` 隔离为 `*.trash`；两者默认 dry run，`apply=true` 才执行 |
| `library_edit` | 编辑单个本地曲目：`meta` 覆盖标题/歌手/专辑，`complete` 从在线匹配补封面与歌词 |
| `history` | 最近播放（`recent`）与播放次数统计（`stats`） |
| `export_m3u` | 把歌单（`collection` 传 id 或唯一名字）、当前队列（`queue`）或直接给的歌曲 JSON（`songs` / `songsFile`）写成 `.m3u8`，落到核心数据目录 `exports/` 下，返回绝对 `path`；四者只能选一个 |
| `import_m3u` | 读一个 `.m3u`/`.m3u8`（`path` 指向核心所在机器上的文件），按路径对照本地曲库匹配，返回匹配到的歌曲与找不到的条目；在线链接单独计数并跳过。默认只报告，传 `create` 才新建歌单并放入匹配到的歌 |
| `import_list` | 导入粘贴的文本列表到新歌单：每行一条「歌手 - 歌名」或纯歌名，逐行在线搜索取第一个结果，`text` 传列表内容；默认只返回逐行匹配报告，传 `create` 才新建歌单。CLI 对应 `import list <文件>` |
| `playlists` | 本地歌单：`list`/`show`/`create`/`rename`/`delete`/`add`/`remove_song` |
| `status` | core 版本、base URL、数据目录、pid |
| `doctor` | 自检 health、discovery、目录写入、App 连接、音源与登录 cookie；warning 不终止检查 |
| `sources` | 可用音源与默认搜索集合 |
| `resolve` | 把歌曲解析成临时可播放 URL，并报告是否发生回退 |
| `player_status` | 当前歌曲、播放状态、进度、音量与队列位置 |
| `player_control` | 控制播放：`play`/`pause`/`toggle`/`next`/`previous`/`stop`/`seek`/`volume` |
| `queue_status` | 队列歌曲、当前索引、循环与随机状态 |
| `queue_control` | 编辑队列：`replace`/`append`/`insert`/`set`/`remove`（`index` 或 `indices`）/`jump`/`next`/`previous`/`shuffle`/`clear`；返回 `{command, applied, queue}`，无需再调 `queue_status` |

`download` 的典型 agent 流程：

1. `search` 拿到 `results`（`extra.preview=true` 的结果不要下载）；
2. 把选中的 song 对象传给 `download`（或直接传 `query`）；
3. 需要无损或最低码率时传 `minBitrate` / `preferLossless`；
4. 用 `wait_downloads` 等待结束，或先用 `events` 的 `cursor` 长轮询 `download.done` /
   `download.failed`；
5. 检查 `status`、`fallback` 与 `actualBitrate`；
6. `library` 确认文件已经入库。

### Skill（agent 操作指南）

MCP 的 `initialize` 结果里带一段简短 `instructions`；完整指南则作为 skill 内置在 CLI 中，
覆盖“用户意图 → 工具”选择、song 对象原样传递、下载校验、播放/队列前提、破坏性操作确认与
常见错误处理。内容随二进制嵌入，不需要联网：

```bash
soundisle-cli skill                           # 打印完整 markdown
soundisle-cli skill path                      # 查看默认安装位置
soundisle-cli skill install --agent opencode  # ~/.config/opencode/skills/soundisle/SKILL.md
soundisle-cli skill install --agent claude    # ~/.claude/skills/soundisle/SKILL.md
soundisle-cli skill install --dir ~/skills    # 任意 skills 根目录，文件落在 <dir>/soundisle/
soundisle-cli skill install ... --force       # 覆盖已有版本
```

安装后新开 agent 会话即可自动发现。桌面发布包（Linux 与 Windows）同时附带
`data/skills/soundisle/SKILL.md`，可以直接复制到所用 agent 的 skills 目录。

只配置了 MCP 的客户端也能拿到同一份指南：`initialize` 声明 `resources` 能力，
`resources/list` 返回 `soundisle://skill`，`resources/read` 返回完整 Markdown。
这样即使 PATH 中没有 `soundisle-cli`，agent 仍能按指南选择工具。

## 环境变量

| 变量 | 作用 |
| --- | --- |
| `SOUNDISLE_CORE_BIN` | `soundisle-core` 路径 |
| `SOUNDISLE_CORE_URL` | 等价于 `--core` |
| `SOUNDISLE_TOKEN` | 等价于 `--token` |
| `SOUNDISLE_TOKEN_FILE` | 等价于 `--token-file`，从 0600 文件读取 token |
| `SOUNDISLE_DATA_DIR` | CLI 托管 core 的数据目录 |
| `SOUNDISLE_STATE_DIR` | 发现文件目录 |
| `SOUNDISLE_MUSIC_DIR` | 公共音乐目录，测试时用于隔离 |

## 安全说明

- core 只监听 `127.0.0.1`，token 仍会校验所有非白名单接口。
- App 与 CLI 启动 core 时通过 `--token-file` 传入 token，`ps` 里看不到 token；
  `--token` 与 `SOUNDISLE_TOKEN` 仍保留兼容。
- 发现文件只给当前用户读写；token 文件用 0600，启动完成后立即删除。
- 不要把 `core.json` 或 token 文件提交到仓库或发到公开渠道。
- `soundisle-cli stop` 只会停止 `managedBy=cli` 的 core；桌面 App 启动的 core 需要从
  App 退出。
