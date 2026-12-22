import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

import '../../../core/app_state.dart';
import '../../../core/models.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'settings_nav.dart';
import 'settings_widgets.dart';

/// 音源管理：启用/禁用、排序、国内直连快捷设置。
class SourcesSection extends StatefulWidget {
  const SourcesSection({super.key});

  @override
  State<SourcesSection> createState() => _SourcesSectionState();
}

class _SourcesSectionState extends State<SourcesSection> {
  static const _directIds = {
    'netease',
    'qq',
    'kugou',
    'kuwo',
    'migu',
    'qianqian',
    'soda',
    'bilibili',
    'fivesing',
    'yunting',
  };

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final all = app.sources;
    final enabledIds = app.settings.enabledSources.isEmpty
        ? all.map((e) => e.id).toSet()
        : app.settings.enabledSources.toSet();
    final ordered = <SourceInfo>[];
    final byId = {for (final s in all) s.id: s};
    final order = app.settings.enabledSources.isEmpty
        ? all.map((e) => e.id).toList()
        : List<String>.from(app.settings.enabledSources);
    for (final id in order) {
      final s = byId.remove(id);
      if (s != null) ordered.add(s);
    }
    ordered.addAll(byId.values);
    final enabled = [
      for (final s in ordered)
        if (enabledIds.contains(s.id)) s,
    ];
    final disabled = [
      for (final s in ordered)
        if (!enabledIds.contains(s.id)) s,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsPaneHeader(
          icon: Icons.hub_outlined,
          title: '\u97f3\u6e90',
          subtitle: '\u7ba1\u7406\u542f\u7528\u7684\u97f3\u6e90\u4e0e\u4f18\u5148\u7ea7\u3002\u641c\u7d22\u548c\u699c\u5355\u4f1a\u4f18\u5148\u4f7f\u7528\u5df2\u542f\u7528\u7684\u97f3\u6e90\u3002',
        ),
        const SizedBox(height: 4),
        SettingsSectionCard(
          icon: Icons.tune_rounded,
          title: '\u5feb\u6377\u8bbe\u7f6e',
          subtitle: '\u6d77\u5916\u97f3\u6e90\u5728\u56fd\u5185\u76f4\u8fde\u65f6\u53ef\u80fd\u4e0d\u53ef\u8fbe\u3002',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _isDirectOnly(app)
                        ? null
                        : () => _setDirectOnly(app),
                    icon: Icon(
                      _isDirectOnly(app)
                          ? Icons.check_rounded
                          : Icons.public_off_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _isDirectOnly(app)
                          ? '\u5df2\u4ec5\u4fdd\u7559\u56fd\u5185\u76f4\u8fde'
                          : '\u4ec5\u4fdd\u7559\u56fd\u5185\u76f4\u8fde',
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _isAllEnabled(app)
                        ? null
                        : () async {
                            await app.setEnabledSources(
                              all.map((e) => e.id).toList(),
                            );
                            if (mounted)
                              showAppSnack(
                                context,
                                '\u5df2\u542f\u7528\u5168\u90e8\u97f3\u6e90',
                              );
                          },
                    icon: Icon(
                      _isAllEnabled(app)
                          ? Icons.check_rounded
                          : Icons.public_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _isAllEnabled(app)
                          ? '\u5df2\u5168\u90e8\u542f\u7528'
                          : '\u5168\u90e8\u542f\u7528',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await app.setEnabledSources(const [
                        'netease',
                        'qq',
                        'kugou',
                        'kuwo',
                      ]);
                      if (mounted)
                        showAppSnack(
                          context,
                          '\u5df2\u6062\u590d\u9ed8\u8ba4\u97f3\u6e90',
                        );
                    },
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('\u6062\u590d\u9ed8\u8ba4'),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SettingsAnchor(
          id: 'enabled_sources',
          child: SettingsSectionCard(
            icon: Icons.check_circle_outline_rounded,
            title: '\u5df2\u542f\u7528',
            subtitle:
                '\u6392\u5728\u524d\u9762\u7684\u4f18\u5148\u7ea7\u66f4\u9ad8',
            action: SettingsBadge(
              label: '${enabled.length} \u4e2a',
              tone: SettingsBadgeTone.accent,
            ),
            children: [
              if (enabled.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    '\u8fd8\u6ca1\u6709\u542f\u7528\u4efb\u4f55\u97f3\u6e90',
                  ),
                )
              else
                ReorderableListView.builder(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: enabled.length,
                  onReorder: (oldIndex, newIndex) =>
                      _reorder(app, enabled, oldIndex, newIndex),
                  itemBuilder: (context, index) {
                    final source = enabled[index];
                    return _sourceRow(
                      key: ValueKey('enabled-${source.id}'),
                      app: app,
                      source: source,
                      enabled: true,
                      index: index,
                      total: enabled.length,
                    );
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SettingsAnchor(
          id: 'disabled_sources',
          child: SettingsSectionCard(
            icon: Icons.pause_circle_outline_rounded,
            title: '\u5df2\u5173\u95ed',
            subtitle: '\u5173\u95ed\u540e\u4e0d\u53c2\u4e0e\u641c\u7d22\u548c\u699c\u5355',
            action: SettingsBadge(
              label: '${disabled.length} \u4e2a',
              tone: SettingsBadgeTone.neutral,
            ),
            children: [
              if (disabled.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    '\u6240\u6709\u97f3\u6e90\u90fd\u5df2\u542f\u7528',
                  ),
                )
              else
                for (final source in disabled)
                  _sourceRow(
                    key: ValueKey('disabled-${source.id}'),
                    app: app,
                    source: source,
                    enabled: false,
                    index: 0,
                    total: disabled.length,
                  ),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  bool _isDirectOnly(AppState app) {
    final enabled = app.settings.enabledSources.isEmpty
        ? app.sources.map((e) => e.id).toSet()
        : app.settings.enabledSources.toSet();
    final direct = app.sources
        .where((s) => _directIds.contains(s.id))
        .map((e) => e.id)
        .toSet();
    return enabled.length == direct.length && enabled.containsAll(direct);
  }

  bool _isAllEnabled(AppState app) {
    final enabled = app.settings.enabledSources.isEmpty
        ? app.sources.map((e) => e.id).toSet()
        : app.settings.enabledSources.toSet();
    return enabled.length == app.sources.length;
  }

  Future<void> _setDirectOnly(AppState app) async {
    final ids = [
      for (final s in app.sources)
        if (_directIds.contains(s.id)) s.id,
    ];
    await app.setEnabledSources(
      ids.isEmpty ? app.sources.map((e) => e.id).toList() : ids,
    );
    if (mounted)
      showAppSnack(
        context,
        '\u5df2\u4ec5\u4fdd\u7559\u56fd\u5185\u76f4\u8fde\u97f3\u6e90',
      );
  }

  Future<void> _reorder(
    AppState app,
    List<SourceInfo> enabled,
    int oldIndex,
    int newIndex,
  ) async {
    final list = List<SourceInfo>.from(enabled);
    if (newIndex > oldIndex) newIndex -= 1;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    await app.setEnabledSources(list.map((e) => e.id).toList());
  }

  Future<void> _toggle(AppState app, SourceInfo source, bool enabled) async {
    final ids = app.settings.enabledSources.isEmpty
        ? app.sources.map((e) => e.id).toList()
        : List<String>.from(app.settings.enabledSources);
    if (enabled) {
      ids.remove(source.id);
    } else {
      if (!ids.contains(source.id)) ids.add(source.id);
    }
    if (ids.isEmpty) {
      if (mounted)
        showAppSnack(
          context,
          '\u81f3\u5c11\u4fdd\u7559\u4e00\u4e2a\u97f3\u6e90',
        );
      return;
    }
    await app.setEnabledSources(ids);
  }

  Widget _sourceRow({
    required Key key,
    required AppState app,
    required SourceInfo source,
    required bool enabled,
    required int index,
    required int total,
  }) {
    final capabilityNote = source.capabilitySummary;
    final caveatNote = [
      if (source.previewOnly) '仅提供试听片段，完整播放/下载需订阅或凭据',
      if (source.needsConfig && !source.previewOnly) '需要配置平台凭据',
      if (source.credentialHint.isNotEmpty) source.credentialHint,
      if (source.caveats.isNotEmpty) ...source.caveats,
      if (source.note.isNotEmpty) source.note,
    ].where((e) => e.trim().isNotEmpty).toSet().join(' · ');
    return Material(
      key: key,
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _toggle(app, source, enabled),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Row(
            children: [
              if (enabled)
                ReorderableDragStartListener(
                  index: index,
                  child: Icon(
                    Icons.drag_handle_rounded,
                    color: context.neutral(0.35),
                  ),
                )
              else
                Icon(
                  Icons.add_circle_outline_rounded,
                  color: context.neutral(0.35),
                ),
              const SizedBox(width: 10),
              _SourceIcon(sourceId: source.id, active: enabled, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.name,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      capabilityNote,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.neutral(0.5),
                      ),
                    ),
                    if (caveatNote.isNotEmpty || source.previewOnly) ...[
                      const SizedBox(height: 2),
                      Text(
                        caveatNote.isEmpty ? '仅试听片段' : caveatNote,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.35,
                          color: source.previewOnly
                              ? const Color(0xFFB8860B)
                              : context.neutral(0.38),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                value: enabled,
                onChanged: (_) => _toggle(app, source, enabled),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceIcon extends StatelessWidget {
  const _SourceIcon({
    required this.sourceId,
    required this.active,
    this.size = 36,
  });
  final String sourceId;
  final bool active;
  final double size;

  static String? _asset(String id) {
    const known = {
      'netease',
      'qq',
      'kugou',
      'kuwo',
      'migu',
      'bilibili',
      'apple',
      'spotify',
      'soda',
      'youtubemusic',
      'joox',
      'qianqian',
      'fivesing',
      'jamendo',
      'yunting',
      'mhub',
      'local',
    };
    final key = id == 'youtube' ? 'youtubemusic' : id;
    if (!known.contains(key)) return null;
    return 'assets/icons/sources/$key.svg';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = active ? AppColors.accent : scheme.onSurfaceVariant;
    final asset = _asset(sourceId);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.32),
        color: base.withValues(alpha: active ? 0.14 : 0.08),
        border: Border.all(color: base.withValues(alpha: active ? 0.28 : 0.12)),
      ),
      child: asset != null
          ? SvgPicture.asset(
              asset,
              width: size * 0.52,
              height: size * 0.52,
              colorFilter: ColorFilter.mode(
                active
                    ? AppColors.accent
                    : scheme.onSurfaceVariant.withValues(alpha: 0.75),
                BlendMode.srcIn,
              ),
            )
          : Icon(
              Icons.music_note_rounded,
              size: size * 0.48,
              color: active
                  ? AppColors.accent
                  : scheme.onSurfaceVariant.withValues(alpha: 0.75),
            ),
    );
  }
}
