import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soundisle/core/api_client.dart';

void main() {
  // The core registers /api/v1/login/{source}/check as POST. The app used to send
  // GET, so every poll got a 405 and scanning never completed.
  test('loginCheck polls with POST', () async {
    late http.BaseRequest seen;
    final client = MockClient((request) async {
      seen = request;
      return http.Response(
        jsonEncode({
          'source': 'bilibili',
          'key': 'key-1',
          'status': 'waiting',
          'message': '等待扫码',
          'cookie': '',
          'cookies': {'SESSDATA': 'x'},
          'extra': {'hint': 'kept'},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );

    final status = await api.loginCheck('bilibili', 'key-1');

    expect(seen.method, 'POST');
    expect(seen.url.path, '/api/v1/login/bilibili/check');
    expect(seen.url.queryParameters['key'], 'key-1');
    expect(status.status, 'waiting');
    expect(status.source, 'bilibili');
    expect(status.key, 'key-1');
    expect(status.cookies['SESSDATA'], 'x');
    expect(status.extra['hint'], 'kept');
    expect(status.raw['source'], 'bilibili');
  });

  test('loginCreate keeps the platform expiry', () async {
    final expires = DateTime.now().add(const Duration(minutes: 3));
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'source': 'qq',
          'key': 'k',
          'state': 'wx-state',
          'imageUrl': 'https://example.test/qr.png',
          'expiresAt': expires.millisecondsSinceEpoch ~/ 1000,
          'extra': {'platform': 'wx'},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );

    final session = await api.loginCreate('qq', type: 'wx');

    expect(session.key, 'k');
    expect(session.source, 'qq');
    expect(session.state, 'wx-state');
    expect(session.extra['platform'], 'wx');
    expect(session.raw['state'], 'wx-state');
    expect(session.expiresAt, isNotNull);
    expect(
      session.expiresAt!.difference(expires).inSeconds.abs(),
      lessThanOrEqualTo(1),
    );
  });
}
