# 声屿 Soundisle

[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/interset-wq/soundisle)](https://github.com/interset-wq/soundisle/releases)

声屿（Soundisle）是一个本地优先的音乐播放器与聚合平台。  
它以本地音乐库为核心，通过 [music-lib](https://github.com/guohuiyuan/music-lib) 聚合多音源能力，并将同一套后端能力提供给 Flutter UI、CLI、MCP、Skill 与本地 HTTP API，既适合日常听歌，也适合 Agent 自动化。

## 核心能力

- **播放与聚合**：跨音源搜索歌曲/歌单/专辑、链接解析、播放队列、下载与本地库管理。播放页与全屏歌词页采用会随播放/暂停形变的岛形封面、实时双行歌词预览和逐字填充歌词舞台；手机可从歌词预览直达沉浸歌词页，底部悬浮玻璃控制条含播放模式切换。
- **歌手页**：从播放页歌手名、歌曲菜单「查看歌手」或「听歌统计」的常听歌手进入，聚合当前启用音源的热门歌曲与专辑；支持播放全部、随机播放和进入专辑详情，并保留原始来源顺序与部分音源失败提示。
- **每日推荐**：首页主视觉下方提供每日混音卡片，自动从本机收藏、最近播放和当前榜单/热门歌曲组合（纯本地生成、不新增网络请求），显示曲目数量并可一键播放整份混音；无候选时自动隐藏。
- **听歌统计与记录**：桌面与手机端都会把实际播放秒数写入本地核心，记录最近 1000 次播放并支持 7 天 / 30 天 / 全部范围。统计页展示累计、今日与本周收听时长、完整听完/跳过比例、近 7 天柱状图、24 小时收听时段，以及最常播放歌曲、歌手、专辑和音源分布；数据只保存在本机 SQLite，不上传。`/api/v1/stats`、CLI `history stats` 与 MCP `system action=stats` 同步提供。
- **备份与恢复**：在「设置 → 通用 → 数据与备份」可把歌单、收藏、便携设置与听歌记录导出为一个 JSON 文件，在另一台手机或桌面端合并恢复；只合并不覆盖，重复导入不会产生重复数据，备份不包含登录 Cookie 与本机目录。`/api/v1/backup` 与 CLI `backup export/import` 同步提供。
- **音源能力透明**：内置 `music-lib` 能力矩阵（榜单、热门、分类、推荐、个人歌单、链接解析、歌词、登录/试听限制），界面和 Agent 接口自动隐藏不支持的入口，运行时状态与静态能力分离（`/api/v1/sources`、`/api/v1/sources/status`）。
- **移动端本地导入**：Android 与 iOS 可从系统文件选择器选择设备中的音频文件加入本地曲库，导入完成后自动扫描；同名同大小文件自动跳过，同名不同文件自动改名，中断不会留下残缺歌曲。
- **分享**：歌曲操作菜单与歌单/收藏夹页可分享当前歌曲或歌单，手机打开系统分享面板，桌面端复制整理好的分享文本。
- **首次启动引导**：第一次打开应用时会用三页简短引导介绍本地优先、多音源聚合和手机/桌面/Agent 能力，可随时跳过，之后不再重复出现。
- **后台任务保护**：Android 在下载或设备导出进行中显示低优先级前台任务通知，减少后台被系统回收的情况；回到应用后会自动刷新任务进度。
- **音质与兼容**：按场景选择 `compact`/`standard`/`high`/`lossless`/`best` 音质档位与目标格式（如 MP3）；单曲下载会列出当前平台实际可用版本及格式、码率、预计体积（如 QQ 的 OGG 640 kbps），可仅本次选用或记住为默认下载版本（`downloadTier`）。下载与播放返回实际音质、来源格式及降级/转码提示，适配车载、MP3/MP4 播放器与 TF 卡。
- **Agent 友好**：提供 `soundisle-cli`、MCP Server、Skill 与本地 HTTP/JSON API，可用于查询、播放控制、队列与工具任务。
- **本地工具箱**：格式转换、音频修复、裁剪、视频提取音频；支持任务队列、拖拽输入与预设，移动端也是顶层入口。桌面端内置 LGPL FFmpeg/FFprobe（可回退系统 ffmpeg）；Android/iOS 使用系统平台编解码器（MediaCodec / AVFoundation，输出 M4A/WAV），详见 [`docs/mobile-tools.md`](docs/mobile-tools.md)。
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

## 导出到 TF 卡 / 车载 / MP3 播放器

在工具箱打开 **导出到设备**，或在本地曲库多选、歌单/收藏、榜单、下载中心与歌曲菜单中点击 **导出到设备**，即可把本地歌曲、已下载音乐、在线歌单/榜单/专辑或粘贴的列表批量导出成可直接拷贝的文件夹。

- **通用预设**：`通用 MP3（TF 卡 / 车载）` 默认 192 kbps，可选 128/192/256/320 kbps，输出为 CBR MP3、44.1 kHz 立体声、ID3v2.3 标签，可内嵌 JPEG 封面、写入 `.lrc` 歌词和相对路径 `.m3u8` 播放列表；另有紧凑 MP3 与 320 kbps 高保真 MP3。M4A/FLAC 预设会明确提示并非通用格式。
- **先预览再写入**：导出前会解析选择器并显示歌曲数量、预计大小、目标可用空间和警告（转码、需先下载、重复/失败条目等）；空间不足会拦截并说明原因（也可显式确认继续）。可在同一流程中保存自定义导出预设。
- **格式兼容优先**：MP3 目标会优先选择来源直接提供的 MP3 档位，避免下载更大的 OGG/FLAC 后再转码；只有没有兼容档位时才下载一个最佳候选并转码一次，每个条目的决策与原因都会记录。已有的目标文件、清单或歌词文件永不覆盖，重名自动追加 ` (2)` 等后缀。
- **文件名与设备安全**：默认保留中文/表情并清理 FAT32 非法字符、尾随点/空格与设备保留名，可选 ASCII 安全文件名；支持平铺、按歌手/专辑、按歌单文件夹布局；完成后生成 JSON/文本清单与 `.m3u8` 播放列表。
- **批量与恢复**：导出任务持久保存，可取消、重试失败/取消项并继续剩余条目；支持 CLI 一次调用（`soundisle-cli export --target tf-card-mp3 --bitrate 192 --to E:\Music --playlist pl_xxx --wait`，`--dry-run` 仅预览）与 MCP 一个 `export` 工具调用，无需逐首循环。
- **说明**：通用 MP3 组合覆盖主流 TF 卡/车载/MP3/MP4 播放器，但廉价设备仍可能有码率、封面体积或目录深度限制，建议在真实设备上试播确认；移动端的格式转换、剪辑与视频提取音频由系统平台编解码器提供（M4A/WAV），导出转码仍取决于可用编码器，详见 [`docs/export.md`](docs/export.md) 与 [`docs/mobile-tools.md`](docs/mobile-tools.md)。

## 文档

- [`docs/roadmap.md`](docs/roadmap.md)：里程碑与发布计划（规划事实来源）
- [`docs/capabilities.md`](docs/capabilities.md)：音源能力矩阵、运行时状态与不支持功能的错误约定
- [`docs/hardening.md`](docs/hardening.md)：1.x 加固、错误约定与 v2.0.0 变更
- [`docs/mobile-tools.md`](docs/mobile-tools.md)：移动端平台编解码器、外部任务协议与真机验证清单
- [`docs/design.md`](docs/design.md)：设计与实现说明
- [`docs/release.md`](docs/release.md)：发布流程与产物说明
- [`AGENTS.md`](AGENTS.md)：仓库协作与工程规则

## 许可证

本项目采用 **GNU AGPL-3.0**，见 [LICENSE](LICENSE)。第三方组件与资源声明见 [NOTICE](NOTICE)。
