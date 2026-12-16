# Windows 桌面端验收清单

产物：`dist/soundisle-<version>-windows-x64.zip`，解压后运行 `soundisle.exe`。
包内已经包含 `soundisle-core.exe`、`soundisle-cli.exe`、agent skill 与 libmpv，无需安装额外运行库。

数据目录：`%APPDATA%\app.soundisle\Soundisle\soundisle`
发现文件：`%APPDATA%\soundisle\core.json`（App 退出后自动删除）
默认下载目录：`%USERPROFILE%\Music\声屿`

## 1. 环境要求

- Windows 10/11 x64
- 构建：Flutter 3.47+、Go 1.26+、Visual Studio 2022（含「使用 C++ 的桌面开发」）
- 运行：无额外依赖（音频由随包 `libmpv-2.dll` 提供）

## 2. 构建

```powershell
# 一条命令：编译 core/CLI → Flutter release → 打包 zip
.\scripts\build_windows.ps1
```

产物位置：

```text
dist/soundisle-<version>-windows-x64.zip
app/build/windows/x64/runner/Release/    # 可直接运行
```

开发调试也可以先运行脚本生成 core，再 `cd app; flutter run -d windows`。
App 会依次在可执行文件目录、`backend/bin` 查找 core，也可以设置 `SOUNDISLE_BACKEND`。

## 3. 冒烟清单

| 编号 | 关注点 | 验收方式 |
| --- | --- | --- |
| WIN-01 | 构建产物完整 | zip 内含 `soundisle.exe`、`soundisle-core.exe`、`soundisle-cli.exe`、`libmpv-2.dll`、`data/skills/soundisle/SKILL.md` |
| WIN-02 | App 能启动并拉起 core | 双击 `soundisle.exe`，`%APPDATA%\soundisle\core.json` 出现且 `managedBy=app` |
| WIN-03 | CLI 能发现并复用 core | `soundisle-cli status` 显示 core/api/base URL/pid；`doctor` 无 failure |
| WIN-04 | 本地曲库扫描 | 把音频放进 `%USERPROFILE%\Music`，音乐库「本地 → 重新扫描」应能入库 |
| WIN-05 | 本地播放 | 播放本地歌曲，`soundisle-cli player` 显示 `playing` 且 `position` 持续前进 |
| WIN-06 | 播放控制 | `player pause/toggle/next/previous/seek/volume` 生效，音量重启后保持 |
| WIN-07 | 在线搜索与下载 | 搜索任意歌曲并下载，文件落在 `Music\声屿`；歌词/封面默认进应用缓存，开启「同时导出到音乐目录」后出现在音频旁 |
| WIN-08 | 文件夹与文件定位 | 音乐库/下载中心/设置里的目录按钮能打开资源管理器；本地歌曲右键可定位文件 |
| WIN-09 | 主题与布局 | 宽窗口使用左侧 NavigationRail；浅色/深色/跟随系统切换正常 |
| WIN-10 | 关闭清理 | 关闭窗口后 `soundisle.exe` 与 `soundisle-core.exe` 都退出，`core.json` 删除 |
| WIN-11 | 强制结束清理 | 任务管理器结束 App 后 2 秒内 core 自行退出，`core.json` 删除 |
| WIN-12 | 单实例 | 已运行时再次双击 `soundisle.exe`，只恢复已有窗口，不产生第二个 core |
| WIN-13 | 窗口状态记忆 | 调整窗口大小/位置或最大化后关闭，重新启动应恢复原样；模拟显示器变化（把保存的坐标改到屏幕外）时回退到 1280×720 |
| WIN-14 | 无头模式 | 不启动 App，直接运行 `soundisle-core.exe --headless`：`soundisle-cli player` 显示 `playing`，本机能听到声音；`queue replace` / `next` / `seek` 与 App 行为一致；`player --json` 的 `error` 为空；播放 m4a 时未装 ffmpeg 应给出明确错误而不是静默 |

## 4. 已验证记录

2026-12-09，Windows 11 26H2，Flutter 3.50.2 / Go 1.26.5，`1.0.13+14`：

- `scripts/build_windows.ps1` 成功，产物 `soundisle-1.0.13-windows-x64.zip`（27.16 MB）；
- WIN-01/02/03 通过：zip 资产齐全，App 启动后 core 注册到 `%APPDATA%\soundisle\core.json`，
  `doctor` 输出 `9 ok, 1 warning, 0 failure`（warning 为未配置 Cookie）；
- WIN-04/05/06 通过：识别 245 首本地歌，播放《花灯游》时进度从 `0:03` 推进到 `0:08`，停止与音量控制正常；
- WIN-07 通过：`soundisle-cli search "花灯游"` 返回 QQ/咪咕等多源结果；`download` 任务从 `waiting`
  变为 `done`，`Music\声屿` 下生成 `.mp3`（该次记录早于资源缓存改造：1.0.13 起歌词/封面
  默认进应用缓存，只有开启「同时导出到音乐目录」才写回音频旁）；
- WIN-10/11 通过：正常关闭与任务管理器强制结束两种路径下，core 均在数秒内退出并删除发现文件；
- WIN-12 通过：已运行时再次双击 `soundisle.exe`，第二个进程立即退出，只保留一个窗口与一个 core；
- WIN-13 通过：`SetWindowPos` 调整为 300,200 / 1000×640 后关闭，重启恢复到同一矩形；最大化关闭后
  重启 `showCmd` 仍为 `SW_SHOWMAXIMIZED`；把注册表坐标改成 (20000,20000) 后重启回退到 10,10 / 1280×720；
- `flutter test` 90 项通过；Go 测试在 Windows 上全部通过（含新增的父进程看门狗测试）。

WIN-08/09 仍需在真实桌面会话中手工确认（文件管理器定位、主题与宽屏布局）。

## 5. 已知限制

- 尚未接入系统媒体控件（SMTC）：任务栏媒体浮层、锁屏与全局媒体键暂不可用；
  窗口内的媒体键与快捷键正常。
- 只提供 zip 便携包，没有 MSIX / 安装器；升级需手动解压覆盖（数据目录不受影响）。
- 仅构建 x64，暂不出 arm64 包。
- 首次启动若没有 `Music` 目录，会自动使用 `%USERPROFILE%\Music` 并在下载时创建。

## 6. 排障

**一直停在「正在启动音乐核心…」**

```powershell
Test-Path "$env:APPDATA\app.soundisle\Soundisle\soundisle"
Test-Path "$env:APPDATA\soundisle\core.json"
Get-Process soundisle-core -ErrorAction SilentlyContinue
```

确认 `soundisle-core.exe` 与 `soundisle.exe` 在同一目录；缺少时重新运行
`.\scripts\build_windows.ps1`，或设置 `SOUNDISLE_BACKEND` 指向 core。

**CLI 找不到 core**

CLI 默认读取 `%APPDATA%\soundisle\core.json`。App 未启动时 CLI 会尝试自行拉起 core，
此时 `managedBy` 为 `cli`；关闭 App 不会影响 CLI 托管的 core。需要隔离环境时可设置
`SOUNDISLE_STATE_DIR` 与 `SOUNDISLE_DATA_DIR`。

**旧版本残留 core 占着端口**

1.0.13 起桌面 App 会传 `--parent-pid`，App 退出后 core 自动退出。若仍遇到旧版残留：

```powershell
Get-Process soundisle-core | Stop-Process -Force
Remove-Item "$env:APPDATA\soundisle\core.json" -Force -ErrorAction SilentlyContinue
```

**窗口大小/位置异常**

窗口状态保存在注册表。删除后下次启动回到默认的 1280×720：

```powershell
Remove-Item "HKCU:\Software\Soundisle\Window" -Recurse -Force
```
