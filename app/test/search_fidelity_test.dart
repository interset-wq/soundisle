import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/history_models.dart';
import 'package:soundisle/core/models.dart';

void main() {
  test('Song round-trips unknown fields, extra and provider flags', () {
    final raw = <String, dynamic>{
      'id': 'row-1',
      'name': '晴天',
      'artist': '周杰伦',
      'album': '叶惠美',
      'album_id': 'album-1',
      'duration': 269,
      'size': 12345678,
      'bitrate': 320,
      'source': 'qq',
      'url': 'https://example.com/2.flac',
      'ext': 'flac',
      'cover': 'https://example.com/2.jpg',
      'link': 'https://y.qq.com/song/2',
      'extra': {
        'provider_only': 'second',
        'preview_only': 'true',
        'nested_future': 'kept',
      },
      'is_invalid': true,
      'is_vip': true,
      'unknown_payload': {
        'nested': ['a', 1],
      },
    };
    final song = Song.fromJson(raw);
    expect(song.isInvalid, isTrue);
    expect(song.isVip, isTrue);
    expect(song.extra['provider_only'], 'second');
    expect(song.extra['preview_only'], 'true');
    expect(song.isPreview, isTrue);
    expect(song.raw['unknown_payload'], {
      'nested': ['a', 1],
    });

    final encoded = song.toJson();
    expect(encoded['unknown_payload'], {
      'nested': ['a', 1],
    });
    expect(encoded['is_invalid'], isTrue);
    expect(encoded['extra'], {
      'provider_only': 'second',
      'preview_only': 'true',
      'nested_future': 'kept',
    });
    expect(encoded['size'], 12345678);
  });

  test(
    'Bilibili raw name stays intact while display helpers use cleaned values',
    () {
      final song = Song.fromJson({
        'id': 'BV1|1',
        'name': '<em class="keyword">晴天</em> &amp; 现场版',
        'artist': '某个UP主',
        'album': 'BV1',
        'source': 'bilibili',
        'extra': {
          'preview_only': 'true',
          'needs_metadata': 'true',
          'display_name': '晴天 & 现场版',
          'display_artist': '某个UP主',
          'raw_title': '晴天 & 现场版',
        },
      });
      expect(song.name, '<em class="keyword">晴天</em> &amp; 现场版');
      expect(song.displayName, '晴天 & 现场版');
      expect(song.displayArtist, '某个UP主');
      expect(song.needsBilibiliMetadata, isTrue);
      expect(song.isPreview, isFalse);
      expect(song.extra['preview_only'], 'true');
      expect(song.toJson()['name'], '<em class="keyword">晴天</em> &amp; 现场版');
    },
  );

  test(
    'Playlist, TopList and category keep play_count, extra and unknown fields',
    () {
      final playlist = Playlist.fromJson({
        'id': 'pl-1',
        'name': '歌单',
        'track_count': 11,
        'play_count': 101,
        'source': '',
        'extra': {'tag': '华语'},
        'provider_future': 'kept',
      });
      expect(playlist.playCount, 101);
      expect(playlist.source, isEmpty);
      expect(playlist.extra['tag'], '华语');

      final fallback = Playlist.fromJson({
        'id': 'pl-1',
        'source': '',
      }, fallbackSource: 'qq');
      expect(fallback.source, 'qq');
      expect(fallback.raw['source'], '');
      expect(fallback.toJson()['provider_future'], isNull);
      expect(fallback.toJson()['source'], 'qq');

      final chart = TopList.fromJson({
        'id': 'top-1',
        'name': '热歌榜',
        'play_count': 9001,
        'extra': {'season': '2026'},
        'future_field': 7,
      });
      expect(chart.playCount, 9001);
      expect(chart.extra['season'], '2026');
      expect(chart.raw['future_field'], 7);

      final category = PlaylistCategory.fromJson({
        'id': 'cat-1',
        'name': '华语',
        'extra': {'parent': 'pop'},
        'future_field': 'x',
      });
      expect(category.extra['parent'], 'pop');
      expect(category.raw['future_field'], 'x');
    },
  );

  test('Detail, download, collection and history models keep extra fields', () {
    final detail = DetailResponse.fromJson({
      'type': 'playlist',
      'source': 'qq',
      'playlist': {
        'id': 'p1',
        'name': '歌单',
        'source': '',
        'provider_future': 'kept',
      },
      'songs': [
        {
          'id': 's1',
          'name': '晴天',
          'artist': '周杰伦',
          'source': '',
          'extra': {'provider_only': 'yes'},
        },
      ],
    });
    expect(detail.source, 'qq');
    expect(detail.songs.single.source, 'qq');
    expect(detail.songs.single.raw['source'], '');
    expect(detail.playlist!.raw['provider_future'], 'kept');

    final task = DownloadTask.fromJson({
      'id': 'dl_1',
      'name': '晴天',
      'artist': '周杰伦',
      'status': 'done',
      'total': 10,
      'received': 10,
      'actualExt': 'flac',
      'actualBitrate': 892,
      'lossless': true,
      'preview': false,
      'reused': true,
      'createdAt': '2026-12-21T10:00:00Z',
      'updatedAt': '2026-12-21T10:01:00Z',
      'finishedAt': '2026-12-21T10:01:00Z',
      'partial': 'x.part',
      'dir': 'D:/Music',
      'minBitrate': 320,
      'preferLossless': true,
      'song': {'id': 's1', 'name': '晴天', 'artist': '周杰伦', 'source': 'qq'},
      'provider_future': {'a': 1},
    });
    expect(task.actualExt, 'flac');
    expect(task.actualBitrate, 892);
    expect(task.lossless, isTrue);
    expect(task.reused, isTrue);
    expect(task.dir, 'D:/Music');
    expect(task.minBitrate, 320);
    expect(task.preferLossless, isTrue);
    expect(task.song?.source, 'qq');
    expect(task.songKey, 'qq\u0000s1');
    expect(task.createdAt, isNotNull);
    expect(task.finishedAt, isNotNull);
    expect(task.raw['provider_future'], {'a': 1});

    final collection = Collection.fromJson({
      'id': 'c1',
      'name': '收藏',
      'createdAt': '2026-12-21T10:00:00Z',
      'updatedAt': '2026-12-21T10:01:00Z',
      'provider_future': 'kept',
      'songs': [],
    });
    expect(collection.createdAt, isNotNull);
    expect(collection.raw['provider_future'], 'kept');

    final stat = HistoryStat.fromJson({
      'name': '晴天',
      'artist': '周杰伦',
      'playCount': 3,
      'lastPlayedAt': '2026-12-21T10:00:00Z',
      'provider_future': 'kept',
    });
    expect(stat.raw['provider_future'], 'kept');
  });

  test(
    'SearchResponse keeps raw groups plus additive results and metadata',
    () {
      final response = SearchResponse.fromJson({
        'query': '晴天',
        'type': 'song',
        'quality': 'studio',
        'groups': [
          {
            'source': 'qq',
            'name': 'QQ 音乐',
            'tookMs': 42,
            'songs': [
              {
                'id': '1',
                'name': '晴天',
                'artist': '周杰伦',
                'source': '',
                'extra': {'provider_only': 'yes'},
                'is_invalid': true,
              },
            ],
            'future_group_field': 'kept',
          },
          {'source': 'kugou', 'name': '酷狗音乐', 'error': 'timeout', 'songs': []},
        ],
        'results': [
          {
            'id': '1',
            'name': '晴天',
            'artist': '周杰伦',
            'source': 'qq',
            'extra': {'provider_only': 'yes', 'preview': 'false'},
          },
        ],
        'total': 1,
        'tookMs': 90,
      });
      expect(response.query, '晴天');
      expect(response.type, 'song');
      expect(response.quality, 'studio');
      expect(response.total, 1);
      expect(response.results.length, 1);
      expect(response.results.first.extra['preview'], 'false');
      expect(response.groups.first.songs.single.source, 'qq');
      expect(response.groups.first.songs.single.raw['source'], '');
      expect(response.groups.first.songs.single.isInvalid, isTrue);
      expect(response.groups.first.raw['future_group_field'], 'kept');
      expect(response.groups.last.error, 'timeout');
    },
  );
}
