import 'models.dart';

class ExportPreset {
  const ExportPreset({
    required this.id,
    required this.name,
    this.description = '',
    required this.format,
    required this.lossy,
    this.qualityProfile = '',
    this.bitrateDefault = 0,
    this.bitrateOptions = const [],
    this.sampleRate = 0,
    this.channels = 'keep',
    this.tagVersion = '',
    this.embedCover = true,
    this.sidecarLyrics = true,
    this.playlistFile = true,
    this.layout = 'flat',
    this.filenameTemplate = '{index} - {artist} - {title}',
    this.universal = false,
    this.warning = '',
    this.custom = false,
    this.available = true,
    this.reason = '',
    this.raw = const {},
  });

  final String id;
  final String name;
  final String description;
  final String format;
  final bool lossy;
  final String qualityProfile;
  final int bitrateDefault;
  final List<int> bitrateOptions;
  final int sampleRate;
  final String channels;
  final String tagVersion;
  final bool embedCover;
  final bool sidecarLyrics;
  final bool playlistFile;
  final String layout;
  final String filenameTemplate;
  final bool universal;
  final String warning;
  final bool custom;
  final bool available;
  final String reason;
  final Map<String, dynamic> raw;

  factory ExportPreset.fromJson(Map<String, dynamic> json) => ExportPreset(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    description: '${json['description'] ?? ''}',
    format: '${json['format'] ?? ''}',
    lossy: json['lossy'] == true,
    qualityProfile: '${json['qualityProfile'] ?? ''}',
    bitrateDefault: (json['bitrateDefault'] as num?)?.toInt() ?? 0,
    bitrateOptions: (json['bitrateOptions'] as List? ?? const [])
        .map((e) => (e as num).toInt())
        .toList(),
    sampleRate: (json['sampleRate'] as num?)?.toInt() ?? 0,
    channels: '${json['channels'] ?? 'keep'}',
    tagVersion: '${json['tagVersion'] ?? ''}',
    embedCover: json['embedCover'] != false,
    sidecarLyrics: json['sidecarLyrics'] != false,
    playlistFile: json['playlistFile'] != false,
    layout: '${json['layout'] ?? 'flat'}',
    filenameTemplate:
        '${json['filenameTemplate'] ?? '{index} - {artist} - {title}'}',
    universal: json['universal'] == true,
    warning: '${json['warning'] ?? ''}',
    custom: json['custom'] == true,
    available: json['available'] != false,
    reason: '${json['reason'] ?? ''}',
    raw: Map<String, dynamic>.from(json),
  );

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out.addAll({
      'id': id,
      'name': name,
      'description': description,
      'format': format,
      'lossy': lossy,
      'qualityProfile': qualityProfile,
      'bitrateDefault': bitrateDefault,
      'bitrateOptions': bitrateOptions,
      'sampleRate': sampleRate,
      'channels': channels,
      'tagVersion': tagVersion,
      'embedCover': embedCover,
      'sidecarLyrics': sidecarLyrics,
      'playlistFile': playlistFile,
      'layout': layout,
      'filenameTemplate': filenameTemplate,
      'universal': universal,
      'warning': warning,
      'custom': custom,
    });
    return out;
  }
}

class ExportOptions {
  const ExportOptions({
    this.preset = '',
    this.presetName = '',
    this.format = '',
    this.lossy = false,
    this.qualityProfile = '',
    this.bitrateKbps = 0,
    this.sampleRate = 0,
    this.channels = '',
    this.tagVersion = '',
    this.embedCover = false,
    this.sidecarLyrics = false,
    this.playlistFile = false,
    this.layout = 'flat',
    this.filenameTemplate = '',
    this.asciiFilenames = false,
    this.universal = false,
    this.warning = '',
  });

  final String preset;
  final String presetName;
  final String format;
  final bool lossy;
  final String qualityProfile;
  final int bitrateKbps;
  final int sampleRate;
  final String channels;
  final String tagVersion;
  final bool embedCover;
  final bool sidecarLyrics;
  final bool playlistFile;
  final String layout;
  final String filenameTemplate;
  final bool asciiFilenames;
  final bool universal;
  final String warning;

  factory ExportOptions.fromJson(Map<String, dynamic> json) => ExportOptions(
    preset: '${json['preset'] ?? ''}',
    presetName: '${json['presetName'] ?? ''}',
    format: '${json['format'] ?? ''}',
    lossy: json['lossy'] == true,
    qualityProfile: '${json['qualityProfile'] ?? ''}',
    bitrateKbps: (json['bitrateKbps'] as num?)?.toInt() ?? 0,
    sampleRate: (json['sampleRate'] as num?)?.toInt() ?? 0,
    channels: '${json['channels'] ?? ''}',
    tagVersion: '${json['tagVersion'] ?? ''}',
    embedCover: json['embedCover'] == true,
    sidecarLyrics: json['sidecarLyrics'] == true,
    playlistFile: json['playlistFile'] == true,
    layout: '${json['layout'] ?? 'flat'}',
    filenameTemplate: '${json['filenameTemplate'] ?? ''}',
    asciiFilenames: json['asciiFilenames'] == true,
    universal: json['universal'] == true,
    warning: '${json['warning'] ?? ''}',
  );
}

class ExportSummary {
  const ExportSummary({
    this.requested = 0,
    this.resolved = 0,
    this.duplicates = 0,
    this.planned = 0,
    this.pending = 0,
    this.active = 0,
    this.done = 0,
    this.skipped = 0,
    this.failed = 0,
    this.canceled = 0,
    this.estimatedBytes = 0,
    this.outputBytes = 0,
  });

  final int requested;
  final int resolved;
  final int duplicates;
  final int planned;
  final int pending;
  final int active;
  final int done;
  final int skipped;
  final int failed;
  final int canceled;
  final int estimatedBytes;
  final int outputBytes;

  factory ExportSummary.fromJson(Map<String, dynamic> json) => ExportSummary(
    requested: (json['requested'] as num?)?.toInt() ?? 0,
    resolved: (json['resolved'] as num?)?.toInt() ?? 0,
    duplicates: (json['duplicates'] as num?)?.toInt() ?? 0,
    planned: (json['planned'] as num?)?.toInt() ?? 0,
    pending: (json['pending'] as num?)?.toInt() ?? 0,
    active: (json['active'] as num?)?.toInt() ?? 0,
    done: (json['done'] as num?)?.toInt() ?? 0,
    skipped: (json['skipped'] as num?)?.toInt() ?? 0,
    failed: (json['failed'] as num?)?.toInt() ?? 0,
    canceled: (json['canceled'] as num?)?.toInt() ?? 0,
    estimatedBytes: (json['estimatedBytes'] as num?)?.toInt() ?? 0,
    outputBytes: (json['outputBytes'] as num?)?.toInt() ?? 0,
  );
}

class ExportItem {
  const ExportItem({
    this.index = 0,
    this.input = '',
    this.kind = '',
    this.ref = '',
    this.song,
    this.folder = '',
    this.sourcePath = '',
    this.downloadTaskId = '',
    this.status = 'pending',
    this.decision = '',
    this.reason = '',
    this.sourceFormat = '',
    this.sourceBitrate = 0,
    this.targetFormat = '',
    this.outputPath = '',
    this.outputRel = '',
    this.outputBytes = 0,
    this.lyricsBytes = 0,
    this.estimatedBytes = 0,
    this.lyricsRel = '',
    this.coverEmbedded = false,
    this.progress = 0,
    this.error = '',
    this.code = '',
    this.hint = '',
    this.attempts = 0,
    this.raw = const {},
  });

  final int index;
  final String input;
  final String kind;
  final String ref;
  final Song? song;
  final String folder;
  final String sourcePath;
  final String downloadTaskId;
  final String status;
  final String decision;
  final String reason;
  final String sourceFormat;
  final int sourceBitrate;
  final String targetFormat;
  final String outputPath;
  final String outputRel;
  final int outputBytes;
  final int lyricsBytes;
  final int estimatedBytes;
  final String lyricsRel;
  final bool coverEmbedded;
  final double progress;
  final String error;
  final String code;
  final String hint;
  final int attempts;
  final Map<String, dynamic> raw;

  bool get active => const [
    'resolving',
    'downloading',
    'transcoding',
    'writing',
  ].contains(status);

  factory ExportItem.fromJson(Map<String, dynamic> json) {
    final songRaw = json['song'];
    return ExportItem(
      index: (json['index'] as num?)?.toInt() ?? 0,
      input: '${json['input'] ?? ''}',
      kind: '${json['kind'] ?? ''}',
      ref: '${json['ref'] ?? ''}',
      song: songRaw is Map
          ? Song.fromJson(songRaw.cast<String, dynamic>())
          : null,
      folder: '${json['folder'] ?? ''}',
      sourcePath: '${json['sourcePath'] ?? ''}',
      downloadTaskId: '${json['downloadTaskId'] ?? ''}',
      status: '${json['status'] ?? 'pending'}',
      decision: '${json['decision'] ?? ''}',
      reason: '${json['reason'] ?? ''}',
      sourceFormat: '${json['sourceFormat'] ?? ''}',
      sourceBitrate: (json['sourceBitrate'] as num?)?.toInt() ?? 0,
      targetFormat: '${json['targetFormat'] ?? ''}',
      outputPath: '${json['outputPath'] ?? ''}',
      outputRel: '${json['outputRel'] ?? ''}',
      outputBytes: (json['outputBytes'] as num?)?.toInt() ?? 0,
      lyricsBytes: (json['lyricsBytes'] as num?)?.toInt() ?? 0,
      estimatedBytes: (json['estimatedBytes'] as num?)?.toInt() ?? 0,
      lyricsRel: '${json['lyricsRel'] ?? ''}',
      coverEmbedded: json['coverEmbedded'] == true,
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      error: '${json['error'] ?? ''}',
      code: '${json['code'] ?? ''}',
      hint: '${json['hint'] ?? ''}',
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      raw: Map<String, dynamic>.from(json),
    );
  }
}

class ExportJob {
  const ExportJob({
    required this.id,
    required this.status,
    required this.options,
    required this.destination,
    this.name = '',
    this.items = const [],
    required this.summary,
    this.estimatedBytes = 0,
    this.actualBytes = 0,
    this.freeSpaceBytes = 0,
    this.freeSpaceKnown = false,
    this.sufficientSpace = true,
    this.blocked = false,
    this.warnings = const [],
    this.manifestPath = '',
    this.manifestRel = '',
    this.manifestTxtPath = '',
    this.manifestTxtRel = '',
    this.playlistPath = '',
    this.playlistRel = '',
    this.progress = 0,
    this.error = '',
    required this.createdAt,
    required this.updatedAt,
    this.finishedAt,
    this.dryRun = false,
    this.timedOut = false,
    this.raw = const {},
  });

  final String id;
  final String status;
  final ExportOptions options;
  final String destination;
  final String name;
  final List<ExportItem> items;
  final ExportSummary summary;
  final int estimatedBytes;
  final int actualBytes;
  final int freeSpaceBytes;
  final bool freeSpaceKnown;
  final bool sufficientSpace;
  final bool blocked;
  final List<String> warnings;
  final String manifestPath;
  final String manifestRel;
  final String manifestTxtPath;
  final String manifestTxtRel;
  final String playlistPath;
  final String playlistRel;
  final double progress;
  final String error;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? finishedAt;
  final bool dryRun;
  final bool timedOut;
  final Map<String, dynamic> raw;

  bool get isTerminal =>
      const ['done', 'partial', 'failed', 'canceled'].contains(status);

  bool get isActive => status == 'queued' || status == 'running';

  factory ExportJob.fromJson(Map<String, dynamic> json) => ExportJob(
    id: '${json['id'] ?? ''}',
    status: '${json['status'] ?? 'queued'}',
    options: ExportOptions.fromJson(
      (json['options'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    destination: '${json['destination'] ?? ''}',
    name: '${json['name'] ?? ''}',
    items: (json['items'] as List? ?? const [])
        .map((e) => ExportItem.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
    summary: ExportSummary.fromJson(
      (json['summary'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    estimatedBytes: (json['estimatedBytes'] as num?)?.toInt() ?? 0,
    actualBytes: (json['actualBytes'] as num?)?.toInt() ?? 0,
    freeSpaceBytes: (json['freeSpaceBytes'] as num?)?.toInt() ?? 0,
    freeSpaceKnown: json['freeSpaceKnown'] == true,
    sufficientSpace: json['sufficientSpace'] != false,
    blocked: json['blocked'] == true,
    warnings: (json['warnings'] as List? ?? const []).map((e) => '$e').toList(),
    manifestPath: '${json['manifestPath'] ?? ''}',
    manifestRel: '${json['manifestRel'] ?? ''}',
    manifestTxtPath: '${json['manifestTxtPath'] ?? ''}',
    manifestTxtRel: '${json['manifestTxtRel'] ?? ''}',
    playlistPath: '${json['playlistPath'] ?? ''}',
    playlistRel: '${json['playlistRel'] ?? ''}',
    progress: (json['progress'] as num?)?.toDouble() ?? 0,
    error: '${json['error'] ?? ''}',
    createdAt: DateTime.tryParse('${json['createdAt'] ?? ''}')?.toLocal(),
    updatedAt: DateTime.tryParse('${json['updatedAt'] ?? ''}')?.toLocal(),
    finishedAt: DateTime.tryParse('${json['finishedAt'] ?? ''}')?.toLocal(),
    dryRun: json['dryRun'] == true,
    timedOut: json['timedOut'] == true,
    raw: Map<String, dynamic>.from(json),
  );
}
