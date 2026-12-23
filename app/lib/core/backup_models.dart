/// Result of POST /api/v1/backup: counts of what an additive restore changed.
class BackupImportSummary {
  const BackupImportSummary({
    this.collectionsCreated = 0,
    this.collectionsMerged = 0,
    this.songsAdded = 0,
    this.songsSkipped = 0,
    this.historyAdded = 0,
    this.historySkipped = 0,
    this.settingsApplied = false,
    this.raw = const {},
  });

  final int collectionsCreated;
  final int collectionsMerged;
  final int songsAdded;
  final int songsSkipped;
  final int historyAdded;
  final int historySkipped;
  final bool settingsApplied;

  /// Original response JSON so additive core fields survive parsing.
  final Map<String, dynamic> raw;

  factory BackupImportSummary.fromJson(Map<String, dynamic> json) =>
      BackupImportSummary(
        collectionsCreated: (json['collectionsCreated'] as num?)?.toInt() ?? 0,
        collectionsMerged: (json['collectionsMerged'] as num?)?.toInt() ?? 0,
        songsAdded: (json['songsAdded'] as num?)?.toInt() ?? 0,
        songsSkipped: (json['songsSkipped'] as num?)?.toInt() ?? 0,
        historyAdded: (json['historyAdded'] as num?)?.toInt() ?? 0,
        historySkipped: (json['historySkipped'] as num?)?.toInt() ?? 0,
        settingsApplied: json['settingsApplied'] == true,
        raw: json,
      );

  bool get isEmpty =>
      collectionsCreated == 0 &&
      collectionsMerged == 0 &&
      songsAdded == 0 &&
      historyAdded == 0;

  /// Short human-readable Chinese summary shown after a restore.
  String get message {
    final parts = <String>[];
    final collections = <String>[
      if (collectionsCreated > 0) '新建 $collectionsCreated',
      if (collectionsMerged > 0) '合并 $collectionsMerged',
    ];
    if (collections.isNotEmpty) parts.add('歌单/收藏 ${collections.join('、')}');
    if (songsAdded > 0) parts.add('歌曲新增 $songsAdded 首');
    if (songsSkipped > 0) parts.add('跳过 $songsSkipped 首已有/无效歌曲');
    if (historyAdded > 0) parts.add('播放记录新增 $historyAdded 条');
    if (historySkipped > 0) parts.add('跳过 $historySkipped 条已有记录');
    if (parts.isEmpty) parts.add('没有需要新增的内容');
    if (settingsApplied) parts.add('设置已恢复');
    return parts.join(' · ');
  }
}

/// Timestamped, filesystem-safe backup file name (ASCII for cross-platform use).
String backupFileName(DateTime when) {
  String two(int value) => value.toString().padLeft(2, '0');
  final local = when.toLocal();
  return 'soundisle-backup-${local.year}${two(local.month)}${two(local.day)}'
      '-${two(local.hour)}${two(local.minute)}${two(local.second)}.json';
}
