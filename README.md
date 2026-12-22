# 声屿 Soundisle

[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/interset-wq/soundisle)](https://github.com/interset-wq/soundisle/releases)

声屿（Soundisle）是一个本地优先的音乐播放器与聚合平台。  
它以本地音乐库为核心，通过 [music-lib](https://github.com/guohuiyuan/music-lib) 聚合多音源能力，并将同一套后端能力提供给 Flutter UI、CLI、MCP、Skill 与本地 HTTP API，既适合日常听歌，也适合 Agent 自动化。

## 核心能力

- **播放与聚合**：跨音源搜索歌曲/歌单/专辑、链接解析、播放队列、歌词、下载与本地库管理。
- **音质与兼容**：按场景选择 `compact`/`standard`/`high`/`lossless`/`best` 音质档位与目标格式（如 MP3），下载与播放返回实际音质、来源格式及降级/转码提示，适配车载、MP3/MP4 播放器与 TF 卡。
- **Agent 友好**：提供 `soundisle-cli`、MCP Server、Skill 与本地 HTTP/JSON API，可用于查询、播放控制、队列与工具任务。
- **本地工具箱**：格式转换、音频修复、裁剪、视频提取音频；支持任务队列、拖拽输入与预设。桌面端内置 LGPL FFmpeg/FFprobe（可回退系统 ffmpeg）。
- **无头模式**：可在无桌面环境运行 `soundisle-core --headless`，通过 CLI/MCP 控制播放。

## 支持平台

| 平台 | 发布产物 |
| --- | --- |
| Android | `soundisle-android-arm64.apk`、`soundisle-android-universal.apk` |
| Windows | `soundisle-windows-x64.zip` |
| Linux | `soundisle-linux-x64.tar.gz` |
| macOS | `soundisle-macos.dmg` |
| iOS | `soundisle-ios.ipa`（未签名，需自签安装） |

下载见 [Releases](https://github.com/interset-wq/soundisle/releases)，发布与验证说明见 [`docs/release.md`](docs/release.md)。

## 开发与运行

环境：Flutter stable、Go 1.26+（桌面端按平台安装对应工具链）。

```bash
# 运行应用
cd app
flutter pub get
flutter run -d windows   # 或 macos / linux

# 后端测试
cd ../backend
go test ./...

# 应用检查
cd ../app
flutter analyze
flutter test
```

Agent/CLI 用法见 [`docs/agent-cli.md`](docs/agent-cli.md)。

MCP 任务工具与批量调用：[`docs/mcp.md`](docs/mcp.md)。

## 文档

- [`docs/roadmap.md`](docs/roadmap.md)：里程碑与发布计划（规划事实来源）
- [`docs/design.md`](docs/design.md)：设计与实现说明
- [`docs/release.md`](docs/release.md)：发布流程与产物说明
- [`AGENTS.md`](AGENTS.md)：仓库协作与工程规则

## 许可证

本项目采用 **GNU AGPL-3.0**，见 [LICENSE](LICENSE)。第三方组件与资源声明见 [NOTICE](NOTICE)。
