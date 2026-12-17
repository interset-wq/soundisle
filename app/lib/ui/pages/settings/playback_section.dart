import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_state.dart';
import '../../../core/player_controller.dart';
import '../../widgets/common.dart';
import 'settings_widgets.dart';

/// 播放：响度归一化、均衡器与定时关闭。桌面核心负责实时补偿，移动端暂不支持。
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
          const SizedBox(height: 18),
          const _EqCard(),
          const SizedBox(height: 18),
          const _CrossfadeCard(),
          const SizedBox(height: 18),
          const _SleepTimerCard(),
        ],
        const SizedBox(height: 24),
      ],
    );
  }
}

/// 均衡器：mpv af 链上的预设（与响度归一化共存）。
class _EqCard extends StatelessWidget {
  const _EqCard();

  static const _labels = <String, String>{
    'off': '关闭',
    'pop': '流行',
    'rock': '摇滚',
    'classical': '古典',
    'jazz': '爵士',
    'bass': '低音增强',
    'vocal': '人声',
  };

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final preset = player.eqPreset;
    return SettingsSectionCard(
      title: '均衡器',
      subtitle: '十段预设，播放时实时生效；与响度归一化可以同时开启',
      children: [
        SettingsRow(
          title: '音效预设',
          subtitle: preset == PlayerController.eqOff
              ? '原声输出，不改频率响应'
              : '当前：${_labels[preset] ?? preset}',
          trailing: SettingsSegmented<String>(
            segments: [
              for (final entry in _labels.entries)
                SettingsSegment(entry.key, entry.value),
            ],
            value: _labels.containsKey(preset) ? preset : 'off',
            onChanged: (value) => player.setEqPreset(value),
          ),
        ),
      ],
    );
  }
}

/// 交叉淡入淡出：曲尾提前在第二个引擎上预加载下一首，两台引擎音量交叉。
/// 关闭时保持原来的直接切换。
class _CrossfadeCard extends StatelessWidget {
  const _CrossfadeCard();

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final seconds = player.crossfadeSeconds;
    return SettingsSectionCard(
      title: '交叉淡入淡出',
      subtitle: '歌曲自然播完前提前让下一首淡入，衔接更顺滑；手动切歌与暂停不受影响',
      children: [
        SettingsRow(
          title: '重叠时长',
          subtitle: seconds == 0 ? '关闭：播完瞬间直接切换' : '曲尾最后 $seconds 秒两首歌重叠播放',
          trailing: SettingsSegmented<String>(
            segments: const [
              SettingsSegment('0', '关闭'),
              SettingsSegment('3', '3秒'),
              SettingsSegment('6', '6秒'),
              SettingsSegment('9', '9秒'),
            ],
            value: '$seconds',
            onChanged: (key) =>
                player.setCrossfadeSeconds(int.tryParse(key) ?? 0),
          ),
        ),
      ],
    );
  }
}

/// 定时关闭：倒计时或播完当前曲后暂停，倒计时到点先淡出再暂停。
class _SleepTimerCard extends StatelessWidget {
  const _SleepTimerCard();

  static const _choices = [
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(minutes: 60),
    Duration(minutes: 90),
  ];

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    String value;
    String subtitle;
    if (player.sleepAfterCurrent) {
      value = 'track';
      subtitle = '当前曲目播完后暂停';
    } else if (player.sleepRemaining != null) {
      final left = player.sleepRemaining!;
      final minutes = left.inMinutes;
      value = 'countdown';
      subtitle = left.inSeconds > 0
          ? '还剩 ${minutes > 0 ? '$minutes 分钟' : '${left.inSeconds} 秒'}后淡出并暂停'
          : '即将暂停';
    } else {
      value = 'off';
      subtitle = '到点后先淡出音量再暂停';
    }
    return SettingsSectionCard(
      title: '定时关闭',
      subtitle: '睡前听歌不用管它',
      children: [
        SettingsRow(
          title: '停止播放',
          subtitle: subtitle,
          trailing: SettingsSegmented<String>(
            segments: const [
              SettingsSegment('off', '关闭'),
              SettingsSegment('15', '15分'),
              SettingsSegment('30', '30分'),
              SettingsSegment('60', '60分'),
              SettingsSegment('track', '本曲后'),
            ],
            value: value,
            onChanged: (key) {
              switch (key) {
                case 'off':
                  player.setSleepTimer(null);
                  player.setSleepAfterCurrent(false);
                case 'track':
                  player.setSleepTimer(null);
                  player.setSleepAfterCurrent(true);
                default:
                  player.setSleepAfterCurrent(false);
                  player.setSleepTimer(
                    _choices.firstWhere((d) => d.inMinutes.toString() == key),
                  );
              }
            },
          ),
        ),
      ],
    );
  }
}

/// 桌面：键盘与窗口相关的入口。只在桌面平台出现。
