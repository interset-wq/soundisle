import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/models.dart';

void main() {
  test('download reports Bilibili entries that need metadata', () async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({'total': 1, 'skipped': 2, 'needsMetadata': 2}),
        202,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );

    final result = await api.download([
      const Song(id: 'BV1', name: '视频标题', artist: 'UP主', source: 'bilibili'),
    ]);

    expect(result.queued, 1);
    expect(result.skipped, 2);
    expect(result.needsMetadata, 2);
  });
}
