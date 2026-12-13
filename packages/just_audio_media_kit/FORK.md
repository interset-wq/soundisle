# 本地维护说明

这个目录是 [just_audio_media_kit](https://github.com/Pato05/just_audio_media_kit)
的源码副本，`app/pubspec.yaml` 通过 `path: ../packages/just_audio_media_kit`
引用它，不经过 pub.dev。

## 为什么不用 pub.dev 版本

上游长期不活跃，我们需要的 mpv 属性访问已经提了 PR，但短时间内大概率不会合并。
为了让 Windows 端的响度归一化（`af=loudnorm`）等引擎级功能可用，直接把补丁
落在仓库里，保证任何机器 clone 后都能直接构建。

- 上游版本：`2.1.0`（`24409c6`，含 PR #30）
- 补丁来源：<https://github.com/interset-wq/just_audio_media_kit> `9e4e629`
  `feat: expose custom mpv properties via JustAudioMediaKit.setMpvProperty`
- 许可证：Unlicense（public domain），允许修改与再分发

## 补丁内容

- `JustAudioMediaKit.setMpvProperty(key, value)`：设置并记录自定义 mpv 属性；
  对已创建的播放器立即生效，之后新建的播放器也会自动应用。
- `JustAudioMediaKit.mpvProperties`：静态属性表。
- `MediaKitPlayer.setMpvProperty`：转发到 `setProperty`，无 mpv 后端时无操作。

## 同步上游

上游发新版本时，替换 `lib/` 与元数据文件，并保留本文件：

```pwsh
git clone https://github.com/Pato05/just_audio_media_kit temp/just_audio_media_kit
# 对比 temp/ 与 packages/ 的差异，逐个合并 lib/ 中的更新
```

合并后运行 `flutter pub get`、`flutter analyze` 与 `flutter test`，
确认 `JustAudioMediaKit.setMpvProperty` 仍然存在（`app/lib/core/player_controller.dart`
依赖它）。
