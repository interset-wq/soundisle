import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soundisle/core/api_client.dart';

void main() {
  // The core registers /api/login/{source}/check as POST. The app used to send
  // GET, so every poll got a 405 and scanning never completed.
  test('loginCheck polls with POST', () async {
    late http.BaseRequest seen;
    final client = MockClient((request) async {
      seen = request;
      return http.Response(
        jsonEncode({'status': 'waiting', 'message': '等待扫码'}),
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
    expect(seen.url.path, '/api/login/bilibili/check');
    expect(seen.url.queryParameters['key'], 'key-1');
    expect(status.status, 'waiting');
  });

  test('loginCreate keeps the platform expiry', () async {
    final expires = DateTime.now().add(const Duration(minutes: 3));
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'key': 'k',
          'imageUrl': 'https://example.test/qr.png',
          'expiresAt': expires.millisecondsSinceEpoch ~/ 1000,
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
    expect(session.expiresAt, isNotNull);
    expect(
      session.expiresAt!.difference(expires).inSeconds.abs(),
      lessThanOrEqualTo(1),
    );
  });
}
