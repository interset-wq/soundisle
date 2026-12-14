import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;

/// Pulls one accent-worthy colour out of album art.
///
/// Deliberately dependency-free: the whole job is "decode tiny, bucket pixels,
/// score buckets by how colourful they are". `palette_generator` would add a
/// package for the same 80 lines, and its output is tuned for Material 3
/// palettes rather than for "one colour that reads well at 12px on near-black".
abstract final class CoverTint {
  /// Decoded at 24px: album art is smooth enough that a thumbnail still carries
  /// its dominant hue, and this keeps decode + scan at well under a millisecond.
  static const int _decodeWidth = 24;

  static const int _cacheLimit = 64;
  static final Map<String, Color?> _cache = {};

  /// In-flight requests, so switching back and forth does not refetch.
  static final Map<String, Future<Color?>> _pending = {};

  /// Best accent for [url], or null when it cannot be read.
  static Future<Color?> of(String url) async {
    if (url.isEmpty) return null;
    if (_cache.containsKey(url)) return _cache[url];
    final existing = _pending[url];
    if (existing != null) return existing;
    final future = _load(url).then((color) {
      _remember(url, color);
      return color;
    });
    _pending[url] = future;
    try {
      return await future;
    } finally {
      _pending.remove(url);
    }
  }

  static void _remember(String url, Color? color) {
    if (_cache.length >= _cacheLimit) {
      _cache.remove(_cache.keys.first);
    }
    _cache[url] = color;
  }

  static Future<Color?> _load(String url) async {
    final bytes = await _bytes(url);
    if (bytes == null || bytes.isEmpty) return null;
    return decode(bytes);
  }

  static Future<Uint8List?> _bytes(String url) async {
    try {
      final uri = Uri.parse(url);
      if (uri.scheme == 'file') {
        return await File.fromUri(uri).readAsBytes();
      }
      final response = await http
          .get(uri)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      return response.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  /// Exposed for tests: decode a JPEG/PNG byte array and return its accent.
  static Future<Color?> decode(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: _decodeWidth,
      );
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      image.dispose();
      codec.dispose();
      if (data == null) return null;
      return _pick(data.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  /// 3 bits per channel: 4-bit buckets are too fine for a 24px thumbnail (most
  /// buckets end up holding a single pixel, so the averages are noisy).
  static Color? _pick(Uint8List rgba) {
    final count = List<int>.filled(512, 0);
    final sumR = List<int>.filled(512, 0);
    final sumG = List<int>.filled(512, 0);
    final sumB = List<int>.filled(512, 0);
    var seen = 0;

    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final a = rgba[i + 3];
      if (a < 32) continue;
      final r = rgba[i];
      final g = rgba[i + 1];
      final b = rgba[i + 2];
      final max = r > g ? (r > b ? r : b) : (g > b ? g : b);
      final min = r < g ? (r < b ? r : b) : (g < b ? g : b);
      // Near-black page furniture and blown-out highlights carry no hue.
      if (max < 44 || min > 232) continue;
      final key = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5);
      count[key]++;
      sumR[key] += r;
      sumG[key] += g;
      sumB[key] += b;
      seen++;
    }
    if (seen == 0) return null;

    var bestKey = -1;
    var bestScore = -1.0;
    for (var key = 0; key < 512; key++) {
      final n = count[key];
      if (n == 0) continue;
      final r = sumR[key] / n;
      final g = sumG[key] / n;
      final b = sumB[key] / n;
      final max = r > g ? (r > b ? r : b) : (g > b ? g : b);
      final min = r < g ? (r < b ? r : b) : (g < b ? g : b);
      final saturation = max <= 0 ? 0.0 : (max - min) / max;
      // Colour wins over area, but a large flat background still beats a tiny
      // vivid speck (a red logo in the corner should not own the accent).
      final score = (n / seen) * (0.18 + saturation * saturation * 3.2);
      if (score > bestScore) {
        bestScore = score;
        bestKey = key;
      }
    }
    if (bestKey < 0) return null;
    final n = count[bestKey];
    return Color.fromARGB(
      255,
      (sumR[bestKey] / n).round(),
      (sumG[bestKey] / n).round(),
      (sumB[bestKey] / n).round(),
    );
  }
}