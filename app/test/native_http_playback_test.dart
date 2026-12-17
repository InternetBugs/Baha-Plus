import 'dart:async';
import 'dart:io';
import 'package:baha_plus/core/models.dart';
import 'package:baha_plus/core/community.dart';
import 'package:baha_plus/core/playback_state.dart';
import 'package:baha_plus/core/search_folding.dart';
import 'package:baha_plus/data/app_diagnostics.dart';
import 'package:baha_plus/data/app_store.dart';
import 'package:baha_plus/data/app_updates.dart';
import 'package:baha_plus/data/native_http_api.dart';
import 'package:baha_plus/data/native_http_playback.dart';
import 'package:baha_plus/data/playback_metrics.dart';
import 'package:baha_plus/main.dart';
import 'package:baha_plus/ui/native_http_player.dart';
import 'package:baha_plus/ui/native_video_surface.dart';
import 'package:baha_plus/ui/danmaku_panel.dart';
import 'package:baha_plus/ui/official_browser.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'core_test.dart' show MemoryStorage, FakeSearch, FakePortal;
import 'fake_metadata.dart';
import 'fake_account.dart';
import 'native_http_api_test.dart' show HttpFixture;
import 'native_danmaku_sender_test.dart' show DanmakuSendFixture, communityCode;
import 'native_playback_test.dart' show FakeVideo;

class _TimingLog extends AppDiagnostics {
  final entries = <Map<String, Object?>>[];

  @override
  bool get enabled => true;

  @override
  void record(String event, [Map<String, Object?> data = const {}]) {
    if (event == 'player.timing') entries.add(data);
  }
}

Future<AppStore> nativeSendingStore(DanmakuSendFixture sender) async {
  final fixture = HttpFixture(ads: false);
  final store = AppStore(
    storage: MemoryStorage(),
    dictionaries: const {},
    folding: SearchFolding({}),
    scripts: const {},
    animeSearch: FakeSearch(),
    metadataApi: FakeMetadata(),
    updates: AppUpdates(
      versionLoader: () async => '1.0.0',
      client: MockClient((_) async => http.Response('', 404)),
    ),
    nativeHttpApiFactory: fixture.api,
    danmakuSender: sender.sender,
  );
  store.accountProfile = const AccountProfile(
    id: 'reader',
    displayName: 'Reader',
  );
  await store.play(
    const Anime(id: '1', title: 'Sample', cover: '', latestVideoId: '40190'),
  );
  await Future<void>.delayed(const Duration(milliseconds: 20));
  expect(store.nativeHttpPlayback!.needsConsent, isTrue);
  await store.nativeHttpPlayback!.consent();
  expect(store.playback.value.canControl, isTrue);
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeVideo video;
  setUp(() {
    NativeHttpApi.clearAdCache();
    video = FakeVideo();
    VideoPlayerPlatform.instance = video;
  });

  test(
    'authorization overlaps previous release while decoder install waits',
    () async {
      final fixture = HttpFixture(ads: false);
      final log = _TimingLog();
      addTearDown(log.dispose);
      final release = Completer<void>();
      final playlistRequested = Completer<void>();
      fixture.handler = (request) async {
        if (request.url.path.endsWith('/360.m3u8')) {
          playlistRequested.complete();
        }
        return fixture.response(request);
      };
      final session = NativeHttpPlayback(
        document: 'next-episode',
        videoId: '40190',
        preferredQuality: 360,
        diagnostics: log,
        metrics: PlaybackMetrics.start(log, PlaybackEntry.switchEpisode),
        api: fixture.api(),
        onState: (_) {},
        skipAgeConfirmation: true,
      );
      addTearDown(session.close);
      final preparing = session.prepare(waitBeforeInstall: release.future);
      await playlistRequested.future;
      expect(video.sources, isEmpty);
      expect(fixture.count('checklock.php'), 0);
      release.complete();
      await preparing;
      await Future<void>.delayed(Duration.zero);
      final paths = fixture.requests
          .map((request) => request.url.path)
          .toList();
      expect(
        paths.indexOf('/anime/v1/danmu.php'),
        greaterThan(paths.lastIndexOf('/ajax/checklock.php')),
      );
      expect(session.state.canControl, isTrue);
      expect(log.entries.map((entry) => entry['stage']), [
        'request',
        'prepared',
        'consent',
        'content',
        'sourceReady',
        'previousReleased',
        'initializing',
        'initialized',
        'activated',
      ]);
      expect(log.entries[5]['waitMs'], isNonNegative);
      expect(log.entries.last['contentMs'], isNonNegative);
      expect(log.entries.last['entry'], 'switchEpisode');
      expect(log.entries.toString(), isNot(contains('next-episode')));
    },
  );

  testWidgets('only a rendered frame on the current surface counts', (
    tester,
  ) async {
    const channel = MethodChannel('app.bahaplus.mobile/playback_download');
    final messenger = tester.binding.defaultBinaryMessenger;
    var probes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'frameReady') return null;
      return ++probes > 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final log = _TimingLog();
    addTearDown(log.dispose);
    final fixture = HttpFixture(ads: false);
    final session = NativeHttpPlayback(
      document: 'private-document',
      videoId: '40190',
      preferredQuality: 0,
      diagnostics: log,
      metrics: PlaybackMetrics.start(log, PlaybackEntry.open),
      api: fixture.api(),
      skipAgeConfirmation: true,
      onState: (_) {},
    );
    late Future<void> preparing;
    late Completer<void> approve;
    await tester.runAsync(() async {
      final checking = Completer<void>();
      approve = Completer<void>();
      fixture.handler = (request) async {
        if (request.url.path.endsWith('/checklock.php') &&
            !checking.isCompleted) {
          checking.complete();
          await approve.future;
        }
        return fixture.response(request);
      };
      preparing = session.prepare();
      await checking.future;
    });
    final player = session.player!;
    Widget surface() => Directionality(
      textDirection: TextDirection.ltr,
      child: NativeVideoSurface(
        playback: player,
        danmaku: const [],
        settings: const DanmakuSettings(),
      ),
    );
    final frames = log.entries.where((entry) => entry['stage'] == 'firstFrame');
    await tester.pumpWidget(surface());
    await tester.pump(const Duration(seconds: 6));
    expect(probes, 0);
    await tester.runAsync(() async {
      approve.complete();
      await preparing;
    });
    await tester.pump();
    expect(probes, 1);
    expect(frames, isEmpty);
    await tester.pump(const Duration(milliseconds: 50));
    expect(frames, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(surface());
    expect(probes, 2);
    expect(log.entries.toString(), isNot(contains('m3u8')));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(session.close);
  });

  test('a late frame from a closed session is ignored', () async {
    const channel = MethodChannel('app.bahaplus.mobile/playback_download');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final frame = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (_) => frame.future);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final log = _TimingLog();
    addTearDown(log.dispose);
    final metrics = PlaybackMetrics.start(log, PlaybackEntry.retry)!;
    metrics.activated(ad: false, paused: false);
    final pending = metrics.observeFrame('private', () => true);
    metrics.close();
    frame.complete(true);
    await pending;
    expect(log.entries.last['stage'], 'activated');
  });

  test('a frame waits for content activation even after an ad', () async {
    const channel = MethodChannel('app.bahaplus.mobile/playback_download');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var probes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async => ++probes > 0);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final log = _TimingLog();
    addTearDown(log.dispose);
    final metrics = PlaybackMetrics.start(log, PlaybackEntry.open)!;
    metrics.activated(ad: true, paused: false);
    final pending = metrics.observeFrame('private', () => true);
    await Future<void>.delayed(Duration.zero);
    expect(probes, 0);
    metrics.activated(ad: false, paused: false);
    await pending;
    expect(probes, 1);
    expect(log.entries.last['stage'], 'firstFrame');
    expect(log.entries.last['elapsedMs'], greaterThanOrEqualTo(0));
  });

  test('a missing native probe never substitutes a first frame', () async {
    final log = _TimingLog();
    addTearDown(log.dispose);
    final metrics = PlaybackMetrics.start(log, PlaybackEntry.open)!;
    metrics.activated(ad: false, paused: false);
    await metrics.observeFrame('private', () => true);
    expect(log.entries.last['stage'], 'frameUnavailable');
    expect(log.entries.toString(), isNot(contains('private')));
  });

  test('playback timing is opt-in', () {
    final log = AppDiagnostics();
    addTearDown(log.dispose);
    final metrics = PlaybackMetrics.start(log, PlaybackEntry.open);
    expect(metrics != null, const bool.fromEnvironment('BAHA_DIAGNOSTICS'));
  });

  test('transport diagnostics redact every failed attempt', () async {
    final log = _TimingLog();
    addTearDown(log.dispose);
    var attempts = 0;
    final api = NativeHttpApi(
      client: MockClient.streaming((request, _) async {
        attempts++;
        if (attempts == 1) {
          throw http.ClientException(
            'Proxy failed to establish tunnel (502 private)',
            request.url,
          );
        }
        if (attempts == 2) {
          throw const HandshakeException(
            'Connection terminated during handshake',
          );
        }
        return http.StreamedResponse(
          Stream.error(
            const SocketException('private', osError: OSError('secret', 104)),
          ),
          200,
        );
      }),
      retryDelay: Duration.zero,
      metrics: PlaybackMetrics.start(log, PlaybackEntry.open),
    );
    addTearDown(api.dispose);
    await expectLater(
      api.prepare('40190'),
      throwsA(
        isA<NativeHttpException>().having(
          (error) => error.stage,
          'stage',
          'page-transport',
        ),
      ),
    );
    final failures = log.entries.where(
      (entry) => entry['stage'] == 'httpFailure',
    );
    expect(failures.map((entry) => entry['attempt']), [1, 2, 3]);
    expect(failures.map((entry) => entry['phase']), ['send', 'send', 'body']);
    expect(failures.map((entry) => entry['kind']), [
      'proxyTunnel',
      'handshakeClosed',
      'socket',
    ]);
    expect(failures.last['osCode'], 104);
    expect(
      failures.map((entry) => entry['durationMs']),
      everyElement(isNonNegative),
    );
    expect(
      log.entries.where((entry) => entry['stage'] == 'httpRetry'),
      hasLength(2),
    );
    expect(
      log.entries.toString(),
      isNot(matches(r'private|secret|40190|https:')),
    );
  });

  test('startup timing counts retries without private data', () async {
    final log = _TimingLog();
    addTearDown(log.dispose);
    final fixture = HttpFixture(ads: false);
    fixture.handler = (request) async {
      if (request.url.path.endsWith('/getdeviceid.php') &&
          fixture.count('getdeviceid.php') == 1) {
        return http.Response('private-response', 503);
      }
      return fixture.response(request);
    };
    final api = NativeHttpApi(
      client: fixture.client,
      retryDelay: Duration.zero,
      metrics: PlaybackMetrics.start(log, PlaybackEntry.open),
    );
    addTearDown(api.dispose);
    await api.prepare('40190');
    api.consent();
    await api.source();
    await api.started();
    await api.progress(30, 1200);
    final calls = log.entries.where((entry) => entry['stage'] == 'http');
    expect(
      calls.map((entry) => entry['step']),
      unorderedEquals([
        'page',
        'device',
        'metadata',
        'policy',
        'source',
        'playlist',
        'media-playlist',
        'device-lock',
        'video-start',
      ]),
    );
    for (final call in calls) {
      expect(call['attempts'], call['step'] == 'device' ? 2 : 1);
      expect(call['durationMs'], isNonNegative);
      expect(call['durationMs'], lessThanOrEqualTo(call['elapsedMs'] as int));
    }
    expect(log.entries[1]['stage'], 'sessionReady');
    final retry = log.entries.singleWhere(
      (entry) => entry['stage'] == 'httpRetry',
    );
    expect(retry['step'], 'device');
    expect(retry['reason'], 'http503');
    expect(retry['attempt'], 1);
    expect(retry['delayMs'], 0);
    expect(
      log.entries.toString(),
      isNot(
        matches(
          r'40190|https:|m3u8|guest-sign|device-before-source|private-response',
        ),
      ),
    );
  });

  for (final (platform, quality, status, expected, selection) in [
    (TargetPlatform.iOS, 1080, 200, 1080, 'preferred'),
    (TargetPlatform.iOS, 360, 200, 360, 'preferred'),
    (TargetPlatform.iOS, 1080, 404, 0, 'fallback'),
    (TargetPlatform.iOS, 1080, 403, -1, null),
    (TargetPlatform.iOS, 720, 200, 0, 'unavailable'),
    (TargetPlatform.iOS, 0, 200, 0, 'automatic'),
    (TargetPlatform.android, 1080, 200, 1080, 'deferred'),
    (TargetPlatform.android, 720, 200, 0, 'deferred'),
  ]) {
    test('$platform selects $quality with media status $status', () async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final fixture = HttpFixture(ads: false);
      fixture.handler = (request) async {
        if (request.url.path.endsWith('/1080.m3u8')) {
          return http.Response(
            '#EXTM3U\n#EXTINF:1199,\npart.ts\n#EXT-X-ENDLIST\n',
            status,
          );
        }
        return fixture.response(request);
      };
      final log = _TimingLog();
      addTearDown(log.dispose);
      final session = NativeHttpPlayback(
        document: 'quality',
        videoId: '40190',
        preferredQuality: quality,
        checkpoint: {'position': 1199.5},
        skipAgeConfirmation: true,
        diagnostics: log,
        metrics: PlaybackMetrics.start(log, PlaybackEntry.open),
        api: fixture.api(),
        onState: (_) {},
      );
      addTearDown(session.close);
      await session.prepare();
      final targeted = platform == TargetPlatform.iOS && quality == 1080;
      expect(fixture.count('1080.m3u8'), targeted ? 1 : 0);
      expect(fixture.count('360.m3u8'), targeted && status != 404 ? 0 : 1);
      final ready = log.entries.where(
        (entry) => entry['stage'] == 'sourceReady',
      );
      if (status == 403) {
        expect(ready, isEmpty);
        expect(session.failureCode, 403);
        expect(video.sources, isEmpty);
        return;
      }
      expect(ready.single['selection'], selection);
      expect(ready.single['fallback'], selection == 'fallback');
      expect(session.failureStage, isNull);
      expect(session.state.quality, expected);
      final source = session.player!.source;
      if (status == 404) {
        expect(source.variants, isNot(contains(1080)));
        expect(session.preferredQuality, 1080);
      }
      final selected = targeted && status == 200;
      expect(source.duration, selected ? 1199 : 1200);
      expect(source.position, selected ? 1199 : 1199.5);
      expect(
        source.seededPlaylists,
        contains(source.variants[selected ? 1080 : 360]),
      );
    });
  }

  for (final closing in [false, true]) {
    test(
      'pending progress flushes ${closing ? 'close' : 'EOF'} position',
      () async {
        final fixture = HttpFixture(ads: false);
        final first = Completer<void>();
        final firstStarted = Completer<void>();
        final second = Completer<void>();
        final reported = <String?>[];
        fixture.handler = (request) async {
          if (request.url.path.endsWith('/elapse.php')) {
            reported.add(request.url.queryParameters['time']);
            if (reported.length == 1) {
              firstStarted.complete();
              await first.future;
            } else if (reported.length == 2) {
              second.complete();
            }
          }
          return fixture.response(request);
        };
        final session = NativeHttpPlayback(
          document: 'progress-flush',
          videoId: '40190',
          preferredQuality: 0,
          diagnostics: AppDiagnostics.instance,
          api: fixture.api(),
          onState: (_) {},
          skipAgeConfirmation: true,
        );
        addTearDown(session.close);
        await session.prepare();
        await firstStarted.future;
        Future<void>? closed;
        if (closing) {
          expect(await session.command('seek', 250), isTrue);
          closed = session.close();
        } else {
          final controller = session.player!.video!;
          controller.value = controller.value.copyWith(isCompleted: true);
        }
        await Future<void>.delayed(Duration.zero);
        expect(reported, ['10']);
        first.complete();
        await second.future;
        expect(reported, ['10', closing ? '250' : '-1']);
        await closed;
      },
    );
  }

  test('seek progress is debounced to the latest position', () async {
    final fixture = HttpFixture(ads: false);
    final initial = Completer<void>();
    final seek = Completer<String?>();
    fixture.handler = (request) async {
      if (request.url.path.endsWith('/elapse.php')) {
        if (!initial.isCompleted) {
          initial.complete();
        } else if (!seek.isCompleted) {
          seek.complete(request.url.queryParameters['time']);
        }
      }
      return fixture.response(request);
    };
    final session = NativeHttpPlayback(
      document: 'seek-debounce',
      videoId: '40190',
      preferredQuality: 0,
      diagnostics: AppDiagnostics.instance,
      api: fixture.api(),
      onState: (_) {},
      skipAgeConfirmation: true,
    );
    addTearDown(session.close);
    await session.prepare();
    await initial.future;
    for (final position in [20.0, 30.0, 40.0]) {
      expect(await session.command('seek', position), isTrue);
    }
    expect(seek.isCompleted, isFalse);
    expect(await seek.future.timeout(const Duration(seconds: 3)), '40');
    expect(fixture.progressCount, 2);
  });

  test(
    'ordinary app creation uses HTTP and refreshes history after releasing media',
    () async {
      final fixture = HttpFixture(ads: false);
      final account = FakeAccountApi()
        ..accountLoader = () async {
          expect(video.released, isNotEmpty);
          expect(fixture.count('elapse.php'), greaterThanOrEqualTo(1));
          return null;
        };
      final store = await AppStore.create(
        storage: MemoryStorage(),
        metadataApi: FakeMetadata(),
        animeSearch: FakeSearch(),
        accountApi: account,
        nativeHttpApiFactory: fixture.api,
      );
      addTearDown(store.dispose);
      final portal = FakePortal();
      await store.attach(portal);
      await store.play(
        const Anime(
          id: '1',
          title: 'Sample',
          cover: '',
          latestVideoId: '40190',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(store.nativeHttpPlayback!.needsConsent, isTrue);
      await store.nativeHttpPlayback!.consent();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await store.closeBrowser();
      expect(account.accountReads, 1);
      expect(store.nativeHttpPlayback, isNull);
      expect(store.needsOfficialPortal, isFalse);
      expect(portal.visited, isEmpty);
      expect(portal.scripts, isEmpty);
    },
  );

  test(
    'missing video IDs fail without opening playback in a browser',
    () async {
      final fixture = HttpFixture(ads: false);
      final store = await AppStore.create(
        storage: MemoryStorage(),
        metadataApi: FakeMetadata(),
        animeSearch: FakeSearch(),
        accountApi: FakeAccountApi(),
        nativeHttpApiFactory: fixture.api,
      );
      addTearDown(store.dispose);
      final portal = FakePortal();
      await store.attach(portal);
      await store.play(const Anime(id: '1', title: 'Sample', cover: ''));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(store.nativeHttpPlayback!.failureStage, 'video-id');
      await store.reloadBrowser();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(store.nativeHttpPlayback!.failureStage, 'video-id');
      expect(portal.visited, isEmpty);
      expect(portal.scripts, isEmpty);
      expect(fixture.requests, isEmpty);
      expect(store.needsOfficialPortal, isFalse);
    },
  );

  test(
    'a platform without a native backend does not fall back to WebView',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final fixture = HttpFixture(ads: false);
      final store = await AppStore.create(
        storage: MemoryStorage(),
        metadataApi: FakeMetadata(),
        animeSearch: FakeSearch(),
        accountApi: FakeAccountApi(),
        nativeHttpApiFactory: fixture.api,
      );
      addTearDown(store.dispose);
      final portal = FakePortal();
      await store.attach(portal);
      await store.play(
        const Anime(
          id: '1',
          title: 'Sample',
          cover: '',
          latestVideoId: '40190',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        store.nativeHttpPlayback!.failureStage,
        'native-backend-unavailable',
      );
      expect(portal.visited, isEmpty);
      expect(portal.scripts, isEmpty);
      expect(fixture.requests, isEmpty);
      expect(store.needsOfficialPortal, isFalse);
    },
  );

  test(
    'real ad advancement gates source and ad controls cannot seek',
    () async {
      final fixture = HttpFixture();
      var now = Duration.zero;
      final session = NativeHttpPlayback(
        document: 'ad',
        videoId: '40190',
        preferredQuality: 360,
        diagnostics: AppDiagnostics.instance,
        api: fixture.api(),
        now: () => now,
        onState: (_) {},
      );
      addTearDown(session.close);
      await session.prepare();
      expect(session.needsConsent, isTrue);
      expect(fixture.count('video_src.php'), 0);
      await session.consent();
      expect(session.state.phase, PlaybackPhase.advertisement);
      expect(session.state.hasDanmaku, isFalse);
      expect(session.danmaku, isEmpty);
      expect(fixture.count('danmu.php'), 0);
      expect(await session.command('seek', 100), isFalse);
      expect(await session.command('rate', 2), isFalse);
      expect(await session.command('quality', 360), isFalse);
      void advance(int seconds) {
        now = Duration(seconds: seconds);
        final player = session.player!.video!;
        player.value = player.value.copyWith(
          position: Duration(seconds: seconds),
          isPlaying: true,
        );
      }

      for (var second = 1; second < 30; second++) {
        advance(second);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.canSkipAd, isFalse);
      await session.skipAd();
      expect(fixture.count('video_src.php'), 0);
      advance(30);
      expect(session.canSkipAd, isTrue);
      await session.skipAd();
      expect(session.state.phase, PlaybackPhase.content);
      expect(session.state.hasDanmaku, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.danmaku.single.text, 'Test & native');
      expect(fixture.count('danmu.php'), 1);
      expect(fixture.count('video_src.php'), 1);
      expect(video.sources.last.uri, endsWith('/content/360.m3u8'));
      await session.close();
      expect(video.released.length, 2);
    },
  );

  for (final startInForeground in [true, false]) {
    test(
      'automatic consent preserves ads with foreground=$startInForeground',
      () async {
        final fixture = HttpFixture();
        final phases = <PlaybackPhase>[];
        final session = NativeHttpPlayback(
          document: 'automatic-consent',
          videoId: '40190',
          preferredQuality: 0,
          skipAgeConfirmation: true,
          diagnostics: AppDiagnostics.instance,
          api: fixture.api(),
          onState: (state) => phases.add(state.phase),
        );
        addTearDown(session.close);
        await session.prepare(applicationActive: startInForeground);
        expect(session.needsConsent, isFalse);
        if (!startInForeground) {
          expect(session.player, isNull);
          expect(fixture.count('videoCastcishu.php'), 0);
          await session.setApplicationActive(true);
        }
        expect(session.state.phase, PlaybackPhase.advertisement);
        expect(phases, isNot(contains(PlaybackPhase.age)));
        expect(fixture.count('video_src.php'), 0);
      },
    );
  }

  test('automatic consent preserves official parental verification', () async {
    final fixture = HttpFixture()..parent = true;
    final session = NativeHttpPlayback(
      document: 'parent-verification',
      videoId: '40190',
      preferredQuality: 0,
      skipAgeConfirmation: true,
      diagnostics: AppDiagnostics.instance,
      api: fixture.api(),
      onState: (_) {},
    );
    addTearDown(session.close);
    await session.prepare();
    expect(session.failureStage, 'parent-verification-required');
    expect(session.needsConsent, isFalse);
    expect(fixture.count('video_src.php'), 0);
  });

  test(
    'periodic progress is acknowledged after 60 real media seconds',
    () async {
      final fixture = HttpFixture(ads: false);
      var now = Duration.zero;
      final session = NativeHttpPlayback(
        document: 'periodic',
        videoId: '40190',
        preferredQuality: 0,
        diagnostics: AppDiagnostics.instance,
        api: fixture.api(),
        now: () => now,
        onState: (_) {},
      );
      addTearDown(session.close);
      await session.prepare();
      await session.consent();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.acceptedPeriodicProgress, 0);
      final controller = session.player!.video!;
      for (var second = 1; second <= 61; second++) {
        now = Duration(seconds: second);
        final position = Duration(seconds: 10 + second);
        video.positions[controller.playerId] = position;
        controller.value = controller.value.copyWith(
          position: position,
          isPlaying: true,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.watch.total, 61);
      expect(session.acceptedPeriodicProgress, 1);
      expect(fixture.progressCount, 2);
      await session.close();
    },
  );

  test(
    'native EOF flushes a complete ad (including 29.999s rounding) and rejects genuinely short ads',
    () async {
      for (final duration in [15.0, 29.0, 29.999, 30.03]) {
        final fixture = HttpFixture();
        final session = NativeHttpPlayback(
          document: 'eof-$duration',
          videoId: '40190',
          preferredQuality: 0,
          diagnostics: AppDiagnostics.instance,
          api: fixture.api(),
          onState: (_) {},
        );
        await session.prepare();
        await session.consent();
        final controller = session.player!.video!;
        controller.value = controller.value.copyWith(
          position: const Duration(milliseconds: 100),
          isPlaying: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        controller.value = controller.value.copyWith(
          duration: Duration(milliseconds: (duration * 1000).round()),
          position: Duration(milliseconds: (duration * 1000).round() - 43),
          isPlaying: false,
          isCompleted: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));
        if (duration < 29.5) {
          expect(session.failureStage, 'short-ad-needs-fallback');
          expect(fixture.count('video_src.php'), 0);
        } else {
          expect(session.state.phase, PlaybackPhase.content);
          expect(session.adWatch.total, greaterThanOrEqualTo(30));
          expect(fixture.count('video_src.php'), 1);
        }
        await session.close();
      }
    },
  );

  test(
    'late decoder error from a retiring ad does not abort transition to content',
    () async {
      final fixture = HttpFixture();
      final sourceGate = Completer<http.Response>();
      fixture.handler = (request) async =>
          request.url.path == '/anime/v1/video_src.php'
          ? sourceGate.future
          : fixture.response(request);
      final session = NativeHttpPlayback(
        document: 'ad-retire-error',
        videoId: '40190',
        preferredQuality: 0,
        diagnostics: AppDiagnostics.instance,
        api: fixture.api(),
        onState: (_) {},
      );
      addTearDown(session.close);
      await session.prepare();
      await session.consent();
      final adController = session.player!.video!;
      adController.value = adController.value.copyWith(
        position: const Duration(seconds: 30),
        duration: const Duration(seconds: 30),
        isPlaying: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.canSkipAd, isTrue);
      final skipping = session.skipAd();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Simulate mpv/video_player emitting an EOF seek error on the paused ad.
      video.streams[adController.playerId]!.addError(
        PlatformException(code: 'media', message: 'EOF seek error'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.failureStage, isNull);
      sourceGate.complete(
        fixture.response(
          http.Request(
            'GET',
            Uri.https('api.gamer.com.tw', '/anime/v1/video_src.php'),
          ),
        ),
      );
      await skipping;
      expect(session.failureStage, isNull);
      expect(session.state.phase, PlaybackPhase.content);
    },
  );

  test(
    'transient background reporting failures and buffering flaps do not stop active playback',
    () async {
      final fixture = HttpFixture(ads: false);
      final session = NativeHttpPlayback(
        document: 'non-fatal-report',
        videoId: '40190',
        preferredQuality: 0,
        diagnostics: AppDiagnostics.instance,
        api: NativeHttpApi(client: fixture.client, retryDelay: Duration.zero),
        onState: (_) {},
      );
      addTearDown(session.close);
      await session.prepare();
      await session.consent();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.state.phase, PlaybackPhase.content);
      final unlockBeforeBuffer = fixture.count('unlock.php');
      final controller = session.player!.video!;
      controller.value = controller.value.copyWith(
        isPlaying: true,
        isBuffering: true,
      );
      controller.value = controller.value.copyWith(
        isPlaying: true,
        isBuffering: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fixture.count('unlock.php'), unlockBeforeBuffer);

      // Transient transport error during seek progress report keeps playback alive.
      final transportFailed = Completer<void>();
      var failedAttempts = 0;
      fixture.handler = (request) async {
        if (request.url.path == '/ajax/unlock.php' ||
            request.url.path == '/ajax/elapse.php') {
          if (++failedAttempts == 3) transportFailed.complete();
          throw const SocketException('transient hiccup');
        }
        return fixture.response(request);
      };
      expect(await session.command('seek', 30), isTrue);
      await transportFailed.future.timeout(const Duration(seconds: 3));
      expect(session.failureStage, isNull);
      expect(session.state.phase, PlaybackPhase.content);

      // Hard server denial still stops playback.
      fixture.handler = (request) async =>
          request.url.path == '/ajax/elapse.php'
          ? http.Response('{"state":2}', 200)
          : fixture.response(request);
      final denied = Completer<void>();
      session.addListener(() {
        if (session.failureStage != null && !denied.isCompleted) {
          denied.complete();
        }
      });
      expect(await session.command('seek', 40), isTrue);
      await denied.future.timeout(const Duration(seconds: 3));
      expect(session.failureStage, 'progress-denied');
      expect(session.state.phase, PlaybackPhase.error);
    },
  );

  test('background during creation never starts decoder on return', () async {
    final fixture = HttpFixture(ads: false);
    final session = NativeHttpPlayback(
      document: 'lifecycle',
      videoId: '40190',
      preferredQuality: 0,
      diagnostics: AppDiagnostics.instance,
      api: fixture.api(),
      onState: (_) {},
    );
    addTearDown(session.close);
    await session.prepare();
    video.holdCreation = Completer<void>();
    final opening = session.consent();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(video.sources, isEmpty);
    final pausing = session.setApplicationActive(false);
    video.holdCreation!.complete();
    await opening.timeout(const Duration(seconds: 3));
    await pausing.timeout(const Duration(seconds: 3));
    expect(session.state.paused, isTrue);
    expect(video.playCalls, isEmpty);
    await session.setApplicationActive(true);
    expect(video.playCalls, isEmpty);
    expect(await session.command('play', null), isTrue);
    expect(video.playCalls.length, 1);
    await session.close();
  });

  test('episode retirement rejects late source and decoder creation', () async {
    final fixture = HttpFixture(ads: false);
    final session = NativeHttpPlayback(
      document: 'retired',
      videoId: '40190',
      preferredQuality: 0,
      diagnostics: AppDiagnostics.instance,
      api: fixture.api(),
      onState: (_) {},
    );
    addTearDown(session.close);
    await session.prepare();
    video.holdCreation = Completer<void>();
    final opening = session.consent();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    session.dispose();
    video.holdCreation!.complete();
    await opening;
    await session.released;
    expect(video.playCalls, isEmpty);
    expect(video.released.length, 1);
  });

  test(
    'danmaku errors are independent of playback and can be retried',
    () async {
      final fixture = HttpFixture(ads: false);
      fixture.handler = (request) async =>
          request.url.path.endsWith('/danmu.php')
          ? http.Response('{"error":{"code":503}}', 200)
          : fixture.response(request);
      final session = NativeHttpPlayback(
        document: 'danmaku-error',
        videoId: '40190',
        preferredQuality: 0,
        diagnostics: AppDiagnostics.instance,
        api: fixture.api(),
        onState: (_) {},
      );
      addTearDown(session.close);
      await session.prepare();
      await session.consent();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final player = session.player;
      expect(session.danmakuFailureStage, 'danmaku');
      expect(session.failureStage, isNull);
      expect(session.state.canControl, isTrue);
      fixture.handler = null;
      await session.loadDanmaku();
      expect(session.danmakuFailureStage, isNull);
      expect(session.danmaku.single.id, '1');
      expect(session.player, same(player));
      expect(fixture.count('video_src.php'), 1);
    },
  );

  test('late danmaku is ignored after episode retirement', () async {
    final fixture = HttpFixture(ads: false);
    final response = Completer<http.Response>();
    fixture.handler = (request) async => request.url.path.endsWith('/danmu.php')
        ? response.future
        : fixture.response(request);
    var notifications = 0;
    final session = NativeHttpPlayback(
      document: 'danmaku-retired',
      videoId: '40190',
      preferredQuality: 0,
      diagnostics: AppDiagnostics.instance,
      api: fixture.api(),
      onState: (_) {},
    )..addListener(() => notifications++);
    await session.prepare();
    await session.consent();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final loading = session.loadDanmaku();
    expect(fixture.count('danmu.php'), 1);
    expect(session.danmakuLoading, isTrue);
    session.dispose();
    final retiredNotifications = notifications;
    response.complete(
      http.Response(
        '{"data":{"danmu":[{"sn":99,"time":0,"text":"old"}]}}',
        200,
      ),
    );
    await loading;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await session.released;
    expect(session.danmaku, isEmpty);
    expect(notifications, retiredNotifications);
  });

  for (final change in ['background', 'account', 'ad', 'episode']) {
    test(
      'native sending rechecks $change after CSRF without using a portal',
      () async {
        final sender = DanmakuSendFixture();
        final store = await nativeSendingStore(sender);
        addTearDown(store.dispose);
        final token = Completer<http.Response>(), waiting = Completer<void>();
        sender.handler = (request) async {
          if (request.url.path.endsWith('getCSRFToken.php')) {
            waiting.complete();
            return token.future;
          }
          return sender.response(request);
        };
        final sending = store.sendDanmaku('offline message');
        final rejected = expectLater(
          sending,
          throwsA(
            communityCode(
              const ['account', 'episode'].contains(change)
                  ? 'stale'
                  : 'unavailable',
            ),
          ),
        );
        await waiting.future;
        switch (change) {
          case 'background':
            await store.setApplicationActive(false);
          case 'account':
            store.accountProfile = const AccountProfile(
              id: 'other',
              displayName: 'Other',
            );
          case 'ad':
            store.playback.value = const PlaybackState(
              phase: PlaybackPhase.advertisement,
            );
          case 'episode':
            await store.play(
              const Anime(
                id: '1',
                title: 'Sample',
                cover: '',
                latestVideoId: '40191',
              ),
            );
        }
        token.complete(http.Response('offline-csrf', 200));
        await rejected;
        expect(sender.posts, isEmpty);
        expect(store.needsOfficialPortal, isFalse);
      },
    );
  }

  test(
    'acknowledgement from an old episode never appears in its replacement',
    () async {
      final sender = DanmakuSendFixture();
      final store = await nativeSendingStore(sender);
      addTearDown(store.dispose);
      final response = Completer<http.Response>(), posted = Completer<void>();
      sender.handler = (request) async {
        if (request.method == 'POST') {
          posted.complete();
          return response.future;
        }
        return sender.response(request);
      };
      final sending = store.sendDanmaku('old episode');
      await posted.future;
      await expectLater(
        store.sendDanmaku('duplicate'),
        throwsA(communityCode('busy')),
      );
      await store.play(
        const Anime(
          id: '1',
          title: 'Sample',
          cover: '',
          latestVideoId: '40191',
        ),
      );
      response.complete(http.Response('{"sn":91}', 200));
      await sending;
      expect(sender.posts.length, 1);
      expect(
        store.nativeHttpPlayback!.danmaku.where((item) => item.id == '91'),
        isEmpty,
      );
      expect(store.nativeHttpPlayback!.videoId, '40191');
    },
  );

  testWidgets(
    'default HTTP player mounts no portal and routes controls and comments',
    (tester) async {
      tester.view.physicalSize = const Size(400, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = HttpFixture(ads: false);
      final senderFixture = DanmakuSendFixture();
      final portal = FakePortal();
      portal.communityResponse = {
        'ok': true,
        'messageId': '700',
        'total': 0,
        'nextPage': 0,
        'comments': <Json>[],
      };
      final store = AppStore(
        storage: MemoryStorage(),
        dictionaries: const {},
        folding: SearchFolding({}),
        scripts: const {},
        animeSearch: FakeSearch(),
        metadataApi: FakeMetadata(),
        updates: AppUpdates(
          versionLoader: () async => '1.0.0',
          client: MockClient((_) async => http.Response('', 404)),
        ),
        nativeHttpApiFactory: fixture.api,
        danmakuSender: senderFixture.sender,
        accountApi: portal.accountApi,
      );
      await store.attach(portal);
      await tester.pumpWidget(BahaPlusApp(store: store));
      const anime = Anime(
        id: '1',
        title: 'Sample',
        cover: '',
        latestVideoId: '40190',
      );
      await tester.runAsync(() => store.play(anime));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(find.byType(NativeHttpPlayer), findsOneWidget);
      expect(find.byType(OfficialBrowser, skipOffstage: false), findsNothing);
      expect(find.byType(InAppWebView, skipOffstage: false), findsNothing);
      expect(store.needsOfficialPortal, isFalse);
      expect(portal.visited, isEmpty);
      expect(fixture.count('video_src.php'), 0);
      expect(
        find.byKey(const ValueKey('http-playback-consent')),
        findsOneWidget,
      );
      await tester.runAsync(store.nativeHttpPlayback!.consent);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(store.playback.value.phase, PlaybackPhase.content);
      expect(
        tester
            .widget<NativeVideoSurface>(find.byType(NativeVideoSurface))
            .danmaku
            .single
            .text,
        'Test & native',
      );
      expect(
        find.byKey(const ValueKey('player-danmaku-button')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('player-danmaku-send')), findsOneWidget);
      final currentPlayer = store.nativeHttpPlayback!.player;
      await tester.tap(find.byKey(const ValueKey('player-danmaku-button')));
      await tester.pump();
      expect(
        tester
            .widget<NativeVideoSurface>(find.byType(NativeVideoSurface))
            .settings
            .enabled,
        isFalse,
      );
      await tester.runAsync(
        () => store.setDanmakuSettings(
          const DanmakuSettings(opacity: .5, scale: 1.2, top: false),
        ),
      );
      await tester.pump();
      final surface = tester.widget<NativeVideoSurface>(
        find.byType(NativeVideoSurface),
      );
      expect(surface.settings.opacity, .5);
      expect(surface.settings.top, isFalse);
      expect(store.nativeHttpPlayback!.player, same(currentPlayer));
      await expectLater(
        store.sendDanmaku('test'),
        throwsA(
          isA<CommunityException>().having(
            (error) => error.code,
            'code',
            'login',
          ),
        ),
      );
      expect(portal.scripts, isEmpty);
      await tester.tap(find.text(store.t('playerTabComments')));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(
        portal.communityRequests.any(
          (request) => request['action'] == 'comments',
        ),
        isTrue,
      );
      expect(
        find.byKey(const ValueKey('compact-comments-preview')),
        findsOneWidget,
      );
      expect(senderFixture.requests, isEmpty);
      await tester.ensureVisible(
        find.byKey(const ValueKey('player-danmaku-send')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('player-danmaku-send')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('danmakuLoginRequired'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('community-input-60')),
        '原生發送草稿',
      );
      portal.accountApi.accountLoader = () async => {
        'profile': {'id': 'reader', 'displayName': 'Reader'},
        'favorites': <Json>[],
        'history': <Json>[],
      };
      await tester.runAsync(store.syncAccount);
      await tester.pump();
      senderFixture.handler = (request) async => request.method == 'POST'
          ? http.Response('{"error":1}', 200)
          : senderFixture.response(request);
      final sendButton = find.byIcon(CupertinoIcons.arrow_up_circle_fill);
      Future<void> submit() async {
        await tester.runAsync(() async {
          await tester.tap(sendButton);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump();
      }

      await submit();
      expect(find.text('原生發送草稿'), findsOneWidget);
      expect(
        store.nativeHttpPlayback!.danmaku.where((item) => item.id == '91'),
        isEmpty,
      );
      senderFixture.handler = null;
      await submit();
      expect(find.text('原生發送草稿'), findsNothing);
      expect(
        store.nativeHttpPlayback!.danmaku
            .singleWhere((item) => item.id == '91')
            .text,
        '原生發送草稿',
      );
      await tester.runAsync(store.nativeHttpPlayback!.loadDanmaku);
      expect(
        store.nativeHttpPlayback!.danmaku
            .where((item) => item.id == '91')
            .length,
        1,
      );
      expect(
        portal.communityRequests.every(
          (request) => request['action'] == 'comments',
        ),
        isTrue,
      );
      expect(portal.scripts, isEmpty);
      Navigator.of(tester.element(find.byType(DanmakuPanel))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      fixture.handler = (request) async =>
          request.url.path.endsWith('/danmu.php')
          ? http.Response('', 503)
          : fixture.response(request);
      await tester.runAsync(store.nativeHttpPlayback!.loadDanmaku);
      showDanmakuPanel(tester.element(find.byType(NativeHttpPlayer)), store);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('danmakuLoadError'), findsOneWidget);
      fixture.handler = null;
      await tester.tap(find.text('retry'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(find.text('danmakuLoadError'), findsNothing);
      expect(store.nativeHttpPlayback!.player, same(currentPlayer));
      Navigator.of(tester.element(find.byType(DanmakuPanel))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() => store.controlPlayer('pause'));
      expect(store.playback.value.paused, isTrue);
      await tester.runAsync(() => store.controlPlayer('seek', 42));
      expect(video.positions.values.last, const Duration(seconds: 42));
      await tester.runAsync(() => store.setApplicationActive(false));
      await tester.runAsync(() => store.setApplicationActive(true));
      expect(store.playback.value.paused, isTrue);
      await tester.runAsync(() => store.controlPlayer('play'));
      expect(store.playback.value.paused, isFalse);
      expect(portal.scripts, isEmpty);
      expect(store.operation.videoId, '40190');
      await tester.runAsync(
        () => store.play(
          anime,
          episode: const Episode(id: '40191', label: '2'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(store.operation.videoId, '40191');
      expect(store.nativeHttpPlayback!.danmaku, isEmpty);
      expect(video.released.length, 1);
      await tester.runAsync(store.nativeHttpPlayback!.consent);
      await tester.runAsync(() async {
        final progress = Completer<http.Response>();
        fixture.handler = (request) async =>
            request.url.path == '/ajax/elapse.php'
            ? progress.future
            : fixture.response(request);
        final closing = store.closeBrowser();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          store.needsOfficialPortal,
          isFalse,
          reason: 'HTTP teardown must not retain or mount an official portal',
        );
        progress.complete(http.Response('{"state":"ok"}', 200));
        await closing;
      });
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
      expect(tester.takeException(), isNull);
    },
  );
}
