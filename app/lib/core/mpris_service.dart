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
const _trackListInterface = 'org.mpris.MediaPlayer2.TrackList';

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
  String _lastTracks = '';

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
    final trackIds = player.queue.map(mprisTrackID).join('|');
    final propertiesChanged = force || signature != _lastProperties;
    final tracksChanged = force || trackIds != _lastTracks;
    if (!propertiesChanged && !tracksChanged) return;

    if (propertiesChanged) {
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

    // TrackList.Tracks changes whenever the queue changes; without this signal
    // desktop widgets keep showing the old list until they poll again. It is
    // independent of player properties, so an append while paused still emits.
    if (tracksChanged) {
      _lastTracks = trackIds;
      unawaited(
        object
            .emitPropertiesChanged(
              _trackListInterface,
              changedProperties: {
                'Tracks': DBusArray.objectPath(
                  player.queue.map(
                    (song) => DBusObjectPath(mprisTrackID(song)),
                  ),
                ),
              },
            )
            .catchError((Object error) {
              debugPrint('mpris: track list emit failed: $error');
            }),
      );
    }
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
    final map = trackMetadata(song);
    final duration = player.effectiveDuration;
    if (duration > Duration.zero) {
      map['mpris:length'] = DBusInt64(duration.inMicroseconds);
    }
    return map;
  }

  /// Metadata for any queue entry, used by the TrackList interface. Unlike
  /// [_metadata] this uses the song's own duration, not the live playback one.
  Map<String, DBusValue> trackMetadata(Song song) {
    final art = api.coverUrl(song.cover, source: song.source);
    final duration = song.duration > 0
        ? Duration(seconds: song.duration)
        : Duration.zero;
    final artists = splitArtistNames(song.displayArtist);
    return {
      'mpris:trackid': DBusObjectPath(mprisTrackID(song)),
      if (duration > Duration.zero)
        'mpris:length': DBusInt64(duration.inMicroseconds),
      'xesam:title': DBusString(song.displayName),
      if (artists.isNotEmpty) 'xesam:artist': DBusArray.string(artists),
      if (song.album.isNotEmpty) 'xesam:album': DBusString(song.album),
      if (art.isNotEmpty) 'mpris:artUrl': DBusString(art),
    };
  }

  /// Builds a minimal song entry for an MPRIS AddTrack/OpenUri argument. Such
  /// URIs carry no provider metadata, so the title is derived from the path.
  Song songFromUri(Uri uri) {
    final segments = uri.pathSegments.where((e) => e.isNotEmpty).toList();
    var base = segments.isEmpty ? uri.toString() : segments.last;
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    String decoded;
    try {
      decoded = Uri.decodeComponent(base).trim();
    } catch (_) {
      decoded = base.trim();
    }
    var artist = '';
    var name = decoded;
    // Local files follow the same "Artist - Title" convention the scanner
    // accepts, so use it until the core tag reader has a chance to run.
    final separator = decoded.indexOf(' - ');
    if (separator > 0) {
      artist = decoded.substring(0, separator).trim();
      name = decoded.substring(separator + 3).trim();
    }
    return Song(
      id: uri.toString(),
      name: name.isEmpty ? 'OpenUri' : name,
      artist: artist,
      source: uri.scheme.isEmpty ? 'file' : uri.scheme,
      url: uri.toString(),
    );
  }

  /// Returns the queue index for a track object path, or -1.
  int trackIndex(DBusObjectPath path) {
    final tracks = player.queue;
    for (var i = 0; i < tracks.length; i++) {
      if (mprisTrackID(tracks[i]) == path.value) return i;
    }
    return -1;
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

  /// Translates an MPRIS OpenUri argument into something the player can load.
  /// Accepts file://, http(s) URLs, bare local paths and core /api paths; the
  /// bundled app uses the latter for local library and stream URLs.
  Uri? _resolveOpenUri(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final parsed = Uri.tryParse(text);
    if (parsed == null) return null;
    if (parsed.scheme.isEmpty) {
      if (text.startsWith('/api/v1/')) {
        return Uri.tryParse('${api.baseUrl}$text');
      }
      return Uri.file(text);
    }
    return switch (parsed.scheme.toLowerCase()) {
      'file' || 'http' || 'https' => parsed,
      _ => null,
    };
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
    _lastTracks = '';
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
        _trackListInterface,
        methods: [
          DBusIntrospectMethod(
            'GetTracksMetadata',
            args: [
              DBusIntrospectArgument(
                DBusSignature('ao'),
                DBusArgumentDirection.in_,
                name: 'TrackIds',
              ),
              DBusIntrospectArgument(
                DBusSignature('aa{sv}'),
                DBusArgumentDirection.out,
                name: 'Metadata',
              ),
            ],
          ),
          DBusIntrospectMethod(
            'AddTrack',
            args: [
              DBusIntrospectArgument(
                DBusSignature('s'),
                DBusArgumentDirection.in_,
                name: 'Uri',
              ),
              DBusIntrospectArgument(
                DBusSignature('o'),
                DBusArgumentDirection.in_,
                name: 'AfterTrack',
              ),
              DBusIntrospectArgument(
                DBusSignature('b'),
                DBusArgumentDirection.in_,
                name: 'SetAsCurrent',
              ),
            ],
          ),
          DBusIntrospectMethod(
            'RemoveTrack',
            args: [
              DBusIntrospectArgument(
                DBusSignature('o'),
                DBusArgumentDirection.in_,
                name: 'TrackId',
              ),
            ],
          ),
          DBusIntrospectMethod(
            'GoTo',
            args: [
              DBusIntrospectArgument(
                DBusSignature('o'),
                DBusArgumentDirection.in_,
                name: 'TrackId',
              ),
            ],
          ),
        ],
        signals: [
          DBusIntrospectSignal(
            'TrackAdded',
            args: [
              DBusIntrospectArgument(
                DBusSignature('a{sv}'),
                DBusArgumentDirection.out,
                name: 'Metadata',
              ),
              DBusIntrospectArgument(
                DBusSignature('o'),
                DBusArgumentDirection.out,
                name: 'AfterTrack',
              ),
            ],
          ),
          DBusIntrospectSignal(
            'TrackRemoved',
            args: [
              DBusIntrospectArgument(
                DBusSignature('o'),
                DBusArgumentDirection.out,
                name: 'TrackId',
              ),
            ],
          ),
          DBusIntrospectSignal(
            'TrackMetadataChanged',
            args: [
              DBusIntrospectArgument(
                DBusSignature('o'),
                DBusArgumentDirection.out,
                name: 'TrackId',
              ),
              DBusIntrospectArgument(
                DBusSignature('a{sv}'),
                DBusArgumentDirection.out,
                name: 'Metadata',
              ),
            ],
          ),
        ],
        properties: [
          DBusIntrospectProperty('Tracks', DBusSignature('ao'), access: read),
          DBusIntrospectProperty(
            'CanEditTracks',
            DBusSignature('b'),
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
    if (methodCall.interface == _trackListInterface) {
      return _handleTrackList(methodCall);
    }
    if (methodCall.interface != _playerInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final player = service.player;
    try {
      switch (methodCall.name) {
        case 'Next':
          if (player.hasSong) {
            await player.next();
          } else {
            await player.resumeStoppedQueue();
          }
        case 'Previous':
          if (player.hasSong) {
            await player.previous();
          } else {
            await player.resumeStoppedQueue();
          }
        case 'Pause':
          await player.pause();
        case 'PlayPause':
          if (player.hasSong) {
            await player.toggle();
          } else {
            await player.resumeStoppedQueue();
          }
        case 'Stop':
          await player.stop();
        case 'Play':
          // After the queue is exhausted the player is paused with a loaded
          // track, so toggle resumes it. If the user explicitly stopped first,
          // replay the saved queue instead of leaving the media key dead.
          if (player.hasSong) {
            if (!player.playing) await player.toggle();
          } else {
            await player.resumeStoppedQueue();
          }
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
          if (methodCall.values.length != 1) {
            return DBusMethodErrorResponse.invalidArgs();
          }
          final uri = service._resolveOpenUri(
            methodCall.values.first.asString(),
          );
          if (uri == null) {
            return DBusMethodErrorResponse.invalidArgs();
          }
          await player.playUri(uri);
        default:
          return DBusMethodErrorResponse.unknownMethod();
      }
    } catch (error) {
      return DBusMethodErrorResponse.failed('$error');
    }
    service._emitChanged(force: true);
    return DBusMethodSuccessResponse();
  }

  Future<DBusMethodResponse> _handleTrackList(DBusMethodCall methodCall) async {
    final player = service.player;
    switch (methodCall.name) {
      case 'GetTracksMetadata':
        if (methodCall.values.length != 1) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        final metadata = <DBusValue>[];
        for (final path in methodCall.values.first.asObjectPathArray()) {
          final index = service.trackIndex(path);
          if (index < 0) continue;
          metadata.add(
            DBusDict.stringVariant(service.trackMetadata(player.queue[index])),
          );
        }
        return DBusMethodSuccessResponse([
          DBusArray(DBusSignature('a{sv}'), metadata),
        ]);
      case 'AddTrack':
        if (methodCall.values.length != 3) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        final uri = service._resolveOpenUri(methodCall.values[0].asString());
        if (uri == null) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        final song = service.songFromUri(uri);
        // AfterTrack may be the special NoTrack path, which means "append".
        final after = methodCall.values[1].asObjectPath();
        final afterIndex = service.trackIndex(after);
        final at = afterIndex >= 0 ? afterIndex + 1 : player.queue.length;
        if (afterIndex >= 0) {
          player.insertAfterCurrent([song], at: at);
        } else {
          player.appendToQueue([song]);
        }
        if (methodCall.values[2].asBoolean()) {
          await player.jumpTo(at);
        }
        service._emitChanged(force: true);
        return DBusMethodSuccessResponse([DBusObjectPath(mprisTrackID(song))]);
      case 'RemoveTrack':
        if (methodCall.values.length != 1) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        final index = service.trackIndex(
          methodCall.values.first.asObjectPath(),
        );
        if (index < 0) {
          return DBusMethodErrorResponse.failed('unknown track');
        }
        player.removeFromQueue(index);
        service._emitChanged(force: true);
        return DBusMethodSuccessResponse();
      case 'GoTo':
        if (methodCall.values.length != 1) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        final index = service.trackIndex(
          methodCall.values.first.asObjectPath(),
        );
        if (index < 0) {
          return DBusMethodErrorResponse.failed('unknown track');
        }
        await player.jumpTo(index);
        service._emitChanged(force: true);
        return DBusMethodSuccessResponse();
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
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
        'HasTrackList': const DBusBoolean(true),
        'Identity': const DBusString('声屿'),
        'SupportedUriSchemes': DBusArray.string(const [
          'file',
          'http',
          'https',
        ]),
        'SupportedMimeTypes': DBusArray.string(const []),
      };
    }
    if (interface == _trackListInterface) {
      return {
        'Tracks': DBusArray.objectPath(
          service.player.queue.map(
            (song) => DBusObjectPath(mprisTrackID(song)),
          ),
        ),
        'CanEditTracks': const DBusBoolean(true),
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
