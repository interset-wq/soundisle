# 路线图

> 更新时间：2026-12-16
> 历史发布记录与功能索引见 [`changelog.md`](changelog.md)，本文只保留现状与计划。

平台推进顺序：**Android → Linux → Windows**。当前重点是把 Windows 桌面端验收收口；
Linux 已能构建运行，但暂停继续推进与发布。

## 1. 当前状态

| 平台      | 状态                                                                                   |
| --------- | -------------------------------------------------------------------------------------- |
| Windows   | `1.0.13+14` 已作为正式 Release 发布（Windows x64 / Android / Linux 资产齐全）          |
| Android   | `1.0.13` 已随正式 Release 出 APK（arm64-v8a），待真机回归                              |
| Linux     | 可构建、可运行：三栏布局、CLI/MCP、MPRIS 均可用；暂停推进与作为 Release 资产发布        |
| iOS/macOS | 未开始；暂无构建与验收文档                                                              |

## 2. 下一步

1. **Windows 验收修复（P0）**：只处理验收暴露的问题，不提前塞新功能。
2. **CLI/MCP 队列易用性（已完成，待发布）**：`queue set` 原位替换、批量 `--songs-json`、
   多索引删除、零基索引展示与编辑后回显均已实现；下一个版本发布时补 changelog，
   Android 需随 core 改动重建 gomobile AAR。
3. **无头播放（已完成，待发布）**：`soundisle-core --headless` 让 core 自己解码出声，
   队列/循环/随机与桌面 App 同一套语义；纯 Go 解码 mp3/flac/wav/ogg，其余容器用系统
   `ffmpeg` 转 PCM。发布前需真机（无声卡、仅 ALSA）验证并补 changelog。
4. **回归与打包**：修复完成后重建 Windows zip，Go 测试、Flutter analyze/test 全绿再交付；
   发布统一打 `v<version>-<build>` tag（例如 `v1.0.14-15`），不再发预发布版本，三个平台的
   安装包由 CI 汇总到同一个 Release。
5. **文档同步**：功能变化写入 `changelog.md`；`testing-guide.md` 只维护当前用例，不按版本追加。

## 3. 待评估

| 优先级 | 候选                               | 说明                                                                 |
| ------ | ---------------------------------- | -------------------------------------------------------------------- |
| P1     | Windows 验收反馈                   | 下午统一验收后按问题清单处理                                          |
| P2     | Android 跟随回归                   | 仅当桌面改动触及共用代码（core API、播放控制器、设置结构）时          |
| P3     | AAC / m4a 响度测量                 | 播放侧已可用系统 `ffmpeg` 回退解码；响度测量仍无纯 Go AAC 解码器，接口继续返回 `measured:false` |
| P3     | Windows 系统媒体控件（SMTC）       | 任务栏媒体浮层、锁屏与全局媒体键；窗口内快捷键已可用                  |
| 暂缓   | Linux 打包与发布                   | 按当前决定只处理 Windows；Linux 代码保持可编译                       |
| 暂缓   | iOS / macOS 真机验收               | Android、Linux、Windows 收口后再启动                                  |

## 4. 明确不做（本期）

- 不做账号体系、不做云同步；
- 不改音乐源实现，继续跟随上游 `music-lib`；
- 不引入 SQLite，继续用 JSON 持久化；
- 桌面端允许 cgo（无头播放的 Linux/ALSA 后端）；gomobile 与 Android 的构建路径不引入 cgo；
- 不再为 32 位设备与 x86_64 模拟器出包。
