// Models for the desktop toolbox (`/api/v1/tools/*`). Field names follow the Go
// JSON tags one to one; unknown fields are ignored so older cores still parse.

String _str(Map<String, dynamic> json, String key) => '${json[key] ?? ''}';

int _int(Map<String, dynamic> json, String key) =>
    (json[key] as num?)?.toInt() ?? 0;

double _double(Map<String, dynamic> json, String key) =>
    (json[key] as num?)?.toDouble() ?? 0;

bool _bool(Map<String, dynamic> json, String key) => json[key] == true;

List<Map<String, dynamic>> _maps(Map<String, dynamic> json, String key) => [
  for (final item in json[key] as List? ?? const [])
    (item as Map).cast<String, dynamic>(),
];

List<String> _strings(Map<String, dynamic> json, String key) => [
  for (final item in json[key] as List? ?? const []) '$item',
];

DateTime? _time(Map<String, dynamic> json, String key) {
  final raw = json[key];
  if (raw == null) return null;
  return DateTime.tryParse('$raw')?.toLocal();
}

class ToolOutputFormat {
  const ToolOutputFormat({
    required this.id,
    required this.label,
    this.encoder = '',
    this.lossy = false,
    this.supportsCover = false,
    this.available = false,
    this.reason = '',
  });

  factory ToolOutputFormat.fromJson(Map<String, dynamic> json) =>
      ToolOutputFormat(
        id: _str(json, 'id'),
        label: _str(json, 'label'),
        encoder: _str(json, 'encoder'),
        lossy: _bool(json, 'lossy'),
        supportsCover: _bool(json, 'supportsCover'),
        available: _bool(json, 'available'),
        reason: _str(json, 'reason'),
      );

  final String id;
  final String label;
  final String encoder;
  final bool lossy;
  final bool supportsCover;
  final bool available;
  final String reason;
}

class ToolInputFormat {
  const ToolInputFormat({
    required this.ext,
    required this.kind,
    this.available = false,
    this.reason = '',
  });

  factory ToolInputFormat.fromJson(Map<String, dynamic> json) =>
      ToolInputFormat(
        ext: _str(json, 'ext'),
        kind: _str(json, 'kind'),
        available: _bool(json, 'available'),
        reason: _str(json, 'reason'),
      );

  final String ext;
  final String kind;
  final bool available;
  final String reason;
}

/// What the active encode engine can do, probed before a job starts.
///
/// Desktop builds use ffmpeg; Android/iOS use the in-app platform codec worker
/// registered through `/api/v1/tools/runtime`. `available` is engine-neutral;
/// `ffmpegAvailable` remains for older cores and ffmpeg-specific UI.
class ToolCapabilities {
  const ToolCapabilities({
    this.available = false,
    this.engine = 'none',
    this.platform = '',
    this.engineVersion = '',
    this.ffmpegAvailable = false,
    this.ffmpegPath = '',
    this.ffmpegSource = '',
    this.ffmpegVersion = '',
    this.ffprobeAvailable = false,
    this.ffprobePath = '',
    this.ffprobeSource = '',
    this.outputFormats = const [],
    this.inputFormats = const [],
    this.defaultOutputDir = '',
    this.message = '',
  });

  factory ToolCapabilities.fromJson(Map<String, dynamic> json) {
    final ffmpegAvailable = _bool(json, 'ffmpegAvailable');
    final hasAvailable = json.containsKey('available');
    final engine = _str(json, 'engine');
    return ToolCapabilities(
      available: hasAvailable ? _bool(json, 'available') : ffmpegAvailable,
      engine: engine.isNotEmpty
          ? engine
          : (ffmpegAvailable ? 'ffmpeg' : 'none'),
      platform: _str(json, 'platform'),
      engineVersion: _str(json, 'engineVersion'),
      ffmpegAvailable: ffmpegAvailable,
      ffmpegPath: _str(json, 'ffmpegPath'),
      ffmpegSource: _str(json, 'ffmpegSource'),
      ffmpegVersion: _str(json, 'ffmpegVersion'),
      ffprobeAvailable: _bool(json, 'ffprobeAvailable'),
      ffprobePath: _str(json, 'ffprobePath'),
      ffprobeSource: _str(json, 'ffprobeSource'),
      outputFormats: [
        for (final item in _maps(json, 'outputFormats'))
          ToolOutputFormat.fromJson(item),
      ],
      inputFormats: [
        for (final item in _maps(json, 'inputFormats'))
          ToolInputFormat.fromJson(item),
      ],
      defaultOutputDir: _str(json, 'defaultOutputDir'),
      message: _str(json, 'message'),
    );
  }

  /// True when the active engine can execute jobs.
  final bool available;

  /// `ffmpeg`, `platform` or `none`.
  final String engine;

  /// `android` / `ios` when [engine] is `platform`.
  final String platform;

  /// Version string for the active engine.
  final String engineVersion;

  final bool ffmpegAvailable;
  final String ffmpegPath;
  final String ffmpegSource;
  final String ffmpegVersion;
  final bool ffprobeAvailable;
  final String ffprobePath;
  final String ffprobeSource;
  final List<ToolOutputFormat> outputFormats;
  final List<ToolInputFormat> inputFormats;
  final String defaultOutputDir;
  final String message;

  bool get isPlatform => engine == 'platform';

  ToolOutputFormat? output(String id) {
    for (final format in outputFormats) {
      if (format.id == id) return format;
    }
    return null;
  }

  /// True when the ext is listed and decodable. Unknown exts are not usable.
  bool canDecode(String ext) {
    final key = ext.toLowerCase().replaceFirst('.', '');
    for (final format in inputFormats) {
      if (format.ext == key) return format.available;
    }
    return false;
  }

  bool get usesBundledFFmpeg => ffmpegSource == 'bundled';

  String get ffmpegSourceLabel => switch (ffmpegSource) {
    'bundled' => '内置 ffmpeg',
    'system' => '系统 ffmpeg',
    'env' => '自定义 ffmpeg',
    _ => 'ffmpeg',
  };

  /// User-facing engine label used in the toolbox status line.
  String get engineLabel => switch (engine) {
    'platform' => '平台编解码器',
    'ffmpeg' => ffmpegSourceLabel,
    _ => ffmpegAvailable ? ffmpegSourceLabel : '本地编解码器',
  };

  String get engineDetail {
    final version = engineVersion.isNotEmpty
        ? engineVersion
        : (engine == 'ffmpeg' ? ffmpegVersion : '');
    final platformLabel = switch (platform) {
      'android' => 'Android',
      'ios' => 'iOS',
      _ => '',
    };
    return [
      engineLabel,
      if (version.isNotEmpty)
        version
      else if (platformLabel.isNotEmpty)
        platformLabel,
    ].join(' · ');
  }
}

class ToolAudioTrack {
  const ToolAudioTrack({
    required this.index,
    this.codec = '',
    this.channels = 0,
    this.bitrateKbps = 0,
    this.language = '',
    this.title = '',
  });

  factory ToolAudioTrack.fromJson(Map<String, dynamic> json) => ToolAudioTrack(
    index: _int(json, 'index'),
    codec: _str(json, 'codec'),
    channels: _int(json, 'channels'),
    bitrateKbps: _int(json, 'bitrateKbps'),
    language: _str(json, 'language'),
    title: _str(json, 'title'),
  );

  final int index;
  final String codec;
  final int channels;
  final int bitrateKbps;
  final String language;
  final String title;
}

class ToolMediaInfo {
  const ToolMediaInfo({
    this.path = '',
    this.title = '',
    this.durationMs = 0,
    this.audioTracks = const [],
  });

  factory ToolMediaInfo.fromJson(Map<String, dynamic> json) => ToolMediaInfo(
    path: _str(json, 'path'),
    title: _str(json, 'title'),
    durationMs: _int(json, 'durationMs'),
    audioTracks: [
      for (final item in _maps(json, 'audioTracks'))
        ToolAudioTrack.fromJson(item),
    ],
  );

  final String path;
  final String title;
  final int durationMs;
  final List<ToolAudioTrack> audioTracks;
}

const toolStatusQueued = 'queued';
const toolStatusRunning = 'running';
const toolStatusDone = 'done';
const toolStatusFailed = 'failed';
const toolStatusCanceled = 'canceled';

/// One queued media operation on a single input file.
class ToolJob {
  const ToolJob({
    required this.id,
    required this.kind,
    required this.status,
    this.progress = 0,
    this.error = '',
    this.errorKind = '',
    this.input = '',
    this.outputDir = '',
    this.output = '',
    this.options = const {},
    this.notes = const [],
    this.cancelRequested = false,
    this.createdAt,
    this.updatedAt,
    this.finishedAt,
  });

  factory ToolJob.fromJson(Map<String, dynamic> json) => ToolJob(
    id: _str(json, 'id'),
    kind: _str(json, 'kind'),
    status: _str(json, 'status'),
    progress: _double(json, 'progress'),
    error: _str(json, 'error'),
    errorKind: _str(json, 'errorKind'),
    input: _str(json, 'input'),
    outputDir: _str(json, 'outputDir'),
    output: _str(json, 'output'),
    options: (json['options'] as Map?)?.cast<String, dynamic>() ?? const {},
    notes: _strings(json, 'notes'),
    cancelRequested: _bool(json, 'cancelRequested'),
    createdAt: _time(json, 'createdAt'),
    updatedAt: _time(json, 'updatedAt'),
    finishedAt: _time(json, 'finishedAt'),
  );

  final String id;
  final String kind;
  final String status;
  final double progress;
  final String error;
  final String errorKind;
  final String input;
  final String outputDir;
  final String output;
  final Map<String, dynamic> options;
  final List<String> notes;
  final bool cancelRequested;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? finishedAt;

  bool get isActive =>
      status == toolStatusQueued || status == toolStatusRunning;
  bool get isFinished => !isActive;
  bool get canRetry =>
      status == toolStatusFailed || status == toolStatusCanceled;

  String get fileName {
    final normalized = input.replaceAll('\\', '/');
    final slash = normalized.lastIndexOf('/');
    return slash < 0 ? normalized : normalized.substring(slash + 1);
  }
}

class ToolRejected {
  const ToolRejected({required this.input, required this.reason});

  factory ToolRejected.fromJson(Map<String, dynamic> json) =>
      ToolRejected(input: _str(json, 'input'), reason: _str(json, 'reason'));

  final String input;
  final String reason;
}

class ToolEnqueueResult {
  const ToolEnqueueResult({this.jobs = const [], this.rejected = const []});

  factory ToolEnqueueResult.fromJson(Map<String, dynamic> json) =>
      ToolEnqueueResult(
        jobs: [for (final item in _maps(json, 'jobs')) ToolJob.fromJson(item)],
        rejected: [
          for (final item in _maps(json, 'rejected'))
            ToolRejected.fromJson(item),
        ],
      );

  final List<ToolJob> jobs;
  final List<ToolRejected> rejected;
}

/// One planned or applied repair step, shown as original → repaired.
class RepairChange {
  const RepairChange({
    required this.op,
    this.field = '',
    required this.path,
    this.before = '',
    this.after = '',
    this.target = '',
    this.skipped = false,
    this.reason = '',
  });

  factory RepairChange.fromJson(Map<String, dynamic> json) => RepairChange(
    op: _str(json, 'op'),
    field: _str(json, 'field'),
    path: _str(json, 'path'),
    before: _str(json, 'before'),
    after: _str(json, 'after'),
    target: _str(json, 'target'),
    skipped: _bool(json, 'skipped'),
    reason: _str(json, 'reason'),
  );

  final String op;
  final String field;
  final String path;
  final String before;
  final String after;
  final String target;
  final bool skipped;
  final String reason;
}

class RepairPlan {
  const RepairPlan({
    this.changes = const [],
    this.pending = 0,
    this.conflicts = 0,
    this.aborted = false,
  });

  factory RepairPlan.fromJson(Map<String, dynamic> json) => RepairPlan(
    changes: [
      for (final item in _maps(json, 'changes')) RepairChange.fromJson(item),
    ],
    pending: _int(json, 'pending'),
    conflicts: _int(json, 'conflicts'),
    aborted: _bool(json, 'aborted'),
  );

  final List<RepairChange> changes;
  final int pending;
  final int conflicts;
  final bool aborted;
}

class ToolRepairRecord {
  const ToolRepairRecord({
    required this.id,
    this.createdAt,
    this.ops = const [],
    this.changes = const [],
    this.rolledBack = false,
  });

  factory ToolRepairRecord.fromJson(Map<String, dynamic> json) =>
      ToolRepairRecord(
        id: _str(json, 'id'),
        createdAt: _time(json, 'createdAt'),
        ops: _strings(json, 'ops'),
        changes: [
          for (final item in _maps(json, 'changes'))
            RepairChange.fromJson(item),
        ],
        rolledBack: _bool(json, 'rolledBack'),
      );

  final String id;
  final DateTime? createdAt;
  final List<String> ops;
  final List<RepairChange> changes;
  final bool rolledBack;

  int get appliedCount =>
      changes.where((c) => !c.skipped && c.op != 'input').length;
}
