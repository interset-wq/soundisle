import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_state.dart';
import '../../../core/player_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'settings_widgets.dart';

/// 播放：响度归一化、均衡器、曲尾衔接与定时关闭。桌面用 mpv 即时处理，
/// Android 响度走衰减补偿、均衡器走系统 AudioEffect。
class PlaybackSection extends StatefulWidget {
  const PlaybackSection({super.key});

  @override
  State<PlaybackSection> createState() => _PlaybackSectionState();
}

class _PlaybackSectionState extends State<PlaybackSection> {
  double? _dragging;

  static bool get _isDesktop => Platform.isWindows || Platform.isLinux;
  static bool get _hasEq => _isDesktop || Platform.isAndroid;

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
        SettingsSectionCard(
          title: '响度归一化',
          subtitle: '只影响播放，不改文件',
          children: [
            SettingsControlRow(
              title: '归一化模式',
              subtitle: '按专辑会让同一张专辑内的曲目保持相对音量',
              control: SettingsSegmented<String>(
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
            SettingsRow(
              title: '本地文件实时补偿',
              subtitle: _isDesktop
                  ? '在线歌曲与暂不支持的编码保持原样，不做重采样'
                  : '移动端只衰减偏响的曲目，不会提升音量；在线歌曲保持原样',
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (_hasEq)
          const _EqCard()
        else
          SettingsSectionCard(
            title: '均衡器',
            children: [
              SettingsRow(
                title: '此平台暂不支持',
                subtitle: '目前仅 Windows、Linux 与 Android 提供均衡器。',
              ),
            ],
          ),
        const SizedBox(height: 18),
        const _CrossfadeCard(),
        const SizedBox(height: 18),
        const _SleepTimerCard(),
        const SizedBox(height: 24),
      ],
    );
  }
}

/// 均衡器：桌面走 mpv af 链，Android 走系统均衡器近似映射（与响度归一化共存），
/// 预设外还可手动调十段。
class _EqCard extends StatefulWidget {
  const _EqCard();

  static const _labels = <String, String>{
    'off': '关闭',
    'pop': '流行',
    'rock': '摇滚',
    'classical': '古典',
    'jazz': '爵士',
    'bass': '低音增强',
    'vocal': '人声',
    'custom': '自定义',
  };

  @override
  State<_EqCard> createState() => _EqCardState();
}

class _EqCardState extends State<_EqCard> {
  /// Bands being dragged, so the sliders do not snap back between updates.
  List<double>? _editing;

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final preset = player.eqPreset;
    final isCustom = preset == PlayerController.eqCustom;
    final gains = _editing ?? player.eqCustomGains;
    return SettingsSectionCard(
      title: '均衡器',
      subtitle: Platform.isAndroid
          ? '十段预设按系统均衡器频段近似映射，播放时实时生效；与响度归一化可以同时开启'
          : '十段预设，播放时实时生效；与响度归一化可以同时开启',
      children: [
        SettingsControlRow(
          title: '音效预设',
          subtitle: preset == PlayerController.eqOff
              ? '原声输出，不改频率响应'
              : '当前：${_EqCard._labels[preset] ?? preset}',
          control: SettingsSegmented<String>(
            segments: [
              for (final entry in _EqCard._labels.entries)
                SettingsSegment(entry.key, entry.value),
            ],
            value: _EqCard._labels.containsKey(preset) ? preset : 'off',
            onChanged: (value) => player.setEqPreset(value),
          ),
        ),
        if (isCustom) ...[
          const SizedBox(height: 10),
          for (var band = 0; band < PlayerController.eqFrequencyLabels.length; band++)
            _EqBandSlider(
              label: PlayerController.eqFrequencyLabels[band],
              gain: gains[band],
              onChanged: (value) {
                final next = List<double>.of(gains)..[band] = value;
                setState(() => _editing = next);
              },
              onChangeEnd: (value) async {
                final next = List<double>.of(gains)..[band] = value;
                setState(() => _editing = null);
                await player.setEqCustomGains(next);
              },
            ),
        ],
      ],
    );
  }
}

/// 交叉淡入淡出与无缝直切：曲尾提前在第二个引擎上预加载下一首；交叉模式
/// 两台引擎音量重叠淡切，无缝模式等当前曲播完的瞬间直接换装。
class _CrossfadeCard extends StatelessWidget {
  const _CrossfadeCard();

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final seconds = player.crossfadeSeconds;
    final mode = player.gapless
        ? 'gapless'
        : seconds > 0
            ? '$seconds'
            : '0';
    return SettingsSectionCard(
      title: '曲尾衔接',
      subtitle: '歌曲自然播完时如何接下一首；手动切歌与暂停不受影响',
      children: [
        SettingsControlRow(
          title: '过渡方式',
          subtitle: switch (mode) {
            'gapless' => '无缝直切：下一首已预加载，播完瞬间零停顿换曲',
            '0' => '关闭：播完瞬间直接切换',
            _ => '曲尾最后 $seconds 秒两首歌重叠播放',
          },
          control: SettingsSegmented<String>(
            segments: const [
              SettingsSegment('0', '关闭'),
              SettingsSegment('gapless', '无缝'),
              SettingsSegment('3', '交叉3秒'),
              SettingsSegment('6', '交叉6秒'),
              SettingsSegment('9', '交叉9秒'),
            ],
            value: mode,
            onChanged: (key) => player.setTransition(
              gapless: key == 'gapless',
              crossfadeSeconds: int.tryParse(key) ?? 0,
            ),
          ),
        ),
      ],
    );
  }
}

/// One equaliser band slider: frequency label, ±12 dB drag, live value.
class _EqBandSlider extends StatelessWidget {
  const _EqBandSlider({
    required this.label,
    required this.gain,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double gain;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text(
              '$label Hz',
              style: TextStyle(fontSize: 10.5, color: context.neutral(0.45)),
            ),
          ),
          Expanded(
            child: Slider(
              value: gain,
              min: -12,
              max: 12,
              divisions: 24,
              label: '${gain.toStringAsFixed(1)} dB',
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
          SizedBox(
            width: 52,
            child: Text(
              '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(1)} dB',
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 10.5, color: context.neutral(0.5)),
            ),
          ),
        ],
      ),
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
        SettingsControlRow(
          title: '停止播放',
          subtitle: subtitle,
          control: SettingsSegmented<String>(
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
