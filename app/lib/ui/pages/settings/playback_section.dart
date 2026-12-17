import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_state.dart';
import '../../widgets/common.dart';
import 'settings_widgets.dart';

/// 播放：响度归一化。桌面核心负责实时补偿，移动端暂不支持。
class PlaybackSection extends StatefulWidget {
  const PlaybackSection({super.key});

  @override
  State<PlaybackSection> createState() => _PlaybackSectionState();
}

class _PlaybackSectionState extends State<PlaybackSection> {
  double? _dragging;

  static bool get _supported => Platform.isWindows || Platform.isLinux;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final target = _dragging ?? app.settings.loudnessTarget;
    final enabled = app.settings.loudnessMode != 'off';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsPaneHeader(
          title: '播放',
          subtitle: '响度归一化让切歌前后的音量保持一致。',
        ),
        const SizedBox(height: 18),
        if (!_supported)
          SettingsSectionCard(
            title: '响度归一化',
            children: [
              SettingsRow(
                title: '此平台暂不支持',
                subtitle: '当前只有 Windows 与 Linux 由本地核心实时补偿音量，移动端会在后续版本接入。',
              ),
            ],
          )
        else ...[
          SettingsSectionCard(
            title: '响度归一化',
            subtitle: '只影响播放，不改文件',
            children: [
              SettingsRow(
                title: '归一化模式',
                subtitle: '按专辑会让同一张专辑内的曲目保持相对音量',
                trailing: SettingsSegmented<String>(
                  segments: const [
                    SettingsSegment('off', '关闭'),
                    SettingsSegment('track', '按曲目'),
                    SettingsSegment('album', '按专辑'),
                  ],
                  value: app.settings.loudnessMode,
                  onChanged: (value) => app.setLoudnessMode(value),
                ),
              ),
              SettingsSliderRow(
                title: '目标响度',
                valueLabel: '${target.toStringAsFixed(0)} LUFS',
                value: target,
                min: -18,
                max: -12,
                divisions: 6,
                hint: enabled
                    ? '流媒体普遍在 -14 LUFS 左右；调低会更响、动态更少'
                    : '关闭模式下不处理，先把上面的模式切到「按曲目」或「按专辑」',
                onChanged: enabled
                    ? (value) => setState(() => _dragging = value)
                    : null,
                onChangeEnd: (value) async {
                  setState(() => _dragging = null);
                  await app.setLoudnessTarget(value);
                  if (context.mounted) showAppSnack(context, '目标响度已更新');
                },
              ),
              const SettingsRow(
                title: '本地文件实时补偿',
                subtitle: '在线歌曲与暂不支持的编码保持原样，不做重采样',
              ),
            ],
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }
}

/// 桌面：键盘与窗口相关的入口。只在桌面平台出现。
