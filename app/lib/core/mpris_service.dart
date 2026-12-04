import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'models.dart';
import 'player_controller.dart';

/// The MPRIS name and object used by Linux desktop shells. Keeping the name
/// under `org.mpris.MediaPlayer2.*` makes media keys, GNOME/KDE media widgets
/// and tools such as `playerctl` find the app automatically.
const mprisBusName = 'org.mpris.MediaPlayer2.soundisle';
const mprisObjectPath = '/org/mpris/MediaPlayer2';
const _rootInterface = 'org.mpris.MediaPlayer2';
const _playerInterface = 'org.mpris.MediaPlayer2.Player';

/// MPRIS uses three playback states; an idle queue is "Stopped", while a loaded
/// but paused track stays "Paused" so the desktop widget can resume it.
String mprisPlaybackStatus({required bool playing, required bool hasSong}) {
  if (playing) return 'Playing';
  return hasSong ? 'Paused' : 'Stopped';
}

/// Maps the app's single playback mode onto MPRIS LoopStatus. Shuffle is a
/// separate MPRIS property and does not affect this value.
String mprisLoopStatus(PlaybackRepeatMode repeat) => switch (repeat) {
  PlaybackRepeatMode.off => 'None',
  PlaybackRepeatMode.all => 'Playlist',
  PlaybackRepeatMode.one => 'Track',
};

/// Builds a stable, valid MPRIS track id for a song. The id only needs to be
/// unique within the current session, so a 32-bit FNV-1a hash of the source
/// and provider id is enough and keeps the object path short.
String mprisTrackID(Song song) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(song.key)) {
    hash = (hash ^ byte) & 0xffffffff;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return '/org/soundisle/track/${hash.toRadixString(16).padLeft(8, '0')}';
}

/// Publishes the desktop player over MPRIS. The audio still runs in this
/// process, so D-Bus transport calls drive the exact same player/queue as the
/// in-app controls. The service is a no-op on platforms without a session bus.
class MprisService {
  MprisService(this.api, this.player);

  final ApiClient api;
  final PlayerController player;

  DBusClient? _client;
  _MprisObject? _object;
  Timer? _emitTimer;
  bool _started = false;
  bool _running = false;
  String _lastProperties = '';

  Future<void> start() async {
    if (_started || !Platform.isLinux) return;
    _started = true;
    player.addListener(_onPlayerChanged);

    DBusClient? client;
    try {
      client = DBusClient.session();
      final reply = await client.requestName(
        mprisBusName,
        // Do not queue behind another running copy: a second window should not
        // silently steal the media keys from the first one.
        flags: {DBusRequestNameFlag.doNotQueue},
      );
      if (reply != DBusRequestNameReply.primaryOwner &&
          reply != DBusRequestNameReply.alreadyOwner) {
        debugPrint('mpris: $mprisBusName is already owned by another player');
        await client.close();
        return;
      }
      final object = _MprisObject(this);
      await client.registerObject(object);
      _client = client;
      _object = object;
      _running = true;
      _emitChanged(force: true);
      debugPrint('mpris: registered $mprisBusName');
    } catch (error) {
      debugPrint('mpris: unavailable: $error');
      await client?.close();
    }
  }

  void _onPlayerChanged() {
    if (!_running) return;
    // Playback state streams can fire several times while loading; coalesce
    // them into one PropertiesChanged signal.
    _emitTimer?.cancel();
    _emitTimer = Timer(const Duration(milliseconds: 120), _emitChanged);
  }

  void _emitChanged({bool force = false}) {
    final object = _object;
    if (!_running || object == null) return;
    final properties = _playerProperties();
    final signature = properties.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join('|');
    if (!force && signature == _lastProperties) return;
    _lastProperties = signature;
    unawaited(
      object
          .emitPropertiesChanged(
            _playerInterface,
            changedProperties: properties,
          )
          .catchError((Object error) {
            debugPrint('mpris: emit failed: $error');
          }),
    );
  }

  Map<String, DBusValue> _playerProperties() {
    final song = player.current;
    return {
      'PlaybackStatus': DBusString(
        mprisPlaybackStatus(playing: player.playing, hasSong: song != null),
      ),
      'LoopStatus': DBusString(mprisLoopStatus(player.repeatMode)),
      'Rate': DBusDouble(player.speed),
      'Shuffle': DBusBoolean(player.shuffle),
      'Metadata': DBusDict.stringVariant(_metadata(song)),
      'Volume': DBusDouble(player.volume.clamp(0.0, 1.0).toDouble()),
      'MinimumRate': const DBusDouble(0.5),
      'MaximumRate': const DBusDouble(3.0),
      'CanGoNext': DBusBoolean(player.queue.length > 1),
      'CanGoPrevious': DBusBoolean(player.queue.length > 1),
      'CanPlay': DBusBoolean(song != null),
      'CanPause': DBusBoolean(song != null),
      'CanSeek': DBusBoolean(
        song != null && player.effectiveDuration > Duration.zero,
      ),
      'CanControl': const DBusBoolean(true),
    };
  }

  Map<String, DBusValue> _metadata(Song? song) {
    if (song == null) return const {};
    final art = api.coverUrl(song.cover, source: song.source);
    final duration = player.effectiveDuration;
    final artists = splitArtistNames(song.artist);
    return {
      'mpris:trackid': DBusObjectPath(mprisTrackID(song)),
      if (duration > Duration.zero)
        'mpris:length': DBusInt64(duration.inMicroseconds),
      'xesam:title': DBusString(song.name),
      if (artists.isNotEmpty) 'xesam:artist': DBusArray.string(artists),
      if (song.album.isNotEmpty) 'xesam:album': DBusString(song.album),
      if (art.isNotEmpty) 'mpris:artUrl': DBusString(art),
    };
  }

  Duration _clampPosition(Duration target) {
    if (target < Duration.zero) return Duration.zero;
    final total = player.effectiveDuration;
    if (total > Duration.zero && target > total) return total;
    return target;
  }

  Future<void> _seekTo(Duration target) async {
    final clamped = _clampPosition(target);
    await player.seek(clamped);
    unawaited(
      _object
          ?.emitSignal(_playerInterface, 'Seeked', [
            DBusInt64(clamped.inMicroseconds),
          ])
          .catchError((Object error) {
            debugPrint('mpris: seeked emit failed: $error');
          }),
    );
    _emitChanged(force: true);
  }

  void _setLoopStatus(String status) {
    player.setPlayMode(switch (status) {
      'Track' => PlaybackMode.repeatOne,
      'Playlist' => PlaybackMode.repeatAll,
      _ => PlaybackMode.sequential,
    });
    _emitChanged(force: true);
  }

  void _setShuffle(bool enabled) {
    if (enabled) {
      player.setPlayMode(PlaybackMode.shuffle);
    } else {
      player.setPlayMode(switch (player.repeatMode) {
        PlaybackRepeatMode.one => PlaybackMode.repeatOne,
        PlaybackRepeatMode.all => PlaybackMode.repeatAll,
        PlaybackRepeatMode.off => PlaybackMode.sequential,
      });
    }
    _emitChanged(force: true);
  }

  /// Stops emitting and releases the bus name. Safe to call more than once.
  void dispose() {
    if (!_started) return;
    _started = false;
    _running = false;
    _emitTimer?.cancel();
    _emitTimer = null;
    player.removeListener(_onPlayerChanged);
    final client = _client;
    final object = _object;
    _client = null;
    _object = null;
    _lastProperties = '';
    if (client == null) return;
    unawaited(() async {
      try {
        if (object != null) await client.unregisterObject(object);
      } catch (_) {}
      try {
        await client.releaseName(mprisBusName);
      } catch (_) {}
      await client.close();
    }());
  }
}

class _MprisObject extends DBusObject {
  _MprisObject(this.service) : super(DBusObjectPath(mprisObjectPath));

  final MprisService service;

  @override
  List<DBusIntrospectInterface> introspect() {
    final read = DBusPropertyAccess.read;
    final readWrite = DBusPropertyAccess.readwrite;
    return [
      DBusIntrospectInterface(
        _rootInterface,
        methods: [DBusIntrospectMethod('Raise'), DBusIntrospectMethod('Quit')],
        properties: [
          DBusIntrospectProperty('CanQuit', DBusSignature('b'), access: read),
          DBusIntrospectProperty('CanRaise', DBusSignature('b'), access: read),
          DBusIntrospectProperty(
            'HasTrackList',
            DBusSignature('b'),
            access: read,
          ),
          DBusIntrospectProperty('Identity', DBusSignature('s'), access: read),
          DBusIntrospectProperty(
            'SupportedUriSchemes',
            DBusSignature('as'),
            access: read,
          ),
          DBusIntrospectProperty(
            'SupportedMimeTypes',
            DBusSignature('as'),
            access: read,
          ),
        ],
      ),
      DBusIntrospectInterface(
        _playerInterface,
        methods: [
          DBusIntrospectMethod('Next'),
          DBusIntrospectMethod('Previous'),
          DBusIntrospectMethod('Pause'),
          DBusIntrospectMethod('PlayPause'),
          DBusIntrospectMethod('Stop'),
          DBusIntrospectMethod('Play'),
          DBusIntrospectMethod(
            'Seek',
            args: [
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.in_,
                name: 'Offset',
              ),
            ],
          ),
          DBusIntrospectMethod(
            'SetPosition',
            args: [
              DBusIntrospectArgument(
                DBusSignature('o'),
                DBusArgumentDirection.in_,
                name: 'TrackId',
              ),
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.in_,
                name: 'Position',
              ),
            ],
          ),
          DBusIntrospectMethod(
            'OpenUri',
            args: [
              DBusIntrospectArgument(
                DBusSignature('s'),
                DBusArgumentDirection.in_,
                name: 'Uri',
              ),
            ],
          ),
        ],
        signals: [
          DBusIntrospectSignal(
            'Seeked',
            args: [
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.out,
                name: 'Position',
              ),
            ],
          ),
        ],
        properties: [
          DBusIntrospectProperty(
            'PlaybackStatus',
            DBusSignature('s'),
            access: read,
          ),
          DBusIntrospectProperty(
            'LoopStatus',
            DBusSignature('s'),
            access: readWrite,
          ),
          DBusIntrospectProperty('Rate', DBusSignature('d'), access: readWrite),
          DBusIntrospectProperty(
            'Shuffle',
            DBusSignature('b'),
            access: readWrite,
          ),
          DBusIntrospectProperty(
            'Metadata',
            DBusSignature('a{sv}'),
            access: read,
          ),
          DBusIntrospectProperty(
            'Volume',
            DBusSignature('d'),
            access: readWrite,
          ),
          DBusIntrospectProperty('Position', DBusSignature('x'), access: read),
          DBusIntrospectProperty(
            'MinimumRate',
            DBusSignature('d'),
            access: read,
          ),
          DBusIntrospectProperty(
            'MaximumRate',
            DBusSignature('d'),
            access: read,
          ),
          DBusIntrospectProperty('CanGoNext', DBusSignature('b'), access: read),
          DBusIntrospectProperty(
            'CanGoPrevious',
            DBusSignature('b'),
            access: read,
          ),
          DBusIntrospectProperty('CanPlay', DBusSignature('b'), access: read),
          DBusIntrospectProperty('CanPause', DBusSignature('b'), access: read),
          DBusIntrospectProperty('CanSeek', DBusSignature('b'), access: read),
          DBusIntrospectProperty(
            'CanControl',
            DBusSignature('b'),
            access: read,
          ),
        ],
      ),
    ];
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    if (methodCall.interface == _rootInterface) {
      return switch (methodCall.name) {
        // Raising is left to the window manager; Quit is intentionally a no-op
        // so a desktop widget cannot kill a window with unsaved UI state.
        'Raise' || 'Quit' => DBusMethodSuccessResponse(),
        _ => DBusMethodErrorResponse.unknownMethod(),
      };
    }
    if (methodCall.interface != _playerInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final player = service.player;
    try {
      switch (methodCall.name) {
        case 'Next':
          await player.next();
        case 'Previous':
          await player.previous();
        case 'Pause':
          await player.pause();
        case 'PlayPause':
          if (player.hasSong) await player.toggle();
        case 'Stop':
          await player.stop();
        case 'Play':
          if (player.hasSong && !player.playing) await player.toggle();
        case 'Seek':
          if (methodCall.values.length != 1) {
            return DBusMethodErrorResponse.invalidArgs();
          }
          await service._seekTo(
            player.position +
                Duration(microseconds: methodCall.values.first.asInt64()),
          );
        case 'SetPosition':
          if (methodCall.values.length != 2) {
            return DBusMethodErrorResponse.invalidArgs();
          }
          final song = player.current;
          final trackId = methodCall.values[0].asObjectPath().value;
          if (song != null && trackId == mprisTrackID(song)) {
            await service._seekTo(
              Duration(microseconds: methodCall.values[1].asInt64()),
            );
          }
        case 'OpenUri':
          return DBusMethodErrorResponse.failed('OpenUri is not supported');
        default:
          return DBusMethodErrorResponse.unknownMethod();
      }
    } catch (error) {
      return DBusMethodErrorResponse.failed('$error');
    }
    service._emitChanged(force: true);
    return DBusMethodSuccessResponse();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final properties = await _properties(interface);
    if (properties == null) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final value = properties[name];
    if (value == null) {
      return DBusMethodErrorResponse.unknownProperty();
    }
    return DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    final properties = await _properties(interface);
    if (properties == null) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    return DBusGetAllPropertiesResponse(properties);
  }

  @override
  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    if (interface != _playerInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (name) {
      case 'Volume':
        await service.player.setVolume(
          value.asDouble().clamp(0.0, 1.0).toDouble(),
        );
      case 'LoopStatus':
        service._setLoopStatus(value.asString());
      case 'Shuffle':
        service._setShuffle(value.asBoolean());
      case 'Rate':
        await service.player.setSpeed(
          value.asDouble().clamp(0.5, 3.0).toDouble(),
        );
      default:
        return DBusMethodErrorResponse.propertyReadOnly();
    }
    service._emitChanged(force: true);
    return DBusMethodSuccessResponse();
  }

  Future<Map<String, DBusValue>?> _properties(String interface) async {
    if (interface == _rootInterface) {
      return {
        'CanQuit': const DBusBoolean(false),
        'CanRaise': const DBusBoolean(false),
        'HasTrackList': const DBusBoolean(false),
        'Identity': const DBusString('声屿'),
        'SupportedUriSchemes': DBusArray.string(const ['file']),
        'SupportedMimeTypes': DBusArray.string(const []),
      };
    }
    if (interface != _playerInterface) return null;
    final properties = service._playerProperties();
    final song = service.player.current;
    return {
      ...properties,
      'Position': DBusInt64(service.player.position.inMicroseconds),
      if (song == null) 'CanGoNext': const DBusBoolean(false),
    };
  }
}
