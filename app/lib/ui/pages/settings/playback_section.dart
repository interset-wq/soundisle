import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_state.dart';
import '../../../core/player_controller.dart';
import '../../theme.dart';
import '../../../core/models.dart';
import '../../widgets/common.dart';
import '../../widgets/download_quality_sheet.dart';
import 'settings_nav.dart';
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
          icon: Icons.graphic_eq_rounded,
          title: '播放',
          subtitle: '响度、均衡器与曲尾衔接，让每一首歌听起来都更舒服。',
        ),
        const SizedBox(height: 4),
        SettingsAnchor(
          id: 'loudness_mode',
          child: SettingsSectionCard(
            icon: Icons.volume_up_outlined,
            title: '响度归一化',
            subtitle: '只影响播放，不改文件；让切歌前后的音量保持一致',
            children: [
              SettingsControlRow(
                title: '归一化模式',
                subtitle: switch (app.settings.loudnessMode) {
                  'track' => '按曲目：每首歌统一到同一响度，适合随机播放',
                  'queue' => '按队列：整条播放列表共用一个基准，保留歌与歌之间的强弱',
                  'album' => '按专辑：同一张专辑内保留曲目间的相对音量变化',
                  _ => '关闭：不处理，保持原始动态',
                },
                control: SettingsSegmented<String>(
                  segments: const [
                    SettingsSegment('off', '关闭'),
                    SettingsSegment('track', '按曲目'),
                    SettingsSegment('queue', '按队列'),
                    SettingsSegment('album', '按专辑'),
                  ],
                  value: app.settings.loudnessMode,
                  onChanged: (value) => app.setLoudnessMode(value),
                ),
              ),
              SettingsAnchor(
                id: 'loudness_target',
                child: SettingsSliderRow(
                  title: '目标响度',
                  valueLabel: '${target.toStringAsFixed(0)} LUFS',
                  value: target,
                  min: -18,
                  max: -12,
                  divisions: 6,
                  hint: enabled
                      ? '流媒体普遍在 -14 LUFS 左右；「按队列」以整条播放列表为基准'
                      : '关闭模式下不处理，先把上面的模式切到「按曲目」「按队列」或「按专辑」',
                  onChanged: enabled
                      ? (value) => setState(() => _dragging = value)
                      : null,
                  onChangeEnd: (value) async {
                    setState(() => _dragging = null);
                    await app.setLoudnessTarget(value);
                    if (context.mounted) {
                      showAppSnack(context, '目标响度已更新');
                    }
                  },
                ),
              ),
              SettingsRow(
                title: '播放音质',
                subtitle:
                    '${qualityProfileLabel(app.settings.playbackQuality)}：'
                    '${qualityProfileSummary(app.settings.playbackQuality)}'
                    '（与下载音质互不影响）',
                leading: const SettingsGlyph(
                  icon: Icons.graphic_eq_rounded,
                  size: 30,
                ),
                trailing: SettingsValue(
                  text: qualityProfileLabel(app.settings.playbackQuality),
                ),
                onTap: () async {
                  final choice = await showDownloadQualitySheet(
                    context,
                    initialProfile: app.settings.playbackQuality,
                    allowFormat: false,
                  );
                  if (choice == null) return;
                  await app.setPlaybackQuality(choice.profile);
                  if (context.mounted) {
                    showAppSnack(
                      context,
                      '播放音质已更新为 ${qualityProfileLabel(choice.profile)}',
                    );
                  }
                },
              ),
              SettingsRow(
                title: '本地文件实时补偿',
                subtitle: _isDesktop
                    ? '在线歌曲与暂不支持的编码保持原样，不做重采样'
                    : '移动端只衰减偏响的曲目，不会提升音量；在线歌曲保持原样',
                leading: const SettingsGlyph(
                  icon: Icons.tune_rounded,
                  size: 30,
                ),
              ),
            ],
          ),
        ),
        if (_hasEq)
          const _EqCard()
        else
          SettingsSectionCard(
            icon: Icons.equalizer_rounded,
            title: '均衡器',
            subtitle: '当前平台暂不支持音效调节',
            children: const [
              SettingsRow(
                title: '此平台暂不支持',
                subtitle: '目前仅 Windows、Linux 与 Android 提供均衡器。',
                leading: SettingsGlyph(icon: Icons.equalizer_rounded, size: 30),
              ),
            ],
          ),
        const _CrossfadeCard(),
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
    return SettingsAnchor(
      id: 'equalizer',
      child: SettingsSectionCard(
        icon: Icons.equalizer_rounded,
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
            control: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in _EqCard._labels.entries)
                  SettingsChip(
                    label: entry.value,
                    selected: preset == entry.key,
                    onTap: () => player.setEqPreset(entry.key),
                  ),
              ],
            ),
          ),
          if (isCustom) ...[
            Divider(
              height: 1,
              thickness: 1,
              indent: 16,
              endIndent: 16,
              color: context.subtleBorder.withValues(alpha: 0.65),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
              child: _EqBandsPanel(
                gains: gains,
                onChanged: (band, value) {
                  final next = List<double>.of(gains)..[band] = value;
                  setState(() => _editing = next);
                },
                onChangeEnd: (band, value) async {
                  final next = List<double>.of(gains)..[band] = value;
                  setState(() => _editing = null);
                  await player.setEqCustomGains(next);
                },
              ),
            ),
            SettingsCardFooter(
              hint: '各频段 -12 至 +12 dB，松手后保存并立即生效',
              actions: [
                SettingsActionButton(
                  label: '归零',
                  icon: Icons.restart_alt_rounded,
                  onPressed: () {
                    setState(() => _editing = null);
                    player.setEqCustomGains(
                      List<double>.filled(
                        PlayerController.eqFrequencyLabels.length,
                        0,
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Vertical ten-band equaliser. Wide cards show all ten bands in one row;
/// narrow ones split into two rows of five so labels stay readable.
class _EqBandsPanel extends StatelessWidget {
  const _EqBandsPanel({
    required this.gains,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final List<double> gains;
  final void Function(int band, double value) onChanged;
  final void Function(int band, double value) onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final total = PlayerController.eqFrequencyLabels.length;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 520 ? total : 5;
        final rows = <Widget>[];
        for (var start = 0; start < total; start += columns) {
          final end = (start + columns).clamp(0, total);
          rows.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var band = start; band < end; band++)
                  Expanded(
                    child: _EqBandSlider(
                      label: PlayerController.eqFrequencyLabels[band],
                      gain: gains[band],
                      onChanged: (value) => onChanged(band, value),
                      onChangeEnd: (value) => onChangeEnd(band, value),
                    ),
                  ),
              ],
            ),
          );
        }
        return Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              rows[i],
            ],
          ],
        );
      },
    );
  }
}

/// One equaliser band: vertical -12..+12 dB slider with live readout.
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
    final accent = AppColors.accent;
    final active = gain.abs() > 0.05;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(0)}',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: active ? accent : context.neutral(0.42),
          ),
        ),
        SizedBox(
          // A phone needs a wider grab area than a mouse-driven 34dp track.
          width: 44,
          height: 104,
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                inactiveTrackColor: context.neutral(0.12),
                activeTrackColor: accent,
                thumbColor: accent,
              ),
              child: Slider(
                value: gain.clamp(-12, 12),
                min: -12,
                max: 12,
                divisions: 24,
                label: '${gain.toStringAsFixed(1)} dB',
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: context.neutral(0.5),
          ),
        ),
        Text('Hz', style: TextStyle(fontSize: 9, color: context.neutral(0.32))),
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
    return SettingsAnchor(
      id: 'crossfade',
      child: SettingsSectionCard(
        icon: Icons.swap_horiz_rounded,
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
                SettingsSegment('3', '3 秒'),
                SettingsSegment('6', '6 秒'),
                SettingsSegment('9', '9 秒'),
              ],
              value: mode,
              onChanged: (key) => player.setTransition(
                gapless: key == 'gapless',
                crossfadeSeconds: int.tryParse(key) ?? 0,
              ),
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
    final active = player.sleepAfterCurrent || player.sleepRemaining != null;
    return SettingsAnchor(
      id: 'sleep_timer',
      child: SettingsSectionCard(
        icon: Icons.bedtime_outlined,
        title: '定时关闭',
        subtitle: '睡前听歌不用管它，到点先淡出再暂停',
        action: active
            ? const SettingsBadge(label: '已开启', tone: SettingsBadgeTone.accent)
            : null,
        children: [
          SettingsControlRow(
            title: '停止播放',
            subtitle: subtitle,
            control: SettingsSegmented<String>(
              segments: const [
                SettingsSegment('off', '关闭'),
                SettingsSegment('15', '15 分'),
                SettingsSegment('30', '30 分'),
                SettingsSegment('60', '60 分'),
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
                    player.setSleepTimer(Duration(minutes: int.parse(key)));
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
