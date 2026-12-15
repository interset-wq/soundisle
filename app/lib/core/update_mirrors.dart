import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// GitHub 加速线路。
///
/// 国内直连 `github.com` / `api.github.com` 经常超时，而 Release 资产动辄几十
/// MB，一次失败就白等。这里内置一小份前缀式镜像：把原地址拼在镜像后面即可
/// 得到可访问的地址，装不上的时候按顺序换下一条。
///
/// 排序铁律沿用 myMusic：镜像优先、直连最后兜底。能代理 `api.github.com` 的
/// 线路才适合查版本，只转发 `raw.githubusercontent.com` 的线路只适合取小文件。
enum MirrorKind {
  /// 把原地址整段拼在前缀后面，最常见的加速器形态。
  prefix,

  /// 只替换 `raw.githubusercontent.com` 这个主机名，Release 资产用不了。
  rawHost,
}

/// 一条镜像线路。内置线路与远程清单合并后都是这个形状。
class UpdateMirror {
  const UpdateMirror({
    required this.id,
    this.label = '',
    required this.prefix,
    this.kind = MirrorKind.prefix,
    this.proxiesApi = false,
    this.tier = tierFast,
    this.enabled = true,
  });

  /// 稳定的内部标识，日志和排错用；远程清单靠它定位要替换哪一条。
  final String id;

  /// 给人看的名字，默认用 [id]。
  final String label;

  /// [MirrorKind.prefix] 是拼在原地址前的前缀（空串表示直连）；
  /// [MirrorKind.rawHost] 只存主机名。
  final String prefix;

  final MirrorKind kind;

  /// 是否能转发 `api.github.com`（查版本要它）。
  final bool proxiesApi;

  /// 排序档位，越小越先用。
  final int tier;

  final bool enabled;

  /// 展示用名字。
  String get displayName => label.isNotEmpty ? label : id;

  /// 为 [target] 拼出这条线路的地址；这条线路用不上时返回 null
  /// （比如 raw_host 线路遇到 Release 资产，拼出来也是 404，不如不生成）。
  String? urlFor(String target) {
    switch (kind) {
      case MirrorKind.prefix:
        if (prefix.isEmpty) return target;
        return '${prefix.replaceFirst(RegExp(r'/+$'), '')}/$target';
      case MirrorKind.rawHost:
        const rawPrefix = 'https://raw.githubusercontent.com/';
        if (!target.startsWith(rawPrefix)) return null;
        final host = prefix.replaceFirst(RegExp(r'/+$'), '');
        return target.replaceFirst(rawPrefix, 'https://$host/');
    }
  }
}

/// 档位：镜像最快，国内直连次之，慢镜像再次之，只服务 raw 的最后。
const int tierFast = 0;
const int tierDirect = 1;
const int tierSlow = 2;
const int tierRawOnly = 3;

/// 内置线路，顺序即尝试顺序。
const List<UpdateMirror> builtInUpdateMirrors = [
  UpdateMirror(
    id: 'gh-proxy.org',
    prefix: 'https://gh-proxy.org/',
    proxiesApi: true,
    tier: tierFast,
  ),
  UpdateMirror(
    id: 'gh-proxy.com',
    prefix: 'https://gh-proxy.com/',
    proxiesApi: true,
    tier: tierFast,
  ),
  UpdateMirror(id: 'ghfast.top', prefix: 'https://ghfast.top/', tier: tierFast),
  UpdateMirror(id: 'gh.3w.pm', prefix: 'https://gh.3w.pm/', tier: tierFast),
  UpdateMirror(
    id: 'cors.isteed.cc',
    prefix: 'https://cors.isteed.cc/',
    tier: tierSlow,
  ),
  UpdateMirror(id: 'ghproxy.net', prefix: 'https://ghproxy.net/', tier: tierSlow),
  UpdateMirror(id: 'direct', prefix: '', proxiesApi: true, tier: tierDirect),
];

/// 远程镜像清单的地址。放 gitee 而不是 GitHub，是因为清单要解决的就是
/// 「GitHub 线路全挂」——清单本身必须在一个独立的故障域里。
///
/// 仓库内容就是根目录的 `mirrors.json`，加线路、调顺序、下线失效域名只改
/// 那个文件，不用发版。构建时可以用 `--dart-define=SOUNDISLE_MIRROR_LIST=<url>`
/// 覆盖，验证「清单被替换」这条链路时不必真的改线上文件。
const List<String> mirrorListUrls = [
  String.fromEnvironment(
    'SOUNDISLE_MIRROR_LIST',
    defaultValue:
        'https://gitee.com/interset-wq/myMirror/raw/master/mirrors.json',
  ),
  // 备用第二站。正常不会用到（gitee 通就返回了），只有在 gitee 被墙或仓库没了、
  // 但 GitHub 刚好能连时才有意义——多花一次请求，换一种自救机会。
  'https://raw.githubusercontent.com/interset-wq/soundisle/main/scripts/mirrors.json',
];

/// 远程清单的结构，与 [UpdateMirror] 字段一一对应。
class RemoteMirrorList {
  const RemoteMirrorList(this.mirrors);

  static const schema = 'soundisle.mirror/v1';

  /// 远程清单上限：挡住写飘了的文件把探测成本放大。
  static const maxEntries = 40;

  final List<UpdateMirror> mirrors;

  /// 解析失败返回 null：格式不对、schema 不对、主机不安全、一条都没有。
  static RemoteMirrorList? tryParse(String body) {
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    if (decoded['schema'] != schema) return null;
    final raw = decoded['mirrors'];
    if (raw is! List) return null;
    final mirrors = <UpdateMirror>[];
    for (final entry in raw.take(maxEntries)) {
      if (entry is! Map<String, dynamic>) continue;
      final id = (entry['id'] as String? ?? '').trim();
      final base = (entry['base'] as String? ?? '').trim();
      if (id.isEmpty) continue;
      // `direct` 是内建兜底：地址固定为空前缀，远程只能调整它的说明文字，
      // 不能真的给它塞一个前缀（否则会拼出镜像套镜像的地址）。
      if (id == 'direct') {
        mirrors.add(
          UpdateMirror(
            id: id,
            label: (entry['label'] as String? ?? '').trim(),
            prefix: '',
            proxiesApi: true,
            tier: tierDirect,
            enabled: true,
          ),
        );
        continue;
      }
      if (base.isEmpty) continue;
      final kind = '${entry['kind'] ?? 'prefix'}'.toLowerCase() == 'raw_host'
          ? MirrorKind.rawHost
          : MirrorKind.prefix;
      final prefix = kind == MirrorKind.prefix
          ? '${base.replaceFirst(RegExp(r'/+$'), '')}/'
          : base.replaceFirst(RegExp(r'/+$'), '');
      // raw_host 补成完整 URL 才能过校验；过不了的就地丢掉——远程文件写
      // 飘了不该把请求指向本机或内网。
      final checkUrl = kind == MirrorKind.rawHost ? 'https://$prefix/' : prefix;
      if (!isSafeMirrorBase(checkUrl)) continue;
      mirrors.add(
        UpdateMirror(
          id: id,
          label: (entry['label'] as String? ?? '').trim(),
          prefix: prefix,
          kind: kind,
          proxiesApi: entry['api'] == true,
          tier: _clampTier(entry['tier']),
          enabled: entry['enabled'] != false,
        ),
      );
    }
    if (mirrors.isEmpty) return null;
    return RemoteMirrorList(mirrors);
  }

  static int _clampTier(Object? value) {
    final tier = value is int
        ? value
        : int.tryParse('${value ?? ''}') ?? tierFast;
    if (tier < tierFast) return tierFast;
    if (tier > tierRawOnly) return tierRawOnly;
    return tier;
  }
}

/// 一条线路地址是否可以接受。
///
/// 远程清单等于把「请求发往哪里」交给服务端，所以限制必须做在客户端：
/// 只接受 https + 443、不带用户信息/查询串/片段，主机不能是本机或内网。
bool isSafeMirrorBase(String base) {
  final uri = Uri.tryParse(base.trim());
  if (uri == null) return false;
  if (uri.scheme != 'https' || uri.port != 443) return false;
  if (uri.userInfo.isNotEmpty) return false;
  if (uri.hasQuery || uri.hasFragment) return false;
  return !_isLocalHost(uri.host);
}

/// 按字面判断，不做 DNS 解析——解析结论依赖运行环境，而这一层只是预检。
bool _isLocalHost(String host) {
  final normalized = host.trim().toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  if (normalized.isEmpty) return true;
  const localSuffixes = [
    '.localhost',
    '.local',
    '.lan',
    '.internal',
    '.home.arpa',
  ];
  if (normalized == 'localhost') return true;
  for (final suffix in localSuffixes) {
    if (normalized.endsWith(suffix)) return true;
  }
  final bare = normalized.replaceAll(RegExp(r'^\[|\]$'), '');
  // 数字字面量（含 127.1、2130706433、0x7f000001 这类简写）一律按本地处理：
  // 公网镜像不会用 IP 字面量。
  if (RegExp(r'^[0-9.]+$').hasMatch(bare)) return true;
  if (bare.contains(':')) return true;
  if (bare.startsWith('0x')) return true;
  return false;
}

/// 远程覆盖内置：同 id 整体替换（改地址、改档位、下线都行），新 id 追加。
///
/// 两条铁律：档位夹在 0..3；`direct` 永远保留且档位锁定，远程清单再坏也
/// 换不掉「直连」这条兜底。
List<UpdateMirror> mergeMirrors(
  List<UpdateMirror> builtIn,
  List<UpdateMirror> remote,
) {
  if (remote.isEmpty) return builtIn;
  final merged = <String, UpdateMirror>{
    for (final mirror in builtIn) mirror.id: mirror,
  };
  for (final entry in remote) {
    final pinned = entry.id == 'direct';
    merged[entry.id] = UpdateMirror(
      id: entry.id,
      label: entry.label,
      prefix: pinned ? '' : entry.prefix,
      kind: pinned ? MirrorKind.prefix : entry.kind,
      proxiesApi: pinned ? true : entry.proxiesApi,
      tier: pinned ? tierDirect : entry.tier,
      enabled: pinned ? true : entry.enabled,
    );
  }
  final routes = merged.values.where((mirror) => mirror.enabled).toList()
    ..sort((a, b) => a.tier.compareTo(b.tier));
  return routes;
}

/// 当前生效的线路表。启动时先放内置，拉到远程清单后整体替换。
///
/// 内存里只有一份，检查更新和下载都读它，所以刷新一次全应用生效。
class MirrorRegistry {
  MirrorRegistry._();

  static const _prefList = 'update.mirror_list';
  static const _prefAt = 'update.mirror_list_at';
  static const _ttl = Duration(hours: 6);

  /// 生效中的线路。任何时刻都不为空（最少也是内置表）。
  static List<UpdateMirror> routes = builtInUpdateMirrors;

  /// 远程清单拉过 / 用过的时间，仅用于判断新鲜度。
  static DateTime? fetchedAt;

  /// 线上清单是否真的应用成功过，界面排错时看它。
  static bool remoteApplied = false;

  static bool _refreshing = false;

  /// 先套用上次缓存的远程清单，过期了再悄悄刷新一次。
  ///
  /// 关键路径上可以无条件调用：它自己失败也不会抛，最多保持内置表。
  static Future<void> refreshIfStale() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      await _loadCache();
      final at = fetchedAt;
      if (at != null && DateTime.now().difference(at) < _ttl) return;
      await refresh();
    } finally {
      _refreshing = false;
    }
  }

  /// 立刻拉一次远程清单；成功返回 true。任何失败都只当没这回事。
  ///
  /// [urls] 只给测试用，正常调用走 [mirrorListUrls]。
  static Future<bool> refresh({List<String>? urls}) async {
    final targets = urls ?? mirrorListUrls;
    if (targets.isEmpty) return false;
    for (final url in targets) {
      HttpClient? client;
      try {
        client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 8);
        final request = await client.getUrl(Uri.parse(url));
        request.headers.set(HttpHeaders.userAgentHeader, 'Soundisle');
        final response = await request.close().timeout(
          const Duration(seconds: 10),
        );
        if (response.statusCode != 200) continue;
        final body = await response.transform(utf8.decoder).join();
        if (!applyRemote(body)) continue;
        await _saveCache(body);
        return true;
      } catch (_) {
        // 这条地址不通就换下一条；清单是增强项，不报错。
      } finally {
        client?.close(force: true);
      }
    }
    return false;
  }

  /// 用一份清单文本覆盖当前线路表，供拉取和测试共用。
  static bool applyRemote(String body) {
    final parsed = RemoteMirrorList.tryParse(body);
    if (parsed == null) return false;
    routes = mergeMirrors(builtInUpdateMirrors, parsed.mirrors);
    fetchedAt = DateTime.now();
    remoteApplied = true;
    return true;
  }

  /// 恢复内置表，测试用。
  static void reset() {
    routes = builtInUpdateMirrors;
    fetchedAt = null;
    remoteApplied = false;
  }

  static Future<void> _loadCache() async {
    if (remoteApplied) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final body = prefs.getString(_prefList);
      final at = prefs.getString(_prefAt);
      if (body == null || body.isEmpty) return;
      if (!applyRemote(body)) return;
      fetchedAt = DateTime.tryParse(at ?? '');
    } catch (_) {}
  }

  static Future<void> _saveCache(String body) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefList, body);
      await prefs.setString(_prefAt, DateTime.now().toIso8601String());
    } catch (_) {}
  }
}

/// [url] 依次经过所有可用线路得到的候选地址。
///
/// [forApi] 为真时只保留能代理 API 的线路，避免把 404 当成「没有新版本」；
/// 线路不适用（例如 raw_host 线路遇到 Release 资产）时直接跳过。
List<String> updateUrlCandidates(String url, {bool forApi = false}) {
  final candidates = <String>[];
  for (final mirror in MirrorRegistry.routes) {
    if (forApi && !mirror.proxiesApi) continue;
    final candidate = mirror.urlFor(url);
    if (candidate == null) continue;
    if (candidates.contains(candidate)) continue;
    candidates.add(candidate);
  }
  return candidates.isEmpty ? [url] : candidates;
}

/// 候选地址对应的线路名，界面提示「线路 ghfast.top」用。
String mirrorLabelFor(String candidateUrl) {
  for (final mirror in MirrorRegistry.routes) {
    if (mirror.prefix.isNotEmpty && mirror.urlFor(candidateUrl) == candidateUrl) {
      return mirror.displayName;
    }
  }
  final host = Uri.tryParse(candidateUrl)?.host ?? '';
  if (host.isEmpty) return candidateUrl;
  if (host == 'github.com' ||
      host == 'api.github.com' ||
      host.endsWith('githubusercontent.com')) {
    return 'GitHub 直连';
  }
  return host;
}