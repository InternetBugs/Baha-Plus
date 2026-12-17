import 'fake_playback.dart';
import 'fake_metadata.dart';
import 'fake_account.dart';
import 'package:baha_plus/core/community.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:baha_plus/core/browser_request.dart';
import 'package:baha_plus/core/browser_presentation.dart';
import 'package:baha_plus/core/models.dart';
import 'package:baha_plus/data/app_store.dart';
import 'package:baha_plus/data/device_storage.dart';
import 'package:baha_plus/data/official_cookie_rotation.dart';
import 'package:baha_plus/data/official_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeSearch implements AnimeSearch {
  final queries = <String>[];
  final pending = <String, Completer<List<Anime>>>{};
  List<Anime> results = [];
  List<Anime> recent = [];
  Object? error;
  @override
  Future<List<Anime>> recentSeries() async => recent;
  @override
  Future<List<Anime>> search(String query, {bool useAccount = true}) async {
    queries.add(query);
    if (pending[query] case final response?) return response.future;
    if (error case final failure?) throw failure;
    return results;
  }

  @override
  void dispose() {}
}

class MemoryStorage implements DeviceStorage {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> clearAccountData() async => values.removeWhere(
    (key, _) =>
        key.startsWith('baha.account.') ||
        key.startsWith('baha.notifications.read.'),
  );
}

class _MemoryPreferences implements SharedPreferencesAsync {
  _MemoryPreferences({this.failFirstRemoval = false});

  final values = <String, Object?>{};
  final batchKeys = <Set<String>?>[];
  final removals = <String>[];
  final bool failFirstRemoval;

  @override
  Future<Map<String, Object?>> getAll({Set<String>? allowList}) async {
    batchKeys.add(allowList);
    return {
      for (final entry in values.entries)
        if (allowList == null || allowList.contains(entry.key))
          entry.key: entry.value,
    };
  }

  @override
  Future<String?> getString(String key) async => values[key] as String?;

  @override
  Future<void> setString(String key, String value) async => values[key] = value;

  @override
  Future<void> remove(String key) async {
    removals.add(key);
    if (failFirstRemoval && removals.length == 1) {
      throw StateError('Preference removal failed');
    }
    values.remove(key);
  }

  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) async => values.keys
      .where((key) => allowList == null || allowList.contains(key))
      .toSet();

  @override
  Future<void> clear({Set<String>? allowList}) async => values.removeWhere(
    (key, _) => allowList == null || allowList.contains(key),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class DelayedAccountStorage extends MemoryStorage {
  final pendingWrite = Completer<void>();

  @override
  Future<void> write(String key, String value) async {
    await pendingWrite.future;
    await super.write(key, value);
  }
}

class FailingAccountStorage extends MemoryStorage {
  @override
  Future<void> clearAccountData() async =>
      throw StateError('storage unavailable');
}

class FakePortal implements OfficialPortal {
  Object? loadError;
  final accountApi = FakeAccountApi();
  List<Json> get communityRequests => accountApi.communityRequests;
  Json get communityResponse => accountApi.communityResponse;
  set communityResponse(Json value) => accountApi.communityResponse = value;
  Completer<Json>? get communityPending => accountApi.communityPending;
  set communityPending(Completer<Json>? value) =>
      accountApi.communityPending = value;
  Future<Json> Function(String, Json)? get communityHandler =>
      accountApi.communityHandler;
  set communityHandler(Future<Json> Function(String, Json)? value) =>
      accountApi.communityHandler = value;
  Future<Json> community(String action, Json arguments) async {
    communityRequests.add({'action': action, ...arguments});
    if (communityHandler != null) return communityHandler!(action, arguments);
    return communityPending?.future ?? communityResponse;
  }

  final visited = <Uri>[];
  final scripts = <String>[];
  @override
  Future<void> load(Uri uri) async {
    if (loadError case final error?) throw error;
    visited.add(uri);
  }

  @override
  Future<dynamic> evaluate(String script) async {
    scripts.add(script);
    return true;
  }

  Future<bool> recordPlayerCommand(
    String document,
    String action,
    double? value,
  ) async {
    scripts.add(jsonEncode([document, action, value]));
    return true;
  }

  @override
  Future<void> goBack() async {}
  @override
  Future<void> reload() async {}
}

Future<AppStore> _createStore({
  DeviceStorage? storage,
  AnimeSearch? animeSearch,
  FakeAccountApi? accountApi,
}) => AppStore.create(
  nativeHttpApiFactory: PendingNativeHttpApi.new,
  metadataApi: FakeMetadata(),
  accountApi: accountApi ?? FakeAccountApi(),
  storage: storage ?? MemoryStorage(),
  animeSearch: animeSearch ?? FakeSearch(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixture =
      jsonDecode(File('test/fixtures/catalog.json').readAsStringSync()) as Json;
  final catalog = Catalog.fromJson(fixture);

  test('positive IDs are limited to ten digits without a leading zero', () {
    for (final value in ['1', '40190', '9999999999']) {
      expect(OfficialSite.validPositiveId(value), isTrue);
    }
    for (final value in ['', '0', '01', '-1', '1.0', '10000000000', '１']) {
      expect(OfficialSite.validPositiveId(value), isFalse);
    }
    expect(OfficialSite.validId('01'), isTrue);
  });

  test(
    'logout clears local account data and requests native logout without a browser',
    () async {
      final disk = MemoryStorage();
      final api = FakeAccountApi();
      final pendingLogout = Completer<void>();
      api.logoutHandler = () => pendingLogout.future;
      final store = await _createStore(storage: disk, accountApi: api);
      addTearDown(store.dispose);
      store.catalog = catalog;
      final portal = FakePortal();
      await store.attach(portal);
      store.updateNavigation(OfficialSite.home, canGoBack: false);
      await store.connectAccount();
      final account = {
        'type': 'account-synced',
        'requestId': store.operation.id,
        'profile': {'id': 'fixture-user', 'displayName': '測試暱稱'},
        'favorites': [catalog.items.first.toJson()],
        'history': [
          {
            'anime': catalog.items.first.toJson(),
            'videoId': '20',
            'episodeLabel': '1',
          },
        ],
      };
      Future<void> send(Json body) => store.receive(
        jsonEncode(body),
        origin: OfficialSite.home,
        source: OfficialSite.home,
        isMainFrame: true,
      );
      api.accountLoader = () async => account;
      await store.syncAccount();
      await Future<void>.delayed(Duration.zero);
      expect(await AccountCache(disk).load(), isNotNull);
      expect(store.accountProfile?.id, 'fixture-user');

      disk.values['baha.notifications.read.fixture-user'] = '["episode:20"]';
      disk.values['baha.notifications.read.previous-user'] = '["episode:21"]';
      disk.values['baha.device.language'] = 'zh-Hans';
      final visits = portal.visited.length;
      final staleAccount = {
        'type': 'account-authenticated',
        'requestId': store.operation.id,
        'profile': account['profile'],
      };
      final logout = store.logoutAccount();
      expect(store.loggingOut, isTrue);
      expect(api.logoutCalls, 1);
      expect(api.profileReads, 0);
      await store.syncAccount();
      await send(staleAccount);
      await Future<void>.delayed(Duration.zero);
      expect(await store.logoutAccount(), isFalse);
      expect(api.logoutCalls, 1);
      expect(store.hasAccount, isFalse);
      expect(disk.values.containsKey(AccountCache.key), isFalse);
      expect(
        disk.values.keys.where((key) => key.startsWith('baha.notifications.')),
        isEmpty,
      );
      expect(disk.values['baha.device.language'], 'zh-Hans');
      pendingLogout.complete();
      expect(await logout, isTrue);
      await send(staleAccount);
      expect(store.loggingOut, isFalse);
      expect(store.hasAccount, isFalse);
      expect(store.accountProfile, isNull);
      expect(store.accountSynced, isFalse);
      expect(store.accountNeedsRefresh, isFalse);
      expect(store.favorites, isEmpty);
      expect(store.history, isEmpty);
      expect(store.notifications, isEmpty);
      expect(store.browserVisible, isFalse);
      expect(portal.visited.length, visits);
      expect(store.needsOfficialPortal, isFalse);
      expect(await AccountCache(disk).load(), isNull);
      final restored = await _createStore(storage: disk);
      addTearDown(restored.dispose);
      expect(restored.hasAccount, isFalse);
    },
  );

  test(
    'failed official logout still clears local account data without a portal',
    () async {
      final disk = MemoryStorage();
      final api = FakeAccountApi()
        ..logoutHandler = () async => throw const CommunityException('network');
      final store = await _createStore(storage: disk, accountApi: api);
      addTearDown(store.dispose);
      store.catalog = catalog;
      store.accountProfile = const AccountProfile(
        id: 'fixture-user',
        displayName: '測試暱稱',
      );
      store.accountSynced = true;
      store.favorites = [catalog.items.first];
      await AccountCache(disk).save({
        'profile': store.accountProfile!.toJson(),
        'favorites': [catalog.items.first.toJson()],
        'history': [],
      });
      expect(await store.logoutAccount(), isFalse);
      expect(store.loggingOut, isFalse);
      expect(store.hasAccount, isFalse);
      expect(store.accountProfile, isNull);
      expect(store.favorites, isEmpty);
      expect(await AccountCache(disk).load(), isNull);
      final restored = await _createStore(storage: disk);
      addTearDown(restored.dispose);
      expect(restored.hasAccount, isFalse);
    },
  );

  test(
    'account reads finishing after logout cannot restore the account',
    () async {
      final api = FakeAccountApi();
      final disk = MemoryStorage();
      final store = await _createStore(storage: disk, accountApi: api);
      addTearDown(store.dispose);
      final pending = Completer<Json?>();
      api.accountLoader = () => pending.future;
      store.accountProfile = const AccountProfile(
        id: 'fixture-user',
        displayName: '測試暱稱',
      );
      final sync = store.syncAccount();
      expect(await store.logoutAccount(), isTrue);
      pending.complete({
        'profile': {'id': 'fixture-user', 'displayName': '測試暱稱'},
        'favorites': [catalog.items.first.toJson()],
        'history': [],
      });
      await sync;
      expect(store.accountProfile, isNull);
      expect(store.favorites, isEmpty);
      expect(store.accountNeedsRefresh, isFalse);
      expect(await AccountCache(disk).load(), isNull);
    },
  );

  test(
    'logout removes snapshots queued before local storage finishes writing',
    () async {
      final disk = DelayedAccountStorage();
      final api = FakeAccountApi()
        ..accountLoader = () async => {
          'profile': {'id': 'fixture-user', 'displayName': 'Fixture'},
          'favorites': [catalog.items.first.toJson()],
          'history': [],
        };
      final store = await _createStore(storage: disk, accountApi: api);
      addTearDown(store.dispose);
      final sync = store.syncAccount();
      await Future<void>.delayed(Duration.zero);
      expect(store.hasAccount, isTrue);
      final logout = store.logoutAccount();
      expect(store.hasAccount, isFalse);
      disk.pendingWrite.complete();
      await sync;
      expect(await logout, isTrue);
      expect(disk.values.containsKey(AccountCache.key), isFalse);
    },
  );

  test(
    'local storage failure still requests official logout and reports failure',
    () async {
      final api = FakeAccountApi();
      final store = await _createStore(
        storage: FailingAccountStorage(),
        accountApi: api,
      );
      addTearDown(store.dispose);
      store.accountProfile = const AccountProfile(
        id: 'fixture-user',
        displayName: 'Fixture',
      );
      expect(await store.logoutAccount(), isFalse);
      expect(api.logoutCalls, 1);
      expect(store.hasAccount, isFalse);
      expect(store.loggingOut, isFalse);
    },
  );

  for (final cancelLogin in [false, true]) {
    test(
      'login waits for pending cookie writes (cancel=$cancelLogin)',
      () async {
        final store = await _createStore();
        addTearDown(store.dispose);
        store.catalog = catalog;
        final portal = FakePortal();
        await store.attach(portal);
        final release = Completer<void>();
        final writing = OfficialCookieRotation.clear(() => release.future);
        final login = store.connectAccount();
        try {
          await Future<void>.delayed(Duration.zero);
          expect(portal.visited, isEmpty);
          if (cancelLogin) await store.closeBrowser();
        } finally {
          release.complete();
          await writing;
          await login;
        }
        expect(store.browserVisible, !cancelLogin);
        expect(portal.visited, [
          if (!cancelLogin) OfficialSite.home.resolve('mygather.php'),
        ]);
      },
    );
  }

  test('native account refresh leaves an open login document intact', () async {
    final api = FakeAccountApi()..accountLoader = () async => null;
    final store = await _createStore(accountApi: api);
    addTearDown(store.dispose);
    final portal = FakePortal();
    await store.attach(portal);
    await store.connectAccount();
    store.updateNavigation(
      Uri.parse('https://user.gamer.com.tw/login.php'),
      canGoBack: true,
    );
    final visits = portal.visited.length;
    final document = store.operation.id;
    await store.syncAccount();
    expect(api.accountReads, 1);
    expect(api.profileReads, 0);
    expect(portal.visited.length, visits);
    expect(store.operation.id, document);
    expect(store.browserVisible, isTrue);
    await store.navigationFinished(OfficialSite.home.resolve('mygather.php'));
    expect(portal.scripts.last, contains('Only login identity'));
    expect(portal.scripts.last, isNot(contains('/anime/v3/history.php')));
  });

  test(
    'login reload replaces the old sync request and starts sync in the new document',
    () async {
      final store = await _createStore();
      addTearDown(store.dispose);
      store.catalog = catalog;
      final portal = FakePortal();
      await store.attach(portal);
      await store.connectAccount();
      final account = OfficialSite.home.resolve('mygather.php');
      await store.navigationFinished(account);
      final oldRequest = store.operation.id;
      await store.receive(
        jsonEncode({'type': 'account-guest', 'requestId': oldRequest}),
        origin: OfficialSite.home,
        source: account,
        isMainFrame: true,
      );
      expect(store.busy, isFalse);
      expect((store.accountApi as FakeAccountApi).profileReads, 0);
      store.navigationStarted();
      final newRequest = store.operation.id;
      expect(newRequest, isNot(oldRequest));
      expect(store.busy, isTrue);
      await store.receive(
        jsonEncode({'type': 'account-guest', 'requestId': oldRequest}),
        origin: OfficialSite.home,
        source: account,
        isMainFrame: true,
      );
      expect(store.busy, isTrue);
      final before = portal.scripts.length;
      await store.navigationFinished(account);
      expect(portal.scripts.length, before + 1);
      expect(portal.scripts.last, contains('const watch = true'));
      expect(portal.scripts.last, isNot(contains('__BAHA_WATCH_ACCOUNT__')));
      expect(store.operation.id, newRequest);
    },
  );

  test(
    'identified login survives a failed native sync and clears another account snapshot',
    () async {
      final disk = MemoryStorage();
      final api = FakeAccountApi()
        ..accountLoader = () async => {
          'profile': {'id': 'old-user', 'displayName': '舊帳號'},
          'favorites': [catalog.items.first.toJson()],
          'history': [],
        };
      final store = await _createStore(storage: disk, accountApi: api);
      addTearDown(store.dispose);
      store.catalog = catalog;
      await store.attach(FakePortal());
      await store.syncAccount();
      expect(store.favorites, hasLength(1));
      api.accountLoader = () async =>
          throw const CommunityException('unavailable');
      store.operation = BrowserRequest(intent: BrowserIntent.account);
      await store.receive(
        jsonEncode({
          'type': 'account-authenticated',
          'requestId': store.operation.id,
          'profile': {'id': 'new-user', 'displayName': '新帳號'},
        }),
        origin: OfficialSite.home,
        source: OfficialSite.home,
        isMainFrame: true,
      );
      expect(store.busy, isFalse);
      expect(store.browserVisible, isFalse);
      expect(store.accountProfile?.id, 'new-user');
      expect(store.favorites, isEmpty);
      expect(store.history, isEmpty);
      expect(store.accountSynced, isFalse);
      expect(store.accountNeedsRefresh, isTrue);
      expect(store.notice, store.t('accountSyncError'));
      await Future<void>.delayed(Duration.zero);
      expect(await AccountCache(disk).load(), isNull);
      api.accountLoader = () async => null;
      api.profileLoader = () async => null;
      await store.syncAccount();
      expect(store.accountProfile, isNull);
    },
  );

  test(
    'same account keeps its cached data when native refresh fails after login identification',
    () async {
      const profile = {'id': 'fixture-user', 'displayName': '測試暱稱'};
      final api = FakeAccountApi()
        ..accountLoader = () async => {
          'profile': profile,
          'favorites': [catalog.items.first.toJson()],
          'history': [],
        };
      final store = await _createStore(accountApi: api);
      addTearDown(store.dispose);
      await store.syncAccount();
      api.accountLoader = () async =>
          throw const CommunityException('unavailable');
      store.operation = BrowserRequest(intent: BrowserIntent.account);
      await store.receive(
        jsonEncode({
          'type': 'account-authenticated',
          'requestId': store.operation.id,
          'profile': profile,
        }),
        origin: OfficialSite.home,
        source: OfficialSite.home,
        isMainFrame: true,
      );
      expect(store.accountProfile?.id, 'fixture-user');
      expect(store.accountSynced, isTrue);
      expect(store.favorites.single.id, catalog.items.first.id);
      expect(store.accountNeedsRefresh, isTrue);
    },
  );

  test(
    'account identity events require a current trusted account request and valid profile',
    () {
      final request = BrowserRequest(intent: BrowserIntent.account);
      final body = {
        'type': 'account-authenticated',
        'requestId': request.id,
        'profile': {'id': 'fixture-user', 'displayName': '測試暱稱'},
      };
      Json? accept(Json value, {Uri? origin}) => request.accept(
        jsonEncode(value),
        origin: origin ?? OfficialSite.home,
        source: OfficialSite.home,
        isMainFrame: true,
      );
      expect(accept(body), isNotNull);
      expect(accept({...body, 'requestId': 'expired'}), isNull);
      expect(accept({...body, 'profile': null}), isNull);
      expect(
        accept(body, origin: Uri.parse('https://user.gamer.com.tw/')),
        isNull,
      );
      expect(
        BrowserRequest(intent: BrowserIntent.browse, id: request.id).accept(
          jsonEncode(body),
          origin: OfficialSite.home,
          source: OfficialSite.home,
          isMainFrame: true,
        ),
        isNull,
      );
    },
  );

  test(
    'native account refresh deduplicates history entry and refreshes on foreground',
    () async {
      final pending = Completer<Json?>();
      final api = FakeAccountApi()..accountLoader = () => pending.future;
      final store = await _createStore(accountApi: api);
      addTearDown(store.dispose);
      await store.attach(FakePortal());
      final refresh = store.syncAccount();
      store.selectTab(3);
      store.selectTab(3);
      await store.syncAccount();
      expect(api.accountReads, 1);
      pending.complete({
        'profile': {'id': 'reader', 'displayName': '讀者'},
        'favorites': [],
        'history': [],
      });
      await refresh;
      await store.setApplicationActive(false);
      await store.setApplicationActive(true);
      expect(api.accountReads, 2);
      expect(store.accountSynced, isTrue);
      expect(store.needsOfficialPortal, isFalse);
    },
  );

  test(
    'closing login refreshes account natively without another browser document',
    () async {
      final api = FakeAccountApi()..accountLoader = () async => null;
      final store = await _createStore(accountApi: api);
      addTearDown(store.dispose);
      final portal = FakePortal();
      await store.attach(portal);
      await store.connectAccount();
      store.updateNavigation(
        Uri.parse('https://user.gamer.com.tw/login.php'),
        canGoBack: true,
      );
      final visits = portal.visited.length;
      await store.closeBrowser();
      expect(store.browserVisible, isFalse);
      expect(portal.visited.length, visits);
      expect(store.operation.intent, BrowserIntent.idle);
      expect(api.accountReads, 1);
      expect(store.needsOfficialPortal, isFalse);
    },
  );

  test(
    'official account profile validates public avatar URLs and clears with the account session',
    () async {
      const profile = {
        'id': 'fixture-user',
        'displayName': '測試暱稱',
        'avatar':
            'https://avatar2.bahamut.com.tw/avataruserpic/f/i/fixture-user/fixture-user.png',
      };
      expect(AccountProfile.fromJson(profile).displayName, '測試暱稱');
      for (final avatar in [
        'https://attacker.test/avatar.png',
        'http://avatar2.bahamut.com.tw/avatar.png',
        'https://user@avatar2.bahamut.com.tw/avatar.png',
      ]) {
        expect(
          () => AccountProfile.fromJson({...profile, 'avatar': avatar}),
          throwsFormatException,
        );
      }
      final disk = MemoryStorage();
      final api = FakeAccountApi();
      final store = await _createStore(storage: disk, accountApi: api);
      addTearDown(store.dispose);
      await store.attach(FakePortal());
      store.updateNavigation(
        OfficialSite.home.resolve('mygather.php'),
        canGoBack: false,
      );
      api.accountLoader = () async => {
        'profile': profile,
        'favorites': [],
        'history': [],
      };
      await store.syncAccount();
      expect(store.accountProfile?.id, 'fixture-user');
      await Future<void>.delayed(Duration.zero);
      expect(disk.values[AccountCache.key], isNotEmpty);
      await store.syncAccount();
      api.accountLoader = () async => null;
      api.profileLoader = () async => null;
      await store.syncAccount();
      expect(store.accountProfile, isNull);
      expect(store.accountSynced, isFalse);
      await store.syncAccount();
      api.accountLoader = () async => {
        'profile': profile,
        'favorites': [],
        'history': [],
      };
      await store.syncAccount();
      await store.connectAccount();
      expect(store.accountProfile, isNull);
    },
  );

  test(
    'account snapshot restores on restart and clears after official logout',
    () async {
      final disk = MemoryStorage();
      final api = FakeAccountApi();
      final store = await _createStore(storage: disk, accountApi: api);
      addTearDown(store.dispose);
      store.catalog = catalog;
      await store.attach(FakePortal());
      store.updateNavigation(OfficialSite.home, canGoBack: false);
      api.accountLoader = () async => {
        'profile': {'id': 'fixture-user', 'displayName': '測試暱稱'},
        'favorites': [catalog.items.first.toJson()],
        'history': [
          {
            'anime': catalog.items.first.toJson(),
            'videoId': '20',
            'episodeLabel': '第一集',
            'progress': 0.5,
            'watchedAt': '2026-11-08T06:42:00.000Z',
            'nextVideoId': '21',
          },
        ],
      };
      await store.syncAccount();
      await Future<void>.delayed(Duration.zero);
      final restored = await _createStore(storage: disk);
      addTearDown(restored.dispose);
      expect(restored.accountProfile?.id, 'fixture-user');
      expect(restored.accountSynced, isTrue);
      expect(restored.favorites.single.id, catalog.items.first.id);
      expect(restored.history.single.progress, 0.5);
      expect(
        restored.history.single.watchedAt,
        DateTime.utc(2026, 11, 8, 6, 42),
      );
      expect(restored.history.single.nextVideoId, '21');

      restored.catalog = catalog;
      await restored.attach(FakePortal());
      restored.updateNavigation(OfficialSite.home, canGoBack: false);
      final restoredApi = restored.accountApi as FakeAccountApi;
      restoredApi.accountLoader = () async => null;
      restoredApi.profileLoader = () async => null;
      await restored.syncAccount();
      expect(restoredApi.profileReads, 1);
      await Future<void>.delayed(Duration.zero);
      final afterLogout = await _createStore(storage: disk);
      addTearDown(afterLogout.dispose);
      expect(afterLogout.accountProfile, isNull);
      expect(afterLogout.accountSynced, isFalse);
      expect(afterLogout.favorites, isEmpty);
      expect(afterLogout.history, isEmpty);

      disk.values[AccountCache.key] = '{"favorites":"invalid"}';
      final damaged = await _createStore(storage: disk);
      addTearDown(damaged.dispose);
      expect(damaged.accountSynced, isFalse);
    },
  );

  test(
    'desktop presentation removes mobile markers but keeps the real engine',
    () {
      const native =
          'Mozilla/5.0 (Linux; Android 15; sdk_gphone64_x86_64 Build/AE3A; wv) '
          'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
          'Chrome/124.0.6367.219 Mobile Safari/537.36';
      expect(
        desktopChromiumUserAgent(native),
        'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0.6367.219 Safari/537.36',
      );
      expect(
        desktopChromiumUserAgent(desktopChromiumUserAgent(native)),
        desktopChromiumUserAgent(native),
      );
    },
  );

  test('official navigation and numeric identity remain strict', () {
    expect(OfficialSite.validId('123'), isTrue);
    for (final id in ['', '１２３', '123?redirect=1', '1 2']) {
      expect(OfficialSite.validId(id), isFalse);
    }
    expect(
      OfficialSite.allowedNavigation(
        Uri.parse('https://gamer.com.tw.attacker.test/'),
      ),
      isFalse,
    );
    expect(OfficialSite.trustedOrigin(Uri.parse('about:blank')), isFalse);
    expect(
      OfficialSite.trustedOrigin(Uri.parse('https://ani.gamer.com.tw:8443/')),
      isFalse,
    );
    expect(
      OfficialSite.allowedNavigation(Uri.parse('http://ani.gamer.com.tw/')),
      isFalse,
    );
    expect(
      OfficialSite.allowedNavigation(
        Uri.parse('https://user.gamer.com.tw/login.php'),
      ),
      isTrue,
    );
    expect(OfficialSite.desktopPlayer(OfficialSite.video('20')), isTrue);
    expect(
      OfficialSite.desktopPlayer(OfficialSite.home.resolve('mygather.php')),
      isFalse,
    );
    expect(
      OfficialSite.search('動畫 & 中文').queryParameters['keyword'],
      '動畫 & 中文',
    );
  });

  test(
    'cache starts missing and stores only valid real catalog projections',
    () async {
      final disk = MemoryStorage();
      final cache = CatalogCache(disk);
      expect(await cache.load(), isNull);
      await cache.save(catalog);
      expect((await cache.load())!.encode(), catalog.encode());
      await cache.save(const Catalog());
      expect((await cache.load())!.encode(), catalog.encode());
      disk.values[CatalogCache.key] = '{broken';
      expect(await cache.load(), isNull);
      final forged = jsonDecode(jsonEncode(fixture)) as Json;
      forged['items'][0]['cover'] = 'https://attacker.test/poster.jpg';
      disk.values[CatalogCache.key] = jsonEncode(forged);
      expect(await cache.load(), isNull);
    },
  );

  test(
    'search accepts both scripts, full width, accents and supplementary text',
    () async {
      final store = await _createStore(storage: MemoryStorage());
      addTearDown(store.dispose);
      await store.ensureSearchAssets();
      expect(store.folding.matches('世界最強的魔女，就此開始', '世界最强的魔女'), isTrue);
      expect(
        store.folding.matches('Fate/strange Fake', 'Ｆａｔｅ　ｓｔｒａｎｇｅ'),
        isTrue,
      );
      expect(store.folding.normalize('𠮷-野'), '𠮷野');
      expect(store.folding.normalize('e\u0301'), store.folding.normalize('é'));
      expect(store.folding.toTraditional('进击的巨人'), '進擊的巨人');
    },
  );

  test('anime copies preserve value equality and validate updates', () {
    final anime = catalog.items.first;
    final copy = anime.copyWith(sections: [...anime.sections]);
    expect(copy, anime);
    expect(copy.hashCode, anime.hashCode);
    expect(anime.copyWith(poster: null).poster, isNull);
    expect(() => anime.copyWith(addedDate: 'bad'), throwsFormatException);
    expect(() => anime.copyWith(sections: ['unknown']), throwsFormatException);
  });

  test('account cache rejects oversized lists and duplicate anime IDs', () {
    final anime = catalog.items.first.toJson();
    final entry = {'anime': anime, 'videoId': '20', 'episodeLabel': '1'};
    final valid = {
      'favorites': [anime],
      'history': [entry],
    };
    expect(AccountSnapshot.fromJson(valid).history.single.videoId, '20');
    for (final invalid in [
      {
        ...valid,
        'favorites': [anime, anime],
      },
      {
        ...valid,
        'history': [
          entry,
          {...entry, 'videoId': '21'},
        ],
      },
      {...valid, 'favorites': List.filled(10001, null)},
      {...valid, 'history': List.filled(1001, null)},
    ]) {
      expect(() => AccountSnapshot.fromJson(invalid), throwsFormatException);
    }
  });

  test('file writes retry failed legacy cleanup until it succeeds', () async {
    final root = await Directory.systemTemp.createTemp('baha-cache-');
    addTearDown(() => root.delete(recursive: true));
    final preferences = _MemoryPreferences(failFirstRemoval: true);
    preferences.values[AccountCache.key] = 'legacy';
    final disk = PreferencesStorage(
      preferences: preferences,
      directoryLoader: () async => root,
    );
    await expectLater(disk.write(AccountCache.key, 'first'), throwsStateError);
    expect(await disk.read(AccountCache.key), 'first');
    await Future.wait([
      disk.write(AccountCache.key, 'second'),
      disk.write(AccountCache.key, 'third'),
    ]);
    expect(await disk.read(AccountCache.key), 'third');
    expect(preferences.removals, [AccountCache.key, AccountCache.key]);
    expect(preferences.values, isEmpty);
  });

  test(
    'startup batches preferences and migrates legacy caches to files',
    () async {
      final root = await Directory.systemTemp.createTemp('baha-cache-');
      addTearDown(() => root.delete(recursive: true));
      final anime = catalog.items.first;
      final preferences = _MemoryPreferences();
      preferences.values.addAll({
        'baha.device.language': 'zh-Hans',
        'baha.device.glass': 'premium',
        CatalogCache.key: catalog.encode(),
        AccountCache.key: jsonEncode({
          'favorites': [anime.toJson()],
          'history': [],
        }),
        'baha.notifications.read.reader': '[]',
      });
      final disk = PreferencesStorage(
        preferences: preferences,
        directoryLoader: () async => root,
      );
      final store = await _createStore(storage: disk);
      addTearDown(store.dispose);
      expect(store.language, 'zh-Hans');
      expect(store.glassStyle, 'premium');
      expect(store.favorites.single, anime);
      expect(preferences.batchKeys, hasLength(1));
      for (final key in [CatalogCache.key, AccountCache.key]) {
        expect(preferences.values.containsKey(key), isFalse);
        expect(await File('${root.path}/$key.json').exists(), isTrue);
      }
      await AccountCache(disk).save({'favorites': [], 'history': []});
      expect((await AccountCache(disk).load())!.favorites, isEmpty);
      expect(
        preferences.removals,
        unorderedEquals([CatalogCache.key, AccountCache.key]),
      );
      preferences.values[AccountCache.key] = 'legacy';
      await NotificationCache(disk).save('reader', []);
      final feed = File('${root.path}/${NotificationCache.key}.json');
      expect(await feed.exists(), isTrue);
      preferences.removals.clear();
      await disk.clearAccountData();
      expect(await feed.exists(), isFalse);
      expect(
        preferences.removals,
        unorderedEquals([AccountCache.key, NotificationCache.key]),
      );
      expect(preferences.values.containsKey(AccountCache.key), isFalse);
      expect(await AccountCache(disk).load(), isNull);
      expect(await CatalogCache(disk).load(), isNotNull);
      expect(
        preferences.values.containsKey('baha.notifications.read.reader'),
        isFalse,
      );
    },
  );

  test(
    'dual-script search returns partial results and caches complete queries',
    () async {
      var requests = 0;
      var failTraditional = true;
      final search = OfficialAnimeSearch(toTraditional: (_) => '傳統');
      addTearDown(search.dispose);
      search.useTransport((uri, {required useAccount}) async {
        requests++;
        if (failTraditional && uri.queryParameters['kw'] == '傳統') {
          throw StateError('offline');
        }
        return {
          'data': {
            'animeList': [
              {
                'animeSn': 10,
                'videoSn': 20,
                'title': 'Series',
                'cover': 'https://p2.bahamut.com.tw/cover.jpg',
              },
            ],
          },
        };
      });
      expect((await search.search('传统')).single.id, '10');
      failTraditional = false;
      expect((await search.search('传统')).single.id, '10');
      expect((await search.search('传统')).single.id, '10');
      expect(requests, 4);
      search.reset();
      await search.search('传统');
      expect(requests, 6);
    },
  );

  test('invalid history progress is rejected', () {
    for (final progress in [-.01, 1.01, double.nan, double.infinity]) {
      expect(
        () => WatchEntry.fromJson({
          'anime': fixture['items'][0],
          'videoId': '20',
          'episodeLabel': '1',
          'progress': progress,
        }),
        throwsFormatException,
      );
    }
    expect(
      WatchEntry.fromJson({
        'anime': fixture['items'][0],
        'videoId': '20',
        'episodeLabel': '1',
        'progress': .64,
      }).progress,
      .64,
    );
  });

  test(
    'app starts blank, caches successful response and keeps it after failed refresh',
    () async {
      final disk = MemoryStorage();
      final store = await _createStore(storage: disk);
      addTearDown(store.dispose);
      expect(store.catalog.items, isEmpty);
      final portal = FakePortal();
      await store.attach(portal);
      final metadata = store.metadataApi as FakeMetadata;
      metadata.catalogLoader = () async => catalog;
      await store.refreshCatalog();
      expect(store.catalog.items.length, catalog.items.length);
      expect(store.catalogSource, 'live');
      metadata.catalogLoader = null;
      await store.refreshCatalog();
      expect(store.catalogFailed, isTrue);
      expect(store.catalog.encode(), catalog.encode());
      final restarted = await _createStore(storage: disk);
      addTearDown(restarted.dispose);
      expect(restarted.catalog.encode(), catalog.encode());
      expect(restarted.catalogSource, 'cache');
      expect(restarted.favorites, isEmpty);
      expect(restarted.history, isEmpty);
      expect(disk.values.keys, [CatalogCache.key]);
    },
  );

  test('new search discards stale asynchronous response', () async {
    final search = FakeSearch();
    search.pending['old'] = Completer<List<Anime>>();
    search.pending['new'] = Completer<List<Anime>>();
    final store = await _createStore(
      storage: MemoryStorage(),
      animeSearch: search,
    );
    addTearDown(store.dispose);
    final portal = FakePortal();
    await store.attach(portal);
    store.query = 'old';
    final old = store.search();
    store.query = 'new';
    final latest = store.search();
    search.pending['new']!.complete([catalog.items.last]);
    await latest;
    search.pending['old']!.complete([catalog.items.first]);
    await old;
    expect(store.searchResults.single.id, catalog.items.last.id);
    expect(store.searchedQuery, 'new');
    expect(store.operation.intent, BrowserIntent.idle);
  });

  test(
    'public search uses native anonymous metadata without navigating away',
    () async {
      final service = OfficialAnimeSearch(toTraditional: (text) => text);
      final store = await _createStore(animeSearch: service);
      addTearDown(store.dispose);
      final metadata = store.metadataApi as FakeMetadata
        ..publicResponse = {
          'data': {
            'history': ['ignored-private-search-history'],
            'animeList': [
              {
                'animeSn': 10,
                'videoSn': 20,
                'title': '測試動畫',
                'cover': 'https://p2.bahamut.com.tw/10.jpg',
                'totalEpisode': 12,
              },
            ],
          },
        };
      store.query = '測試';
      await store.search();
      expect(metadata.publicRequests.single.path, '/anime/v1/search.php');
      expect(metadata.publicRequests.single.queryParameters['kw'], '測試');
      expect(store.searchResults.single.id, '10');
      expect(store.browserVisible, isFalse);
      expect(store.needsOfficialPortal, isFalse);
      expect(store.favorites, isEmpty);
      expect(store.history, isEmpty);
      await service.recentSeries();
      expect(metadata.publicRequests.map((uri) => uri.path), [
        '/anime/v1/search.php',
        '/anime/v1/anime_list.php',
        '/anime/v1/anime_list.php',
      ]);
    },
  );

  test(
    'public search parses official series and video IDs without account state',
    () {
      final record = {
        'animeSn': 10,
        'videoSn': 20,
        'title': '測試動畫',
        'cover': 'https://p2.bahamut.com.tw/10.jpg',
        'totalEpisode': 12,
        'dateInfo': '年份：2026/11',
        'favorite': true,
      };
      Json response(Json value) => {
        'data': {
          'animeList': [value],
        },
      };
      final item = OfficialAnimeSearch.parseResponse(response(record)).single;
      expect(item.id, '10');
      expect(item.latestVideoId, '20');
      expect(item.year, '2026/11');
      expect(item.sections, isEmpty);
      expect(
        OfficialAnimeSearch.parseResponse({
          'data': {'animeList': []},
        }),
        isEmpty,
      );
      expect(
        () => OfficialAnimeSearch.parseResponse(
          response({...record, 'cover': 'https://attacker.test/poster.jpg'}),
        ),
        throwsFormatException,
      );
      expect(
        () => OfficialAnimeSearch.parseResponse({
          'error': {'code': 0},
        }),
        throwsA(isA<Error>()),
      );
    },
  );

  test(
    'public main visuals enrich the cache without replacing episode thumbnails or account data',
    () async {
      final disk = MemoryStorage();
      final search = FakeSearch();
      final item = Anime.fromJson({
        'id': '10',
        'title': 'Public Anime',
        'cover': 'https://p2.bahamut.com.tw/episode.jpg',
        'sections': ['season'],
        'updateDate': '2026-11-06',
      });
      search.recent = [
        const Anime(
          id: '10',
          title: 'Public Anime',
          cover: 'https://p2.bahamut.com.tw/main.jpg',
          poster: 'https://p2.bahamut.com.tw/main.jpg',
        ),
      ];
      final store = await _createStore(storage: disk, animeSearch: search);
      addTearDown(store.dispose);
      store.catalog = Catalog(items: [item], fetchedAt: '2026-11-06T00:00:00Z');
      await store.attach(FakePortal());
      (store.metadataApi as FakeMetadata).catalogLoader = () async =>
          Catalog(items: [item], fetchedAt: '2026-11-06T00:00:00Z');
      await store.refreshCatalog();
      for (var i = 0; i < 20 && store.postersLoading; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(store.catalog.items.single.cover, item.cover);
      expect(store.catalog.items.single.poster, search.recent.single.poster);
      expect(store.favorites, isEmpty);
      expect(store.history, isEmpty);
      final cached = await CatalogCache(disk).load();
      expect(cached!.items.single.poster, search.recent.single.poster);
      await store.receive(
        jsonEncode({
          'type': 'catalog',
          'requestId': store.operation.id,
          'fetchedAt': '2026-11-06T00:10:00Z',
          'items': [item.toJson()],
        }),
        origin: OfficialSite.home,
        source: OfficialSite.home,
        isMainFrame: true,
      );
      expect(store.catalog.items.single.poster, search.recent.single.poster);
      expect(store.catalog.items.single.updateDate, '2026-11-06');
      expect(Catalog.validDate('2026-02-30'), isFalse);
      expect(Catalog.validDate('2026-02-28'), isTrue);
    },
  );

  test(
    'simplified and traditional interface dictionaries are complete',
    () async {
      final store = await _createStore(storage: MemoryStorage());
      addTearDown(store.dispose);
      expect(
        store.dictionaries['zh-Hans']!.keys.toSet(),
        store.dictionaries['zh-Hant']!.keys.toSet(),
      );
      expect(AppStore.languageForSystem('zh-CN'), 'zh-Hans');
      expect(AppStore.languageForSystem('zh-Hans-US'), 'zh-Hans');
      expect(AppStore.languageForSystem('zh-TW'), 'zh-Hant');
    },
  );
}
