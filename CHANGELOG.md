# 更新日志

本文件记录用户可见与发布流程相关的变化；版本号与 `app/pubspec.yaml` 一致。

## 1.2.1

### 修复

- 设置「关于」简介与项目定位保持一致：agent 友好、本地优先的跨平台音乐播放器与聚合平台，不再声称以 Android 为主。
- 内置 agent skill（`SKILL.md`）改为英文，符合面向 agent 的文档规范。

## 1.2.0

### 工具箱接入代理与批量处理

- 新增 CLI `soundisle-cli tools`：`convert`、`trim`、`extract`、`repair` 默认预览并可 `--apply`，另有 `capabilities`、`inspect`、`jobs`、`cancel`、`retry`、`remove`、`clear`、`repairs`、`rollback`；创建任务的命令支持 `--wait` 与 `--timeout`。
- MCP 新增单一 `tools` 工具，通过 `action` 枚举覆盖能力探测、任务管理、转换、剪辑、视频转音频与编码修复；`events` 新增 `tools.queued|started|progress|done|failed|canceled`，内置 skill 同步更新。
- `openapi.json` 补全 `/api/v1/tools/*` 全部路由与请求/响应结构。
- 音乐库桌面端多选操作栏新增「工具箱」，本地歌曲菜单新增「用工具箱处理」：选择格式转换、编码修复或剪辑后直接切到工具箱并预填所选文件。
- 修复预览/回滚、不覆盖原文件、输出到 `Soundisle/Toolbox` 等约束保持不变；代理可在无界面的情况下通过 MCP 完成转换并拿到输出路径。

## 1.1.0

### 桌面工具箱

- 新增桌面端「工具」页与侧边栏入口（移动端不显示）：格式转换、编码修复、音频剪辑、视频转音频。
- 格式转换支持 mp3 / m4a / flac / wav / ogg，可选码率、采样率与声道；无损目标忽略码率。
- 编码修复先预览后应用：修正 GBK / Big5 乱码文件名及其 `.lrc` / 封面侧车文件、把非 UTF-8 的 `.lrc` 改写为 UTF-8、修正本地标签；不改动音频字节，冲突可选跳过、编号或中止整批，已应用的修复可一键回滚。
- 音频剪辑支持 `mm:ss.mmm` 时间点与拖动选区、0–5 秒淡入淡出，并明确说明按采样精度剪辑。
- 视频转音频支持 mp4 / mkv / mov / flv / webm / ts，多音轨可选，结果沿用容器标题命名以便直接入库。
- 新增媒体任务队列：进度、取消、重试、清除已完成，失败原因区分文件损坏、不支持的格式或编码、缺少 ffmpeg、超时、中断等；任务与结果重启后保留。播放条上方显示进行中任务浮条。
- 启动前探测系统 `ffmpeg` 与可用格式，缺失或无法解码时直接说明原因，不影响播放、搜索与下载。
- 输出默认保存到音乐库的 `Soundisle/Toolbox`；先写临时文件再替换，同名文件自动编号，不覆盖已有文件。

### 目录与兼容

- 桌面端默认下载目录由 `Music/声屿` 改为 `Music/Soundisle`，Android 导出目录同步改为 `Music/Soundisle`；旧 `Music/声屿` 仍会被扫描，导入同时兼容旧目录，现有安装的下载目录设置会自动迁移。
- 新下载与工具输出目录名统一使用英文，界面文案保持中文。

### 发布与构建

- CI 拆分：分支推送只运行检查工作流，平台工作流仅在标签推送或 `workflow_dispatch` 时构建产物。
- 修复 Windows 工作流校验和步骤找不到归档文件、修复 `update.json` 被错误上传为 `next.json` 的问题。
- 修复 Windows 上 `soundisle-cli doctor` 找不到同目录 `soundisle-core.exe` 的问题。
- `scripts/release.sh` 直接在 `main` 上提交版本号、打标签并推送，不再创建发布分支。

## 1.0.15

### 发布与安装

- 新增 Android 通用 APK（`soundisle-android-universal.apk`，包含 arm64-v8a、armeabi-v7a、x86_64），与 arm64 专用包一起发布。
- 发布标签统一为 `vX.Y.Z`，不再使用 `v<version>-<build>` 后缀；`workflow_dispatch` 只上传测试产物，不再创建发布。
- 新增 `scripts/release.sh`：执行发布门禁、自动递增构建号、打标签并推送。
- 发布说明改为从本文件对应版本条目生成。

### 核心与代理

- 核心、CLI 与 App 的版本号统一为 `app/pubspec.yaml` 中的 `X.Y.Z`，`doctor` 与版本接口报告同一版本。
- 内嵌 `music-lib` 升级至 v1.1.2。
- 面向代理的文档与构建脚本注释统一为英文，并补充路线图与内嵌工具需求文档。
