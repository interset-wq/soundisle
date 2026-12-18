# 变更记录

> 本文件保存历史发布记录与功能索引。路线图和后续计划见 [`roadmap.md`](roadmap.md)，
> 当前版本号以 `app/pubspec.yaml` 为准。

## 1. 版本一览

| 版本        | 平台                    | 说明                                       |
| ----------- | ----------------------- | ------------------------------------------ |
| `1.0.14+15` | Windows / Android         | 桌面验收收口、移动端播放与界面修复       |
| `1.0.13+14` | Windows / Android / Linux | 桌面重构与歌手详情页（正式发布）        |
| `1.0.12+13` | Android                 | 列表定位、播放页搜索返回、检查更新         |
| `1.0.11+12` | Android                 | 设置页开源信息与反馈入口                   |
| `1.0.10+11` | Android                 | 播放体验批次（循环、快照恢复、下载去重）   |
| `1.0.9+10`  | Android                 | UI 打磨验收包                              |
| `1.0.8+9`   | Android                 | 浅色主题、通知常驻                         |
| `1.0.7+8`   | Android                 | 搜索与播放的并发校验                       |
| `1.0.6+7`   | Android                 | 空闲停止下载轮询                           |
| `1.0.5+6`   | Android                 | 重复下载跳过                               |
| `1.0.4+5`   | Android                 | 本地搜索、资源补全                         |
| `1.0.3+4`   | Android                 | 通知图标保留、下载侧车文件                 |
| `1.0.2+3`   | Android                 | 稳定 release 签名，可覆盖升级              |

> 从 `1.0.14` 起，Release 与 tag 统一命名为 `v<version>-<build>`（例如 `v1.0.14-15`），
> 不再发布预发布版本；三个平台的安装包由 CI 从该 tag 构建，汇总到同一个 Release。

## 2. 发布记录

### 1.0.14

1. Windows 桌面集成：SMTC 系统媒体控件（任务栏浮层、锁屏与全局媒体键，依赖
   `flutter_rust_bridge` 钉在 2.11.1 与 smtc_windows 的代码生成版本一致）、
   最小化到托盘与后台驻留、开机自启（注册表 Run 键）、桌面歌词悬浮窗
   （独立置顶窗口，跟随当前歌词行，悬浮可关并自动同步设置状态）。
2. 播放器增强：十段均衡器预设（mpv af 链，与响度归一化共存）、定时关闭
   （倒计时到点先淡出再暂停）、播放/暂停与手动切歌的音量淡入淡出、
   曲尾交叉淡入淡出（双引擎预加载重叠，可设 3/6/9 秒）。
3. 本地曲库支持自定义扫描目录：设置里可添加/移除多个文件夹，重新扫描时
   与系统音乐文件夹、下载目录合并去重。
4. 收听记录升级为可播放的自动歌单：最近播放与最常播放都带「播放全部」，
   统计榜单的行可以直接点按从该曲入队；统计接口附带完整歌曲对象。
5. Agent/CLI：新增 `import list` 命令与 `import_list` MCP 工具，把粘贴的
   文本列表（每行「歌手 - 歌名」）逐行搜索匹配后批量建歌单，默认干跑、
   `--create`/`create` 才写入。
6. 后端持久化迁移到 SQLite：设置、Cookie、歌单、下载记录与索引、播放历史、
   评分、本地元数据覆盖与响度缓存统一存入数据目录下的 `soundisle.db`
   （桌面端用纯 Go 驱动 `modernc.org/sqlite`，Android 用 cgo 驱动
   `mattn/go-sqlite3` 避开 seccomp 对旧式 stat 系统调用的拦截）。首次启动
   自动导入旧版 JSON 文件并把原文件改名为 `*.json.bak`；单个歌单/下载/历史
   变更只写入对应行，不再整体重写 JSON 文档。
7. 手机端开放定时关闭、曲尾交叉淡化、响度衰减补偿与十段均衡器；Android 均衡器
   通过 `just_audio` 的系统 `AudioEffect` 按设备频段近似映射，交叉淡化后的新引擎
   也会重新应用预设。
8. 手机端各 tab 的标题栏改为标准 Material `SliverAppBar`，移除 iOS 大标题风格与
   「榜单」副标题；曲库 tab 条继续固定在标题栏下方。
9. 修复「我的」页面内搜索：搜索框移到滚动区外固定显示，不再被 pinned tab 条
   裁剪；键盘弹出时不再因嵌套 Scaffold 重复避让而出现空白区域遮挡搜索框下方 UI。
10. Android 默认仍只发布 `arm64-v8a`；`build_mobile_core` 与 Gradle 可按需追加
    `armeabi-v7a` / `x86_64`，用于 32 位设备或模拟器调试。

### 1.0.13

1. 桌面端批次：宽屏三栏播放壳、宽屏播放页、本地文件夹分组、快捷键与全屏、
   资源缓存、响度归一化、Agent 面板、CLI/MCP 完善；完整条目见
   [桌面端功能索引](#33-桌面端-1013)。
2. 正式版一次带齐三平台资产：`soundisle-1.0.13-windows-x64.zip`、`soundisle-android.apk`
   与 `apk-certs.txt`、`soundisle-1.0.13-linux-x64.tar.gz`；后两者由 GitHub Actions
   在打标签后构建，Linux 包附加 sha256。
3. 1.0.13 期间先发过 5 个预发布（`v1.0.13-preview.c71f274` Agent skill、
   `v1.0.13-preview.d4595d4` B 站音源、`v1.0.13-preview.6b86d03` 桌面验收修复、
   `v1.0.13-preview.ecad018` 合并汇总），它们不参与 App 内更新检查；本次正式版在
   这些修复之上补入歌手详情页与桌面界面重构。
5. 修复 FLAC 响度测量崩溃：`Stream.Next()` 只解析帧头，改用 `ParseNext()` 读取完整帧；
   同时补齐 4608 采样块跨读缓冲的残留，并容忍文件尾的多余字节。
6. 宽屏播放详情页改为复用主界面外壳：导航栏、底部播放条和右侧播放列表都保留，
   与 MusicPlayer2 主窗口一致；播放列表按钮、`Ctrl+P` 与播放条按钮共用同一个侧栏。
   窄屏仍保持上滑的全屏页面。
7. CLI/MCP 事件白名单补齐 `settings.changed` 与 `collection.changed`，与 core 实际
   发布的事件一致；`events --type` 不再拒绝 App 已订阅的类型。
8. `download --json` 在 `--wait`、全部跳过与显式拒绝路径也只输出 JSON（错误写成
   `{"error": ...}` 到 stdout），stdout 可被脚本直接解析。
9. 同名下载先核对身份再复用：song id/source 一致或标题/歌手/专辑/时长吻合才复用，
   否则写入 `(1)` 副本；复用任务标记 `reused`，码率按磁盘文件实测，且不再覆盖已有
   歌词/封面。
10. 本地曲库扫描补上 `duration` / `bitrate`：FLAC、Ogg、WAV、MP3 从文件头读取并随
    条目缓存，`library` / `queue` / `history` 的本地歌曲不再恒为 0。
11. 普通歌单只收本地音乐（`source=local`），`favorites` 例外；App 添加入口只列出
    允许的歌单并给出下载提示，CLI/MCP 与 core 使用同一条规则。
12. 引擎自发 idle 不再被当成「外部停止」清空队列：结束位置走正常完成/切歌，桌面端
    仅在 Android 媒体会话确实监听时处理外部停止。
13. 桌面外壳在详情页保持常驻：宽屏不再重复渲染详情页自带的 mini player，改由底部
    播放条统一负责；从播放页点歌手/专辑或「查看下载」时改为在外壳内容区打开，左侧
    导航、右侧队列与底部播放条不再被整页覆盖。
14. 桌面播放条细节：音量跨启动记忆（静音不覆盖已保存音量），新增 `-` / `=` 音量
    快捷键并写入快捷键表；进度条悬停时左侧时间实时预览跳转目标并高亮。
15. 新增歌手详情页：照片头图、别名与歌曲/专辑/MV/粉丝统计、“播放热门”与随机播放，
    热门歌曲 / 专辑 / 简介三个分段；网易云走公开歌手接口（资料、50 首热门歌曲、专辑翻页），
    其他音源按名字聚合搜索结果并从歌曲标签推断专辑。播放页的歌手名改为打开该页，
    同时新增 `GET /api/artist`、`GET /api/artist/albums`、CLI `artist` 与 MCP `artist`。
16. 桌面界面重构批次并入本版：顶部改为安静的标题栏与配色快捷入口，歌曲队列有了独立
    侧栏与可对齐的标题行，歌词改为独立全屏页面，详情页在外壳内容区打开而不再整页
    覆盖导航、队列与底部播放条。

### 1.0.12

1. 歌单/排行榜「定位当前歌曲」准星按钮，先按行高估算再精确对齐。
2. 播放页点歌手/专辑改为独立搜索页，返回回到原歌单/专辑/榜单。
3. 播放队列打开时自动滚动到当前歌曲。
4. 设置 → 关于 → 检查更新：请求 GitHub 最新正式 Release，带 10 分钟缓存。
5. 真机验收通过（`2607DRA18C` / Android 16）。

### 1.0.11

1. 设置页新增「开源与反馈」：Star 卡片、仓库、问题反馈、版本发布、开源许可、第三方许可。
2. 「关于 → 声屿」项目简介面板。
3. 第三方许可使用 Flutter `showLicensePage`。

### 1.0.10

1. 播放页循环模式：关闭 / 列表循环 / 单曲循环；随机与循环合并为单一模式按钮。
2. 定时停止支持「播完当前歌曲」；拔出耳机/蓝牙断开自动暂停。
3. 冷启动恢复上次播放（队列、进度、循环、倍速），显式停止会清除快照。
4. 搜索结果支持「播放本组」；队列支持「保存为歌单」。
5. 本地音乐新增排序（最近添加 / 歌曲名 / 歌手 / 专辑）。
6. 下载去重索引：清空下载记录后仍识别已下载；播放页显示「已下载」。
7. 通知栏/锁屏切歌；迷你播放器与播放页左右滑动切歌。

### 1.0.9（UI 打磨 / 验收包）

1. 状态栏/导航栏图标亮度跟随主题；无 AppBar 的页面同样生效。
2. 统一 chip、分段按钮、按钮、进度条与分割线样式；列表圆角与水波纹对齐。
3. 播放页歌词固定行高、精确居中、上下渐隐，拖动时暂停自动滚动。
4. 迷你播放器顶部细边框、浅色阴影、主题色进度条与尺寸动画。
5. 加载骨架呼吸式淡入淡出；Android 原生启动背景使用主题色。
6. 修复 Android 13+ 媒体通知不出现（资源压缩误删 `audio_service_*` 图标）。
7. 修复「停止播放」后通知栏残留媒体卡片（桥接层 `stopForeground(REMOVE)`）。

### 1.0.8

1. 浅色主题与「跟随系统 / 浅色 / 深色」切换。
2. 媒体通知常驻，暂停保留、不可误划；队列内可「停止播放」。
3. 关于页可发送测试通知，直达媒体通知渠道设置。
4. 切后台/划掉任务后本地核心不再自行停止，后台播放与通知保留。

### 1.0.7

1. 搜索请求带代次：旧响应不会覆盖新关键词。
2. 播放请求带当前歌曲校验：快速连点以后点的歌曲为准。
3. 加载状态只在仍对应当前歌曲时结束。

### 1.0.6

1. 下载/补全全部结束后停止 2 秒轮询。
2. 轮询加锁，单次请求变慢时不会叠加并发请求。

### 1.0.5

1. 重复点下载、整张专辑下载时跳过已存在或在队列中的歌曲。
2. 提示「已加入 N 首，M 首已存在」。

### 1.0.4

1. 本地音乐支持多关键词搜索（歌名/歌手/专辑/文件名）。
2. 下载页「补全全部歌词/封面」。
3. 已导出的音频与侧车在大小一致时不再重写。

### 1.0.3

1. 下载完成自动保存 `.lrc` 与 `.cover.*`，Android 导出/导入同步处理侧车。
2. 修复资源压缩误删通知小图标（`res/raw/keep.xml`）。
3. 关于页显示在途通知数量。

### 1.0.2

1. 4 个签名 secret 通过 `gh secret set` 写入仓库；推 tag 后 CI 产出预发布
   `v1.0.2-android.18`，含 `soundisle-android.apk` 与 `apk-certs.txt`。
2. APK 校验：`1.0.2 (3)`、仅 `arm64-v8a`、签名 SHA-256 `B9:33:E6:…:7E:C2:23`。
3. 从 1.0.1 升级需先卸载一次（签名更换），之后可直接覆盖。

## 3. 功能与修复索引

### 3.1 Android 1.0.2–1.0.9

| 编号    | 内容                                                                 | 位置                                                                 |
| ------- | -------------------------------------------------------------------- | -------------------------------------------------------------------- |
| BUG-101 | 本地音源 `unknown source: local`                                     | `backend/internal/api/stream.go`、`stream_local_test.go`             |
| BUG-102 | 统一 release 签名，CI 通过 secrets 注入                              | `app/android/app/build.gradle.kts`、`docs/signing.md`                |
| BUG-103 | 专用单色通知图标、暂停保留通知、关于页可查通知状态                   | `ic_stat_soundisle.xml`、`main.dart`、`MainActivity.kt`              |
| BUG-104 | 「换一批」只刷新推荐区                                               | `app/lib/ui/pages/home_page.dart`                                    |
| 新增-04 | 点歌直接滑入播放页，可在设置关闭                                     | `player_route.dart`、`song_tile.dart`、`app_state.dart`              |
| 新增-05 | 下载历史持久化、中断任务可重试、`.part` 暂存避免半截文件             | `backend/internal/api/downloads.go`                                  |
| 新增-07 | 下载断点续传（HTTP Range），`.part` 暂存与自动清理                   | `backend/internal/api/downloads.go`、`downloads_resume_test.go`      |
| 新增-06 | 播放页倍速（0.75~2.0x）与定时停止（15/30/60 分钟）                   | `player_controller.dart`、`player_page.dart`                         |
| 新增-08 | 从系统 `Music/声屿` 导入已导出歌曲（MediaStore + 权限）              | `MainActivity.kt`、`storage_bridge.dart`、`library_page.dart`        |
| 新增-09 | 播放队列支持长按拖动排序                                             | `player_controller.dart`、`player_page.dart`                         |
| 新增-10 | 首页「最近播放」横滑卡片，本地持久化                                 | `app_state.dart`、`home_page.dart`、`player_controller.dart`         |
| 新增-11 | 本地音乐多选：全选、批量加入队列/歌单、批量删除                      | `library_page.dart`、`api_client.dart`、`library.go`                 |
| 新增-12 | 本地音乐按歌手/专辑分组，分组可展开与整组播放                        | `local_grouping.dart`、`library_page.dart`                           |
| BUG-105 | Release 资源压缩误删通知小图标，媒体通知完全不显示                   | `app/android/app/src/main/res/raw/keep.xml`、`AndroidManifest.xml`   |
| 新增-13 | 下载自动保存 `.lrc` 与 `.cover.*`；本地播放可读侧车文件；导出/导入一并处理 | `downloads.go`、`library.go`、`MainActivity.kt`                      |
| 新增-14 | 旧下载缺歌词/封面可单曲补全，也可一键补全全部缺失资源                | `downloads.go`、`library_page.dart`、`api_client.dart`               |
| 新增-15 | 本地音乐支持关键词搜索，多个关键词按「且」匹配                       | `local_grouping.dart`、`library_page.dart`                           |
| 新增-16 | 每次启动不再重写 `Music/声屿` 中未变化的音频与侧车文件               | `MainActivity.kt`                                                    |
| 新增-17 | 重复点下载/整张专辑下载时跳过已在本地或队列中的歌曲                  | `downloads.go`、`server.go`、`app_state.dart`                        |
| 新增-18 | 空闲时停止下载轮询，避免每 2 秒唤醒 CPU 与请求本地接口               | `app_state.dart`                                                     |
| 新增-19 | 快速连续搜索/点歌时，较早的慢响应不再覆盖较新的结果                  | `search_page.dart`、`player_controller.dart`                         |
| BUG-107 | 切后台/划掉任务时本地核心被停掉，后台播放与媒体通知一起消失          | `app/lib/main.dart`、`player_controller.dart`                        |
| 新增-20 | 浅色主题，设置页可切换「跟随系统 / 浅色 / 深色」                     | `theme.dart`、`app.dart`、`settings_page.dart` 及各页面              |
| 新增-21 | 媒体通知常驻：暂停保留、不可误划，队列内可「停止播放」移除           | `main.dart`、`player_controller.dart`、`player_page.dart`            |
| 新增-22 | 关于页可发送测试通知、直达媒体通知渠道设置，便于排查通知问题         | `MainActivity.kt`、`permissions.dart`、`settings_page.dart`          |
| 构建    | Android 只出 arm64-v8a 单包（Flutter + 插件 ABI 一并裁剪）           | `build.gradle.kts`、`build_mobile_core.sh`、CI                       |

### 3.2 Android 1.0.10–1.0.12

| 版本   | 内容                                                                 |
| ------ | -------------------------------------------------------------------- |
| 1.0.10 | 循环/随机合并为单一模式按钮，关闭随机时恢复原队列顺序                 |
| 1.0.10 | 定时停止「播完当前歌曲」；断耳机/蓝牙自动暂停                         |
| 1.0.10 | 冷启动恢复队列、当前歌、进度、循环与倍速；显式停止清除快照             |
| 1.0.10 | 搜索分组「播放本组」；队列「保存为歌单」                               |
| 1.0.10 | 搜索历史单条删除；记住勾选音源                                         |
| 1.0.10 | 本地音乐排序（最近添加/歌曲名/歌手/专辑），分组内同样生效             |
| 1.0.10 | 下载去重索引、播放页「已下载」徽标；本地歌曲编辑元信息与补全资源       |
| 1.0.10 | 通知栏/锁屏切歌；迷你播放器与播放页左右滑动切歌                       |
| 1.0.10 | 修复首页「全部歌单」空列表；逐字歌词重复成行；本地出声后按钮仍转圈     |
| 1.0.11 | 设置页「开源与反馈」；关于页项目简介；第三方许可页                     |
| 1.0.12 | 歌单/排行榜定位当前歌曲；播放页点歌手/专辑独立搜索并返回原列表         |
| 1.0.12 | 队列打开自动定位当前歌曲；设置页检查更新（10 分钟缓存）               |

### 3.3 桌面端 1.0.13

| 编号    | 内容                                                                 | 位置                                                                 |
| ------- | -------------------------------------------------------------------- | -------------------------------------------------------------------- |
| 桌面-01 | Linux 桌面布局：常驻 NavigationRail、内容区嵌套路由、居中限宽、两列列表与双栏播放页 | `app_shell.dart`、`responsive.dart`、各页面、`my_application.cc`      |
| 桌面-02 | 桌面交互：键盘快捷键（播放/切歌/搜索/切页/返回）、卡片悬停与右键歌曲菜单 | `desktop_shortcuts.dart`、`song_tile.dart`、`common.dart`、`settings_page.dart` |
| 桌面-03 | 本地音乐目录：音乐库/下载中心/设置内直接打开目录，本地歌曲右键定位文件 | `platform_actions.dart`、`library_page.dart`、`downloads_page.dart`、`settings_page.dart`、`song_tile.dart` |
| 桌面-04 | 桌面公共音乐目录：新下载默认 `~/Music/声屿`，自动扫描 `~/Music`，旧私有下载目录继续可读可播 | `local_roots.go`、`state.go`、`library.go`、`stream.go`                |
| 桌面-05 | 设置页用系统文件夹选择器修改下载目录，选中目录同时作为扫描根；拒绝磁盘根目录与用户主目录 | `settings_page.dart`、`local_roots.go`、`state.go`                     |
| 桌面-06 | 窗口重新获得焦点时自动刷新本地库，30 秒节流避免频繁全量扫描           | `app_shell.dart`、`app_state.dart`                                   |
| 桌面-07 | core 启动写发现文件 `~/.local/state/soundisle/core.json`，退出自动删除；新增 `soundisle-cli` 与 `soundisle mcp` | `main.go`、`internal/corepath`、`cmd/soundisle-cli`                    |
| 桌面-08 | 搜索按歌手/版本/时长/码率稳定排序，新增 `quality=studio`；下载跨音源回退严格校验，拒绝 Live/Remix/翻唱/铃声/错误时长 | `ranking.go`、`service.go`、`stream.go`、`downloads.go`               |
| 桌面-09 | core 中转播放控制：桌面 App 心跳上报歌曲/进度/音量，CLI 与 MCP 可 play/pause/toggle/next/previous/seek/volume；App 未连接时明确失败 | `player.go`、`player_bridge.dart`、`cmd/soundisle-cli/player.go`、`mcp.go` |
| 桌面-10 | Linux 注册 MPRIS：桌面媒体键、GNOME/KDE 媒体控件与 `playerctl` 可读取并控制播放 | `mpris_service.dart`、`main.dart`                                    |
| 桌面-11 | 稳定 HTTP 接口：`/api/v1` 前缀别名、`GET /api/v1/version` 与 `/api/v1/openapi.json`，health 返回 `apiVersion` | `server.go`、`openapi.json`、`openapi_test.go`                        |
| 桌面-12 | 歌单 agent 接口：`soundisle playlists` 与 MCP `playlists` 覆盖列表/查看/新建/重命名/删除/加歌/移歌 | `playlists.go`、`api.go`、`mcp.go`                                    |
| 桌面-13 | 队列 agent 接口：`GET /api/queue` 与 replace/append/insert/remove/jump/next/previous，CLI `queue`/`play` 与 MCP 同步；空闲时也能从零开始播放 | `player.go`、`queue.go`、`player_bridge.dart`、`mcp.go`               |
| 桌面-14 | MPRIS 补全：`OpenUri`、`TrackList`、Stopped 后从队列恢复、`LoopStatus=Playlist` 生效 | `mpris_service.dart`、`player_controller.dart`                        |
| 桌面-15 | 下载音质与试听标记：`minBitrate` 硬下限、`preferLossless` 优先无损、搜索结果 `extra.preview`、严格模式拒绝试听片段 | `stream.go`、`downloads.go`、`ranking.go`、`server.go`、`queue.go`    |
| 桌面-16 | 事件推送：`GET /api/events`（SSE）与 `/api/events/recent`（JSON 长轮询），带 `seq` 续传 | `events.go`、`downloads.go`、`player.go`、`cmd/soundisle-cli/events.go`、`mcp.go` |
| 桌面-17 | 曲库去重：按归一化歌手+歌名分组，保留无损/更大文件，默认 dry run；`library dedupe --apply` 改名为 `*.dup` | `library_cleanup.go`、`server.go`、`api.go`、`main.go`、`mcp.go`        |
| 桌面-18 | agent 补齐设置与发现：CLI/MCP 新增 `settings` 与 `discover`；`downloads` 支持 cancel/retry/repair | `settings.go`、`discover.go`、`api.go`、`main.go`、`mcp.go`            |
| 桌面-19 | 本地曲目编辑：`library meta` 合并覆盖标题/歌手/专辑，`library complete` 从在线匹配补封面/歌词 | `library_edit.go`、`api.go`、`main.go`、`mcp.go`                       |
| 桌面-20 | 随机播放 agent 控制：`queue shuffle` 经 App `PlayerBridge` 应用，CLI/MCP 与 App/MPRIS 状态同步 | `player.go`、`player_bridge.dart`、`queue.go`、`mcp.go`               |
| 桌面-21 | 合并预发布：Android 与 Linux workflow 调用 `scripts/publish_prerelease.sh` 汇总 APK、证书、Linux tar.gz 与 sha256 | `scripts/publish_prerelease.sh`、`android.yml`、`linux.yml`            |
| 桌面-22 | Linux 默认走 XWayland：Wayland 分数缩放下 GTK 协商 GL 帧会卡十几秒；`SOUNDISLE_WAYLAND=1` 切回原生 Wayland | `app/linux/runner/main.cc`                                            |
| 桌面-23 | Linux 打包单字体 CJK 回退（Droid Sans Fallback，4MB），避免 fontconfig 反复打开多个 Noto CJK `.ttc` | `main.dart`、`theme.dart`、`build_linux.sh`、`app/linux/assets/fonts/` |
| 桌面-24 | 队列重复歌曲：`next`/`previous`/移除当前项改为按显式索引切换           | `player_controller.dart`、`loading_state_test.dart`                   |
| 桌面-25 | 本地文件错播：App 不再把 `file`/`http(s)` 当远程流交给 core；MPRIS 封面改用只读 CoverToken | `player_controller.dart`、`stream.go`、`mpris_service.dart`、`server.go` |
| 桌面-26 | B 站元信息清洗（已被桌面-41 取代）                                     | `bilibili_meta.go`、`provider.go`、`service.go`                      |
| 桌面-27 | agent skill：意图到工具的选择、song 对象传递、下载校验等写成内置 skill；`soundisle skill` 打印/安装 | `skill.go`、`skilldata/SKILL.md`、`mcp.go`、`build_linux.sh`           |
| 桌面-28 | agent 能力收口：MCP `resources` 暴露 skill；`library trash` 可恢复隔离；`doctor` 自检 | `mcp.go`、`doctor.go`、`library_cleanup.go`、`main.go`、`agent_tools_test.go` |
| 桌面-29 | B 站元信息二次打磨（已被桌面-41 取代）                                 | `bilibili_meta.go`、`ranking.go`、`player_page.dart`、`SKILL.md`、`agent-cli.md` |
| 桌面-30 | Windows 桌面端：`build_windows.ps1` 编译 core/CLI、Flutter release 并打包 zip；CI 在 `windows-latest` 构建与测试 | `scripts/build_windows.ps1`、`.github/workflows/windows.yml`、`app/windows/**` |
| 桌面-31 | Windows 兼容修复：`file:///C:/…` 与 `file:C:%5C…` 统一解析；Go 测试改用临时目录并兼容 CRLF | `stream.go`、`stream_local_test.go`、`skill_test.go`、`corepath_test.go`、`agent_tools_test.go` |
| 桌面-32 | 父进程看门狗：桌面 App 传 `--parent-pid`，App 退出后 core 在 2 秒内退出并删除 `core.json` | `main.go`、`parent_watch.go`、`parent_windows.go`、`backend.dart`、`main.dart` |
| 桌面-33 | Windows 桌面细节：命名互斥量保证单实例；`docs/windows-verification.md` 记录构建与冒烟清单 | `main.cpp`、`docs/windows-verification.md`、`README.md`               |
| 桌面-34 | 窗口状态记忆：大小/位置/最大化写入 `HKCU\Software\Soundisle\Window`，越界时回退 1280×720 | `window_state.h`、`window_state.cpp`、`flutter_window.cpp`、`main.cpp` |
| 桌面-35 | 检查更新识别桌面资产：Release 同时解析 APK、Windows zip 与 Linux tar.gz | `update_checker.dart`、`settings_page.dart`、`update_checker_test.dart` |
| 桌面-36 | 桌面宽屏播放壳：左侧导航 + 内容 + 右侧可收起队列，底部整条播放控制栏；`Ctrl+P` 切换队列并持久化 | `app_shell.dart`、`desktop_player_bar.dart`、`play_queue_panel.dart`、`desktop_shortcuts.dart`、`app_state.dart`、`player_controller.dart` |
| 桌面-37 | 宽屏播放页：左侧封面与控制，右侧常驻歌词；歌词时间轴 ±0.5 秒微调并持久化 | `player_page.dart`、`player_controller.dart`、`lyric_offset_test.dart` |
| 桌面-38 | 本地音乐按文件夹分组：与歌曲/歌手/专辑并列，兼容 `C:\…`、`file://` 与 `content://` | `local_grouping.dart`、`library_page.dart`、`local_grouping_test.dart` |
| 桌面-39 | 修复本地音乐中文乱码：GBK 声明为 ISO-8859-1 的 ID3v2.3 标签按 GB18030/Big5 还原 | `text_encoding.go`、`library.go`、`player_controller.dart`、`app_state.dart`、`main.dart` |
| 桌面-40 | 默认音量改为 60%，音量收敛到 0–1，取消静音回到上一次可听音量             | `player_controller.dart`、`desktop_player_bar.dart`、`loading_state_test.dart` |
| 桌面-41 | B 站不再解析标题猜歌手；下载前必须填写真实歌名/歌手并标记 `extra.meta_confirmed=true` | `bilibili_meta.go`、`server.go`、`song_tile.dart`、`bilibili_meta_dialog.dart`、`SKILL.md`、`agent-cli.md` |
| 桌面-42 | 播放页返回崩溃缓解：模糊封面 512px 解码、去掉跨路由 Hero、歌词滚动加 `mounted` 保护 | `player_page.dart`、`cover_art.dart`、`mini_player.dart`、`playlist_page.dart`、`toplists_page.dart`、`collection_page.dart` |
| 桌面-43 | 真正全屏与快捷键可发现性：F11 无边框全屏、Esc 先退出；`HardwareKeyboard` 全局监听；任意页面 `?`/F1 打开快捷键表 | `flutter_window.cpp`、`my_application.cc`、`window_actions.dart`、`desktop_shortcuts.dart`、`desktop_player_bar.dart`、`player_page.dart` |
| 桌面-44 | 指针交互统一：可点击行、卡片、侧栏 tab 与队列行统一 `SystemMouseCursors.click` | `common.dart`、`app_shell.dart`、`song_tile.dart`、`playlists_page.dart`、`toplists_page.dart`、`desktop_player_bar.dart`、`play_queue_panel.dart` |
| 桌面-45 | `playlists add` 严格匹配：查询词必须全部命中歌名/歌手/专辑，否则报错并提示 `--song-json` | `playlists.go`、`mcp.go`、`local_search.go`                            |
| 桌面-46 | 歌单加入本地优先：`playlists add` 与 MCP 先查本地曲库，`--source local\|online\|qq` 可覆盖 | `playlists.go`、`mcp.go`、`local_search.go`、`main.go`                |
| 桌面-47 | 下载格式嗅探：按文件头识别 Ogg/FLAC/WAV/APE/WV/MP4，修正扩展名与 `lossless`；任务快照带目标目录 | `downloads.go`、`format.go`、`downloads_test.go`、`assets_test.go`    |
| 桌面-48 | 歌词/封面默认写入应用私有缓存，音乐目录保持只有音频；可开启「同时导出到音乐目录」 | `assets.go`、`state.go`、`downloads.go`、`library.go`、`library_cleanup.go`、`settings_page.dart` |
| 桌面-49 | 响度归一化：`off`/`track`/`album` 三档与 -18~-12 LUFS 目标；core 纯 Go 按 ITU-R BS.1770 测积分响度并缓存，按「只衰减、峰值留 1.5 dB」给增益 | `loudness.go`、`state.go`、`server.go`、`player_controller.dart`、`settings_page.dart`、`loudness_test.go` |
| 桌面-50 | 设置与歌单跨进程同步：core 发布 `collection.changed`/`settings.changed` 事件，App 长轮询并在恢复前台时刷新 | `server.go`、`api_client.dart`、`app_state.dart`、`app_shell.dart`    |
| 桌面-51 | 侧栏底部新增 Agent 与快捷键入口：Agent 弹窗提供可复制的 MCP 配置、CLI 与 skill 安装命令 | `app_shell.dart`、`agent_access_dialog.dart`、`desktop_shortcuts.dart` |
| 桌面-52 | 换源播放显示实际曲目：后端返回 `fallbackCover` 与 `resolvedCover`，UI 显示真实歌名/歌手/封面与来源 | `stream.go`、`server.go`、`api_client.dart`、`player_controller.dart`、`player_page.dart` |
| 桌面-53 | B 站下载预检接入全部入口（播放页、歌单、排行榜、收藏、歌曲菜单）       | `bilibili_meta_dialog.dart`、`player_page.dart`、`playlist_page.dart`、`toplists_page.dart`、`collection_page.dart` |
| 桌面-54 | 交互修正：快捷键帮助不可叠加且 Esc 先关弹窗；SnackBar 可抬升到桌面播放条/迷你播放器之上 | `desktop_shortcuts.dart`、`common.dart`、`desktop_player_bar.dart`、`mini_player.dart` |
| 桌面-55 | 歌手详情页：照片头图与统计、播放热门/随机、热门歌曲/专辑/简介分段；网易云公开歌手接口（资料、热门歌曲、专辑翻页），其他音源按名聚合并从歌曲标签推断专辑 | `artist.go`、`artist_netease.go`、`server.go`、`openapi.json`、`artist_page.dart`、`models.dart`、`api_client.dart`、`player_page.dart`、`api.go`、`main.go`、`mcp.go`、`SKILL.md` |
