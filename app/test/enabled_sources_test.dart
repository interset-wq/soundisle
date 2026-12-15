import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppState buildApp() {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'));
    app.sources = const [
      SourceInfo(id: 'netease', name: '网易云音乐', search: true),
      SourceInfo(id: 'qq', name: 'QQ 音乐', search: true),
      SourceInfo(id: 'spotify', name: 'Spotify', search: true),
    ];
    return app;
  }

  test('only switched-on sources reach the pickers', () {
    final app = buildApp();
    expect(app.enabledSources.length, 3, reason: 'no switches yet means everything');

    app.settings = const AppSettings(enabledSources: ['netease', 'qq']);
    expect(app.enabledSources.map((e) => e.id), ['netease', 'qq']);
    expect(app.sourceInfo('spotify'), isNotNull, reason: 'the full list stays available');
  });

  test('the saved order beats the core order', () {
    final app = buildApp();
    app.settings = const AppSettings(enabledSources: ['qq', 'netease']);
    expect(app.orderedSources.map((e) => e.id), ['qq', 'netease']);
  });

  test('a disabled source drops out of the default search set', () {
    final app = buildApp();
    app.settings = const AppSettings(
      enabledSources: ['qq'],
      defaultSearch: ['netease', 'qq'],
    );
    app.syncDefaultSources();
    expect(app.defaultSources, ['qq']);
  });
}