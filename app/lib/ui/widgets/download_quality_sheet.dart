import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../theme.dart';

/// Result of the download quality picker: a product profile and an optional
/// target format (empty means any format).
class DownloadQualityChoice {
  const DownloadQualityChoice({required this.profile, this.format = ''});

  final String profile;
  final String format;
}

const kQualityProfileIds = ['compact', 'standard', 'high', 'lossless', 'best'];

const kDownloadFormatIds = ['', 'mp3', 'm4a', 'ogg', 'flac', 'wav'];

String qualityProfileSizeHint(String profile) => switch (profile) {
  'compact' => '约 1 MB/分钟',
  'standard' => '约 1.5 MB/分钟',
  'high' => '约 2.4 MB/分钟',
  'lossless' => '约 5-10 MB/分钟',
  _ => '由音源决定',
};

String formatLabel(String format) => switch (format) {
  'mp3' => 'MP3',
  'm4a' => 'M4A',
  'ogg' => 'OGG',
  'flac' => 'FLAC',
  'wav' => 'WAV',
  _ => '任意格式',
};

String downloadFormatHint(String format) => switch (format) {
  '' => '不限制容器，优先选择符合音质档位的音源。',
  'mp3' => '通用兼容：TF 卡、车载、MP3/MP4 播放器都能播放；会优先选择 MP3 直链。',
  'm4a' => '体积小、兼容 Apple 设备；部分老式车载或播放器不支持。',
  'ogg' => '同码率下体积更小，但许多车载/MP4 播放器无法读取。',
  'flac' => '无损音质，体积较大；需要播放器支持 FLAC。',
  'wav' => '无损未压缩，体积很大；需要播放器支持 WAV。',
  _ => '请确认目标设备支持该格式。',
};

/// Opens the shared download quality picker. Used by settings and the
/// long-press download action for a one-off override.
Future<DownloadQualityChoice?> showDownloadQualitySheet(
  BuildContext context, {
  String initialProfile = 'best',
  String initialFormat = '',
  bool allowFormat = true,
}) {
  return showModalBottomSheet<DownloadQualityChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _DownloadQualitySheet(
      initialProfile: parseQualityProfile(initialProfile),
      initialFormat: allowFormat ? parseAudioFormat(initialFormat) : '',
      allowFormat: allowFormat,
    ),
  );
}

class _DownloadQualitySheet extends StatefulWidget {
  const _DownloadQualitySheet({
    required this.initialProfile,
    required this.initialFormat,
    required this.allowFormat,
  });

  final String initialProfile;
  final String initialFormat;
  final bool allowFormat;

  @override
  State<_DownloadQualitySheet> createState() => _DownloadQualitySheetState();
}

class _DownloadQualitySheetState extends State<_DownloadQualitySheet> {
  late String _profile = widget.initialProfile;
  late String _format = widget.initialFormat;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '下载音质',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              '按音质档位优先选择直链；没有合适档位时自动回退并标记原因。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: context.neutral(0.48),
              ),
            ),
            const SizedBox(height: 14),
            for (final id in kQualityProfileIds)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ProfileTile(
                  id: id,
                  selected: _profile == id,
                  onTap: () => setState(() => _profile = id),
                ),
              ),
            if (widget.allowFormat) ...[
              const SizedBox(height: 8),
              const Text(
                '目标格式',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                'MP3 最通用：TF 卡、车载和 MP3/MP4 播放器都不挑容器；'
                'QQ 等音源的高码率档可能是 OGG，选择 MP3 会优先直链 MP3 档位。',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.45,
                  color: context.neutral(0.45),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final id in kDownloadFormatIds)
                    ChoiceChip(
                      label: Text(formatLabel(id)),
                      selected: _format == id,
                      onSelected: (_) => setState(() => _format = id),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                downloadFormatHint(_format),
                style: TextStyle(
                  fontSize: 11,
                  height: 1.45,
                  color: context.neutral(0.45),
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(
                  context,
                  DownloadQualityChoice(profile: _profile, format: _format),
                ),
                icon: const Icon(Icons.check_rounded, size: 17),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: AppColors.onAccent,
                ),
                label: Text(widget.allowFormat ? '保存音质设置' : '保存播放音质'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.id,
    required this.selected,
    required this.onTap,
  });

  final String id;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.12) : context.subtleFill,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.55)
                : context.subtleBorder,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 18,
              color: selected ? accent : context.neutral(0.4),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          qualityProfileLabel(id),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        qualityProfileSizeHint(id),
                        style: TextStyle(
                          fontSize: 10.5,
                          color: context.neutral(0.42),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    qualityProfileSummary(id),
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: context.neutral(0.48),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
