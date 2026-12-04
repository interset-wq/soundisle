# 命令行、MCP 与 agent 接入

声屿的核心能力现在有三层入口：

1. **HTTP/JSON**：`soundisle-core` 的回环接口，桌面 App 与 CLI 共用；
2. **CLI**：`soundisle-cli`，覆盖搜索、下载、任务、本地库、状态与播放控制；
3. **MCP**：`soundisle mcp`，把同样的能力暴露成 agent 可直接调用的 tool。

三层都通过同一个发现文件定位 core，不需要再执行 `ss -tlnp` 或从 `ps` 里
抠 token。

## 发现文件

core 启动后写入：

```text
$XDG_STATE_HOME/soundisle/core.json
# 默认：~/.local/state/soundisle/core.json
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

- 文件权限为 `0600`，目录为 `0700`，因为里面包含 API token。
- core 正常退出时会删除文件；写入/删除都带 pid 校验，旧进程不会误删新实例。
- `managedBy` 为 `app`、`cli` 或 `core`，用于区分桌面 App、CLI 托管和手动启动的 core。

可用 `SOUNDISLE_STATE_DIR` 覆盖目录，便于测试或隔离多个实例。

## 安装位置

`./scripts/build_linux.sh` 会把两个可执行文件一起放进 Flutter bundle：

```text
bundle/soundisle          # 桌面 App
bundle/soundisle-core     # 音乐核心
bundle/soundisle-cli      # 命令行
```

开发时先执行 `./scripts/build_backend.sh`，产物在 `backend/bin/`。

## 基本用法

```bash
soundisle search "周杰伦 七里香" --source qq,kugou --limit 5
soundisle download "周杰伦 七里香" --wait
soundisle download "七里香" "稻香" --source kugou --wait
soundisle downloads --status done
soundisle downloads --json
soundisle status
soundisle library --scan
soundisle playlists
soundisle playlists create "通勤"
soundisle playlists add pl_xxx "周杰伦 七里香"
soundisle playlists show pl_xxx
soundisle sources
soundisle resolve "周杰伦 七里香"
soundisle player
soundisle player play
soundisle player next
soundisle player volume 60
soundisle stop
```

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
soundisle search --source qq "七里香"
soundisle search "七里香" --source qq
```

### search

```text
--source qq,kugou      指定音源，默认使用 App 设置
--type song|playlist|album
--limit N              返回数量
--quality studio       过滤 Live / Remix / Demo / 铃声 / 翻唱等版本
```

跨音源结果按“歌手匹配度 → 版本类型 → 时长 → 码率”稳定排序。相同输入多次执行，
顺序不会随音源返回顺序漂移。

### download

```text
--source qq,kugou      搜索音源
--limit N              每个关键词取前 N 个候选
--quality studio       默认值；传 any 允许非录音室版本
--wait                 同步等待完成
--timeout 600          --wait 的超时秒数
--song-json '<json>'   直接提交一首 search 返回的歌曲对象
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
  "actualArtist": "周杰伦"
}
```

`download` 不带 `--wait` 时，如果 CLI 自己启动了 core，会把它留在后台继续下载；
下次任意命令会通过发现文件复用它。用 `soundisle stop` 关闭。CLI 托管的 core 日志写在
数据目录的 `core.log`，不会占用调用方的 stdout/stderr。

### playlists

本地歌单直接复用 App 的「收藏 / 歌单」数据，下载完成后可以让 agent 把歌曲归档，
也可以先建歌单再逐步添加。`favorites` 是内置的「我喜欢的音乐」。

```text
soundisle playlists                      列出歌单（完整 id、名称、歌曲数）
soundisle playlists show <id>            查看歌曲
soundisle playlists create <name>        新建
soundisle playlists rename <id> <name>   重命名
soundisle playlists delete <id>          删除
soundisle playlists add <id> <query...>  搜索并加入最匹配的录音室版本
soundisle playlists add <id> --song-json '<json>'
soundisle playlists remove <id> <song-id> [--source qq]
```

`add` 支持 `--source`、`--limit` 与 `--quality`，行为与 `download` 的选曲一致。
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
音频焦点和通知都保持不变。

```bash
soundisle player                 # 当前歌曲、播放状态、进度、音量、队列位置
soundisle player play
soundisle player pause
soundisle player toggle
soundisle player next
soundisle player previous
soundisle player stop
soundisle player seek 1:30       # 也接受纯秒数：90
soundisle player volume 60       # 0-100
soundisle play                   # player 子命令的快捷写法
```

- `play/pause/toggle/next/previous/seek/volume` 也可以直接作为顶层命令。
- `player --json` 输出与 HTTP 接口一致的结构，便于脚本判断。
- 这些命令要求桌面 App 正在运行并通过心跳上报状态；否则会返回
  `desktop app is not connected`，不会静默成功。
- Linux 端同时注册 MPRIS，桌面媒体键与 `playerctl` 直接驱动同一个播放器，
  不需要经过 CLI。
- `play` / `next` 等需要已有歌曲：播放器为空时返回
  `nothing is loaded in the desktop player`；`volume` 与 `stop` 仍可用。
- 命令只在 App 轮询窗口内有效，App 重启后不会重放旧的 toggle/next。
- `soundisle player stop` 停止播放；`soundisle stop` 仍然只用于关闭 CLI 托管的 core。

对应 HTTP 接口：

```text
GET    /api/player                 读取状态
PUT    /api/player                 App 上报状态（含 clientId）
DELETE /api/player                  App 退出时断开
GET    /api/player/commands        App 长轮询命令（since / timeout）
POST   /api/player/commands        入队 play/pause/toggle/next/previous/stop/seek/volume
```

## MCP server

```bash
soundisle mcp
```

MCP 使用 stdio 传输：每行一个 JSON-RPC 消息，日志全部走 stderr，不会污染协议输出。
客户端配置示例（路径按实际解压位置调整）：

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
| `download` | 按关键词或显式 song 对象下载；`wait` 可同步等待 |
| `downloads` | 任务列表，包含 `fallback` 与 `actualSource` |
| `library` | 本地曲库列表；`scan=true` 重新扫描 |
| `playlists` | 本地歌单：`list`/`show`/`create`/`rename`/`delete`/`add`/`remove_song` |
| `status` | core 版本、base URL、数据目录、pid |
| `sources` | 可用音源与默认搜索集合 |
| `resolve` | 把歌曲解析成临时可播放 URL，并报告是否发生回退 |
| `player_status` | 当前歌曲、播放状态、进度、音量与队列位置 |
| `player_control` | 控制播放：`play`/`pause`/`toggle`/`next`/`previous`/`stop`/`seek`/`volume` |

`download` 的典型 agent 流程：

1. `search` 拿到 `results`；
2. 把选中的 song 对象传给 `download`（或直接传 `query`）；
3. `downloads` 检查 `status` 与 `fallback`；
4. `library` 确认文件已经入库。

## 环境变量

| 变量 | 作用 |
| --- | --- |
| `SOUNDISLE_CORE_BIN` | `soundisle-core` 路径 |
| `SOUNDISLE_CORE_URL` | 等价于 `--core` |
| `SOUNDISLE_TOKEN` | 等价于 `--token` |
| `SOUNDISLE_DATA_DIR` | CLI 托管 core 的数据目录 |
| `SOUNDISLE_STATE_DIR` | 发现文件目录 |
| `SOUNDISLE_MUSIC_DIR` | 公共音乐目录，测试时用于隔离 |

## 安全说明

- core 只监听 `127.0.0.1`，token 仍会校验所有非白名单接口。
- 发现文件只给当前用户读写；不要把 `core.json` 提交到仓库或发到公开渠道。
- `soundisle stop` 只会停止 `managedBy=cli` 的 core；桌面 App 启动的 core 需要从
  App 退出。
