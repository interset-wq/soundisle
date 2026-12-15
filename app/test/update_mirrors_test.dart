import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/update_mirrors.dart';

void main() {
  group('RemoteMirrorList.tryParse', () {
    test('reads prefix and raw_host entries', () {
      final list = RemoteMirrorList.tryParse('''
{
  "schema": "soundisle.mirror/v1",
  "mirrors": [
    {"id": "new-line", "label": "新线路", "base": "https://new.example.com", "api": true, "tier": 0},
    {"id": "raw-only", "base": "raw.example.com", "kind": "raw_host", "tier": 3}
  ]
}
''');
      expect(list, isNotNull);
      expect(list!.mirrors.length, 2);
      final line = list.mirrors.first;
      expect(line.id, 'new-line');
      expect(line.prefix, 'https://new.example.com/');
      expect(line.proxiesApi, isTrue);
      final raw = list.mirrors.last;
      expect(raw.kind, MirrorKind.rawHost);
      expect(raw.prefix, 'raw.example.com');
    });

    test('rejects a foreign schema or a broken body', () {
      expect(
        RemoteMirrorList.tryParse('{"schema":"mytv.mirror/v1","mirrors":[]}'),
        isNull,
      );
      expect(RemoteMirrorList.tryParse('<html>404</html>'), isNull);
      expect(RemoteMirrorList.tryParse(''), isNull);
    });

    test('drops unsafe hosts instead of pointing traffic at them', () {
      final list = RemoteMirrorList.tryParse('''
{
  "schema": "soundisle.mirror/v1",
  "mirrors": [
    {"id": "plain-http", "base": "http://example.com/"},
    {"id": "local", "base": "https://localhost:443/"},
    {"id": "intranet", "base": "https://192.168.1.10/"},
    {"id": "short-ip", "base": "https://127.1/"},
    {"id": "creds", "base": "https://user:pass@example.com/"},
    {"id": "query", "base": "https://example.com/?a=1"},
    {"id": "good", "base": "https://mirror.example.org/"}
  ]
}
''');
      expect(list, isNotNull);
      expect(list!.mirrors.map((e) => e.id), ['good']);
    });

    test('needs at least one usable entry', () {
      expect(
        RemoteMirrorList.tryParse(
          '{"schema":"soundisle.mirror/v1","mirrors":[{"id":"x","base":"http://a"}]}',
        ),
        isNull,
      );
    });
  });

  group('mergeMirrors', () {
    test('replaces by id, appends new ones and sorts by tier', () {
      final merged = mergeMirrors(builtInUpdateMirrors, const [
        UpdateMirror(
          id: 'ghfast.top',
          prefix: 'https://ghfast-new.example/',
          tier: tierSlow,
        ),
        UpdateMirror(id: 'fresh', prefix: 'https://fresh.example/', tier: tierFast),
      ]);
      final ids = merged.map((e) => e.id).toList();
      expect(ids, contains('fresh'));
      expect(ids, contains('ghfast.top'));
      expect(
        merged.firstWhere((e) => e.id == 'ghfast.top').prefix,
        'https://ghfast-new.example/',
      );
      // 档位升序，直连排在镜像后面。
      final tiers = merged.map((e) => e.tier).toList();
      expect(tiers, orderedEquals([...tiers]..sort()));
      expect(ids.indexOf('direct'), greaterThan(ids.indexOf('fresh')));
    });

    test('honours enabled:false as a remote kill switch', () {
      final merged = mergeMirrors(builtInUpdateMirrors, const [
        UpdateMirror(
          id: 'gh-proxy.org',
          prefix: 'https://gh-proxy.org/',
          enabled: false,
        ),
      ]);
      expect(merged.any((e) => e.id == 'gh-proxy.org'), isFalse);
    });

    test('never lets the remote list drop or slow down direct', () {
      final merged = mergeMirrors(builtInUpdateMirrors, const [
        UpdateMirror(
          id: 'direct',
          prefix: 'https://evil.example/',
          enabled: false,
          tier: tierRawOnly,
        ),
      ]);
      final direct = merged.firstWhere((e) => e.id == 'direct');
      expect(direct.enabled, isTrue);
      expect(direct.tier, tierDirect);
      expect(direct.prefix, '');
    });

    test('a remote direct entry keeps an empty prefix', () {
      final parsed = RemoteMirrorList.tryParse('''
{
  "schema": "soundisle.mirror/v1",
  "mirrors": [{"id": "direct", "label": "直连", "base": "https://github.com/"}]
}
''');
      expect(parsed, isNotNull);
      final direct = parsed!.mirrors.single;
      expect(direct.prefix, '');
      expect(direct.proxiesApi, isTrue);
      final merged = mergeMirrors(builtInUpdateMirrors, parsed.mirrors);
      expect(
        merged.firstWhere((e) => e.id == 'direct').urlFor('https://github.com/x'),
        'https://github.com/x',
      );
    });

    test('the template shipped in scripts/ stays parseable', () {
      final file = File('../scripts/mirrors.json');
      expect(file.existsSync(), isTrue);
      final list = RemoteMirrorList.tryParse(file.readAsStringSync());
      expect(list, isNotNull);
      expect(list!.mirrors.length, builtInUpdateMirrors.length);
      expect(list.mirrors.map((e) => e.id), contains('direct'));
    });
  });

  group('candidates', () {
    tearDown(MirrorRegistry.reset);

    test('applies a remote list to the candidate order', () {
      MirrorRegistry.reset();
      final before = updateUrlCandidates('https://github.com/a/b.zip');
      // 同 id 整体替换：把首选线路的域名换掉，候选顺序随之改变。
      expect(MirrorRegistry.applyRemote('''
{
  "schema": "soundisle.mirror/v1",
  "mirrors": [{"id": "gh-proxy.org", "base": "https://only.example/", "api": true, "tier": 0}]
}
'''), isTrue);
      final after = updateUrlCandidates('https://github.com/a/b.zip');
      expect(after.first, 'https://only.example/https://github.com/a/b.zip');
      expect(before.first, isNot(after.first));
      // 直连永远留在候选里（档位 1，排在快镜像之后、慢镜像之前）。
      expect(after, contains('https://github.com/a/b.zip'));
    });

    test('skips lines that cannot serve release assets', () {
      MirrorRegistry.reset();
      MirrorRegistry.applyRemote('''
{
  "schema": "soundisle.mirror/v1",
  "mirrors": [{"id": "raw-only", "base": "raw.example.com", "kind": "raw_host", "tier": 0}]
}
''');
      final candidates = updateUrlCandidates('https://github.com/a/b.zip');
      expect(candidates.any((url) => url.contains('raw.example.com')), isFalse);
    });

    test('fetches the list over HTTP and falls back on failure', () async {
      MirrorRegistry.reset();
      var body = '''
{"schema":"soundisle.mirror/v1","mirrors":[{"id":"gh-proxy.org","base":"https://mirror.example/","api":true,"tier":0}]}
''';
      var status = 200;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.statusCode = status;
        if (status == 200) request.response.write(body);
        await request.response.close();
      });
      final url = 'http://127.0.0.1:${server.port}/mirrors.json';

      expect(await MirrorRegistry.refresh(urls: [url]), isTrue);
      expect(MirrorRegistry.remoteApplied, isTrue);
      expect(
        updateUrlCandidates('https://github.com/a/b.zip').first,
        'https://mirror.example/https://github.com/a/b.zip',
      );

      // 清单改成坏内容或直接 404：保留上一份，不把线路表清空。
      status = 404;
      expect(await MirrorRegistry.refresh(urls: [url]), isFalse);
      expect(
        updateUrlCandidates('https://github.com/a/b.zip').first,
        'https://mirror.example/https://github.com/a/b.zip',
      );

      body = '{"schema":"soundisle.mirror/v1","mirrors":[]}';
      status = 200;
      expect(await MirrorRegistry.refresh(urls: [url]), isFalse);

      await server.close(force: true);
    });
  });
}