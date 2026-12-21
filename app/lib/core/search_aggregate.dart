import 'models.dart';

// 完整移植自 myMusic 的 TrackMatcher + TrackNormalizer + rank：
// 跨平台搜索结果按归一化元数据模糊分组，再以 RRF+覆盖度+元数据加权排名。

enum _VersionKind {
  live,
  remix,
  instrumental,
  acoustic,
  cover,
  demo,
  alternate,
  studio,
}

enum _MatchMethod { isrc, native }

class _MatchScore {
  const _MatchScore(
    this.total,
    this.title,
    this.artist,
    this.duration,
    this.album, {
    this.method = _MatchMethod.native,
    this.reason = '',
    this.rejected = false,
  });

  final double total;
  final double title;
  final double artist;
  final double duration;
  final double album;
  final _MatchMethod method;
  final String reason;
  final bool rejected;
}

class _NormalizedTrack {
  const _NormalizedTrack({
    required this.titleKey,
    required this.displayTitle,
    required this.artists,
    required this.artistKeys,
    required this.primaryArtistKey,
    required this.rawArtistKey,
    required this.albumKey,
    required this.version,
    required this.durationSec,
    required this.durationReliable,
    required this.isVip,
    required this.providerId,
  });

  final String titleKey;
  final String displayTitle;
  final List<String> artists;
  final List<String> artistKeys;
  final String primaryArtistKey;
  final String rawArtistKey;
  final String albumKey;
  final _VersionKind version;
  final int durationSec;
  final bool durationReliable;
  final bool isVip;
  final String providerId;
}

class _TrackSource {
  const _TrackSource({
    required this.providerId,
    required this.song,
    required this.originalRank,
    required this.isVip,
  });

  final String providerId;
  final Song song;
  final int originalRank;
  final bool isVip;
}

class _Group {
  _Group(this.normalized, _TrackSource first)
    : song = first.song,
      sources = [first],
      alternatives = [],
      bestScore = 1,
      occurrences = 1,
      rrf = 1 / (60 + first.originalRank),
      providers = {first.providerId};

  _NormalizedTrack normalized;
  Song song;
  final List<_TrackSource> sources;
  final List<_TrackSource> alternatives;
  double bestScore;
  int occurrences;
  double rrf;
  final Set<String> providers;
}

class _Ranked {
  const _Ranked(this.group, this.score);
  final _Group group;
  final double score;
}

class _TrackNormalizer {
  static final _bracketRegex = RegExp(r'[（(\[【][^）\])】]*[）\])】]');
  static final _featRegex = RegExp(
    r'(?:^|[\s（(\[])(?:feat\.?|ft\.?|featuring)\s+([^）\])】]+)',
    caseSensitive: false,
  );
  static final _leadingTrackNo = RegExp(r'^\s*\d{1,3}\s*[.\-、]\s*');
  static final _multiSpace = RegExp(r'\s+');
  static final _noiseRegex = RegExp(
    r'\b(4k|8k|hd|mv|official\s*video|official\s*audio|lyric\s*video|visualizer|audio|video)\b|官方\s*mv|官方版|高清|完整版|无损|mv版|现场版',
    caseSensitive: false,
  );
  static final _dramaRegex = RegExp(
    r'[-–—]?\s*(电视剧|电影|网剧|动漫|动画|游戏)?\s*《[^》]*》\s*(主题曲|片尾曲|插曲|推广曲|宣传曲|原声带|ost)?|(电视剧|电影|网剧|动漫|动画|游戏)\s*[^，。；]*\s*(主题曲|片尾曲|插曲|推广曲|宣传曲|原声带|ost)',
    caseSensitive: false,
  );
  static final _artistSeparator = RegExp(
    r'\s*(?:/|、|,|，|;|；|&|＆|\bfeat\.?|\bft\.?|\bwith\b|\s+x\s+)\s*',
    caseSensitive: false,
  );
  static final _punctuation = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static final _liveWord = RegExp(
    r'\blive\b|现场|演唱会|concert',
    caseSensitive: false,
  );
  static final _remixWord = RegExp(
    r'\bremix\b|混音|dj\s*版|club\s*mix',
    caseSensitive: false,
  );
  static final _instrumentalWord = RegExp(
    r'\binstrumental\b|伴奏|off\s*vocal|karaoke|纯音乐|纯伴奏',
    caseSensitive: false,
  );
  static final _acousticWord = RegExp(
    r'\bacoustic\b|unplugged|不插电',
    caseSensitive: false,
  );
  static final _coverWord = RegExp(
    r'\bcover\b|翻唱|女声版|男声版|童声版|钢琴版|吉他版|piano\s*version|guitar\s*version',
    caseSensitive: false,
  );
  static final _demoWord = RegExp(r'\bdemo\b|小样', caseSensitive: false);
  static final _alternateWord = RegExp(
    r'\brestrung\b|\bstripped\b|\bsped\s*up\b|\bslowed\b|\bnightcore\b|\b8d\b|\btv\s*size\b|'
    r'\breprise\b|\bre-?record(?:ed|ing)?\b|\borchestr(a|al)\b|\bacap+p?ella\b|\bmusic\s*box\b|\blullaby\b|'
    r'\bradio\s*edit\b|\bbass\s*boost(ed)?\b|\breverb\b|'
    r'加速版|减速版|慢速版|升调版|降调版|合唱版|对唱版|男版|女版',
    caseSensitive: false,
  );

  static _NormalizedTrack normalize(Song song, String providerId) {
    final rawTitle = song.displayName.trim().isEmpty
        ? '未命名歌曲'
        : song.displayName.trim();
    final rawArtist = song.displayArtist.trim();
    final version = detectVersion(rawTitle);
    final titleArtists = extractFeatArtists(rawTitle);
    final artists = (splitArtists(rawArtist) + titleArtists)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    var cleanedTitle = cleanTitle(rawTitle, artists);
    var titleKey = keyOf(cleanedTitle);
    if (titleKey.isEmpty) titleKey = keyOf(rawTitle);
    final artistKeys = artists.map(keyOf).where((e) => e.isNotEmpty).toList();
    final durationSec = song.duration > 0 ? song.duration : 0;
    return _NormalizedTrack(
      titleKey: titleKey,
      displayTitle: rawTitle,
      artists: artists,
      artistKeys: artistKeys,
      primaryArtistKey: artistKeys.isNotEmpty ? artistKeys.first : '',
      rawArtistKey: keyOf(rawArtist),
      albumKey: keyOf(song.album),
      version: version,
      durationSec: durationSec,
      durationReliable: durationSec > 0,
      isVip: song.isVip,
      providerId: providerId.isEmpty ? song.source : providerId,
    );
  }

  static String keyOf(String value) {
    if (value.trim().isEmpty) return '';
    var normalized = value
        .toLowerCase()
        .replaceAll('’', "'")
        .replaceAll('‘', "'")
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('－', '-')
        .replaceAll('\u200B', '')
        .replaceAll('\uFEFF', '');
    return normalized.replaceAll(_punctuation, '');
  }

  static List<String> splitArtists(String value) {
    if (value.trim().isEmpty) return const [];
    return value
        .split(_artistSeparator)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && e.toLowerCase() != '未知歌手')
        .toList();
  }

  static _VersionKind detectVersion(String value) {
    final text = value.toLowerCase();
    if (_liveWord.hasMatch(text)) return _VersionKind.live;
    if (_remixWord.hasMatch(text)) return _VersionKind.remix;
    if (_instrumentalWord.hasMatch(text)) return _VersionKind.instrumental;
    if (_acousticWord.hasMatch(text)) return _VersionKind.acoustic;
    if (_coverWord.hasMatch(text)) return _VersionKind.cover;
    if (_demoWord.hasMatch(text)) return _VersionKind.demo;
    if (_alternateWord.hasMatch(text)) return _VersionKind.alternate;
    return _VersionKind.studio;
  }

  static List<String> extractFeatArtists(String title) {
    final match = _featRegex.firstMatch(title);
    if (match == null) return const [];
    final tail = match.group(1) ?? '';
    return tail
        .split(_artistSeparator)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static String cleanTitle(String rawTitle, List<String> artists) {
    var title = rawTitle.replaceFirst(_leadingTrackNo, '');
    title = title.replaceFirst(_featRegex, ' ');
    title = title.replaceFirst(_bracketRegex, ' ');
    title = title.replaceAll(_noiseRegex, ' ');
    title = title.replaceAll(_dramaRegex, ' ');
    title = title.replaceAll('《', ' ').replaceAll('》', ' ');
    title = title.replaceFirst(
      RegExp(
        r'[-–—]\s*(live|remix|acoustic|instrumental|demo|cover|伴奏|现场|翻唱|混音)\s*$',
        caseSensitive: false,
      ),
      ' ',
    );
    title = title.replaceFirst(
      RegExp(
        r'\s*[-–—]\s*(remaster(ed)?|deluxe|explicit|clean|edition|version)\s*$',
        caseSensitive: false,
      ),
      ' ',
    );
    title = title.replaceFirst(RegExp(r'\s*[-–—]\s*$'), ' ');
    title = title.replaceAll(_multiSpace, ' ').trim();

    if (artists.isNotEmpty) {
      final dashParts = title
          .split(RegExp(r'\s+[-–—]\s+'))
          .map((e) => e.trim())
          .toList();
      if (dashParts.length == 2) {
        final leftIsArtist = artists.any(
          (e) => keyOf(e) == keyOf(dashParts[0]),
        );
        final rightIsArtist = artists.any(
          (e) => keyOf(e) == keyOf(dashParts[1]),
        );
        if (leftIsArtist && !rightIsArtist) {
          title = dashParts[1];
        } else if (rightIsArtist && !leftIsArtist) {
          title = dashParts[0];
        }
      }
      final titleKey = keyOf(title);
      final artistKey = artists
          .map(keyOf)
          .firstWhere(
            (e) =>
                e.isNotEmpty &&
                titleKey.startsWith(e) &&
                titleKey.length > e.length,
            orElse: () => '',
          );
      if (artistKey.isNotEmpty) {
        String? rawPrefix;
        for (final e in artists) {
          if (keyOf(e) == artistKey) {
            rawPrefix = e;
            break;
          }
        }
        if (rawPrefix != null) title = title.replaceFirst(rawPrefix, '').trim();
      }
    }
    return title.isEmpty ? rawTitle : title;
  }
}

class _TrackMatcher {
  static const double reviewThreshold = 0.72;

  static _MatchScore scoreNormalized(
    Song source,
    _NormalizedTrack a,
    Song candidate,
    _NormalizedTrack b,
  ) {
    final isrcA = _isrc(source);
    final isrcB = _isrc(candidate);
    if (isrcA != null && isrcB != null && isrcA == isrcB) {
      return _MatchScore(
        1,
        1,
        1,
        1,
        1,
        method: _MatchMethod.isrc,
        reason: 'ISRC 一致',
      );
    }

    final title = _stringSimilarity(a.titleKey, b.titleKey);
    final artist = _artistSimilarity(a, b);
    final bothDurationsReliable = a.durationReliable && b.durationReliable;
    final durationDiff = (a.durationSec - b.durationSec).abs();
    final duration = !bothDurationsReliable
        ? 0.7
        : durationDiff <= 2
        ? 1.0
        : (1 - (durationDiff / 15).clamp(0.0, 1.0));
    final album = (a.albumKey.isEmpty || b.albumKey.isEmpty)
        ? 0.5
        : _stringSimilarity(a.albumKey, b.albumKey);
    var total = title * 0.40 + artist * 0.30 + duration * 0.20 + album * 0.10;
    var reason = '';

    if (!_sameVersion(a.version, b.version)) {
      total = total < 0.55 ? total : 0.55;
      reason = '版本不同';
    }
    if (title < 0.65) {
      return _MatchScore(
        0,
        title,
        artist,
        duration,
        album,
        reason: '标题差异过大',
        rejected: true,
      );
    }
    if (bothDurationsReliable && durationDiff > 10) {
      total = total < 0.60 ? total : 0.60;
      reason = '时长差异过大';
    }
    if (artist < 0.45 &&
        !(title >= 0.98 && (!bothDurationsReliable || durationDiff <= 2))) {
      return _MatchScore(
        total,
        title,
        artist,
        duration,
        album,
        reason: '歌手不匹配',
        rejected: true,
      );
    }
    return _MatchScore(total, title, artist, duration, album, reason: reason);
  }

  /// 跨平台模糊分组：按平台优先级遍历去重后的歌曲，与已有组做模糊评分，
  /// ≥threshold 合并进该组，≥0.72 记为备选，否则建新组。
  static List<_Group> group(
    Map<String, List<Song>> results,
    double threshold,
    List<String> priority,
  ) {
    final providerOrder =
        priority.where(results.containsKey).toList() +
        results.keys.where((e) => !priority.contains(e)).toList();
    final groups = <_Group>[];
    final seen = <String>{};
    for (final providerId in providerOrder) {
      final songs = results[providerId] ?? const <Song>[];
      var index = 0;
      for (final song in songs) {
        index++;
        if (!seen.add(song.key)) continue;
        final normalized = _TrackNormalizer.normalize(song, providerId);
        final source = _TrackSource(
          providerId: providerId,
          song: song,
          originalRank: index,
          isVip: song.isVip,
        );
        _Group? bestGroup;
        _MatchScore? bestScore;
        for (final group in groups) {
          if (!_sameVersion(group.normalized.version, normalized.version)) {
            continue;
          }
          final candidateScore = scoreNormalized(
            song,
            normalized,
            group.song,
            group.normalized,
          );
          if (bestScore == null || candidateScore.total > bestScore.total) {
            bestScore = candidateScore;
            bestGroup = group;
          }
        }
        if (bestGroup != null &&
            bestScore != null &&
            bestScore.total >= threshold) {
          bestGroup.occurrences++;
          bestGroup.rrf += 1 / (60 + index);
          bestGroup.providers.add(providerId);
          bestGroup.bestScore = bestGroup.bestScore > bestScore.total
              ? bestGroup.bestScore
              : bestScore.total;
          // 充分利用返回数据：合并重复项时选码率/体积最高的副本做代表，
          // 低音质平台先返回也不会拉低展示质量。
          if (_preferQuality(song, bestGroup.song)) {
            bestGroup.song = song;
            bestGroup.normalized = normalized;
          }
        } else if (bestGroup != null &&
            bestScore != null &&
            bestScore.total >= reviewThreshold) {
          if (bestGroup.alternatives.every(
            (e) => e.song.key != source.song.key,
          )) {
            bestGroup.alternatives.add(source);
          }
          bestGroup.rrf += 1 / (60 + index);
        } else {
          groups.add(_Group(normalized, source));
        }
      }
    }
    return groups;
  }

  /// RRF + 覆盖度 + 可播性 + 元数据完整度的加权排名。
  static List<_Group> rank(
    List<_Group> groups,
    int providerCount,
    List<String> priority,
  ) {
    if (groups.isEmpty) return groups;
    final rrf = groups.map((g) => g.rrf).toList();
    var maxRrf = 0.0;
    for (final value in rrf) {
      if (value > maxRrf) maxRrf = value;
    }
    final ranked = <_Ranked>[];
    for (var index = 0; index < groups.length; index++) {
      final group = groups[index];
      final coverage =
          (group.providers.length / (providerCount < 1 ? 1 : providerCount))
              .clamp(0.0, 1.0);
      var playability = 0.0;
      for (final source in group.sources) {
        var value = source.isVip ? 0.35 : 1.0;
        if (source.song.isInvalid) value = value > 0.1 ? 0.1 : value;
        if (source.song.isPreview) value = value > 0.2 ? 0.2 : value;
        if (value > playability) playability = value;
      }
      final metadata =
          [
            group.song.cover.isNotEmpty,
            group.song.album.isNotEmpty,
            group.song.duration > 0,
          ].where((e) => e).length /
          3.0;
      final score =
          0.60 * (rrf[index] / (maxRrf == 0 ? 1 : maxRrf)) +
          0.20 * coverage +
          0.15 * playability +
          0.05 * metadata;
      ranked.add(_Ranked(group, score));
    }
    ranked.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return a.group.song.displayName.compareTo(b.group.song.displayName);
    });
    return ranked.map((e) => e.group).toList();
  }

  static bool _sameVersion(_VersionKind a, _VersionKind b) {
    return a == b || a == _VersionKind.studio || b == _VersionKind.studio;
  }

  /// 同一首的多个平台副本里，码率更高（或码率相同但体积更大）的
  /// 更适合作为代表：展示、试听、下载都用它。
  static bool _preferQuality(Song candidate, Song current) {
    if (candidate.bitrate != current.bitrate) {
      return candidate.bitrate > current.bitrate;
    }
    return candidate.size > current.size;
  }

  static double _artistSimilarity(_NormalizedTrack a, _NormalizedTrack b) {
    if (a.artistKeys.isEmpty || b.artistKeys.isEmpty) return 0.5;
    const unknown = {'未知歌手', 'unknown', '群星', 'variousartists'};
    if (a.artistKeys.every((e) => unknown.contains(e)) ||
        b.artistKeys.every((e) => unknown.contains(e))) {
      return 0.5;
    }
    final setA = a.artistKeys.toSet();
    final setB = b.artistKeys.toSet();
    final intersection = setA.intersection(setB).length.toDouble();
    final union = setA.union(setB).length.toDouble();
    final jaccard = union == 0 ? 0.5 : intersection / union;
    final primary =
        a.primaryArtistKey.isNotEmpty &&
            a.primaryArtistKey == b.primaryArtistKey
        ? 1.0
        : _stringSimilarity(a.primaryArtistKey, b.primaryArtistKey);
    final full = _stringSimilarity(a.rawArtistKey, b.rawArtistKey);
    var result = jaccard;
    if (primary > result) result = primary;
    if (full > result) result = full;
    return result.clamp(0.0, 1.0);
  }

  static double _stringSimilarity(String a, String b) {
    if (a == b) return a.isEmpty ? 0 : 1;
    if (a.isEmpty || b.isEmpty) return 0;
    final dp = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
    for (var i = 0; i <= a.length; i++) {
      dp[i][0] = i;
    }
    for (var j = 0; j <= b.length; j++) {
      dp[0][j] = j;
    }
    for (var i = 1; i <= a.length; i++) {
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        var best = dp[i - 1][j] + 1;
        if (dp[i][j - 1] + 1 < best) best = dp[i][j - 1] + 1;
        if (dp[i - 1][j - 1] + cost < best) best = dp[i - 1][j - 1] + cost;
        dp[i][j] = best;
        if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
          final transposition = dp[i - 2][j - 2] + 1;
          if (transposition < dp[i][j]) dp[i][j] = transposition;
        }
      }
    }
    final longer = a.length > b.length ? a.length : b.length;
    final ratio = 1 - dp[a.length][b.length] / longer;
    final shorter = a.length <= b.length ? a : b;
    final long = a.length <= b.length ? b : a;
    final containment = shorter.length >= 2 && long.contains(shorter)
        ? 0.85 + 0.15 * shorter.length / long.length
        : 0.0;
    final result = ratio > containment ? ratio : containment;
    return result.clamp(0.0, 1.0);
  }

  static String? _isrc(Song song) {
    for (final key in ['isrc', 'ISRC', 'isrc_code', 'isrcCode']) {
      final value = song.extra[key]?.trim();
      if (value != null && value.isNotEmpty) return value.toUpperCase();
    }
    return null;
  }
}

/// 聚合入口：跨平台搜索结果按归一化元数据模糊分组（标题/歌手/时长/专辑加权
/// 评分，阈值 0.88，0.72 以上记为备选），再以 RRF+覆盖度+可播性+元数据加权
/// 排名，返回按排名排列的聚合结果。
class AggregatedSong {
  const AggregatedSong({
    required this.song,
    required this.sources,
    required this.occurrences,
  });

  final Song song;

  /// 命中的平台显示名（如 网易云音乐/QQ音乐/酷狗音乐）。
  final List<String> sources;
  final int occurrences;
}

List<AggregatedSong> aggregateSearchResults(
  SearchResponse response, {
  String query = '',
  List<String> priority = const [],
}) {
  final results = <String, List<Song>>{};
  final names = <String, String>{};
  for (final group in response.groups) {
    if (group.source.isEmpty) continue;
    results[group.source] = group.songs;
    names[group.source] = group.name;
  }
  if (results.isEmpty) return const [];
  final groups = _TrackMatcher.group(results, 0.88, priority);
  final ranked = _TrackMatcher.rank(groups, results.length, priority);
  return ranked.map((group) {
    final sources = group.providers.map((id) => names[id] ?? id).toList()
      ..sort();
    return AggregatedSong(
      song: group.song,
      sources: sources,
      occurrences: group.occurrences,
    );
  }).toList();
}
