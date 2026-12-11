# 第三版规划（1.0.2 → 1.0.8）

> 状态：**1.0.12 已发布为正式版 `v1.0.12`**（列表定位、搜索返回与检查更新）；1.0.11 为 `v1.0.11`（设置页开源信息与反馈入口），1.0.10 为 `v1.0.10`，1.0.9 验收包为 `v1.0.9-android.42`，再往前是 `v1.0.8-android.35`（稳定 release 签名）。
> 更早版本为 `v1.0.6-android.29`、`v1.0.5-android.26`、`v1.0.4-android.24`、`v1.0.3-android.22`、`v1.0.2-android.18`、`v1.0.1-android.*`（1.0.1，debug 签名）。

## 0. 平台节奏

Android 是当前唯一验收平台。通知、下载、媒体库、后台播放等问题先在 Android 上收口，
稳定后再开始 Windows/macOS/Linux 与 iOS 适配，避免多平台同时改动导致问题难以定位。

Linux 目前已完成「能构建、能运行」与桌面布局适配：sidecar、media_kit 与基础播放正常；
桌面端使用常驻 `NavigationRail`、内容区嵌套路由、居中限宽与两列列表，首页横滑卡片在大屏
改为换行网格，播放页为双栏布局。宽屏进一步改为三栏播放壳：左侧导航、中间内容、右侧可收起
播放队列，底部整条播放控制栏，交互参考 MusicPlayer2。键盘快捷键、悬停态、右键歌曲菜单、
本地目录打开以及公共 `Music` 目录自动扫描也已完成。新增 `soundisle-cli`、MCP server 与 core
发现文件，桌面包内同时分发 core 与 CLI。**暂不把 Linux 包作为 Release 资产发布**，等整体
验收与发布准备完成后再单独发桌面版本。

Windows 已能构建、运行并通过冒烟验证：`build_windows.ps1` 一条命令产出带 core/CLI/skill
的 zip，CI 在 `windows-latest` 上编译并上传；窗口标题、图标与 1280×720 初始尺寸、
`%APPDATA%` 数据目录、公共 `Music` 自动扫描、文件夹选择器与本地播放均正常。关闭窗口后
core 通过 `--parent-pid` 看门狗自行退出，不再残留端口与发现文件；命名互斥量保证单实例，
重复双击只恢复已有窗口。系统媒体控件（SMTC）与安装器仍待后续补齐。

## 1. 版本目标

1.0.2 不新增音乐源，只解决 1.0.1 真机验收暴露的问题，并把手感补齐：

- 本地音乐必须能播；
- 签名必须稳定，后续版本能直接覆盖安装；
- 播放时必须有通知栏/锁屏控制；
- 首页局部刷新不能整页闪白；
- 点歌直接进播放页（参考手机自带音乐 App）；
- 下载记录重启后不能凭空消失；
- 卸载重装后，之前导出到 `Music/声屿` 的歌曲能一键导回；
- 首页能直接看到最近播放过的歌曲；
- 本地音乐能多选后批量加入队列/歌单或删除；
- 本地音乐能按歌手/专辑分组浏览；
- 下载歌曲时自动同时保存歌词和封面；
- release 包的通知小图标不能被资源压缩误删。

## 2. 已完成

| 编号    | 内容                                                       | 位置                                                     |
| ------- | ---------------------------------------------------------- | -------------------------------------------------------- |
| BUG-101 | 本地音源 `unknown source: local`                           | `backend/internal/api/stream.go`、`stream_local_test.go` |
| BUG-102 | 统一 release 签名，CI 通过 secrets 注入                    | `app/android/app/build.gradle.kts`、`docs/signing.md`    |
| BUG-103 | 专用单色通知图标、暂停保留通知、关于页可查通知状态         | `ic_stat_soundisle.xml`、`main.dart`、`MainActivity.kt`   |
| BUG-104 | 「换一批」只刷新推荐区                                     | `app/lib/ui/pages/home_page.dart`                        |
| 新增-04 | 点歌直接滑入播放页，可在设置关闭                           | `player_route.dart`、`song_tile.dart`、`app_state.dart`  |
| 新增-05 | 下载历史持久化、中断任务可重试、`.part` 暂存避免半截文件   | `backend/internal/api/downloads.go`                      |
| 新增-07 | 下载断点续传（HTTP Range），`.part` 暂存与自动清理         | `backend/internal/api/downloads.go`、`downloads_resume_test.go` |
| 新增-06 | 播放页倍速（0.75~2.0x）与定时停止（15/30/60 分钟）         | `player_controller.dart`、`player_page.dart`             |
| 新增-08 | 从系统 `Music/声屿` 导入已导出歌曲（MediaStore + 权限）     | `MainActivity.kt`、`storage_bridge.dart`、`library_page.dart` |
| 新增-09 | 播放队列支持长按拖动排序                                   | `player_controller.dart`、`player_page.dart`                 |
| 新增-10 | 首页「最近播放」横滑卡片，本地持久化                       | `app_state.dart`、`home_page.dart`、`player_controller.dart` |
| 新增-11 | 本地音乐多选：全选、批量加入队列/歌单、批量删除             | `library_page.dart`、`api_client.dart`、`library.go`         |
| 新增-12 | 本地音乐按歌手/专辑分组，分组可展开与整组播放               | `local_grouping.dart`、`library_page.dart`                   |
| BUG-105 | Release 资源压缩误删通知小图标，媒体通知完全不显示          | `app/android/app/src/main/res/raw/keep.xml`、`AndroidManifest.xml` |
| 新增-13 | 下载自动保存 `.lrc` 与 `.cover.*`；本地播放可读侧车文件；导出/导入一并处理 | `downloads.go`、`library.go`、`MainActivity.kt` |
| 新增-14 | 旧下载缺歌词/封面可单曲补全，也可一键补全全部缺失资源        | `downloads.go`、`library_page.dart`、`api_client.dart`   |
| 新增-15 | 本地音乐支持关键词搜索，多个关键词按“且”匹配                | `local_grouping.dart`、`library_page.dart`               |
| 新增-16 | 每次启动不再重写 `Music/声屿` 中未变化的音频与侧车文件       | `MainActivity.kt`                                        |
| 新增-17 | 重复点下载/整张专辑下载时跳过已在本地或队列中的歌曲          | `downloads.go`、`server.go`、`app_state.dart`            |
| 新增-18 | 空闲时停止下载轮询，避免每 2 秒唤醒 CPU 与请求本地接口       | `app_state.dart`                                         |
| 新增-19 | 快速连续搜索/点歌时，较早的慢响应不再覆盖较新的结果           | `search_page.dart`、`player_controller.dart`             |
| BUG-107 | 切后台/划掉任务时本地核心被停掉，后台播放与媒体通知一起消失    | `app/lib/main.dart`、`player_controller.dart`             |
| 新增-20 | 浅色主题，设置页可切换「跟随系统 / 浅色 / 深色」              | `theme.dart`、`app.dart`、`settings_page.dart` 及各页面    |
| 新增-21 | 媒体通知常驻：暂停保留、不可误划，队列内可「停止播放」移除     | `main.dart`、`player_controller.dart`、`player_page.dart`  |
| 新增-22 | 关于页可发送测试通知、直达媒体通知渠道设置，便于排查通知问题   | `MainActivity.kt`、`permissions.dart`、`settings_page.dart` |
| 构建    | Android 只出 arm64-v8a 单包（Flutter + 插件 ABI 一并裁剪） | `build.gradle.kts`、`build_mobile_core.sh`、CI           |
| 桌面-01 | Linux 桌面布局：常驻 NavigationRail、内容区嵌套路由、居中限宽、两列列表与双栏播放页 | `app_shell.dart`、`responsive.dart`、各页面、`my_application.cc` |
| 桌面-02 | 桌面交互：键盘快捷键（播放/切歌/搜索/切页/返回）、卡片悬停与右键歌曲菜单 | `desktop_shortcuts.dart`、`song_tile.dart`、`common.dart`、`settings_page.dart` |
| 桌面-03 | 本地音乐目录：音乐库/下载中心/设置内直接打开目录，本地歌曲右键定位文件 | `platform_actions.dart`、`library_page.dart`、`downloads_page.dart`、`settings_page.dart`、`song_tile.dart` |
| 桌面-04 | 桌面公共音乐目录：新下载默认 `~/Music/声屿`，自动扫描 `~/Music`，旧私有下载目录继续可读可播 | `local_roots.go`、`state.go`、`library.go`、`stream.go` |
| 桌面-05 | 设置页用系统文件夹选择器修改下载目录，选中目录同时作为扫描根；拒绝磁盘根目录与用户主目录 | `settings_page.dart`、`local_roots.go`、`state.go` |
| 桌面-06 | 窗口重新获得焦点时自动刷新本地库，30 秒节流避免频繁全量扫描 | `app_shell.dart`、`app_state.dart` |
| 桌面-07 | core 启动写发现文件 `~/.local/state/soundisle/core.json`，退出自动删除；新增 `soundisle-cli`（search/download/downloads/status/library/sources/resolve/stop）与 `soundisle mcp` | `main.go`、`internal/corepath`、`cmd/soundisle-cli` |
| 桌面-08 | 搜索按歌手/版本/时长/码率稳定排序，新增 `quality=studio`；下载跨音源回退改为严格校验，拒绝 Live/Remix/翻唱/铃声/错误时长，并记录实际来源 | `ranking.go`、`service.go`、`stream.go`、`downloads.go` |
| 桌面-09 | core 中转播放控制：桌面 App 心跳上报歌曲/进度/音量，CLI 与 MCP 可 play/pause/toggle/next/previous/seek/volume；App 未连接时明确失败 | `player.go`、`player_bridge.dart`、`cmd/soundisle-cli/player.go`、`mcp.go` |
| 桌面-10 | Linux 注册 MPRIS：桌面媒体键、GNOME/KDE 媒体控件与 `playerctl` 可读取歌曲/封面/进度并控制播放、进度、音量、循环与随机 | `mpris_service.dart`、`main.dart` |
| 桌面-11 | 稳定 HTTP 接口：`/api/v1` 前缀别名、`GET /api/v1/version` 与 `GET /api/v1/openapi.json`，health 返回 `apiVersion`；外部 agent 有了明确的兼容入口 | `server.go`、`openapi.json`、`openapi_test.go` |
| 桌面-12 | 歌单 agent 接口：`soundisle playlists` 与 MCP `playlists` 覆盖列表/查看/新建/重命名/删除/加歌/移歌，直接复用 App 的收藏与本地歌单 | `playlists.go`、`api.go`、`mcp.go` |
| 桌面-13 | 队列 agent 接口：`GET /api/queue` 与 replace/append/insert/remove/jump/next/previous，CLI `queue`/`play` 与 MCP `queue_status`/`queue_control` 同步；空闲时也能从零开始播放 | `player.go`、`queue.go`、`player_bridge.dart`、`mcp.go` |
| 桌面-14 | MPRIS 补全：`OpenUri`（file/http/core 路径）、`TrackList`（Tracks/GetTracksMetadata/AddTrack/RemoveTrack/GoTo）、Stopped 后从队列恢复、`LoopStatus=Playlist` 生效 | `mpris_service.dart`、`player_controller.dart` |
| 桌面-15 | 下载音质与试听标记：`minBitrate` 硬下限（未知码率下载后按文件校验，不达标删除并失败）、`preferLossless` 优先无损、搜索结果 `extra.preview` 显式标记、严格模式拒绝试听片段 | `stream.go`、`downloads.go`、`ranking.go`、`server.go`、`queue.go` |
| 桌面-16 | 事件推送：`GET /api/events`（SSE）与 `/api/events/recent`（JSON 长轮询）推送下载与播放变化，带 `seq` 续传；CLI `events` 与 MCP `events`/`wait_downloads` 让 agent 不再轮询任务列表 | `events.go`、`downloads.go`、`player.go`、`cmd/soundisle-cli/events.go`、`mcp.go` |
| 桌面-17 | 曲库去重：按归一化歌手+歌名分组，保留无损/更大文件，默认 dry run；`library dedupe --apply` 与 `POST /api/library/dedupe` 原地改名为 `*.dup`（可恢复、扫描器忽略），MCP `library_cleanup` 同步 | `library_cleanup.go`、`server.go`、`api.go`、`main.go`、`mcp.go` |
| 桌面-18 | agent 补齐设置与发现：CLI/MCP 新增 `settings`（合并更新下载目录、模板、音源、主题）与 `discover`（推荐/榜单/分类/热门/我的歌单）；`downloads` 支持 cancel/retry/repair，MCP 新增 `download_manage` | `settings.go`、`discover.go`、`api.go`、`main.go`、`mcp.go` |
| 桌面-19 | 本地曲目编辑：`library meta` 合并覆盖标题/歌手/专辑，`library complete` 从在线匹配补封面/歌词；MCP `library_edit` 同步，均不改写音频本身 | `library_edit.go`、`api.go`、`main.go`、`mcp.go` |
| 桌面-20 | 随机播放 agent 控制：`queue_shuffle` 命令经 App `PlayerBridge` 应用，CLI `queue shuffle [on\|off\|toggle]`、MCP `queue_control action=shuffle` 与 App/MPRIS 状态同步 | `player.go`、`player_bridge.dart`、`queue.go`、`mcp.go` |
| 桌面-21 | 合并预发布：Android 与 Linux 两个 workflow 调用 `scripts/publish_prerelease.sh`，把 APK、签名证书、Linux tar.gz 与 sha256 汇总到同一个 prerelease；`workflow_dispatch` 使用 `v<version>-preview.<sha>`，tag push 直接使用该 tag | `scripts/publish_prerelease.sh`、`android.yml`、`linux.yml` |
| 桌面-22 | Linux 默认走 XWayland：Wayland 分数缩放下 GTK 协商 GL 帧会卡十几秒，首帧与切页像卡死；`SOUNDISLE_WAYLAND=1` 切回原生 Wayland，显式 `GDK_BACKEND` 优先 | `app/linux/runner/main.cc` |
| 桌面-23 | 切页/滚动卡顿：Linux 打包单字体 CJK 回退（Droid Sans Fallback，4MB），`FontLoader` 注册并用于所有文本样式，避免 fontconfig 反复打开 7 个约 19MB 的 Noto CJK `.ttc`；系统字体缺失时中文仍正常 | `main.dart`、`theme.dart`、`build_linux.sh`、`app/linux/assets/fonts/` |
| 桌面-24 | 队列重复歌曲：`next`/`previous`/移除当前项改为按显式索引切换，不再因按 key 查找而卡在第一份；补单元测试 | `player_controller.dart`、`loading_state_test.dart` |
| 桌面-25 | 本地文件错播：App 不再把 `file`/`http(s)` 当远程流交给 core；core 对 `file` 与 `local` 一致只读本地文件并禁止跨源回退；MPRIS `OpenUri` 本地文件读取标签，`AddTrack` 返回 object path；MPRIS 封面改用只读 CoverToken | `player_controller.dart`、`stream.go`、`mpris_service.dart`、`server.go` |
| 桌面-26 | B 站元信息清洗（已被桌面-41 取代）：早期版本把视频标题解析为歌曲/歌手/专辑；现在不再从标题猜歌手 | `bilibili_meta.go`、`provider.go`、`service.go` |
| 桌面-27 | agent skill：把“意图 → 工具”选择、song 对象传递、下载校验、播放/队列前提与破坏性操作确认写成内置 skill；`soundisle skill` 打印/安装到 OpenCode、Claude 或任意 skills 目录，MCP `initialize` 的 `instructions` 指向它，Linux 包附带 `data/skills/soundisle/SKILL.md` | `skill.go`、`skilldata/SKILL.md`、`mcp.go`、`build_linux.sh` |

| 桌面-28 | agent 能力收口：MCP `resources/list`/`resources/read` 暴露 `soundisle://skill`；`library trash`（CLI/MCP）默认 dry run、改名为 `*.trash` 的可恢复隔离；`doctor`（CLI/MCP）逐项检查 core、目录写入、App 连接、音源与 cookie；新增 MCP 协议冒烟测试 | `mcp.go`、`doctor.go`、`library_cleanup.go`、`main.go`、`agent_tools_test.go` |
| 桌面-29 | B 站元信息二次打磨（已被桌面-41 取代）：不再依据标题解析歌手/版本，避免不同 UP 主标题风格造成错误元数据 | `bilibili_meta.go`、`ranking.go`、`player_page.dart`、`SKILL.md`、`agent-cli.md` |
| 桌面-30 | Windows 桌面端：`build_windows.ps1` 编译 core/CLI、Flutter release 并打包 `dist/soundisle-<version>-windows-x64.zip`；CI 在 `windows-latest` 构建、跑 Go/Flutter 测试并上传资产 | `scripts/build_windows.ps1`、`.github/workflows/windows.yml`、`app/windows/**` |
| 桌面-31 | Windows 兼容修复：`file:///C:/…` 与 `file:C:%5C…` 统一解析为本地路径；Go 测试改用临时目录并兼容 CRLF/无 POSIX 权限位；Windows 上 CLI 绝对路径（含空格/中文）可正常匹配曲库 | `stream.go`、`stream_local_test.go`、`skill_test.go`、`corepath_test.go`、`agent_tools_test.go` |
| 桌面-32 | 父进程看门狗：桌面 App 传 `--parent-pid`，Windows 关闭窗口后 core 在 2 秒内退出并删除 `core.json`，不再残留端口；App 侧仍保留快速清理路径 | `main.go`、`parent_watch.go`、`parent_windows.go`、`backend.dart`、`main.dart` |
| 桌面-33 | Windows 桌面细节：命名互斥量保证单实例，重复启动只恢复已有窗口；新增 `docs/windows-verification.md` 记录构建、冒烟清单与已验证结果 | `main.cpp`、`docs/windows-verification.md`、`README.md` |
| 桌面-34 | 窗口状态记忆：关闭时把大小/位置/最大化写入 `HKCU\Software\Soundisle\Window`，启动时恢复并裁剪到可见工作区；显示器变化导致越界时回退 1280×720 | `window_state.h`、`window_state.cpp`、`flutter_window.cpp`、`main.cpp` |
| 桌面-35 | 检查更新识别桌面资产：Release 同时解析 APK、Windows zip 与 Linux tar.gz，按当前平台选择下载按钮与安装提示，不再在桌面上只显示「去下载」 | `update_checker.dart`、`settings_page.dart`、`update_checker_test.dart` |
| 桌面-36 | 桌面宽屏播放壳：参照 MusicPlayer2 改为「左侧导航 + 内容 + 右侧可收起播放队列」三栏，底部整条播放控制栏（两端时间进度条、封面/歌曲、播放模式/上一首/播放/下一首/喜欢、音量、带数量角标的队列开关）；队列面板支持搜索过滤、拖动排序、悬停移除、保存为歌单、清空并保留当前曲；`Ctrl+P` 切换队列，开关状态持久化 | `app_shell.dart`、`desktop_player_bar.dart`、`play_queue_panel.dart`、`desktop_shortcuts.dart`、`app_state.dart`、`player_controller.dart` |
| 桌面-37 | 宽屏播放页：左侧大封面 + 标题/收藏 + 进度/控制/操作，右侧常驻歌词栏（当前行居中、点击跳转、逐字高亮）；歌词时间轴支持 ±0.5 秒微调与一键恢复同步，偏移量写入 `lyrics.offset_ms` 并在重启后恢复 | `player_page.dart`、`player_controller.dart`、`lyric_offset_test.dart` |
| 桌面-38 | 本地音乐按文件夹分组：与「歌曲 / 歌手 / 专辑」并列新增「文件夹」，按歌曲所在目录归组（兼容 `C:\…`、`file://` 与 `content://`），目录名重复时以完整路径区分，无法识别路径的归入「其他」 | `local_grouping.dart`、`library_page.dart`、`local_grouping_test.dart` |
| 桌面-39 | 修复本地音乐中文乱码：部分 ID3v2.3 标签以 GBK 写入却声明为 ISO-8859-1，标题/歌手会变成 `Vae DíÁÓ` 一类拉丁字符；扫描时按 GB18030/Big5 还原，`.lrc` 歌词与内嵌歌词同样按老编码解码；持久化的播放队列在启动/刷新后用新元数据覆盖旧名字 | `text_encoding.go`、`library.go`、`player_controller.dart`、`app_state.dart`、`main.dart` |
| 桌面-40 | 默认音量改为 60%：启动不再满音量，插耳机时不会爆音；音量取值收敛到控制器并夹在 0–1，取消静音回到上一次可听音量 | `player_controller.dart`、`desktop_player_bar.dart`、`loading_state_test.dart` |
| 桌面-41 | B 站不再解析标题猜歌手：各 UP 主标题风格差异大，解析结果不是可靠歌曲信息；搜索/链接结果保留视频标题为 `name`、UP 主为 `artist` 并标 `needs_metadata`。下载前必须由用户在 App 弹窗或 `--song-json` 中填写真实歌名/歌手并设置 `extra.meta_confirmed=true`，否则核心拒绝下载，避免错误元数据与超长文件名 | `bilibili_meta.go`、`server.go`、`song_tile.dart`、`bilibili_meta_dialog.dart`、`SKILL.md`、`agent-cli.md` |
| 桌面-42 | 播放页返回崩溃缓解：全屏模糊封面按 512px 解码（`memCacheWidth`），播放页与 MiniPlayer 不再共用 Hero tag，歌词自动滚动回调检查 `mounted`；针对 `flutter_windows.dll c0000005` 的纹理/路由销毁竞态 | `player_page.dart`、`cover_art.dart`、`mini_player.dart`、`playlist_page.dart`、`toplists_page.dart`、`collection_page.dart` |
| 桌面-43 | 真正全屏与快捷键可发现性：F11 切换无边框全屏（Windows 去掉 `WS_CAPTION/WS_THICKFRAME` 并铺满显示器、用 `ITaskbarList2::MarkFullscreenWindow` 让任务栏让位；GTK `gtk_window_fullscreen`），Esc 先退出全屏；快捷键改为 `HardwareKeyboard` 全局监听，播放页这种根 Navigator 路由也能响应；任意页面 `?`/F1 打开快捷键表，播放控制 tooltip 带按键，播放页新增全屏按钮 | `flutter_window.cpp`、`my_application.cc`、`window_actions.dart`、`desktop_shortcuts.dart`、`desktop_player_bar.dart`、`player_page.dart` |
| 桌面-44 | 指针交互统一：可点击的列表行、歌单/排行榜卡片、侧栏 tab 与队列行统一 `SystemMouseCursors.click`，拖拽手柄保留 grab；不改变原有 hover 高亮与缩放动画 | `common.dart`、`app_shell.dart`、`song_tile.dart`、`playlists_page.dart`、`toplists_page.dart`、`desktop_player_bar.dart`、`play_queue_panel.dart` |
| 桌面-45 | `playlists add` 严格匹配：搜索结果必须覆盖查询中的每个词才加入歌单，否则报错并提示 `--song-json`；MCP 走同一规则，避免 agent 归档时混入无关歌曲 | `playlists.go`、`mcp.go`、`local_search.go` |
| 桌面-46 | 歌单加入本地优先：`playlists add` 与 MCP `playlists` 先查本地曲库，`--source local|online|qq` 可覆盖；单源下载同样要求查询词全部命中，翻唱不再入库 | `playlists.go`、`mcp.go`、`local_search.go`、`main.go` |
| 桌面-47 | 下载格式嗅探与落盘可见：按文件头识别 Ogg/FLAC/WAV/APE/WV/MP4，修正扩展名与 `lossless`（含 FLAC-in-MP4）；任务快照带目标目录，CLI 排队即打印 `saving to` | `downloads.go`、`format.go`、`downloads_test.go`、`assets_test.go` |
| 桌面-48 | 歌词/封面默认写入应用私有缓存，音乐目录保持只有音频；扫描、修复、删除、回收站均跟随缓存，设置页可开启「同时导出到音乐目录」；`embedLyrics` 不再是死设置 | `assets.go`、`state.go`、`downloads.go`、`library.go`、`library_cleanup.go`、`settings_page.dart` |
| 桌面-49 | 响度归一化：`off`/`track`/`album` 三档与 -18~-12 LUFS 目标写入共享设置；core 用纯 Go 解码（mp3/flac/ogg/wav）按 ITU-R BS.1770 测积分响度并缓存，按「只衰减、峰值留 1.5 dB」给出增益，App 叠加到播放音量，音量条语义不变。`album` 取同目录曲目平均响度，保留专辑内起伏。m4a/AAC 与在线流保持原音量 | `loudness.go`、`state.go`、`server.go`、`player_controller.dart`、`settings_page.dart`、`loudness_test.go` |
| 桌面-50 | 设置与歌单跨进程同步：core 发布 `collection.changed`/`settings.changed` 事件，App 长轮询并在恢复前台时刷新，CLI/MCP 修改无需重启 | `server.go`、`api_client.dart`、`app_state.dart`、`app_shell.dart` |
| 桌面-51 | 侧栏底部新增 Agent 与快捷键入口：Agent 弹窗提供可复制的 MCP 配置（自动填写本机 CLI 路径）、CLI 与 skill 安装命令；快捷键入口复用同一帮助并带重入防护 | `app_shell.dart`、`agent_access_dialog.dart`、`desktop_shortcuts.dart` |
| 桌面-52 | 换源播放显示实际曲目：后端返回 `fallbackCover` 与 `resolvedCover`，播放页/迷你条/桌面条显示真实歌名、歌手、封面与来源；队列与收藏仍保留用户请求项 | `stream.go`、`server.go`、`api_client.dart`、`player_controller.dart`、`player_page.dart` |
| 桌面-53 | B 站下载预检接入全部入口（播放页、歌单、排行榜、收藏、歌曲菜单），未填写真实歌名/歌手时不开始下载 | `bilibili_meta_dialog.dart`、`player_page.dart`、`playlist_page.dart`、`toplists_page.dart`、`collection_page.dart` |
| 桌面-54 | 交互修正：快捷键帮助不可叠加且 Esc 先关弹窗；SnackBar 可抬升到桌面播放条/迷你播放器之上，不再遮挡 | `desktop_shortcuts.dart`、`common.dart`、`desktop_player_bar.dart`、`mini_player.dart` |

验证方式见 `docs/android-verification.md` 与 `docs/testing-guide.md` 第 5.1 节。

## 3. 发布记录

### 1.0.13（预发布）

1. 版本号 `1.0.13+14`，合并预发布 tag `v1.0.13-preview.ecad018`，同一 release 同时提供 Android 与 Linux；
2. 资产：`soundisle-android.apk`、`apk-certs.txt`、`soundisle-1.0.13-linux-x64.tar.gz`、`soundisle-1.0.13-linux-x64.tar.gz.sha256`；
3. Linux 包 SHA-256：`7f8529d7dc810af3bf3ba3244a00eb4a4d535fe7052b0ae5de359ad532115cb6`，下载后已用 sha256 文件复核；
4. 发布流程由 `scripts/publish_prerelease.sh` 统一创建/追加资产，两个平台并发时先完成者创建、后完成者 `--clobber` 上传；
5. 预发布不参与 App 内更新检查，正式 Release 仍待整体验收后发布。

### 1.0.13 桌面验收修复（预发布）

1. 预发布 tag `v1.0.13-preview.6b86d03`，同一 release 追加 Android 与 Linux 资产；
2. Linux 默认走 XWayland，规避 Wayland 分数缩放下 GL 帧协商卡顿：首帧约 14s → 0.34s；`SOUNDISLE_WAYLAND=1` 可切回原生 Wayland，显式 `GDK_BACKEND` 优先；
3. 随包附带单字体 CJK 回退（Droid Sans Fallback，Apache-2.0），避免 fontconfig 在切页/滚动时反复打开 7 个约 19MB 的 Noto CJK `.ttc`；系统缺少中文字体时界面仍正常；
4. 队列中重复歌曲的上一首/下一首按显式索引切换，不再卡住，并补单元测试；
5. Linux 包 SHA-256：`affcace92b8b0b70b360a9f5c7ac16a33f9825dc00c0648306c23a52ef91a6d9`。

### 1.0.13 B 站音源优化（预发布）

1. 搜索、歌单与链接解析统一把 B 站视频标题清洗为歌曲名、歌手与专辑；无法确定时回退 UP 主，原始标题与 UP 主保留在 `extra.raw_title` / `extra.uploader`；
2. 版本标记（伴奏、翻唱、Live、KTV、钢琴版等）附加到歌名，`quality=studio` 继续过滤；
3. 搜索时用查询词辅助判断“歌手 - 歌名”顺序，避免把视频标题、歌词或 UP 主当成歌手；多标题合集与纯歌词视频回退 UP 主；
4. 表驱动测试覆盖真实标题样例、重复清洗幂等与 `quality=studio` 降权；
5. 预发布 tag `v1.0.13-preview.d4595d4`，Android 与 Linux 资产齐全；Linux 包 SHA-256：`6cc6787c334887e3c74ee1d20eb12d96f996fd98574e10154335090f022696b7`（已下载复核，包内含单字体 CJK 回退）。

### 1.0.13 Agent skill（预发布）

1. 预发布 tag `v1.0.13-preview.c71f274`，Android 与 Linux 资产齐全；
2. `soundisle skill` 可打印内置 agent 操作指南，`install --agent opencode|claude` 或 `--dir` 安装到任意 skills 目录；MCP `initialize.instructions` 指向该 skill；
3. Linux 包内含 `bundle/data/skills/soundisle/SKILL.md`；
4. Linux 包 SHA-256：`6f252d77c76cf775209a32e12d29471a258b1edfb3e8225256a4bdddbd0e8e6c`（已下载复核，包内含 `data/skills/soundisle/SKILL.md`）。

### 1.0.2

1. 4 个签名 secret 已通过 `gh secret set` 写入仓库；
2. 推 tag `v1.0.2` 后 CI 产出预发布 `v1.0.2-android.18`，含 `soundisle-android.apk` 与 `apk-certs.txt`；
3. APK 校验：`1.0.2 (3)`、仅 `arm64-v8a`、签名 SHA-256 `B9:33:E6:…:7E:C2:23`；
4. 从 1.0.1 升级需先卸载一次（签名更换），之后可直接覆盖。

### 1.0.3

1. 版本号 `1.0.3+4`；推 tag `v1.0.3` 后 CI 产出预发布 `v1.0.3-android.22`；
2. 已修复 release 资源压缩误删 `drawable/ic_stat_soundisle` 的问题，压缩日志显示 `reachable from keep xml file`；
3. 下载任务完成后自动写 `<歌曲>.lrc` 与 `<歌曲>.cover.jpg/png/webp`，Android 导出/导入会同步处理侧车；
4. 关于页「播放通知」显示在途通知数量，并支持手动刷新。

### 1.0.4

1. 版本号 `1.0.4+5`，推 tag `v1.0.4` 后 CI 产出预发布 `v1.0.4-android.24`（含 `soundisle-android.apk` 与 `apk-certs.txt`），可覆盖安装 1.0.3；
2. 本地音乐支持按歌名/歌手/专辑/文件名搜索，多个关键词同时生效；
3. 下载页新增「补全全部歌词/封面」，旧下载无需逐首点魔法棒；
4. 补全中的任务显示进度转圈，重启后不会残留“补全中”状态；
5. 已发布的音频/歌词/封面在大小一致时不再重复删除重写，避免每次启动触发媒体库重扫。

### 1.0.5

1. 版本号 `1.0.5+6`，推 tag `v1.0.5` 后 CI 产出预发布 `v1.0.5-android.26`（含 `soundisle-android.apk` 与 `apk-certs.txt`），可覆盖安装 1.0.4；
2. 重复点「下载」或下载已含本地歌曲的专辑时，后端会跳过已存在/进行中的歌曲，不再产生重复任务；
3. 下载提示会说明「已加入 N 首，M 首已存在」，重复点击不再像无响应。

### 1.0.6

1. 版本号 `1.0.6+7`，推 tag `v1.0.6` 后 CI 产出预发布 `v1.0.6-android.29`（含 `soundisle-android.apk` 与 `apk-certs.txt`），可覆盖安装 1.0.5；
2. 下载/补全任务全部结束后自动停止 2 秒轮询，空闲时不再持续请求本地接口与唤醒 CPU；
3. 轮询增加重入保护，单次请求变慢时不会叠加并发请求。

### 1.0.7

1. 版本号 `1.0.7+8`，推 tag `v1.0.7` 后 CI 产出预发布 `v1.0.7-android.31`（含 `soundisle-android.apk` 与 `apk-certs.txt`），可覆盖安装 1.0.6；
2. 搜索请求带代次校验：快速连续搜索时，旧响应不会覆盖新关键词的结果，也不会卡住新搜索；
3. 播放请求带当前歌曲校验：快速连点两首歌时，后点的歌曲生效，旧响应不会抢占播放器；
4. 播放加载状态只在仍对应当前歌曲时结束，避免旧请求把新歌的加载指示提前关掉。

### 1.0.8

1. 版本号 `1.0.8+9`，推 tag `v1.0.8` 后 CI 产出预发布 `v1.0.8-android.35`（含 `soundisle-android.apk` 与 `apk-certs.txt`），可覆盖安装 1.0.7；
2. 浅色主题：新增 `AppThemeColors` 扩展，页面内硬编码的白色/黑色改为主题感知颜色，封面渐变、二维码白底等有意为之的对比保持不变；
3. 设置页「外观」提供「跟随系统 / 浅色 / 深色」，写入后端 `themeMode`，重启后保持；
4. 通知常驻：媒体通知设为 ongoing，暂停后仍保留，不再被误划掉；播放队列新增「停止播放」，用于结束会话并移除通知；
5. 修复切后台/划掉任务后本地核心被停止的问题：只要还有已加载的歌曲，本地 HTTP 服务继续运行，后台播放与通知不再被自己切断；
6. 通知排查：关于页新增「发送测试通知」，可绕开媒体会话验证通知权限与渠道；点按「播放通知」直接进入媒体通知渠道设置；
7. 播放开始时再次申请通知权限，避免冷启动时错过系统弹窗。

### 1.0.9（UI 打磨 / 验收包）

1. 版本号 `1.0.9+10`，作为真机验收包；签名与 1.0.2 起一致，可直接覆盖安装 1.0.8；
2. 状态栏/导航栏图标亮度跟随主题，浅色下不再出现白底白图标；无 AppBar 的首页、搜索、播放页也生效；
3. 统一 chip、分段按钮、填充按钮、文字按钮、进度条与分割线样式；列表项圆角与点击水波纹对齐；
4. 播放页：歌词固定行高、精确居中滚动、上下渐隐，拖动时暂停自动滚动；播放按钮加水波纹与主题化光晕；
   队列面板显示总时长，当前行 accent 高亮，新增红色「停止播放」；倍速/定时面板勾选色与剩余时间；
5. 迷你播放器：顶部细边框、浅色阴影、主题色进度条与按钮 tooltip；出现/消失带尺寸动画；
6. 音乐库批量操作栏改用主题 surface，修复浅色下黑图标不可见；搜索入口、发送按钮、歌单头部返回按钮补齐水波纹与语义；
7. 加载骨架改为呼吸式淡入淡出；首页 hero 高度随系统字号增长，播放页底部操作等宽防溢出；
8. Android 原生启动背景使用主题色（浅色 `#FFF7F6FB` / 深色 `#FF0A0A11`），消除冷启动闪白/闪黑；
9. 修复 Android 13+ 媒体通知不出现：资源压缩移除了 `audio_service` 按名称查找的播放/暂停/停止图标，`CustomAction.Builder` 抛 `IllegalArgumentException` 导致 `setState` 中断、前台服务未启动；`res/raw/keep.xml` 显式保留 `@drawable/audio_service_*`。
10. 修复「停止播放」后通知栏残留旧媒体卡片：`audio_service` 的服务被 Activity 绑定，`stopSelf()` 无法销毁，前台通知取消后又被系统补回；新增同包桥接 `SoundisleAudioBridge` 显式 `stopForeground(REMOVE)`（不能 `stopService`，否则 `onDestroy` 会销毁共享 FlutterEngine 导致界面白屏），通知内停止时 Dart 侧检测到播放器回到 idle 后同步清空状态并退回首页。

### 1.0.10（开发中）

1. 播放页新增循环模式：关闭 / 列表循环 / 单曲循环，图标随状态切换，队列结束按模式处理；
2. 定时停止新增「播完当前歌曲」：到曲末暂停并回到开头，不再打断当前歌曲；
3. 拔出耳机或蓝牙断开时自动暂停（`audio_session` 的 becoming-noisy 事件），符合系统音乐 App 习惯；
4. 曲末处理抽成纯函数 `playbackEndAction` 并补单元测试，覆盖循环、定时与队列结束的组合；
5. Android 返回键：非首页先回首页，再按才退出，符合系统音乐 App 习惯；
6. 搜索结果每个音源分组新增「播放本组」，无需逐首点播；
7. 队列面板新增「保存为歌单」，可把当前队列一次性存入现有或新建歌单；
8. 冷启动恢复上次播放：持久化队列、当前歌曲、进度、循环模式与倍速，重启后以暂停态回到迷你播放器，点播放从断点续播；显式「停止播放」会清除快照；
9. 搜索页记住勾选的音源，并支持单条删除「最近搜索」；
10. 快照编解码抽成纯函数并补单元测试，损坏/旧版本数据会被安全忽略；
11. 本地音乐新增排序：最近添加 / 歌曲名 / 歌手 / 专辑，排序方式持久化，分组模式下组内同样生效；
12. 下载去重：新增独立下载索引，清空下载记录后也能识别已下载歌曲；播放页显示「已下载」徽标并阻止重复下载；重新构建内嵌 Go 核心，补上此前遗漏的去重后端改动。

## 4. 下一批候选（Android 收口后再启动跨平台）

| 优先级 | 候选                                                     | 说明                                                         |
| ------ | -------------------------------------------------------- | ------------------------------------------------------------ |
| P1     | Android 通知/下载/本地库稳定性回归                       | 继续跟随真机反馈修，暂不扩散到其他平台                       |
| P2     | 桌面端打包补齐（Linux 优先）                             | Android 稳定后再做；需要 `libgtk-3-dev` 等依赖               |
| P3     | iOS 真机验收                                             | Android 收口后再做；计划见 `docs/ios-release-test-plan.md`   |

## 5. 明确不做（本期）

- 不做账号体系、不做云同步；
- 不改音乐源实现，继续跟随上游 `music-lib`；
- 不引入 SQLite / cgo，保持 JSON 持久化与 gomobile 可编译性；
- 不再为 32 位设备与 x86_64 模拟器出包。
