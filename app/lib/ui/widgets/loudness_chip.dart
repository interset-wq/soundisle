import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../theme.dart';

/// Compact loudness-normalisation control shown next to a play queue.
///
/// The queue is the unit people actually listen to, so the mode and the gain
/// currently folded into the volume live here too, not only in settings.
class LoudnessChip extends StatelessWidget {
  const LoudnessChip({super.key, required this.mode, required this.gainDb});

  final String mode;
  final double gainDb;

  String get _label => switch (mode) {
    'track' => '响度',
    'queue' => '队列响度',
    'album' => '专辑响度',
    _ => '响度',
  };

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final on = mode != 'off';
    final accent = AppColors.accent;
    return PopupMenuButton<String>(
      tooltip: '响度归一化',
      initialValue: mode,
      onSelected: (value) => app.setLoudnessMode(value),
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'off', child: Text('关闭响度归一化')),
        PopupMenuItem(value: 'track', child: Text('按曲目归一化')),
        PopupMenuItem(value: 'queue', child: Text('按队列归一化（播放列表）')),
        PopupMenuItem(value: 'album', child: Text('按专辑归一化')),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: on ? accent.withValues(alpha: 0.1) : context.subtleFill,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: on ? accent.withValues(alpha: 0.25) : context.subtleBorder,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.graphic_eq_rounded,
              size: 13,
              color: on ? accent : context.neutral(0.4),
            ),
            const SizedBox(width: 4),
            Text(
              on ? '$_label ${gainDb.toStringAsFixed(1)} dB' : '响度 关',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: on ? accent : context.neutral(0.45),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
