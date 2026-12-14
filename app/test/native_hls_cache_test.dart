import 'dart:async';
import 'dart:io';

import 'package:baha_plus/data/native_hls_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'native_http_api_test.dart' show HttpFixture;

final master = Uri.parse('https://bahamut.akamaized.net/show/master.m3u8');

const media = '''#EXTM3U
#EXT-X-TARGETDURATION:10
#EXTINF:10,
first.ts?token=private
#EXTINF:10,
second.ts
#EXTINF:10,
third.ts
#EXT-X-ENDLIST
''';

List<Uri> mediaUris(String playlist) => playlist
    .split('\n')
    .where((line) => line.isNotEmpty && !line.startsWith('#'))
    .map(Uri.parse)
    .toList();

Uri attributeUri(String playlist, String tag) => Uri.parse(
  RegExp(r'URI="([^"]+)"').firstMatch(
    playlist.split('\n').firstWhere((line) => line.startsWith(tag)),
  )![1]!,
);

void main() {
  late Directory directory;
  late NativeHlsCache cache;
  late http.Client local;
  late List<http.Request> requests;
  late List<Map<String, int>> summaries;
  late Future<http.Response> Function(http.Request) handle;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('baha-cache-test-');
    local = http.Client();
    requests = [];
    summaries = [];
    handle = (request) async => http.Response(
      request.url.path.endsWith('.m3u8') ? media : 'segment-data',
      200,
    );
    cache = NativeHlsCache(
      headers: const {
        'Origin': 'https://ani.gamer.com.tw',
        'Referer': 'https://ani.gamer.com.tw/animeVideo.php',
        'User-Agent': 'test-device',
      },
      client: MockClient((request) {
        requests.add(request);
        return handle(request);
      }),
      createDirectory: () async => directory,
      onSummary: summaries.add,
    );
    await cache.start();
  });

  tearDown(() async {
    local.close();
    await cache.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('a DLNA relay rejects other peers even with the full URL', () async {
    final relay = NativeHlsCache(
      headers: const {},
      receiver: (
        local: InternetAddress.loopbackIPv4,
        peer: InternetAddress('192.168.1.7'),
      ),
      maxBytes: 0,
    )..seedPlaylist(master, media);
    addTearDown(relay.close);
    await relay.start();
    final url = relay.playlist(master);
    expect((await local.get(url)).statusCode, 404);
    expect(relay.servedPlaylist, isFalse);
  });

  test(
    'fixed 1080p reuses the prepared playlist without requesting the first variant',
    () async {
      final fixture = HttpFixture(ads: false);
      final api = fixture.api();
      addTearDown(api.dispose);
      await api.prepare('40190');
      api.consent();
      final source = await api.source(preferredQuality: 1080);
      source.seededPlaylists.forEach(cache.seedPlaylist);
      final target = cache.playlist(source.variants[1080]!);
      await local.read(target);
      expect(fixture.count('master.m3u8'), 1);
      expect(fixture.count('360.m3u8'), 0);
      expect(fixture.count('1080.m3u8'), 1);
      expect(requests, isEmpty);
      await cache.close();
      expect(summaries.single, {'playlistSeed': 1});
    },
  );

  test(
    'automatic fallback cannot reselect a failed playlist on loopback',
    () async {
      final fixture = HttpFixture(ads: false);
      fixture.handler = (request) async {
        if (request.url.path.endsWith('/1080.m3u8')) {
          return http.Response('missing', 404);
        }
        return fixture.response(request);
      };
      final api = fixture.api();
      addTearDown(api.dispose);
      await api.prepare('40190');
      api.consent();
      final source = await api.source(preferredQuality: 1080);
      source.seededPlaylists.forEach(cache.seedPlaylist);
      final body = await local.read(cache.playlist(source.master));
      expect(body, isNot(contains('1920x1080')));
      expect(mediaUris(body).single, cache.playlist(source.variants[360]!));
      await local.read(mediaUris(body).single);
      expect(requests, isEmpty);
      expect(fixture.count('1080.m3u8'), 1);
      expect(fixture.count('360.m3u8'), 1);
    },
  );

  test(
    'summary counts successful GETs without keys, HEAD or invalid ranges',
    () async {
      cache.seedPlaylist(master, media);
      final root = cache.playlist(master);
      final part = mediaUris(await local.read(root)).first;
      await local.read(root);
      await local.read(part);
      await cache.pendingWrites;
      await local.head(part);
      await local.get(part, headers: {'Range': 'bytes=999-'});
      await local.get(part, headers: {'Range': 'bytes=2-5'});
      await cache.close();
      await cache.close();
      expect(summaries.single, {
        'playlistSeed': 1,
        'playlistMemory': 1,
        'segmentNetwork': 1,
        'segmentDisk': 1,
      });
      expect(summaries.single.clear, throwsUnsupportedError);
    },
  );

  test(
    'completed segments survive repeated player requests without CDN traffic',
    () async {
      final root = cache.playlist(master);
      final playlist = await local.read(root);
      final parts = mediaUris(playlist);
      expect(parts, hasLength(3));
      expect(playlist, isNot(contains('bahamut.akamaized.net')));
      expect(playlist, isNot(contains('private')));
      expect(cache.bufferedRanges(master), isEmpty);
      expect(
        identical(cache.bufferedRanges(master), cache.bufferedRanges(master)),
        isTrue,
      );
      expect(await local.read(parts[0]), 'segment-data');
      expect(await local.read(parts[2]), 'segment-data');
      await cache.pendingWrites;
      final populated = cache.bufferedRanges(master);
      expect(populated, [(start: 0.0, end: 10.0), (start: 20.0, end: 30.0)]);
      expect(identical(cache.bufferedRanges(master), populated), isTrue);
      final downloaded = cache.downloadedBytes;
      final count = requests.length;
      handle = (_) async => throw const SocketException('network offline');
      expect(await local.read(root), playlist);
      expect(await local.read(parts[0]), 'segment-data');
      expect(await local.read(parts[2]), 'segment-data');
      expect(requests, hasLength(count));
      expect(cache.downloadedBytes, downloaded);
      expect(requests.first.headers['Origin'], 'https://ani.gamer.com.tw');
      expect(requests[1].url.query, 'token=private');
      expect(requests.every((request) => !request.followRedirects), isTrue);
      expect(
        requests.every((request) => !request.headers.containsKey('cookie')),
        isTrue,
      );
    },
  );

  test('concurrent requests share one complete transfer', () async {
    final parts = mediaUris(await local.read(cache.playlist(master)));
    final pending = Completer<http.Response>();
    final started = Completer<void>();
    handle = (_) {
      started.complete();
      return pending.future;
    };
    final first = local.read(parts.first);
    await started.future;
    final second = local.read(parts.first);
    pending.complete(http.Response('shared-segment', 200));
    expect(await Future.wait([first, second]), [
      'shared-segment',
      'shared-segment',
    ]);
    expect(requests, hasLength(2));
  });

  test(
    'seeded master and media playlists skip both upstream transfers',
    () async {
      const entry = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n360.m3u8\n';
      cache.seedPlaylist(master, entry);
      cache.seedPlaylist(master.resolve('360.m3u8'), media);
      final variant = mediaUris(
        await local.read(cache.playlist(master)),
      ).single;
      final parts = mediaUris(await local.read(variant));
      expect(parts, hasLength(3));
      expect(requests, isEmpty);
      expect(cache.downloadedBytes, 0);
      expect(await local.read(parts.first), 'segment-data');
      expect(requests.single.url, master.resolve('first.ts?token=private'));
    },
  );

  test('closing cancels a request stalled before its response', () async {
    await cache.close();
    directory = await Directory.systemTemp.createTemp('baha-cache-test-');
    final client = _StalledCacheClient();
    cache = NativeHlsCache(
      headers: const {},
      client: client,
      createDirectory: () async => directory,
    )..seedPlaylist(master, media);
    await cache.start();
    final part = mediaUris(await local.read(cache.playlist(master))).first;
    final response = local
        .get(part)
        .then<int?>(
          (result) => result.statusCode,
          onError: (Object error) {
            if (error is http.ClientException) return null;
            throw error;
          },
        );
    final request = await client.started.future;
    expect(request, isA<http.AbortableRequest>());
    final aborted = (request as http.AbortableRequest).abortTrigger!;
    await cache.close().timeout(const Duration(seconds: 2));
    await aborted;
    expect(await response, anyOf(isNull, HttpStatus.serviceUnavailable));
    expect(await directory.exists(), isFalse);
    client.response.complete(http.StreamedResponse(const Stream.empty(), 200));
  });

  test(
    'failed transfers are never advertised as cached and can retry',
    () async {
      final parts = mediaUris(await local.read(cache.playlist(master)));
      handle = (_) async => http.Response('unavailable', 503);
      expect((await local.get(parts.first)).statusCode, 502);
      expect(cache.bufferedRanges(master), isEmpty);
      handle = (_) async => http.Response('complete', 200);
      expect(await local.read(parts.first), 'complete');
      await cache.pendingWrites;
      expect(cache.bufferedRanges(master), [(start: 0.0, end: 10.0)]);
    },
  );

  test(
    'a truncated segment is discarded before a later complete retry',
    () async {
      await cache.close();
      directory = await Directory.systemTemp.createTemp('baha-cache-test-');
      var truncated = true;
      cache = NativeHlsCache(
        headers: const {},
        createDirectory: () async => directory,
        client: MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('.m3u8')) {
            return http.StreamedResponse(Stream.value(media.codeUnits), 200);
          }
          return http.StreamedResponse(
            Stream.value(truncated ? [1, 2] : [1, 2, 3, 4]),
            200,
            contentLength: 4,
          );
        }),
      );
      await cache.start();
      final part = mediaUris(await local.read(cache.playlist(master))).first;
      expect((await local.get(part)).statusCode, 502);
      expect(cache.bufferedRanges(master), isEmpty);
      expect(await directory.list().isEmpty, isTrue);
      truncated = false;
      expect((await local.get(part)).bodyBytes, [1, 2, 3, 4]);
      await cache.pendingWrites;
      expect(cache.bufferedRanges(master), [(start: 0.0, end: 10.0)]);
    },
  );

  test('local byte ranges and HEAD reuse the same completed segment', () async {
    final part = mediaUris(await local.read(cache.playlist(master))).first;
    final partial = await local.get(part, headers: {'Range': 'bytes=2-5'});
    expect(partial.statusCode, 206);
    expect(partial.body, 'gmen');
    expect(partial.headers['content-range'], 'bytes 2-5/12');
    await cache.pendingWrites;
    final suffix = await local.get(part, headers: {'Range': 'bytes=-4'});
    expect(suffix.body, 'data');
    final head = await local.head(part);
    expect(head.statusCode, 200);
    expect(head.body, isEmpty);
    expect(head.headers['content-length'], '12');
    for (final range in ['bytes=999-', 'bytes=4-1', 'bytes=-0', 'bytes=a-b']) {
      final response = await local.get(part, headers: {'Range': range});
      expect(response.statusCode, 416);
      expect(response.headers['content-range'], 'bytes */12');
    }
    expect(requests, hasLength(2));
  });

  test(
    'keys and initialization data gate cached ranges and keys stay in memory',
    () async {
      handle = (request) async => http.Response(
        request.url.path.endsWith('.m3u8')
            ? '''#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="key.bin"
#EXT-X-MAP:URI="init.mp4"
#EXTINF:10,
first.ts
#EXT-X-KEY:METHOD=NONE
#EXTINF:10,
second.ts
#EXT-X-ENDLIST
'''
            : request.url.path.endsWith('key.bin')
            ? 'private-key'
            : 'encrypted-media',
        200,
      );
      final playlist = await local.read(cache.playlist(master));
      final parts = mediaUris(playlist);
      await local.read(parts[0]);
      expect(cache.bufferedRanges(master), isEmpty);
      final key = attributeUri(playlist, '#EXT-X-KEY:');
      await local.read(key);
      expect(cache.bufferedRanges(master), isEmpty);
      await local.read(attributeUri(playlist, '#EXT-X-MAP:'));
      await cache.pendingWrites;
      expect(cache.bufferedRanges(master), [(start: 0.0, end: 10.0)]);
      await local.read(parts[1]);
      await cache.pendingWrites;
      expect(cache.bufferedRanges(master), [(start: 0.0, end: 20.0)]);
      final files = await directory
          .list()
          .where((file) => file is File)
          .toList();
      expect(files, hasLength(3));
      for (final file in files.cast<File>()) {
        expect(await file.readAsString(), isNot(contains('private-key')));
      }
      final count = requests.length;
      expect(await local.read(key), 'private-key');
      expect(requests, hasLength(count));
    },
  );

  test(
    'HLS byte ranges become distinct cached objects with correct offsets',
    () async {
      handle = (request) async {
        if (request.url.path.endsWith('.m3u8')) {
          return http.Response('''#EXTM3U
#EXT-X-MAP:URI="combined.mp4",BYTERANGE="4@0"
#EXTINF:10,
#EXT-X-BYTERANGE:4@4
combined.mp4
#EXTINF:10,
#EXT-X-BYTERANGE:4
combined.mp4
#EXT-X-ENDLIST
''', 200);
        }
        final range = request.headers['Range']!;
        final start = int.parse(RegExp(r'\d+').firstMatch(range)![0]!);
        return http.Response(
          'abcdefghijkl'.substring(start, start + 4),
          206,
          headers: {'content-range': 'bytes $start-${start + 3}/12'},
        );
      };
      final playlist = await local.read(cache.playlist(master));
      expect(playlist, isNot(contains('BYTERANGE')));
      final parts = mediaUris(playlist);
      expect(parts[0], isNot(parts[1]));
      expect(await local.read(parts[0]), 'efgh');
      expect(await local.read(parts[1]), 'ijkl');
      expect(cache.bufferedRanges(master), isEmpty);
      expect(await local.read(attributeUri(playlist, '#EXT-X-MAP:')), 'abcd');
      await cache.pendingWrites;
      expect(cache.bufferedRanges(master), [(start: 0.0, end: 20.0)]);
      expect(requests.skip(1).map((request) => request.headers['Range']), [
        'bytes=4-7',
        'bytes=8-11',
        'bytes=0-3',
      ]);
      expect(await local.read(parts[0]), 'efgh');
      expect(requests, hasLength(4));
    },
  );

  test(
    'master playlists select cached ranges from the requested quality',
    () async {
      handle = (request) async => http.Response(
        request.url.path.endsWith('master.m3u8')
            ? '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1000
360/media.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000
1080/media.m3u8
'''
            : request.url.path.endsWith('.m3u8')
            ? media
            : 'segment',
        200,
      );
      final variants = mediaUris(await local.read(cache.playlist(master)));
      final low = mediaUris(await local.read(variants[0]));
      await local.read(low[0]);
      await cache.pendingWrites;
      expect(cache.bufferedRanges(master), [(start: 0.0, end: 10.0)]);
      final high = mediaUris(await local.read(variants[1]));
      expect(cache.bufferedRanges(master), isEmpty);
      await local.read(high[2]);
      await cache.pendingWrites;
      expect(cache.bufferedRanges(master), [(start: 20.0, end: 30.0)]);
      await local.read(variants[0]);
      expect(cache.bufferedRanges(master), [(start: 0.0, end: 10.0)]);
    },
  );

  test('eviction removes real cached ranges while keeping seek gaps', () async {
    await cache.close();
    directory = await Directory.systemTemp.createTemp('baha-cache-test-');
    cache = NativeHlsCache(
      headers: const {},
      maxBytes: 8,
      client: MockClient(
        (request) async => http.Response(
          request.url.path.endsWith('.m3u8') ? media : 'data',
          200,
        ),
      ),
      createDirectory: () async => directory,
    );
    await cache.start();
    final parts = mediaUris(await local.read(cache.playlist(master)));
    await local.read(parts[0]);
    await local.read(parts[1]);
    await cache.pendingWrites;
    await local.read(parts[0]); // Keep the first segment most recently used.
    await local.read(parts[2]);
    await cache.pendingWrites;
    expect(cache.bufferedRanges(master), [
      (start: 0.0, end: 10.0),
      (start: 20.0, end: 30.0),
    ]);
    expect(await directory.list().length, 2);
  });

  test(
    'a purged temporary file is downloaded again instead of served as empty',
    () async {
      final part = mediaUris(await local.read(cache.playlist(master))).first;
      await local.read(part);
      await cache.pendingWrites;
      await for (final file in directory.list()) {
        await file.delete();
      }
      expect(await local.read(part), 'segment-data');
      expect(requests, hasLength(3));
    },
  );

  test(
    'only registered local resources and authorized CDN URLs are accepted',
    () async {
      final root = cache.playlist(master);
      for (final path in [
        '/wrong-token/0.m3u8',
        '${root.path}?url=https://other.invalid/private',
        '${root.pathSegments.first}/999.bin',
        '/${root.pathSegments.first}/999.bin',
      ]) {
        expect((await local.get(root.resolve(path))).statusCode, 404);
      }
      expect((await local.post(root)).statusCode, 405);
      expect(requests, isEmpty);
      for (final uri in [
        'http://bahamut.akamaized.net/master.m3u8',
        'https://other.invalid/master.m3u8',
        'https://user@bahamut.akamaized.net/master.m3u8',
        'https://bahamut.akamaized.net:444/master.m3u8',
      ]) {
        expect(() => cache.playlist(Uri.parse(uri)), throwsFormatException);
      }
      handle = (_) async => http.Response('''#EXTM3U
#EXTINF:10,
https://other.invalid/private.ts
#EXT-X-ENDLIST
''', 200);
      expect((await local.get(root)).statusCode, 502);
      expect(requests, hasLength(1));
    },
  );

  test(
    'redirects and malformed or incomplete playlists fail without caching',
    () async {
      final root = cache.playlist(master);
      for (final body in [
        'not a playlist',
        '#EXTM3U\n#EXTINF:NaN,\nfirst.ts\n#EXT-X-ENDLIST',
        '#EXTM3U\n#EXTINF:10,\nfirst.ts',
        '#EXTM3U\n#EXTINF:10,\n#EXT-X-BYTERANGE:4\nfirst.ts\n#EXT-X-ENDLIST',
      ]) {
        handle = (_) async => http.Response(body, 200);
        expect((await local.get(root)).statusCode, 502);
        expect(cache.bufferedRanges(master), isEmpty);
      }
      handle = (_) async => http.Response(
        '',
        302,
        headers: {'location': 'https://other.invalid/private'},
      );
      expect((await local.get(root)).statusCode, 502);
      expect(requests.every((request) => request.url == master), isTrue);
    },
  );

  test('different episodes cannot share another session cache URL', () async {
    final oldRoot = cache.playlist(master);
    final oldPart = mediaUris(await local.read(oldRoot)).first;
    await local.read(oldPart);
    await cache.close();
    directory = await Directory.systemTemp.createTemp('baha-cache-test-');
    cache = NativeHlsCache(
      headers: const {},
      createDirectory: () async => directory,
      client: MockClient((_) async => http.Response('another-episode', 200)),
    );
    await cache.start();
    final next = cache.playlist(master.resolve('another.m3u8'));
    expect((await local.get(next.replace(path: oldPart.path))).statusCode, 404);
    expect(cache.bufferedRanges(master), isEmpty);
  });

  test(
    'closing removes media files, closes the port and invalidates old URLs',
    () async {
      final root = cache.playlist(master);
      final part = mediaUris(await local.read(root)).first;
      await local.read(part);
      expect(await directory.exists(), isTrue);
      await cache.close();
      expect(await directory.exists(), isFalse);
      expect(cache.bufferedRanges(master), isEmpty);
      await expectLater(local.get(part), throwsA(isA<http.ClientException>()));
      await cache.close();
    },
  );

  test(
    'transient CDN failures rotate clients and retry before failing a segment',
    () async {
      await cache.close();
      directory = await Directory.systemTemp.createTemp('baha-cache-test-');
      var created = 0;
      var closed = 0;
      var segmentAttempts = 0;
      final persistent = <bool>[];
      cache = NativeHlsCache(
        headers: const {},
        retryDelay: Duration.zero,
        createDirectory: () async => directory,
        clientFactory: () {
          created++;
          return _TrackedCacheClient(
            onClose: () => closed++,
            handler: (request) async {
              if (request.url.path.endsWith('.m3u8')) {
                return http.Response(media, 200);
              }
              persistent.add(request.persistentConnection);
              segmentAttempts++;
              if (segmentAttempts == 1) {
                throw const SocketException('reset by peer');
              }
              if (segmentAttempts == 2) {
                return http.Response('unavailable', 503);
              }
              return http.Response('recovered-segment', 200);
            },
          );
        },
      );
      await cache.start();
      final parts = mediaUris(await local.read(cache.playlist(master)));
      expect(await local.read(parts.first), 'recovered-segment');
      expect(segmentAttempts, 3);
      expect(persistent, [true, false, false]);
      expect(created, 3);
      expect(closed, 2);
      await cache.pendingWrites;
      expect(cache.bufferedRanges(master), [(start: 0.0, end: 10.0)]);
    },
  );
}

class _StalledCacheClient extends http.BaseClient {
  final started = Completer<http.BaseRequest>();
  final response = Completer<http.StreamedResponse>();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    started.complete(request);
    return response.future;
  }
}

class _TrackedCacheClient extends http.BaseClient {
  _TrackedCacheClient({required this.handler, required this.onClose});
  final Future<http.Response> Function(http.Request) handler;
  final void Function() onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final copy = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..followRedirects = request.followRedirects
      ..persistentConnection = request.persistentConnection;
    final response = await handler(copy);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
      contentLength: response.bodyBytes.length,
    );
  }

  @override
  void close() => onClose();
}
