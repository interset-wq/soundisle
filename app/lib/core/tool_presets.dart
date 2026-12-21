// Convert presets: one-click recipes for the toolbox. Built-ins cover the
// common library workflows; user presets persist the current form values.
class ToolPreset {
  const ToolPreset({
    required this.id,
    required this.name,
    required this.format,
    this.bitrateKbps = 192,
    this.sampleRate = 0,
    this.channels = 'keep',
    this.outputDir = '',
    this.description = '',
    this.custom = false,
  });

  factory ToolPreset.fromJson(Map<String, dynamic> json) => ToolPreset(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    format: '${json['format'] ?? 'mp3'}',
    bitrateKbps: (json['bitrateKbps'] as num?)?.toInt() ?? 192,
    sampleRate: (json['sampleRate'] as num?)?.toInt() ?? 0,
    channels: '${json['channels'] ?? 'keep'}',
    outputDir: '${json['outputDir'] ?? ''}',
    description: '${json['description'] ?? ''}',
    custom: json['custom'] == true,
  );

  final String id;
  final String name;
  final String format;
  final int bitrateKbps;
  final int sampleRate;
  final String channels;
  final String outputDir;
  final String description;
  final bool custom;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'format': format,
    'bitrateKbps': bitrateKbps,
    'sampleRate': sampleRate,
    'channels': channels,
    'outputDir': outputDir,
    'description': description,
    'custom': custom,
  };

  bool matches({
    required String format,
    required int bitrateKbps,
    required int sampleRate,
    required String channels,
    required String outputDir,
  }) =>
      this.format == format &&
      this.bitrateKbps == bitrateKbps &&
      this.sampleRate == sampleRate &&
      this.channels == channels &&
      this.outputDir == outputDir;
}

const builtinConvertPresets = <ToolPreset>[
  ToolPreset(
    id: 'mp3-320-library',
    name: '320k MP3（入库）',
    format: 'mp3',
    bitrateKbps: 320,
    description: '转为 320 kbps MP3，默认输出到音乐库 Toolbox 目录，可直接入库。',
  ),
  ToolPreset(
    id: 'flac-archive',
    name: 'FLAC 无损归档',
    format: 'flac',
    sampleRate: 0,
    description: '转为无损 FLAC，保持原采样率与声道，并保留可用的封面与标签。',
  ),
  ToolPreset(
    id: 'm4a-256',
    name: 'M4A 256k',
    format: 'm4a',
    bitrateKbps: 256,
    description: '转为 256 kbps AAC / M4A，体积与兼容性均衡。',
  ),
  ToolPreset(
    id: 'mp3-192',
    name: 'MP3 192k 通用',
    format: 'mp3',
    bitrateKbps: 192,
    description: '转为 192 kbps MP3，适合手机、车载等常见设备。',
  ),
];
