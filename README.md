# 声屿 Soundisle

[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)

声屿目标是跨平台音乐播放器（Android / iOS / Windows / macOS / Linux）。Android 与 Linux
已完成日常可用验收，Windows 正在适配；界面接近手机自带音乐 App，核心播放与曲库能力由内嵌的
Go 服务提供，不依赖任何云端部署。

- Flutter 负责全部 UI
- Go 核心（[music-lib](https://github.com/guohuiyuan/music-lib)）监听 `127.0.0.1` 的 HTTP/JSON 接口
- Android / iOS 通过 gomobile 生成的原生库在进程内启动核心
- 桌面端启动随包分发的 `soundisle-core` sidecar

## 功能

- 搜索（歌曲 / 歌手 / 专辑 / 歌单）、粘贴链接直接解析
- 播放页、逐行歌词、播放队列、后台播放与通知栏控制
- 排行榜、歌单与专辑详情、收藏、自建歌单、下载管理
- 下载自动保存歌词与封面；本地播放可离线显示，并随导出/导入同步
- 本地音乐支持关键词搜索、按歌手/专辑/文件夹分组，旧下载可一键补全缺失资源；重复下载会自动跳过已存在的歌曲
- 本地标签与歌词自动识别 GBK 等老编码，修复中文标题/歌手乱码；启动音量默认 60%，避免插耳机时爆音伤听力
- 多音源切换、Cookie 配置、扫码登录
- 深色主题、移动端底部导航、桌面端 NavigationRail
- 桌面宽屏三栏：左侧导航、中间内容、右侧可收起播放队列，底部整条播放控制栏（进度、封面、播放模式、音量、队列开关）
- 宽屏播放页：大封面与播放控制居左、常驻歌词栏居右；歌词可点击跳转，并按 ±0.5 秒微调时间轴（持久化）

## 仓库结构

```
app/                 Flutter 应用（包名 app.soundisle.music）
backend/             Go 音乐核心（HTTP/JSON + gomobile 入口）
  internal/api/      REST 路由、鉴权、持久化
  mobile/            gomobile 导出的 Start / Stop / Version
scripts/             构建脚本
docs/                iOS 构建与验收记录
```

## 构建 Android APK

前置条件：Flutter 3.47+、Go 1.26+、Android SDK（含 NDK）、JDK 17+。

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

也可以先执行 `flutter build apk --debug` 得到调试包；未生成 AAR 时工程仍可编译，
但运行时会提示「音乐核心未集成」。

> **改了 `backend/` 后必须先重新执行 `./scripts/build_mobile_core.sh android`。**
> `flutter build apk` 只打包 `app/android/app/libs/musiccore.aar` 里已有的 Go 核心；
> 直接打包会把旧后端的 bug 一起带进 APK（1.0.9 的重复下载问题就是这样漏掉的）。

安装到已连接的设备：

```bash
adb install -r app/build/app/outputs/flutter-apk/app-release.apk
```

> 从 1.0.2 起使用统一的 release keystore 签名，后续版本可覆盖升级。
> 本地与 CI 配置方法见 [`docs/signing.md`](docs/signing.md)。

## 构建桌面端

```bash
# Linux：开发调试先编译 sidecar，再直接运行
./scripts/build_backend.sh
cd app && flutter run -d linux

# Linux 发布包：Go sidecar + Flutter release + 打包 tar.gz
./scripts/build_linux.sh
```

```powershell
# Windows：一条命令编译 sidecar、Flutter release 并打包 zip
.\scripts\build_windows.ps1

# 开发调试也可以先运行 scripts/build_windows.ps1 生成 core，再：
cd app; flutter run -d windows
```

`build_linux.sh` 会把 `soundisle-core` 放进 Flutter bundle，并生成
`dist/soundisle-<version>-linux-x64.tar.gz`，解压后直接运行 `bundle/soundisle`。
`build_windows.ps1` 生成 `dist/soundisle-<version>-windows-x64.zip`，解压后直接运行
`soundisle.exe`；libmpv、CLI 与 agent skill 都已随包分发，无需额外安装。

开发时 App 会自动在可执行文件目录 / `backend/bin` 查找 core，也可以设置
`SOUNDISLE_BACKEND` 指向它。Linux 构建需要 `libgtk-3-dev` 等桌面开发库，
播放还需要 libmpv（`sudo apt install libmpv2`；开发编译可装 `libmpv-dev`）。
Windows 构建需要 Flutter、Go 与 Visual Studio 2022 的 C++ 桌面工具链。

### 桌面操作

窗口宽度 ≥ 920 时使用桌面三栏布局：左侧常驻导航栏，中间内容区在嵌套路由中打开详情页，
右侧是可收起的播放队列（显示总时长、支持队列内搜索/拖动排序/移除/保存为歌单），底部是
横跨整个窗口的播放控制栏（进度条与两端时间、封面与歌曲信息、播放模式/上一首/播放/下一首/
喜欢、音量、队列开关）。收起队列后内容区自动占满，布局会记住上次的队列开关状态。

常用快捷键：

| 按键 | 操作 |
| --- | --- |
| `空格` | 播放 / 暂停 |
| `Ctrl + ← / →` | 上一首 / 下一首 |
| `Ctrl + F` 或 `/` | 搜索 |
| `Ctrl + P` | 展开 / 收起播放队列 |
| `Ctrl + 1…4` | 切换 首页 / 搜索 / 音乐库 / 设置 |
| `Alt + ←` | 返回上一页 |
| `F11` | 进入 / 退出全屏（隐藏标题栏与任务栏） |
| `?` 或 `F1` | 打开快捷键列表 |
| `Esc` | 结束输入 / 关闭详情页 / 退出全屏 |
| 媒体键 | 播放暂停 / 上一首 / 下一首 / 停止 |

Linux 端还会注册 MPRIS（`org.mpris.MediaPlayer2.soundisle`），GNOME/KDE 的媒体控件、
锁屏媒体键和 `playerctl` 等工具能直接看到当前歌曲、封面与进度，并可控制播放、切歌、
进度、音量、循环与随机模式。命令最终仍由 App 自己的播放器执行，队列与音频焦点不变。
Windows 端暂时只响应窗口内的媒体键与快捷键，系统媒体控件（SMTC）集成仍在计划中。
窗口大小、位置与最大化状态会被记住（写入 `HKCU\Software\Soundisle\Window`），
下次启动恢复到上次关闭时的样子；显示器布局变化导致位置失效时回到默认 1280×720。

歌曲列表支持鼠标悬停高亮与右键操作，推荐卡片在悬停时轻微放大。

桌面端把系统公共音乐目录当作本地库：新下载默认保存到 `~/Music/声屿`，启动和「重新扫描」
都会遍历 `~/Music`（含 `声屿`）以及旧版私有下载目录，已有音乐会自动入库。音乐库「本地」
工具栏、下载中心、设置中的下载目录都可以在文件管理器里打开；设置里的下载目录在桌面端
用系统文件夹选择器修改，选中的目录也会作为本地音乐扫描根。把音频放进 `~/Music` 后点
「重新扫描」即可，右键本地歌曲也能直接定位文件。从文件管理器切回窗口时也会自动刷新
本地库（30 秒节流），新放进目录的歌不用手动扫描。

### 命令行与 agent 接入

Linux 桌面包同时附带 `soundisle-cli`。它会自动发现正在运行的 core；
没有时用 `soundisle-core` 启动一个，并复用 `~/.local/state/soundisle/core.json`
里的端口与 token，不需要 `ps` / `ss` 反查。

```bash
soundisle search "周杰伦 七里香" --source qq,kugou --limit 5
soundisle download "周杰伦 七里香" --wait
soundisle downloads --status done --json
soundisle downloads retry <id>          # 重新入队失败任务
soundisle library --scan
soundisle status
soundisle settings                      # 查看下载目录、音源与主题
soundisle settings --theme dark --sources netease,qq
soundisle discover toplists --source qq,kugou   # 榜单
soundisle discover hot --source netease        # 热门歌曲
soundisle player                    # 当前歌曲、进度、音量
soundisle player play
soundisle player next
soundisle player volume 60
soundisle queue                     # 当前队列、循环与随机状态
soundisle play "周杰伦 七里香"        # 替换队列并开始播放
soundisle queue add "稻香"
soundisle queue jump 1
soundisle queue shuffle on
soundisle events --type download.done,download.failed   # 下载完成事件
soundisle library dedupe                  # 查看重复歌曲，默认只预览
soundisle library dedupe --apply          # 多余副本改名为 *.dup
soundisle library meta "/music/song.mp3" --artist 周杰伦 --album 七里香
soundisle library complete "/music/song.mp3"   # 补封面与歌词
```

播放控制通过 core 中转给已打开的桌面 App，音频仍由 App 的播放器输出；App 未运行时
会明确报错，不会假装成功。`player` 支持 `play`、`pause`、`toggle`、`next`、
`previous`、`stop`、`seek` 与 `volume`。`queue` 支持 `replace`、`add`、`insert`、
`remove`、`jump`、`next`、`prev`、`shuffle` 与 `clear`，即使当前没有歌曲也能用，方便 agent
从零开始播放。

`download` 默认使用 `--quality studio`，并在跨音源回退时严格校验歌手、版本与时长；
找不到可信版本会失败，而不是把 Live/翻唱/铃声写进曲库。`--min-bitrate` 是硬下限，
音源未提供码率时会在下载后按实际文件校验，不达标即删除并失败；
`--prefer-lossless` 优先无损格式。回退成功时任务会带上 `fallback`、`actualSource`、
`actualName`、`actualExt`、`actualBitrate`、`lossless` 与 `preview` 字段。搜索结果
显式返回 `extra.preview`，试听片段在严格下载模式下会被拒绝。

下载与播放状态可通过 `soundisle events` 或 `GET /api/v1/events`（SSE）订阅，
`GET /api/v1/events/recent` 提供 JSON 长轮询；MCP 对应 `events` 与
`wait_downloads`，agent 不必再空转轮询任务列表。

`soundisle mcp` 在 stdin/stdout 上启动 MCP server，暴露 `search`、`download`、
`downloads`、`download_manage`、`wait_downloads`、`events`、`settings`、`discover`、
`library`、`library_cleanup`、`library_edit`、`playlists`、`status`、`sources`、`resolve`、
`player_status`、`player_control`、`queue_status`、`queue_control` 等 tool，可直接接入
Claude Desktop、Codex 或其他 MCP 客户端。

`soundisle skill` 内置一份 agent 操作指南，可用 `install --agent opencode|claude`
安装到对应 skills 目录，帮助 agent 准确选择工具并避免常见误用；Linux 包同时附带
`bundle/data/skills/soundisle/SKILL.md`。

完整说明见 [`docs/agent-cli.md`](docs/agent-cli.md)。

## iOS

```bash
./scripts/build_mobile_core.sh ios   # 需要 macOS + Xcode
cd app && flutter build ios
```

`AppDelegate.swift` 通过 `#if canImport(MusicCore)` 条件接入，未生成 XCFramework 时工程仍可编译。
详见 `docs/ios-release-test-plan.md`。

## HTTP 接口

核心只监听回环地址，除公开路径外都需要 token：

- 白名单：`/api/health`、`/api/version`、`/api/openapi.json`、`/api/stream/*`、`/api/library/stream`
- 其余接口：`X-Music-Token` 请求头或 `?token=` 参数
- 外部客户端使用稳定的 `/api/v1` 前缀；它和 `/api` 行为一致，例如
  `GET /api/v1/search`、`GET /api/v1/version`、`GET /api/v1/openapi.json`

core 启动后会写入 `~/.local/state/soundisle/core.json`（遵循 `XDG_STATE_HOME`），
包含 `baseUrl`、`token`、`pid`、`dataDir`、`version` 与 `managedBy`，退出时自动删除。
这是 CLI、MCP 和外部 agent 的官方发现入口。

搜索接口 `GET /api/search` 额外支持 `quality=studio`，并返回跨音源排序后的
`results` 数组；`groups` 仍按音源分组以兼容旧客户端。每条结果带
`extra.preview = "true"|"false"`，Apple/Spotify 等试听源会被明确标记。

数据（设置、收藏、歌单、Cookie、下载）以 JSON 文件保存在应用数据目录，不使用 SQLite。

Android 只构建 `arm64-v8a`（覆盖现代真机，不支持 32 位设备与模拟器）。

Android 验收步骤见 `docs/android-verification.md`，完整测试与排障手册见
`docs/testing-guide.md`。反馈问题时可用 `scripts/collect_android_diagnostics.sh`
一键收集版本、日志、媒体会话与导出文件信息。

版本规划与后续候选见 [`docs/roadmap.md`](docs/roadmap.md)。

## 许可证

本项目以 **GNU AGPL-3.0** 发布，详见 [LICENSE](LICENSE)。内嵌的
[music-lib](https://github.com/guohuiyuan/music-lib) 同样采用 AGPL-3.0，
因此整体分发（包括通过网络提供服务）需遵守 AGPL 的开源义务。
第三方组件与免责声明见 [NOTICE](NOTICE)。

## 已知限制

- Android 使用稳定 release 签名（1.0.2 起），仅构建 arm64-v8a
- 媒体源可用性取决于上游 `music-lib` 与各平台 Cookie 状态
- 下载在服务器支持 `Range` 时可断点续传；不支持时自动从头重新下载
- 歌词/封面取决于音源是否提供；缺失时只保存音频，任务状态会显示实际保存到的资源
- 卸载会清空 App 内歌单/收藏/下载记录；已导出到 `Music/声屿` 的歌曲可在「音乐库 → 本地」一键导入
- 本地音乐支持长按多选：全选、批量加入播放队列/歌单、批量删除（只删 App 内副本）
- 本地音乐可按歌曲/歌手/专辑切换视图，分组可展开、整组播放与整组勾选
- Windows 只提供 x64 便携 zip，暂无 MSIX / 安装器；系统媒体控件（SMTC）尚未接入
- macOS 包需要在 macOS 或 CI 上构建
