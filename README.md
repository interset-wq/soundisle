# 声屿 Soundisle

[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)

声屿是一个跨平台音乐播放器，核心播放与曲库能力由内嵌的 Go 服务提供，不依赖任何云端部署。

- Flutter 负责全部 UI；
- Go 核心（[music-lib](https://github.com/guohuiyuan/music-lib)）监听 `127.0.0.1` 的 HTTP/JSON 接口；
- Android / iOS 通过 gomobile 生成的原生库在进程内启动核心；
- 桌面端启动随包分发的 `soundisle-core` sidecar。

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
- 桌面工具箱：格式转换、编码修复（预览后应用并可回滚）、音频剪辑与视频转音频；
  随包内置 LGPL `ffmpeg`/`ffprobe`（无需自行安装，也可回退到系统 `ffmpeg`），支持把文件拖入窗口、
  一键套用并保存转换预设；任务在后台排队，重启后保留，离开页面也会继续；
- 响度归一化：`off` / `track` / `album` 三档，目标 -18~-12 LUFS，只衰减不提升；
  本地 mp3 / FLAC / Ogg / WAV 实时补偿，在线流与 m4a/AAC 保持原音量；
- 深色/浅色主题；移动端底部导航，桌面端 NavigationRail；
- 桌面三栏：左侧导航、中间内容、右侧可收起播放队列，底部整条播放控制栏；
- 宽屏播放页：大封面与控制居左、常驻歌词栏居右，歌词可点击跳转并 ±0.5 秒微调时间轴；
- 真正的全屏（F11）、全局快捷键、悬停与右键菜单、窗口状态记忆（Windows）；
- agent 接入：`soundisle-cli`、MCP server 与内置 skill，可直接操作搜索、下载、播放、歌单与桌面工具箱；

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
| `Ctrl + 1…5`    | 切换 榜单 / 我的 / 设置 / 歌单 / 工具       |
| `Alt + ←`       | 返回上一页                                 |
| `F11`           | 进入 / 退出全屏（隐藏标题栏与任务栏）      |
| `?`、`F1`       | 打开快捷键列表                             |
| `Esc`           | 结束输入 / 关闭弹窗 / 退出全屏             |
| 媒体键          | 播放暂停 / 上一首 / 下一首 / 停止          |

桌面端把系统公共音乐目录当作本地库：新下载默认保存到 `~/Music/Soundisle`，工具输出默认
保存到 `~/Music/Soundisle/Toolbox`，启动和「重新扫描」会遍历 `~/Music`（旧版 `Music/声屿`
中的文件仍会扫描并兼容导入）。音乐库「本地」工具栏、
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
- 纯 Go 解码 mp3/flac/wav/ogg；m4a/aac/wma 等容器交给 `ffmpeg` 转成 PCM 再播放（桌面安装包
  会使用随包内置的 LGPL `ffmpeg`，无头/开发环境回退到系统 `ffmpeg`）；
  缺少 ffmpeg 时该曲目会在 player 状态里报错，其余功能不受影响。
- 没有声卡时 core 仍会启动：搜索、下载、CLI/MCP 可用，播放命令返回错误原因。
- 无头模式由 core 独占播放：桌面 App 上报播放状态会收到 409，切回 UI 请重启不带
  `--headless` 的 core。
- 播放错误通过 `soundisle player` 的 `error` 字段与 `GET /api/v1/player` 暴露。

## 命令行与 Agent 接入

桌面包同时附带 `soundisle-cli`。它会自动发现正在运行的 core；没有时用
`soundisle-core` 启动一个，并复用发现文件里的端口与 token：

完整说明见 [`docs/agent-cli.md`](docs/agent-cli.md)。

## 许可证

本项目以 **GNU AGPL-3.0** 发布，详见 [LICENSE](LICENSE)。内嵌的
[music-lib](https://github.com/guohuiyuan/music-lib) 同样采用 AGPL-3.0，
因此整体分发（包括通过网络提供服务）需遵守 AGPL 的开源义务。
第三方组件与免责声明见 [NOTICE](NOTICE)；桌面端内置 FFmpeg 的版本、来源与许可信息见
`resources/ffmpeg/README.txt`。
