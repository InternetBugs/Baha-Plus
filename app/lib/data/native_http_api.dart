import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:html/parser.dart' show parseFragment;
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/native_danmaku.dart';
import 'http_pool.dart';
import 'native_playback.dart';
import 'official_cookie_rotation.dart';
import 'official_user_agent.dart';
import 'playback_metrics.dart';

class NativeHttpException implements Exception {
  const NativeHttpException(this.stage, [this.code]);
  final String stage;
  final int? code;

  // Transport errors and response bodies may contain session credentials.
  @override
  String toString() => 'NativeHttpException($stage, $code)';
}

class NativeHttpAd {
  const NativeHttpAd(this.id, this.sid);
  final String id, sid;
  Uri get playlist =>
      Uri.https('bahamut.akamaized.net', '/ad/$id/playlist.m3u8');
}

class NativeHttpPreparation {
  const NativeHttpPreparation({
    required this.title,
    required this.rating,
    required this.position,
    required this.duration,
    required this.ad,
  });
  final String title;
  final int rating;
  final double position, duration;
  final NativeHttpAd? ad;
}

/// Closed-origin, in-memory cookies. Playback and account operations each own
/// a separate snapshot; cookies are never sent to advertising or media hosts.
class NativeHttpCookieJar {
  NativeHttpCookieJar({
    Set<String> allowedHosts = const {'ani.gamer.com.tw', 'api.gamer.com.tw'},
    this.persistLoginRotation = false,
  }) : _allowedHosts = Set.unmodifiable(allowedHosts);

  final Set<String> _allowedHosts;
  final bool persistLoginRotation;
  final _generation = OfficialCookieRotation.generation;
  final _cookies =
      <String, ({Cookie cookie, bool hostOnly, DateTime? until})>{};
  static final _cookieSplitPattern = RegExp(r',(?=\s*[^;,\s=]+=)');
  static final _leadingDotPattern = RegExp(r'^\.');

  bool _trusted(Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      _allowedHosts.contains(uri.host);

  (Cookie, bool)? receive(Uri uri, String raw, {DateTime? now}) {
    if (!_trusted(uri)) return null;
    (Cookie, bool)? rotation;
    final time = now ?? DateTime.now().toUtc();
    // package:http joins repeated headers. Do not split the comma in Expires.
    for (final item in raw.split(_cookieSplitPattern)) {
      try {
        final cookie = Cookie.fromSetCookieValue(item.trim());
        final hostOnly = cookie.domain == null;
        final domain = (cookie.domain ?? uri.host)
            .replaceFirst(_leadingDotPattern, '')
            .toLowerCase();
        if (domain != uri.host && domain != 'gamer.com.tw') continue;
        if (cookie.value.contains(OfficialCookieRotation.invalidCookieValue)) {
          continue;
        }
        cookie.domain = domain;
        final path = cookie.path;
        if (path == null || !path.startsWith('/')) {
          final slash = uri.path.lastIndexOf('/');
          cookie.path = slash <= 0 ? '/' : uri.path.substring(0, slash);
        }
        final key = '${cookie.name}\n$domain\n${cookie.path}';
        final until = cookie.maxAge == null
            ? cookie.expires
            : time.add(Duration(seconds: cookie.maxAge!));
        _cookies.remove(key);
        if (until == null || until.isAfter(time)) {
          _cookies[key] = (cookie: cookie, hostOnly: hostOnly, until: until);
        }
        if (cookie.name == 'BAHARUNE') rotation = (cookie, hostOnly);
      } on FormatException {
        // Ignore a malformed cookie without exposing its value.
      }
    }
    return rotation;
  }

  Future<void> receiveResponse(
    Uri uri,
    String raw,
    String sentHeader,
    bool Function() isCurrent,
  ) async {
    final rotation = receive(uri, raw);
    if (rotation == null || !persistLoginRotation) return;
    await OfficialCookieRotation.persist(
      uri,
      rotation.$1,
      rotation.$2,
      sentHeader,
      () => _generation == OfficialCookieRotation.generation && isCurrent(),
    );
  }

  String header(Uri uri, {DateTime? now}) {
    if (!_trusted(uri)) return '';
    final time = now ?? DateTime.now().toUtc();
    _cookies.removeWhere(
      (_, entry) => entry.until != null && !entry.until!.isAfter(time),
    );
    final matching =
        _cookies.values.where((entry) {
          final cookie = entry.cookie;
          final domain = cookie.domain!;
          final path = cookie.path!;
          final requestPath = uri.path.isEmpty ? '/' : uri.path;
          return (uri.host == domain ||
                  (!entry.hostOnly && uri.host.endsWith('.$domain'))) &&
              (requestPath == path ||
                  (requestPath.startsWith(path) &&
                      (path.endsWith('/') ||
                          requestPath.substring(path.length).startsWith('/'))));
        }).toList()..sort(
          (a, b) => b.cookie.path!.length.compareTo(a.cookie.path!.length),
        );
    return matching
        .map((entry) => '${entry.cookie.name}=${entry.cookie.value}')
        .join('; ');
  }

  String fingerprint(Iterable<Uri> urls, {bool ignoreCsrf = false}) => urls
      .map((uri) {
        final entries = header(uri).split('; ');
        if (ignoreCsrf) {
          entries.removeWhere(
            (entry) => entry.startsWith('ckBahamutCsrfToken='),
          );
        }
        for (var i = 0; i < entries.length; i++) {
          const prefix = 'BAHARUNE=';
          if (entries[i].startsWith(prefix)) {
            final token = entries[i].substring(prefix.length);
            entries[i] =
                '$prefix${OfficialCookieRotation.fingerprintValue(token)}';
          }
        }
        entries.sort();
        return entries.join('; ');
      })
      .join('\n');

  // Revalidation already matched the original device snapshot. Import only
  // its renewed credential, preserving operation-local playback/CSRF cookies.
  void adoptDeviceRotation(NativeHttpCookieJar current) {
    if (!current._cookies.values.any(
      (entry) =>
          entry.cookie.name == 'BAHARUNE' &&
          OfficialCookieRotation.isLatest(entry.cookie.value),
    )) {
      return;
    }
    _cookies.removeWhere((_, entry) => entry.cookie.name == 'BAHARUNE');
    for (final entry in current._cookies.entries) {
      if (entry.value.cookie.name == 'BAHARUNE') {
        _cookies[entry.key] = entry.value;
      }
    }
  }

  void clear() => _cookies.clear();
}

/// Official web HTTP playback protocol. Each episode owns its own cookies,
/// ads and device ID, optionally seeded from the device's native login store.
class NativeHttpApi {
  NativeHttpApi({
    http.Client? client,
    http.Client Function()? clientFactory,
    this.timeout = const Duration(seconds: 15),
    this.retryDelay = const Duration(milliseconds: 250),
    this.onEvent,
    this.metrics,
    Future<NativeHttpCookieJar> Function()? cookieLoader,
    String? userAgent,
    String? mediaUserAgent,
  }) : _pool = RetryingHttpClientPool(
         client: client,
         clientFactory: clientFactory,
       ),
       _cookieLoader = cookieLoader,
       userAgent = userAgent ?? OfficialUserAgent.value,
       mediaUserAgent = mediaUserAgent ?? OfficialUserAgent.media;

  /// Snapshotted so one session never mixes two agents.
  final String userAgent;

  /// Media CDN identity. Official pages and APIs keep [userAgent] because
  /// their Cloudflare clearance belongs to that agent; the CDN has always been
  /// addressed with the desktop presentation.
  final String mediaUserAgent;
  final Duration timeout;
  final Duration retryDelay;
  final void Function(String stage, int? code)? onEvent;
  final PlaybackMetrics? metrics;
  final Future<NativeHttpCookieJar> Function()? _cookieLoader;
  static final cookieURLs = List<Uri>.unmodifiable([
    Uri.https('ani.gamer.com.tw', '/animeVideo.php'),
    Uri.https('ani.gamer.com.tw', '/ajax/elapse.php'),
    Uri.https('api.gamer.com.tw', '/anime/v1/video.php'),
  ]);
  final RetryingHttpClientPool _pool;
  NativeHttpCookieJar _cookies = NativeHttpCookieJar();
  String? _deviceCookieFingerprint;
  bool get usesDeviceSession => _cookieLoader != null;
  bool _disposed = false, _consented = false, _adStarted = false;
  bool _adEnded = false;
  String _device = '', _video = '';
  NativeHttpPreparation? _preparation;

  static final _adBlockPattern = RegExp(
    r'function\s*\([^)]*\)\s*\{.*?var\s+adlist\s*=\s*(\[\[.*?]]);',
    dotAll: true,
  );
  static final _numericIdPattern = RegExp(r'^[0-9]{1,20}$');
  static final _adCacheAge = Stopwatch();
  static List<NativeHttpAd>? _adCache;
  static final _resolutionPattern = RegExp(r'RESOLUTION=\d+x(\d+)');
  static final _controlCharPattern = RegExp(r'[\x00-\x20\x7f]');

  Future<NativeHttpPreparation> prepare(String videoId) async {
    if (!OfficialSite.validPositiveId(videoId) || _video.isNotEmpty) {
      throw const NativeHttpException('video-id');
    }
    _video = videoId;
    if (_cookieLoader != null) {
      NativeHttpCookieJar? imported;
      try {
        imported = await _cookieLoader().timeout(timeout);
        if (_disposed) throw const NativeHttpException('disposed');
        _deviceCookieFingerprint = imported.fingerprint(
          cookieURLs,
          ignoreCsrf: true,
        );
        _cookies.clear();
        _cookies = imported;
      } on NativeHttpException {
        rethrow;
      } catch (_) {
        throw const NativeHttpException('session-unavailable');
      } finally {
        if (imported != _cookies) imported?.clear();
      }
    }
    metrics?.mark('sessionReady');
    await _text(
      'page',
      _web('/animeVideo.php', {'sn': _video}),
      sessionAlreadyChecked: true,
    );
    _device = _deviceId(
      (await _json('device', _web('/ajax/getdeviceid.php')))['deviceid'],
    );
    final responses = await Future.wait([
      _json('metadata', _api('/anime/v1/video.php', {'videoSn': _video})),
      _json(
        'policy',
        _web('/ajax/token.php', {
          'adID': 'undefined',
          'sn': _video,
          'device': _device,
          'hash': OfficialSite.randomHexToken(6),
        }),
      ),
    ]);
    final [metadata, policy] = responses;
    final video = (metadata['data'] as Json)['video'] as Json;
    if (video['requestParentPassword'] == true) {
      throw const NativeHttpException('parent-verification-required');
    }
    if (policy['time'] is! num) {
      throw const NativeHttpException('policy-format');
    }
    NativeHttpAd? ad;
    if (policy['time'] != 1) {
      final ads = await _ads();
      ad = ads[Random.secure().nextInt(ads.length)];
    }
    double number(dynamic raw) =>
        raw is num && raw.isFinite && raw >= 0 ? raw.toDouble() : 0;
    final rawRating = policy['r18'] ?? video['rating'];
    final rating =
        rawRating is num &&
            rawRating.isFinite &&
            rawRating >= 1 &&
            rawRating <= 6 &&
            rawRating == rawRating.roundToDouble()
        ? rawRating.toInt()
        : 0;
    final breakpoint = video['breakpoint'];
    return _preparation = NativeHttpPreparation(
      title: video['title'] as String,
      rating: rating,
      position: number(breakpoint is Json ? breakpoint['breakPoint'] : null),
      duration: number(video['duration']),
      ad: ad,
    );
  }

  Future<List<NativeHttpAd>> _ads() async {
    final cached = _adCache;
    if (cached != null && _adCacheAge.elapsed < const Duration(minutes: 15)) {
      return cached;
    }
    final ads = parseAds(
      await _text(
        'ad-config',
        Uri.https('i2.bahamut.com.tw', '/JS/ad/animeVideo.js'),
      ),
    );
    _adCacheAge
      ..reset()
      ..start();
    return _adCache = ads;
  }

  @visibleForTesting
  static void clearAdCache() {
    _adCache = null;
    _adCacheAge
      ..stop()
      ..reset();
  }

  void consent() {
    if (_preparation == null || _disposed) {
      throw const NativeHttpException('consent-state');
    }
    _consented = true;
  }

  Future<void> startAd() async {
    final ad = _preparation?.ad;
    if (!_consented || ad == null || _adStarted) {
      throw const NativeHttpException('ad-start-state');
    }
    await _event('ad-start', '/ajax/videoCastcishu.php', {
      's': ad.sid,
      'sn': _video,
    });
    _adStarted = true;
  }

  Future<void> endAd(double actualSeconds) async {
    final ad = _preparation?.ad;
    if (!_adStarted ||
        ad == null ||
        _adEnded ||
        !actualSeconds.isFinite ||
        actualSeconds < 30) {
      throw const NativeHttpException('ad-incomplete');
    }
    await _event('ad-end', '/ajax/videoCastcishu.php', {
      's': ad.sid,
      'sn': _video,
      'ad': 'end',
    });
    _adEnded = true;
  }

  Future<NativePlaybackSource> source({
    double? position,
    int preferredQuality = 0,
    bool paused = false,
    double rate = 1,
    bool muted = false,
  }) async {
    final preparation = _preparation;
    if (preparation == null ||
        !_consented ||
        (preparation.ad != null && !_adEnded)) {
      throw const NativeHttpException('source-gated');
    }
    final response = await _json(
      'source',
      _api('/anime/v1/video_src.php', {
        'videoSn': _video,
        'deviceid': _device,
        'deviceTypeUseCases': '1',
      }),
    );
    final data = response['data'] as Json;
    _device = _deviceId(data['deviceid']);
    final cases = data['srcUseCases'] as List;
    final selected = cases.cast<Json>().where(
      (item) => item['deviceType'] == 1,
    );
    if (selected.isEmpty) throw const NativeHttpException('source-type');
    final master = NativePlaybackSource.mediaUri(
      (selected.first['src'] as Json)['playlist'],
    );
    var playlist = await _text('playlist', master);
    final variants = parseVariants(master, playlist);
    // Catalog duration is not a media clock. Use HLS seconds for resume bounds.
    final first = variants.values.firstOrNull ?? master;
    final preferred = variants[preferredQuality];
    final target = preferred ?? first;
    final selection = preferredQuality == 0
        ? PlaylistSelection.automatic
        : preferred == null
        ? PlaylistSelection.unavailable
        : PlaylistSelection.preferred;
    Future<NativePlaybackSource> readMedia(
      Uri mediaUri,
      PlaylistSelection selection,
    ) async {
      final media = mediaUri == master
          ? playlist
          : await _text(
              'media-playlist',
              mediaUri,
              retryTimeout: target == first,
            );
      if (mediaUri != first && !media.trimLeft().startsWith('#EXTM3U')) {
        throw const NativeHttpException('media-playlist-format');
      }
      final duration = _sumExtinfDuration(media);
      if (!duration.isFinite || duration <= 0 || duration > 172800) {
        throw const NativeHttpException('media-duration');
      }
      return NativePlaybackSource(
        master: master,
        variants: variants,
        playlistSelection: selection,
        position: (position ?? preparation.position).clamp(0.0, duration),
        duration: duration,
        paused: paused,
        rate: rate,
        muted: muted,
        seededPlaylists: {master: playlist, mediaUri: media},
      );
    }

    if (target == first) return readMedia(first, selection);
    try {
      return await readMedia(target, selection);
    } on NativeHttpException catch (error) {
      final code = error.code;
      final unavailable = switch (error.stage) {
        'media-duration' ||
        'media-playlist-format' ||
        'media-playlist-timeout' ||
        'media-playlist-transport' => true,
        'media-playlist' =>
          code == 404 ||
              code == 410 ||
              (code != null && code >= 500 && code <= 599),
        _ => false,
      };
      if (!unavailable) rethrow;
      variants.removeWhere((_, uri) => uri == target);
      playlist = _withoutVariant(master, playlist, target);
      return readMedia(first, PlaylistSelection.fallback);
    }
  }

  static String _withoutVariant(Uri master, String playlist, Uri failed) {
    final lines = const LineSplitter().convert(playlist);
    int? tag;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index].trim();
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        tag = index;
      } else if (tag != null && line.isNotEmpty && !line.startsWith('#')) {
        if (master.resolve(line) == failed) {
          lines[tag] = '';
          lines[index] = '';
        }
        tag = null;
      }
    }
    return lines.join('\n');
  }

  static double _sumExtinfDuration(String playlist) {
    const tag = '#EXTINF:';
    var sum = 0.0;
    var index = 0;
    while (true) {
      final start = playlist.indexOf(tag, index);
      if (start < 0) break;
      final valueStart = start + tag.length;
      var valueEnd = valueStart;
      while (valueEnd < playlist.length) {
        final c = playlist.codeUnitAt(valueEnd);
        if ((c >= 0x30 && c <= 0x39) || c == 0x2E) {
          valueEnd++;
        } else {
          break;
        }
      }
      if (valueEnd > valueStart) {
        final parsed = double.tryParse(
          playlist.substring(valueStart, valueEnd),
        );
        if (parsed != null) sum += parsed;
      }
      index = valueEnd;
    }
    return sum;
  }

  Future<void> started() async {
    await _event('device-lock', '/ajax/checklock.php', {
      'sn': _video,
      'device': _device,
    });
    await _event('video-start', '/ajax/checklock.php', {'sn': _video});
  }

  Future<List<NativeDanmaku>> danmaku() async {
    if (_preparation == null ||
        !_consented ||
        (_preparation!.ad != null && !_adEnded)) {
      throw const NativeHttpException('danmaku-gated');
    }
    final text = await _text(
      'danmaku',
      _api('/anime/v1/danmu.php', {'videoSn': _video, 'geo': 'TW,HK'}),
    );
    const isolateThreshold = 32 * 1024;
    if (text.length > isolateThreshold ||
        (text.length > isolateThreshold ~/ 3 &&
            utf8.encode(text).length > isolateThreshold)) {
      return Isolate.run(() => _parseDanmakuResponse(text));
    }
    return _parseDanmakuResponse(text);
  }

  static List<NativeDanmaku> _parseDanmakuResponse(String text) =>
      parseDanmaku(_decodeJson('danmaku', text));

  static final _danmakuSpacePattern = RegExp(r'[\s\u00a0]+');
  static final _danmakuColorPattern = RegExp(r'^#[0-9a-fA-F]{6}$');
  static final _danmakuEntityPattern = RegExp(
    r'&(amp|lt|gt|quot|apos|#[0-9]+|#[xX][0-9a-fA-F]+);|&',
  );

  static String _decodeDanmakuText(String text) {
    if (text.contains('<') || text.contains('\u0000')) {
      return parseFragment(text).text ?? '';
    }
    if (!text.contains('&')) return text;
    var fallback = false;
    final decoded = text.replaceAllMapped(_danmakuEntityPattern, (match) {
      final entity = match[1];
      switch (entity) {
        case 'amp':
          return '&';
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'quot':
          return '"';
        case 'apos':
          return "'";
        case null:
          fallback = true;
          return match[0]!;
        default:
          final hex = entity.startsWith('#x') || entity.startsWith('#X');
          final value = int.tryParse(
            entity.substring(hex ? 2 : 1),
            radix: hex ? 16 : 10,
          );
          if (value == null ||
              value < 1 ||
              value > 0x10ffff ||
              (value >= 0xd800 && value <= 0xdfff) ||
              (value >= 0x80 && value <= 0x9f)) {
            fallback = true;
            return match[0]!;
          }
          return String.fromCharCode(value);
      }
    });
    return fallback ? parseFragment(text).text ?? '' : decoded;
  }

  /// Normalize the units returned by the official API:
  /// time is in tenths of a second, size/position are enum values, text is HTML.
  static List<NativeDanmaku> parseDanmaku(Json response) {
    final data = response['data'];
    final rows = data is Json ? data['danmu'] : null;
    if (rows is! List || rows.length > 20000) {
      throw const NativeHttpException('danmaku-format');
    }
    if (rows.isEmpty) return const [];
    final items = <String, NativeDanmaku>{};
    for (final row in rows) {
      if (row is! Json) continue;
      final id = row['sn'];
      final time = row['time'];
      final rawText = row['text'];
      if ((id is! int && id is! String) ||
          time is! num ||
          !time.isFinite ||
          time < 0 ||
          time > 1728000 ||
          rawText is! String ||
          rawText.length > 10000) {
        continue;
      }
      final idText = '$id';
      if (!_numericIdPattern.hasMatch(idText) || items.containsKey(idText)) {
        continue;
      }
      final decoded = _decodeDanmakuText(rawText);
      final text = decoded.replaceAll(_danmakuSpacePattern, ' ').trim();
      if (text.isEmpty || text.length > 500) continue;
      final rawColor = row['color'];
      final color =
          rawColor is String && _danmakuColorPattern.hasMatch(rawColor)
          ? NativeDanmaku.parseColor(rawColor)
          : const Color(0xFFFFFFFF);
      items[idText] = NativeDanmaku(
        id: idText,
        time: time / 10,
        text: text,
        mode: switch (row['position']) {
          1 => 'top',
          2 => 'bottom',
          _ => 'rolling',
        },
        size: switch (row['size']) {
          0 => 16.0,
          2 => 28.0,
          _ => 24.0,
        },
        color: color,
      );
    }
    if (items.isEmpty) return const [];
    final sorted = items.values.toList()
      ..sort((a, b) {
        final time = a.time.compareTo(b.time);
        if (time != 0) return time;
        final length = a.id.length.compareTo(b.id.length);
        return length != 0 ? length : a.id.compareTo(b.id);
      });
    return List.unmodifiable(sorted);
  }

  Future<void> state(double actualSeconds) => _event(
    'playback-state',
    '/ajax/unlock.php',
    {'sn': _video, 'ttl': actualSeconds.floor().toString()},
  );

  Future<bool> progress(double position, double duration) async {
    final result = await _json(
      'progress',
      _web('/ajax/elapse.php', {
        'sn': _video,
        'device': _device,
        'time': progressParameter(position, duration).toString(),
      }),
    );
    if (result['state'] == 'ok') {
      if (result['device'] != null && result['device'] != '') {
        _device = _deviceId(result['device']);
      }
      return true;
    }
    if (result['state'].toString() == '1') return false;
    throw NativeHttpException(
      'progress-denied',
      int.tryParse('${result['state']}'),
    );
  }

  static int progressParameter(double position, double duration) {
    if (!position.isFinite ||
        !duration.isFinite ||
        position < 0 ||
        duration <= 0 ||
        position > duration + 1) {
      throw const NativeHttpException('progress-timeline');
    }
    return (duration - position).abs() <= 120 ? -1 : position.round();
  }

  static List<NativeHttpAd> parseAds(String script) {
    final block = _adBlockPattern.firstMatch(script)?[1];
    if (block == null) throw const NativeHttpException('ad-config-format');
    final list = jsonDecode(block) as List;
    final result = <NativeHttpAd>[];
    for (final row in list) {
      if (row is! List || row.length < 4 || row[3] != 'video') continue;
      if (_numericIdPattern.hasMatch('${row[0]}') &&
          _numericIdPattern.hasMatch('${row[2]}')) {
        result.add(NativeHttpAd('${row[0]}', '${row[2]}'));
      }
    }
    if (result.isEmpty) throw const NativeHttpException('ad-config-empty');
    return result;
  }

  static Map<int, Uri> parseVariants(Uri master, String playlist) {
    if (!playlist.trimLeft().startsWith('#EXTM3U')) {
      throw const NativeHttpException('playlist-format');
    }
    final result = <int, Uri>{};
    int? height;
    for (final line in const LineSplitter().convert(playlist)) {
      final value = line.trim();
      if (value.startsWith('#EXT-X-STREAM-INF:')) {
        height = int.tryParse(_resolutionPattern.firstMatch(value)?[1] ?? '');
      } else if (value.isNotEmpty && !value.startsWith('#') && height != null) {
        if (height < 144 || height > 4320 || result.length >= 20) {
          throw const NativeHttpException('playlist-variants');
        }
        final uri = NativePlaybackSource.mediaUri(
          master.resolve(value).toString(),
        );
        result[height] = uri;
        height = null;
      }
    }
    return result;
  }

  String _deviceId(dynamic raw) {
    if (raw is! String ||
        raw.isEmpty ||
        raw.length > 1024 ||
        raw.contains(_controlCharPattern)) {
      throw const NativeHttpException('device-format');
    }
    return raw;
  }

  Uri _web(String path, [Map<String, String>? query]) =>
      Uri.https('ani.gamer.com.tw', path, query);
  Uri _api(String path, Map<String, String> query) =>
      Uri.https('api.gamer.com.tw', path, query);

  Future<void> _checkDeviceSession() async {
    if (_cookieLoader == null) return;
    final current = await _cookieLoader();
    try {
      if (_disposed) throw const NativeHttpException('disposed');
      if (current.fingerprint(cookieURLs, ignoreCsrf: true) !=
          _deviceCookieFingerprint) {
        throw const NativeHttpException('session-changed');
      }
      _cookies.adoptDeviceRotation(current);
    } finally {
      current.clear();
    }
  }

  Future<Json> _json(String stage, Uri uri) async =>
      _decodeJson(stage, await _text(stage, uri));

  static Json _decodeJson(String stage, String text) {
    try {
      final body = jsonDecode(text) as Json;
      _checkError(stage, body);
      return body;
    } on NativeHttpException {
      rethrow;
    } catch (_) {
      throw NativeHttpException('$stage-format');
    }
  }

  static void _checkError(String stage, Json body) {
    final error = body['error'];
    if (error != null && error != false && error != 0) {
      throw NativeHttpException(
        stage,
        error is Json && error['code'] is int
            ? error['code'] as int
            : error is int
            ? error
            : null,
      );
    }
  }

  Future<void> _event(
    String stage,
    String path,
    Map<String, String> query,
  ) async {
    final text = (await _text(stage, _web(path, query))).trim();
    if (text.startsWith('{')) {
      try {
        final body = jsonDecode(text) as Json;
        // These are notifications: the official player only awaits fetch().
        // Its numeric `error` fields are not the policy/source error schema.
        // Keep explicit structured errors, matching the TV experiment.
        if (body['error'] is Json) _checkError(stage, body);
      } on NativeHttpException {
        rethrow;
      } catch (_) {
        throw NativeHttpException('$stage-format');
      }
    }
  }

  static String? _retryReason(
    Object error,
    String stage,
    int attempt, {
    required bool retryTimeout,
  }) {
    if (error is TimeoutException ||
        error is NativeHttpException && error.stage == '$stage-timeout') {
      return retryTimeout && attempt == 0 ? 'timeout' : null;
    }
    if (error is! NativeHttpException || attempt >= 2) return null;
    if (error.stage == '$stage-transport') return 'transport';
    final code = error.code;
    if (error.stage == stage &&
        code != null &&
        (code == 429 || (code >= 500 && code <= 599))) {
      return 'http$code';
    }
    return null;
  }

  static String _transportKind(Object error) => switch (error) {
    HandshakeException(message: 'Connection terminated during handshake') =>
      'handshakeClosed',
    HandshakeException() => 'handshake',
    TlsException() => 'tls',
    SocketException() => 'socket',
    http.ClientException(:final message)
        when message.startsWith('Proxy failed to establish tunnel ') =>
      'proxyTunnel',
    http.ClientException(:final message)
        when message.startsWith('Connection closed before ') =>
      'connectionClosed',
    http.ClientException() || HttpException() => 'httpClient',
    FormatException() => 'format',
    _ => 'other',
  };

  Future<String> _text(
    String stage,
    Uri uri, {
    bool sessionAlreadyChecked = false,
    bool retryTimeout = true,
  }) async {
    if (_disposed) throw const NativeHttpException('disposed');
    final official = const [
      'ani.gamer.com.tw',
      'api.gamer.com.tw',
      'i2.bahamut.com.tw',
    ].contains(uri.host);
    if (!official) NativePlaybackSource.mediaUri(uri.toString());
    if (uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      throw const NativeHttpException('request-origin');
    }
    final timing = switch (stage) {
      'playback-state' || 'progress' || 'danmaku' => null,
      _ => metrics,
    };
    final start = timing?.elapsedMs;
    var attempts = 0;
    try {
      final (body, responseCookies, sentHeader) = await _pool.run(
        (client, abort, attempt) async {
          attempts = attempt + 1;
          final attemptStart = timing?.elapsedMs;
          var phase = 'session';
          try {
            if (!(sessionAlreadyChecked && attempt == 0) &&
                (uri.host == 'ani.gamer.com.tw' ||
                    uri.host == 'api.gamer.com.tw')) {
              await _checkDeviceSession();
            }
            if (_disposed) throw const NativeHttpException('disposed');
            final request =
                http.AbortableRequest('GET', uri, abortTrigger: abort)
                  ..followRedirects = false
                  ..persistentConnection = attempt == 0;
            final sent = _cookies.header(uri);
            request.headers.addAll({
              'User-Agent': uri.host == 'bahamut.akamaized.net'
                  ? mediaUserAgent
                  : userAgent,
              'Origin': 'https://ani.gamer.com.tw',
              'Referer': _web('/animeVideo.php', {'sn': _video}).toString(),
              'Accept': '*/*',
              if (sent.isNotEmpty) 'Cookie': sent,
            });
            phase = 'send';
            final response = await client.send(request);
            phase = 'body';
            onEvent?.call(stage, response.statusCode);
            if (response.statusCode < 200 || response.statusCode >= 300) {
              unawaited(cancelResponse(response));
              throw NativeHttpException(stage, response.statusCode);
            }
            final text = utf8.decode(
              await readBoundedBytes(
                response,
                maxBytes: 2000000,
                onTooLarge: () => const NativeHttpException('response-size'),
                isAborted: () => _disposed,
                onAborted: () => const NativeHttpException('disposed'),
              ),
            );
            if (containsCloudflareChallenge(text)) {
              throw const NativeHttpException('verification-required');
            }
            return (text, response.headers['set-cookie'], sent);
          } on NativeHttpException {
            rethrow;
          } on HttpPoolCancelled {
            rethrow;
          } on TimeoutException {
            rethrow;
          } catch (error) {
            if (!_disposed &&
                timing != null &&
                attemptStart != null &&
                error is! http.RequestAbortedException) {
              timing.mark('httpFailure', {
                'step': stage,
                'attempt': attempt + 1,
                'durationMs': timing.elapsedMs - attemptStart,
                'phase': phase,
                'kind': _transportKind(error),
                if (error case SocketException(
                  osError: OSError(:final errorCode),
                ))
                  'osCode': errorCode,
              });
            }
            throw NativeHttpException(
              _disposed ? 'disposed' : '$stage-transport',
            );
          }
        },
        timeout: timeout,
        maxRetries: 2,
        shouldRotate: (_) => true,
        retryAfter: (error, attempt) {
          if (_disposed) return null;
          final reason = _retryReason(
            error,
            stage,
            attempt,
            retryTimeout: retryTimeout,
          );
          if (reason == null) return null;
          final base = retryDelay <= timeout ? retryDelay : timeout;
          final delay = base * (attempt == 0 ? 1 : 2);
          timing?.mark('httpRetry', {
            'step': stage,
            'attempt': attempt + 1,
            'delayMs': delay.inMilliseconds,
            'reason': reason,
          });
          return delay;
        },
      );
      if (responseCookies != null && !_disposed) {
        await _cookies.receiveResponse(
          uri,
          responseCookies,
          sentHeader,
          () => !_disposed,
        );
      }
      return body;
    } on HttpPoolCancelled {
      throw const NativeHttpException('disposed');
    } on TimeoutException {
      throw NativeHttpException('$stage-timeout');
    } finally {
      if (timing != null && start != null) {
        timing.mark('http', {
          'step': stage,
          'durationMs': timing.elapsedMs - start,
          'attempts': attempts,
        });
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pool.dispose();
    _cookies.clear();
    _device = '';
    _deviceCookieFingerprint = null;
  }
}

/// Media advancement, never a seek distance or paused/buffering wall time.
class NativeHttpWatchClock {
  double total = 0;
  double? _position;
  Duration? _time;
  double? _terminalPosition;
  Duration? _terminalTime;

  /// Only for a decoder started at zero whose seek/rate/replay commands are
  /// unavailable. Its monotonic media position already excludes wall time
  /// spent paused or buffering; delayed plugin samples must not erase it.
  void sampleUnseekable(double position) {
    if (position.isFinite && position >= 0) total = max(total, position);
  }

  void sample({
    required double position,
    required Duration now,
    required bool playing,
    double rate = 1,
    bool completed = false,
  }) {
    final previous = _position ?? _terminalPosition;
    final time = _time ?? _terminalTime;
    var advanced = false;
    if (previous != null && time != null) {
      final elapsed = (now - time).inMicroseconds / 1e6;
      final delta = position - previous;
      if (elapsed >= 0 &&
          elapsed <= 3 &&
          delta >= 0 &&
          delta <= elapsed * rate + .35) {
        // Native position is the measured media clock. Repeated state/timer
        // notifications with no advancement must not shorten its interval.
        total += delta;
        advanced = delta > 0;
      }
    }
    if (playing && _position == position) return;
    if (playing || _position != null || completed) {
      _terminalPosition = position;
      _terminalTime = now;
    } else if (advanced) {
      // The plugin can report its final native position after pause returns.
      // Keep the original transition deadline so paused samples cannot extend
      // the short settlement window indefinitely.
      _terminalPosition = position;
    }
    _position = playing ? position : null;
    _time = playing ? now : null;
  }

  void discontinuity() {
    _position = null;
    _time = null;
    _terminalPosition = null;
    _terminalTime = null;
  }
}
