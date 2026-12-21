# 更新日志

本文件记录用户可见与发布流程相关的变化；版本号与 `app/pubspec.yaml` 一致。

## 未发布

- CI 拆分：分支推送只运行检查工作流，平台工作流仅在标签推送或 `workflow_dispatch` 时构建产物。
- 修复 Windows 工作流校验和步骤找不到归档文件、修复 `update.json` 被错误上传为 `next.json` 的问题。
- 修复 Windows 上 `soundisle-cli doctor` 找不到同目录 `soundisle-core.exe` 的问题。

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
