import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'update_checker.dart';
import 'update_mirrors.dart';

/// 一次更新的状态机。
///
/// `idle → checking → available → downloading → verifying → ready`，
/// 任何一步失败进 [error]，用户可以重试或收起。
enum UpdatePhase { idle, checking, available, downloading, verifying, ready, error }

/// 应用内更新：查版本、镜像下载、校验、唤起安装器。
///
/// 全局单例，因为下载要在用户离开设置页之后继续，进度也由 shell 底部的浮条
/// 展示——和 myMusic 一样，更新不该把人钉在某个页面上。
///
/// 这一层只做「拿到一个通过校验的文件」，安装交给平台：Android 走系统安装器，
/// 桌面只把文件摊开给用户手动覆盖。
class UpdateService extends ChangeNotifier with WidgetsBindingObserver {
  UpdateService._() {
    WidgetsBinding.instance.addObserver(this);
    // Android 把安装会话的结果从这里送回来：系统确认、装完、被拦住都算。
    // 没有这条回调，用户只能看着「已交给系统安装器」猜到底装没装。
    _channel.setMethodCallHandler(_onInstallCallback);
  }

  Future<Object?> _onInstallCallback(MethodCall call) async {
    if (call.method != 'installStatus') return null;
    final args = call.arguments;
    final status = args is Map ? '${args['status'] ?? ''}' : '';
    final message = args is Map ? '${args['message'] ?? ''}' : '';
    switch (status) {
      case 'pending':
        notice = message.isEmpty ? '等待系统确认安装' : message;
        _setPhase(UpdatePhase.ready);
      case 'success':
        needsInstallPermission = false;
        notice = '更新包已安装，重新打开声屿即可用新版本';
        _setPhase(UpdatePhase.ready);
      case 'failed':
        needsInstallPermission = message.contains('未知应用');
        error = message.isEmpty ? '安装失败' : message;
        _setPhase(UpdatePhase.error);
    }
    return null;
  }

  static final UpdateService instance = UpdateService._();

  static const _channel = MethodChannel('app.soundisle/update');

  /// 下载线路卡住多久算失败：5 秒内不到 1 MB 就换下一条（同 myMusic）。
  static const _speedGateWindow = Duration(seconds: 5);
  static const _speedGateBytes = 1 << 20;

  UpdatePhase phase = UpdatePhase.idle;

  /// 检查到的正式版本，[phase] 为 available 之后才有值。
  AppRelease? release;

  /// 0..1，未知总大小时为 null（界面显示不确定进度）。
  double? progress;

  /// 已下载字节数，用于「2.1 / 48.3 MB」这类说明。
  int received = 0;
  int? total;

  /// 当前使用的线路名，界面提示「线路 ghfast.top」。
  String? lineLabel;

  /// 面向用户的一句话错误说明。
  String? error;

  /// Android 安装被系统拦下（缺少「安装未知应用」授权）时为真。
  bool needsInstallPermission = false;

  /// 下载完成的文件路径。
  String? savedPath;

  /// 已是最新版本时给界面的一句提示。
  String? notice;

  String _currentVersion = '';
  int _currentBuild = 0;
  bool _cancelRequested = false;
  bool _disposed = false;
  bool _startupCheckStarted = false;

  /// 两次启动检查之间的最小间隔：一天一次足够，也没人愿意每次开 App 都打网络。
  static const _checkCooldown = Duration(hours: 24);
  static const _prefLastCheck = 'ui.update_checked_at';

  /// 当前运行的版本号，形如 `1.0.13+14`。
  String get currentVersion => _currentVersion;

  /// 当前构建号，pubspec 里的 `+14`；读不到时为 0。
  int get currentBuild => _currentBuild;

  /// 1.0.13+14 → 1.0.13
  String get currentVersionName => normalizeVersion(_currentVersion);

  bool get busy =>
      phase == UpdatePhase.checking ||
      phase == UpdatePhase.downloading ||
      phase == UpdatePhase.verifying;

  /// 浮条是否应该出现：下载、校验、就绪、出错，以及发现新版本待确认。
  bool get showsPill => phase != UpdatePhase.idle && phase != UpdatePhase.checking;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 用户去系统设置打开「安装未知应用」后返回应用，自动接着装。
  ///
  /// 少了这一步，卡片会停在「还差一步」，用户只能关掉重下一遍——myMusic 也是
  /// 靠这个回跳把流程接上的。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!needsInstallPermission || savedPath == null) return;
    unawaited(install());
  }

  Future<void> ensureVersionLoaded() async {
    if (_currentVersion.isNotEmpty) return;
    try {
      final info = await PackageInfo.fromPlatform();
      final build = info.buildNumber.isEmpty ? '' : '+${info.buildNumber}';
      _currentVersion = '${info.version}$build';
      _currentBuild = int.tryParse(info.buildNumber.trim()) ?? 0;
    } catch (_) {
      _currentVersion = '';
      _currentBuild = 0;
    }
    notifyListeners();
  }

  void _setPhase(UpdatePhase next) {
    phase = next;
    notifyListeners();
  }

  /// 检查新版本。已在最新版时留在 [UpdatePhase.idle] 并把说明写进 [notice]。
  ///
  /// [silent] 用于启动时的自动检查：查不到、超时、限流都不该在界面上留下
  /// 一条红字，用户没主动问就不打扰；只有真的发现新版本才亮出浮条。
  Future<void> check({bool silent = false}) async {
    if (busy) return;
    await ensureVersionLoaded();
    notice = null;
    error = null;
    release = null;
    if (!silent) _setPhase(UpdatePhase.checking);
    try {
      // 先看有没有更新的线路表：镜像域名死掉是常态，查更新之前顺手换一份，
      // 比让用户困在一份过期的内置表里强。失败不影响什么。
      // 有时限地等：清单拉不动就不该拖住「查更新」本身，后台继续跑就是了。
      await MirrorRegistry.refreshIfStale().timeout(
        const Duration(seconds: 8),
        onTimeout: () {},
      );
      final latest = await UpdateChecker().latest();
      if (latest == null) {
        if (silent) return;
        notice = '暂时没有可用的正式版本';
        _setPhase(UpdatePhase.idle);
        return;
      }
      if (_currentVersion.isEmpty) {
        if (silent) return;
        notice = '无法读取当前版本，请稍后重试';
        _setPhase(UpdatePhase.idle);
        return;
      }
      if (!isNewerRelease(
        currentName: currentVersionName,
        currentBuild: _currentBuild,
        release: latest,
      )) {
        if (silent) return;
        notice = '已是最新版本（$currentVersionName）';
        _setPhase(UpdatePhase.idle);
        return;
      }
      release = latest;
      progress = null;
      _setPhase(UpdatePhase.available);
    } catch (raw) {
      if (silent) return;
      error = _friendly(raw, during: '检查更新');
      _setPhase(UpdatePhase.error);
    }
  }

  /// 启动时的一次静默检查。
  ///
  /// 三条约束，都是为了不打扰：整个进程只跑一次；`_checkCooldown` 内检查过
  /// 就直接跳过（反复重启不该反复打网络）；失败静默。
  Future<void> checkOnStartup({required bool enabled}) async {
    if (_startupCheckStarted) return;
    _startupCheckStarted = true;
    if (!enabled) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = DateTime.tryParse(
        prefs.getString(_prefLastCheck) ?? '',
      );
      if (last != null && DateTime.now().difference(last) < _checkCooldown) {
        return;
      }
      await prefs.setString(_prefLastCheck, DateTime.now().toIso8601String());
    } catch (_) {}
    // 别和首屏的库列表、封面抢带宽。
    await Future<void>.delayed(const Duration(seconds: 3));
    if (phase != UpdatePhase.idle) return;
    await check(silent: true);
  }

  /// 重新检查一次并覆盖当前状态（浮条上的「重试」）。
  Future<void> retry() async {
    if (release != null && savedPath == null) {
      return download();
    }
    return check();
  }

  /// 开始下载 → 校验。失败时停在下一条线路或停在 [UpdatePhase.error]。
  Future<void> download() async {
    final target = release;
    final url = target?.platformDownloadUrl;
    if (target == null || url == null) {
      error = '这个版本没有提供当前平台的安装包';
      _setPhase(UpdatePhase.error);
      return;
    }
    _cancelRequested = false;
    error = null;
    needsInstallPermission = false;
    savedPath = null;
    received = 0;
    total = target.assetSize;
    progress = total != null && total! > 0 ? 0 : null;
    _setPhase(UpdatePhase.downloading);

    final Directory dir;
    try {
      final base = await getTemporaryDirectory();
      dir = Directory(p.join(base.path, 'updates'));
      if (!await dir.exists()) await dir.create(recursive: true);
    } catch (raw) {
      error = '无法写入临时目录：$raw';
      _setPhase(UpdatePhase.error);
      return;
    }
    final file = File(p.join(dir.path, target.platformAssetName));

    Object? lastError;
    final candidates = updateUrlCandidates(url);
    for (var index = 0; index < candidates.length; index++) {
      if (_cancelRequested) return _abort(file);
      lineLabel = _labelOf(candidates[index]);
      try {
        await _fetchToFile(candidates[index], file, target);
        if (_cancelRequested) return _abort(file);
        _setPhase(UpdatePhase.verifying);
        await _verify(file, target);
        savedPath = file.path;
        received = await file.length();
        total = received;
        progress = 1;
        _setPhase(UpdatePhase.ready);
        return;
      } catch (raw) {
        lastError = raw;
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }
    if (_cancelRequested) return _abort(file);
    error = _friendly(lastError, during: '下载');
    _setPhase(UpdatePhase.error);
  }

  /// 取消进行中的下载，回到可重试的 available 状态。
  void cancel() {
    if (phase == UpdatePhase.downloading || phase == UpdatePhase.verifying) {
      _cancelRequested = true;
    }
  }

  void _abort(File file) {
    unawaited(() async {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }());
    received = 0;
    progress = null;
    lineLabel = null;
    _setPhase(release == null ? UpdatePhase.idle : UpdatePhase.available);
  }

  /// 唤起安装（Android）或打开文件所在目录（桌面）。
  Future<void> install() async {
    final path = savedPath;
    if (path == null) return;
    if (Platform.isAndroid) {
      try {
        final result = await _channel.invokeMethod<String>('installApk', {
          'path': path,
          'version': release?.version ?? '',
        });
        switch (result) {
          case 'started':
            notice = '正在交给系统安装，按提示确认后自动完成';
            _setPhase(UpdatePhase.ready);
          case 'permission':
            needsInstallPermission = true;
            error = '系统要求先允许「声屿」安装未知来源应用';
            _setPhase(UpdatePhase.error);
          default:
            error = result ?? '无法唤起安装器';
            _setPhase(UpdatePhase.error);
        }
      } on PlatformException catch (raw) {
        error = raw.message ?? '无法唤起安装器';
        _setPhase(UpdatePhase.error);
      } on MissingPluginException {
        error = '当前系统不支持应用内安装，请到发布页手动下载';
        _setPhase(UpdatePhase.error);
      }
      return;
    }
    final opened = await _revealInFileManager(path);
    if (!opened) {
      error = '无法打开文件所在目录，文件在 $path';
      _setPhase(UpdatePhase.error);
    }
  }

  /// 打开系统「安装未知应用」授权页。
  Future<void> openInstallSettings() async {
    try {
      await _channel.invokeMethod<void>('openInstallSettings');
    } catch (_) {}
  }

  /// 收起浮条；下载中的任务不受影响。
  void dismiss() {
    if (busy) return;
    error = null;
    notice = null;
    needsInstallPermission = false;
    savedPath = null;
    _setPhase(release == null ? UpdatePhase.idle : UpdatePhase.available);
  }

  /// 用户点了「暂不更新」：保留版本信息，浮条收起。
  void postpone() {
    if (busy) return;
    error = null;
    _setPhase(UpdatePhase.idle);
  }

  Future<void> _fetchToFile(String url, File file, AppRelease target) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, 'Soundisle');
      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final declared = response.contentLength > 0 ? response.contentLength : target.assetSize;
      total = declared;
      received = 0;
      progress = declared == null || declared <= 0 ? null : 0;
      final started = DateTime.now();
      var lastNotify = started;
      final hashing = _HashingSink();
      final sink = file.openWrite();
      try {
        await for (final chunk in response) {
          if (_cancelRequested) break;
          sink.add(chunk);
          hashing.add(chunk);
          received += chunk.length;
          if (declared != null && declared > 0) {
            progress = (received / declared).clamp(0, 1);
          }
          final now = DateTime.now();
          if (now.difference(lastNotify) > const Duration(milliseconds: 120)) {
            lastNotify = now;
            notifyListeners();
          }
          // 速度门槛：大文件在窗口期内拿不到足够字节就换线路，
          // 不要让一个半死的镜像把进度条挂在 3%。
          if (declared != null &&
              declared > _speedGateBytes &&
              now.difference(started) > _speedGateWindow &&
              received < _speedGateBytes) {
            throw const HttpException('线路太慢，已切换');
          }
        }
        await sink.flush();
        await sink.close();
      } catch (_) {
        await sink.close().catchError((_) {});
        rethrow;
      }
      if (_cancelRequested) return;
      _hashing = hashing;
      if (declared != null && received != declared) {
        throw HttpException('下载不完整（$received/$declared 字节）');
      }
    } finally {
      client.close(force: true);
    }
  }

  _HashingSink? _hashing;

  /// 大小 + SHA-256 双校验。清单里一定有摘要；走 API 兜底时 GitHub 只在
  /// 较新的 Release 上给 digest，没有就只信大小。
  Future<void> _verify(File file, AppRelease target) async {
    final expectedSize = target.assetSize;
    final actual = await file.length();
    if (expectedSize != null && expectedSize > 0 && actual != expectedSize) {
      throw const FormatException('下载的文件大小与发布信息不一致');
    }
    final digest = target.assetSha256;
    final sink = _hashing;
    if (digest != null && digest.isNotEmpty && sink != null) {
      final actualHex = sink.finishHex();
      if (actualHex.isEmpty) throw const FormatException('无法校验下载内容');
      if (actualHex != digest.toLowerCase()) {
        throw const FormatException('下载内容校验失败，请重试');
      }
    }
  }

  Future<bool> _revealInFileManager(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return false;
      if (Platform.isWindows) {
        await Process.run('explorer', ['/select,', file.absolute.path]);
        return true;
      }
      if (Platform.isMacOS) {
        final result = await Process.run('open', ['-R', file.absolute.path]);
        return result.exitCode == 0;
      }
      if (Platform.isLinux) {
        final result = await Process.run('xdg-open', [file.parent.absolute.path]);
        return result.exitCode == 0;
      }
    } catch (_) {}
    return false;
  }

  /// 把线路地址缩成一眼能认出来的名字。
  String _labelOf(String url) => mirrorLabelFor(url);

  /// 把网络异常翻成一句人话，避免把 `SocketException: ...` 甩给用户。
  String _friendly(Object? raw, {required String during}) {
    final text = '${raw ?? ''}'.toLowerCase();
    if (text.contains('timeout') || text.contains('timed out')) {
      return '$during超时，请检查网络后重试';
    }
    if (text.contains('socketexception') ||
        text.contains('failed host lookup') ||
        text.contains('no such host')) {
      return '$during失败：网络不可用';
    }
    if (text.contains('http 404')) {
      return '$during失败：发布文件不存在（404）';
    }
    if (text.contains('http 403')) {
      return '$during失败：GitHub 限流，请稍后再试';
    }
    if (raw is FormatException) return raw.message;
    if (raw is HttpException) {
      final message = raw.message;
      return message.isEmpty ? '$during失败' : message;
    }
    return '$during失败，请稍后重试';
  }
}

/// 边下边算 SHA-256，避免为了校验把整个文件再读一遍。
class _HashingSink {
  _HashingSink() {
    _converter = sha256.startChunkedConversion(_out);
  }

  final _DigestOut _out = _DigestOut();
  late final ByteConversionSink _converter;
  bool _closed = false;

  void add(List<int> chunk) {
    if (!_closed) _converter.add(chunk);
  }

  /// 收尾并返回十六进制摘要，还没收到完整数据时返回空串。
  String finishHex() {
    if (_closed) return '';
    _closed = true;
    _converter.close();
    final digest = _out.value;
    return digest == null ? '' : digest.toString();
  }
}

class _DigestOut implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}