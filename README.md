# 声屿 Soundisle

[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)

声屿是一个跨平台音乐播放器，界面接近手机自带音乐 App，核心播放与曲库能力由内嵌的 Go
服务提供，不依赖任何云端部署。

- Flutter 负责全部 UI；
- Go 核心（[music-lib](https://github.com/guohuiyuan/music-lib)）监听 `127.0.0.1` 的 HTTP/JSON 接口；
- Android / iOS 通过 gomobile 生成的原生库在进程内启动核心；
- 桌面端启动随包分发的 `soundisle-core` sidecar。

平台推进顺序是 Android → Linux → Windows：

| 平台      | 状态                                                                               |
| --------- | ---------------------------------------------------------------------------------- |
| Android   | `1.0.14` 已发布；默认只构建 `arm64-v8a`                                             |
| Windows   | `1.0.14` 已发布；x64 便携 zip                                                       |
| Linux     | 可构建运行（三栏布局、CLI/MCP、MPRIS），暂停发布                                    |
| iOS/macOS | 未开始；工程保留 gomobile 入口，暂无构建与验收文档                                  |

## 功能

- 搜索（歌曲 / 歌手 / 专辑 / 歌单）、粘贴链接直接解析、多音源切换与跨音源换源；
- 播放页、逐行/逐字歌词、播放队列、后台播放与通知栏控制、循环与随机模式；
- 排行榜、歌单与专辑详情、收藏、自建歌单、下载管理；
- 下载严格校验歌手/版本/时长，按文件头嗅探真实格式（Ogg / FLAC / WAV / MP4 等）；
  B 站视频必须由用户填写真实歌名与歌手后才允许下载；
- 歌词与封面默认存入应用私有缓存，音乐目录保持只有音频；可在设置里开启
  「同时导出到音乐目录」，其他播放器仍能找到 `.lrc` / `.cover.*`；
- 本地音乐：扫描公共 `Music` 目录、按歌曲/歌手/专辑/文件夹分组、关键词搜索、排序、
  多选批量操作、编辑标签、从在线匹配补全缺失封面与歌词；
- 响度归一化：`off` / `track` / `album` 三档，目标 -18~-12 LUFS，只衰减不提升；
  本地 mp3 / FLAC / Ogg / WAV 实时补偿，在线流与 m4a/AAC 保持原音量；
- 深色/浅色主题；移动端底部导航，桌面端 NavigationRail；
- 桌面三栏：左侧导航、中间内容、右侧可收起播放队列，底部整条播放控制栏；
- 宽屏播放页：大封面与控制居左、常驻歌词栏居右，歌词可点击跳转并 ±0.5 秒微调时间轴；
- 真正的全屏（F11）、全局快捷键、悬停与右键菜单、窗口状态记忆（Windows）；
- agent 接入：`soundisle-cli`、MCP server 与内置 skill，可直接操作搜索、下载、播放与歌单。

## 仓库结构

```
app/                 Flutter 应用（包名 app.soundisle.music）
backend/             Go 音乐核心（HTTP/JSON + gomobile 入口）
  internal/api/      REST 路由、鉴权、持久化、下载、本地库、响度测量
  mobile/            gomobile 导出的 Start / Stop / Version
scripts/             构建、签名与发布脚本
docs/                路线图、变更记录、平台验收与排障手册
```

## 构建

### Android APK

前置条件：Flutter 3.50+、Go 1.26+、Android SDK（含 NDK）、JDK 17+。

```bash
# 1. gomobile（只需一次）
go install golang.org/x/mobile/cmd/gomobile@latest
go install golang.org/x/mobile/cmd/gobind@latest
gomobile init

# 2. 生成内嵌核心并打包 APK
export ANDROID_HOME="$HOME/Android/Sdk"
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
./scripts/build_android.sh release

# 产物：app/build/app/outputs/flutter-apk/app-release.apk
```

`scripts/build_android.sh` 等价于：

```bash
./scripts/build_mobile_core.sh android   # -> app/android/app/libs/musiccore.aar
cd app && flutter build apk --release
```

也可以先 `flutter build apk --debug`；未生成 AAR 时工程仍可编译，但运行时会提示
「音乐核心未集成」。

> **改了 `backend/` 后必须先重新执行 `./scripts/build_mobile_core.sh android`。**
> `flutter build apk` 只打包 `app/android/app/libs/musiccore.aar` 里已有的 Go 核心。

安装到已连接的设备：

```bash
adb install -r app/build/app/outputs/flutter-apk/app-release.apk
```

从 1.0.2 起使用统一的 release keystore 签名，后续版本可覆盖升级；配置见
[`docs/signing.md`](docs/signing.md)。

### Windows

```powershell
# 一条命令：编译 sidecar、Flutter release 并打包 zip
.\scripts\build_windows.ps1

# 开发调试：先运行脚本生成 core，再启动应用
cd app; flutter run -d windows
```

产物：

```text
dist/soundisle-<version>-windows-x64.zip
app/build/windows/x64/runner/Release/    # 可直接运行
```

zip 内已包含 `soundisle-core.exe`、`soundisle-cli.exe`、libmpv 与 agent skill，解压后
直接运行 `soundisle.exe`，无需额外安装运行库。App 会依次在可执行文件目录、
`backend/bin` 查找 core，也可以设置 `SOUNDISLE_BACKEND` 指向它。

详细冒烟清单与排障见 [`docs/windows-verification.md`](docs/windows-verification.md)。

### Linux（暂停）

```bash
./scripts/build_backend.sh
cd app && flutter run -d linux

# 发布包：Go sidecar + Flutter release + tar.gz
./scripts/build_linux.sh
```

Linux 构建需要 `libgtk-3-dev`、`libayatana-appindicator3-dev` 等桌面开发库，播放还需要 libmpv
（`sudo apt install libmpv2`；开发编译可装 `libmpv-dev`）。无头播放的 ALSA 后端需要
cgo，编译时另装 `libasound2-dev`。当前只保持可编译，不作为 Release 资产发布。

## 桌面操作

窗口宽度 ≥ 920 时使用三栏布局：左侧常驻导航栏，中间内容区在嵌套路由中打开详情页，
右侧是可收起的播放队列（总时长、队列内搜索、拖动排序、移除、保存为歌单），底部是
横跨整个窗口的播放控制栏。收起队列后内容区自动占满，开关状态会记住。

| 按键            | 操作                                       |
| --------------- | ------------------------------------------ |
| `空格`          | 播放 / 暂停                                |
| `Ctrl + ← / →`  | 上一首 / 下一首                            |
| `Ctrl + F`、`/` | 搜索                                       |
| `Ctrl + P`      | 展开 / 收起播放队列                        |
| `Ctrl + 1…4`    | 切换 首页 / 搜索 / 音乐库 / 设置           |
| `Alt + ←`       | 返回上一页                                 |
| `F11`           | 进入 / 退出全屏（隐藏标题栏与任务栏）      |
| `?`、`F1`       | 打开快捷键列表                             |
| `Esc`           | 结束输入 / 关闭弹窗 / 退出全屏             |
| 媒体键          | 播放暂停 / 上一首 / 下一首 / 停止          |

桌面端把系统公共音乐目录当作本地库：新下载默认保存到 `~/Music/声屿`，启动和
「重新扫描」会遍历 `~/Music`（含 `声屿`）以及旧版私有下载目录。音乐库「本地」工具栏、
下载中心、设置中的下载目录都可以在文件管理器里打开；右键本地歌曲可直接定位文件。
从文件管理器切回窗口时会自动刷新本地库（30 秒节流）。

Windows 端额外提供单实例（重复双击只恢复已有窗口）与窗口状态记忆：大小、位置、
最大化写入 `HKCU\Software\Soundisle\Window`，显示器布局变化导致位置失效时回到
1280×720。系统媒体控件（SMTC）尚未接入，窗口内媒体键与快捷键正常。

Linux 端会注册 MPRIS（`org.mpris.MediaPlayer2.soundisle`），GNOME/KDE 媒体控件、
锁屏媒体键与 `playerctl` 可读取当前歌曲、封面与进度，并控制播放、切歌、进度、音量、
循环与随机。

## 无头模式（无显示器）

没有桌面会话的机器（NAS、迷你主机、只跑 agent 的服务器）可以让 core 自己出声：

```bash
soundisle-core --headless
```

- 队列、循环、随机、`lastCommandId` 与桌面 App 是同一套语义，`soundisle player` /
  `queue` / MCP 的 `player_*`、`queue_*`、HTTP 接口都不需要改动。
- 纯 Go 解码 mp3/flac/wav/ogg；m4a/aac/wma 等容器交给系统 `ffmpeg` 转成 PCM 再播放，
  未安装 ffmpeg 时该曲目会在 player 状态里报错，其余功能不受影响。
- 没有声卡时 core 仍会启动：搜索、下载、CLI/MCP 可用，播放命令返回错误原因。
- 无头模式由 core 独占播放：桌面 App 上报播放状态会收到 409，切回 UI 请重启不带
  `--headless` 的 core。
- 播放错误通过 `soundisle player` 的 `error` 字段与 `GET /api/v1/player` 暴露。

## 命令行与 Agent 接入

桌面包同时附带 `soundisle-cli`。它会自动发现正在运行的 core；没有时用
`soundisle-core` 启动一个，并复用发现文件里的端口与 token：

> Windows 发布包内 CLI 的可执行文件名是 `soundisle-cli.exe`，而 `soundisle.exe`
> 是桌面 App 本身。下文为简洁统一写作 `soundisle`，照抄时请替换成实际文件名。

```bash
soundisle search "周杰伦 七里香" --source qq,kugou --limit 5
soundisle download "周杰伦 七里香" --wait
soundisle downloads --status done --json
soundisle downloads retry <id>          # 重新入队失败任务
soundisle library --scan
soundisle status
soundisle doctor                        # 逐项检查 core、目录、App 连接、音源与 cookie
soundisle settings                      # 查看下载目录、音源、主题、响度等
soundisle settings --theme dark --sources netease,qq
soundisle settings --loudness-mode track --loudness-target -14
soundisle settings --export-assets      # 同时把 .lrc/.cover 写到音乐目录
soundisle discover toplists --source qq,kugou
soundisle discover hot --source netease
soundisle player                        # 当前歌曲、进度、音量
soundisle player play
soundisle queue                         # 当前队列、循环与随机状态
soundisle play "周杰伦 七里香"          # 替换队列并开始播放
soundisle queue add "稻香"
soundisle events --type download.done,download.failed
soundisle library dedupe --apply        # 多余副本改名为 *.dup
soundisle library meta "/music/song.mp3" --artist 周杰伦 --album 七里香
soundisle library complete "/music/song.mp3"   # 从在线匹配补封面与歌词
```

播放控制经 core 中转给已打开的桌面 App，音频仍由 App 的播放器输出；App 未运行时会
明确报错，不会假装成功；用 `--headless` 启动 core 时则由 core 自己出声（见上一节）。
`player` 支持 `play`、`pause`、`toggle`、`next`、`previous`、
`stop`、`seek` 与 `volume`；`queue` 支持 `replace`、`add`、`insert`、`remove`、`jump`、
`next`、`prev`、`shuffle` 与 `clear`，即使当前没有歌曲也能用。

下载与播放状态可通过 `soundisle events` 或 `GET /api/v1/events`（SSE）订阅，
`GET /api/v1/events/recent` 提供 JSON 长轮询；MCP 对应 `events` 与 `wait_downloads`。
`settings.changed` 与 `collection.changed` 事件会让 App 立即跟随 CLI/MCP 的修改。

`soundisle mcp` 在 stdin/stdout 上启动 MCP server，暴露 `search`、`download`、
`downloads`、`download_manage`、`wait_downloads`、`events`、`settings`、`discover`、
`library`、`library_cleanup`、`library_edit`、`playlists`、`history`、`status`、`sources`、`resolve`、
`player_status`、`player_control`、`queue_status`、`queue_control` 等 tool，可直接接入
Claude Desktop、Codex 或其他 MCP 客户端。桌面端侧栏底部的「Agent」入口提供可复制的
MCP 配置。

`soundisle skill` 内置一份 agent 操作指南，可用 `install --agent opencode|claude`
安装到对应 skills 目录；桌面包附加 `data/skills/soundisle/SKILL.md`。

完整说明见 [`docs/agent-cli.md`](docs/agent-cli.md)。

## HTTP 接口

核心只监听回环地址，除公开路径外都需要 token：

- 白名单：`/api/health`、`/api/version`、`/api/openapi.json`、`/api/stream/*`、`/api/library/stream`
- 其余接口：`X-Music-Token` 请求头或 `?token=` 参数
- 外部客户端使用稳定的 `/api/v1` 前缀；它和 `/api` 行为一致，例如
  `GET /api/v1/search`、`GET /api/v1/version`、`GET /api/v1/openapi.json`
- `GET /api/loudness?path=<本地文件>&mode=track|album` 返回响度测量与增益

core 启动后会写入发现文件（Linux `~/.local/state/soundisle/core.json`，
Windows `%APPDATA%\soundisle\core.json`），包含 `baseUrl`、`token`、`pid`、`dataDir`、
`version` 与 `managedBy`，退出时自动删除。这是 CLI、MCP 和外部 agent 的官方发现入口。

搜索接口 `GET /api/search` 额外支持 `quality=studio`，返回跨音源排序后的 `results`
数组；`groups` 仍按音源分组以兼容旧客户端。每条结果带 `extra.preview = "true"|"false"`，
试听源会被明确标记并在严格下载模式中拒绝。

数据（设置、收藏、歌单、Cookie、下载记录、播放历史、评分、本地元数据与响度缓存）
保存在应用数据目录下的 SQLite 数据库 `soundisle.db`（桌面端用纯 Go 驱动
`modernc.org/sqlite`，Android 用 cgo 驱动 `mattn/go-sqlite3` 避开 Android seccomp
对旧式 stat 系统调用的拦截）；旧版 JSON 文件在首次启动时自动导入并把原文件
改名为 `*.json.bak`。Windows 数据目录为 `%APPDATA%\app.soundisle\Soundisle\soundisle`，默认下载
目录为 `%USERPROFILE%\Music\声屿`。

## 已知限制

- 媒体源可用性取决于上游 `music-lib` 与各平台 Cookie 状态；
- 下载在服务器支持 `Range` 时可断点续传，不支持时自动从头开始；
- 歌词/封面取决于音源是否提供；默认只进应用缓存，需要其他播放器可见时手动开启导出；
- Android 默认只构建 `arm64-v8a`；模拟器等需要其他架构时手动传参构建；
- 响度归一化暂不支持 m4a/AAC（缺纯 Go 解码器），这类文件与在线流保持原音量；
- 卸载会清空 App 内歌单/收藏/下载记录；已导出到 `Music/声屿` 的歌曲可在
  「音乐库 → 本地」一键导入；
- Windows 只提供 x64 便携 zip，暂无 MSIX/安装器，系统媒体控件（SMTC）未接入；
- Linux 目前暂停推进与发布；
- macOS/iOS 尚未开始。

平台验收与排障：

- Windows：[`docs/windows-verification.md`](docs/windows-verification.md)
- Android：[`docs/android-verification.md`](docs/android-verification.md)，
  完整用例与排障见 [`docs/testing-guide.md`](docs/testing-guide.md)
- Android 问题取证：`scripts/collect_android_diagnostics.sh`
- 版本计划与历史：[`docs/roadmap.md`](docs/roadmap.md)、[`docs/changelog.md`](docs/changelog.md)

## 许可证

本项目以 **GNU AGPL-3.0** 发布，详见 [LICENSE](LICENSE)。内嵌的
[music-lib](https://github.com/guohuiyuan/music-lib) 同样采用 AGPL-3.0，
因此整体分发（包括通过网络提供服务）需遵守 AGPL 的开源义务。
第三方组件与免责声明见 [NOTICE](NOTICE)。
