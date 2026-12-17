import 'fake_playback.dart';
import 'fake_metadata.dart';
import 'fake_account.dart';
import 'native_danmaku_sender_test.dart' show DanmakuSendFixture;
import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:baha_plus/data/app_store.dart';
import 'package:baha_plus/main.dart';
import 'package:baha_plus/core/models.dart';
import 'package:baha_plus/core/community.dart';
import 'package:baha_plus/core/playback_state.dart';
import 'package:baha_plus/ui/chrome.dart';
import 'package:baha_plus/ui/account_page.dart';
import 'package:baha_plus/ui/app_root.dart';
import 'package:baha_plus/ui/collection_page.dart';
import 'package:baha_plus/ui/danmaku_panel.dart';
import 'package:baha_plus/ui/glass_alert.dart';
import 'package:baha_plus/ui/player_page.dart';
import 'package:baha_plus/ui/detail_page.dart';
import 'package:baha_plus/ui/seasonal_page.dart';
import 'core_test.dart' show MemoryStorage, FakePortal, FakeSearch;

void main() {
  Future<void> frames(WidgetTester tester) async {
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<AppStore> launch(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = (await tester.runAsync(
      () => AppStore.create(
        nativeHttpApiFactory: PendingNativeHttpApi.new,
        metadataApi: FakeMetadata(),
        accountApi: FakeAccountApi()
          ..communityResponse = {
            'ok': true,
            'messageId': '123',
            'total': 0,
            'nextPage': 0,
            'comments': <Json>[],
          },
        danmakuSender: DanmakuSendFixture().sender,
        storage: MemoryStorage(),
        animeSearch: FakeSearch(),
      ),
    ))!;
    addTearDown(store.dispose);
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        brightnessResolver: Theme.maybeBrightnessOf,
        theme: GlassThemeData.simple(quality: GlassQuality.standard),
        child: BahaPlusApp(store: store, mountPortal: false),
      ),
    );
    await frames(tester);
    return store;
  }

  testWidgets('navigation glass samples the page backdrop instead of a '
      'synthetic frost tint', (tester) async {
    final store = await launch(tester);
    expect(find.text(store.t('explore')), findsWidgets);
    // Both regressions lose the liquid-glass look: `GlassQuality.minimal`
    // swaps in a shader-free BackdropFilter frost, and an explicit
    // `enableBackgroundSampling: false` makes glass fall back to a synthetic
    // frost tint. Either one leaves every GlassBackgroundSource disabled.
    final sources = tester.widgetList<GlassBackgroundSource>(
      find.byType(GlassBackgroundSource),
    );
    expect(sources, isNotEmpty);
    expect(sources.map((source) => source.enabled), everyElement(isTrue));
  });

  testWidgets('a fresh home shows navigation but no catalog filler', (
    tester,
  ) async {
    final store = await launch(tester);
    expect(find.text(store.t('explore')), findsWidgets);
    expect(find.text(store.t('seasonal')), findsNothing);
    expect(find.text(store.t('popular')), findsNothing);
    expect(find.text(store.t('dataSnapshot')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home uses episode artwork while a poster is unavailable', (
    tester,
  ) async {
    final store = await launch(tester);
    store.catalog = const Catalog(
      items: [
        Anime(
          id: '1',
          title: 'Seasonal Show',
          cover: 'https://p2.bahamut.com.tw/episode.jpg',
          latestVideoId: '101',
          sections: ['season'],
          updateDate: '2026-11-06',
        ),
      ],
    );
    store.selectTab(0);
    await frames(tester);
    final artwork = tester.widgetList<Artwork>(
      find.descendant(
        of: find.byKey(const ValueKey('featured-1')),
        matching: find.byType(Artwork),
      ),
    );
    expect(artwork, isNotEmpty);
    expect(
      artwork.every((item) => item.url == store.catalog.items.first.cover),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('search, language and appearance use the real shared interface', (
    tester,
  ) async {
    final store = await launch(tester);
    store.selectTab(4);
    await frames(tester);
    expect(find.text('為你推薦'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'BahaNoMatch');
    await frames(tester);
    expect(find.text('還沒找到這部作品'), findsOneWidget);
    expect((store.searchService as FakeSearch).queries, ['BahaNoMatch']);
    expect(find.text(store.t('officialSearch')), findsNothing);
    await store.setLanguage('zh-Hans');
    await store.setAppearance('dark');
    await frames(tester);
    expect(find.text('还没找到这部作品'), findsOneWidget);
    expect(
      Theme.of(tester.element(find.byType(EditableText))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.bySemanticsLabel('清除搜索'));
    await frames(tester);
    expect(find.text('为你推荐'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'popular entry jumps to library hot waterfall without duplicating a waterfall on home',
    (tester) async {
      final store = await launch(tester);
      final titles = List.generate(
        20,
        (index) => index == 1
            ? 'A longer title that wraps across several lines in the waterfall'
            : 'Anime ${index + 1}',
      );
      store.catalog = Catalog(
        fetchedAt: '2026-11-06T00:00:00Z',
        items: [
          for (var index = 0; index < titles.length; index++)
            Anime(
              id: '${index + 1}',
              title: titles[index],
              cover: 'https://p2.bahamut.com.tw/${index + 1}.jpg',
              poster: 'https://p2.bahamut.com.tw/${index + 1}.jpg',
              episodeLabel: '第1集',
              sections: const ['hot'],
            ),
        ],
      );
      store.selectTab(0);
      await frames(tester);
      expect(find.textContaining(store.t('dataCached')), findsNothing);
      expect(find.textContaining(store.t('dataLive')), findsNothing);
      expect(find.byType(ListView), findsNothing);
      expect(find.byKey(const ValueKey('popular-waterfall')), findsNothing);
      final popularEntry = find.byKey(const ValueKey('home-popular-entry'));
      expect(popularEntry, findsOneWidget);
      await Scrollable.ensureVisible(
        tester.element(popularEntry),
        alignment: .4,
      );
      await frames(tester);
      await tester.tap(popularEntry);
      await frames(tester);
      expect(store.tab, 2);
      expect(store.libraryFilter, 'hot');
      final first = tester.getRect(find.byKey(const ValueKey('library-1')));
      final second = tester.getRect(find.byKey(const ValueKey('library-2')));
      expect(first.top, second.top);
      expect(first.left, lessThan(second.left));
      expect(first.height, lessThan(second.height));
      final lastTile = find.byKey(const ValueKey('library-20')).hitTestable();
      for (var step = 0; step < 35 && lastTile.evaluate().isEmpty; step++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -350));
        await frames(tester);
      }
      expect(lastTile, findsOneWidget);
      await tester.tap(lastTile);
      await frames(tester);
      expect(find.byType(DetailPage), findsOneWidget);
      expect(store.selectedAnime?.id, '20');
      // The native portal is disabled in this layout test.
      store.navigationFailed();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Android and iOS use the same header and floating glass tabs', (
    tester,
  ) async {
    final geometry = <TargetPlatform, List<Rect>>{};
    try {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = platform;
        await launch(tester);
        geometry[platform] = [
          tester.getRect(
            find.descendant(
              of: find.byType(GlassLargeTitle),
              matching: find.text('探索'),
            ),
          ),
          tester.getRect(find.byType(GlassTabBar)),
          tester.getRect(find.byType(AccountAvatar).hitTestable()),
        ];
        await tester.pumpWidget(const SizedBox.shrink());
        await frames(tester);
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    expect(geometry[TargetPlatform.android], geometry[TargetPlatform.iOS]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account opens as the same rounded large glass sheet', (
    tester,
  ) async {
    final store = await launch(tester);
    await tester.tap(find.byType(AccountAvatar).hitTestable());
    await frames(tester);
    expect(
      find.descendant(
        of: find.byType(AccountPage),
        matching: find.text(store.t('me')),
      ),
      findsOneWidget,
    );
    expect(find.text(store.t('localProfile')), findsOneWidget);
    expect(find.text(store.t('connectAccount')), findsOneWidget);
    expect(find.text(store.t('openOfficial')), findsNothing);
    expect(find.text(store.t('logout')), findsNothing);
    expect(find.text(store.t('syncAccount')), findsNothing);
    expect(find.text(store.t('favorites')), findsOneWidget);
    expect(find.text(store.t('manageAccount')), findsNothing);
    expect(find.text(store.t('history')), findsNothing);
    expect(find.byType(GlassModalSheet), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(store.t('close')));
    await frames(tester);
    expect(find.byType(GlassModalSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest account keeps the original login entry and hides logout', (
    tester,
  ) async {
    final store = await launch(tester);
    final portal = FakePortal();
    await store.attach(portal);
    await tester.tap(find.byType(AccountAvatar).hitTestable());
    await frames(tester);
    expect(find.text(store.t('connectAccount')), findsOneWidget);
    expect(find.text(store.t('logout')), findsNothing);
    expect(find.text(store.t('openOfficial')), findsNothing);
    await tester.tap(find.text(store.t('connectAccount')));
    await frames(tester);
    expect(find.byType(GlassModalSheet), findsNothing);
    expect(store.browserVisible, isTrue);
    expect(portal.visited.last, OfficialSite.home.resolve('mygather.php'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'history tab distinguishes guest and synced empty states and resumes the cloud episode',
    (tester) async {
      final store = await launch(tester);
      store.catalog = const Catalog(
        items: [
          Anime(
            id: '10',
            title: 'Catalog Anime',
            cover: 'https://p2.bahamut.com.tw/10.jpg',
          ),
        ],
      );
      final tabs = find.byType(GlassTabBar);
      final tabBar = tester.widget<GlassTabBar>(tabs);
      expect(tabBar.tabs.length, 4);
      expect(tabBar.searchConfig, isNotNull);
      await tester.tap(
        find.descendant(of: tabs, matching: find.text(store.t('watchHistory'))),
      );
      await frames(tester);
      expect(store.tab, 3);
      expect(find.text(store.t('historyHint')), findsOneWidget);
      expect(find.text(store.t('connectAccount')), findsOneWidget);
      final portal = FakePortal();
      await store.attach(portal);
      store.updateNavigation(
        OfficialSite.home.resolve('mygather.php'),
        canGoBack: false,
      );
      Future<void> synced(List<Map<String, dynamic>> history) async {
        (store.accountApi as FakeAccountApi).accountLoader = () async => {
          'profile': {'id': 'fixture-user', 'displayName': '測試帳號'},
          'favorites': [],
          'history': history,
        };
        await store.syncAccount();
        await frames(tester);
      }

      await synced([]);
      expect(find.text(store.t('noHistory')), findsOneWidget);
      expect(find.text(store.t('historyHint')), findsNothing);
      expect(find.text(store.t('syncAccount')), findsNothing);
      final before = (store.accountApi as FakeAccountApi).accountReads;
      final scripts = portal.scripts.length;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
      await frames(tester);
      expect(
        (store.accountApi as FakeAccountApi).accountReads,
        greaterThan(before),
      );
      expect(portal.scripts.length, scripts);
      await synced([
        {
          'anime': {
            'id': '10',
            'title': 'Cloud History Anime',
            'cover': 'https://p2.bahamut.com.tw/10.jpg',
            'latestVideoId': '21',
            'sections': [],
          },
          'videoId': '20',
          'episodeLabel': '1',
          'progress': .4,
          'progressLabel': '08:00',
        },
      ]);
      expect(store.history.length, 1);
      expect(find.text('Cloud History Anime'), findsOneWidget);
      expect(find.text('08:00'), findsOneWidget);
      expect(
        tester.getSize(find.byType(GlassProgressIndicator)).width,
        greaterThan(80),
      );
      final navigations = portal.visited.length;
      await tester.tap(find.byKey(const ValueKey('history-play-10')));
      await frames(tester);
      expect(portal.visited.length, navigations);
      expect(store.nativeHttpPlayback!.videoId, '20');
      expect(store.needsOfficialPortal, isFalse);
      expect(tester.takeException(), isNull);
      store.detach(portal);
    },
  );

  testWidgets(
    'tab pages slide in the selected direction and keep one tab bar',
    (tester) async {
      final store = await launch(tester);
      final bar = tester.state(find.byType(GlassTabBar));
      store.selectTab(4);
      await tester.pump();
      final position = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!
          .position;
      final moving = find.byKey(const ValueKey('tab-page-transition'));
      expect(
        tester.widget<Transform>(moving).transform.storage[12],
        greaterThan(0),
      );
      await tester.pump(const Duration(milliseconds: 100));
      final midway = tester.widget<Transform>(moving).transform.storage[12];
      expect(midway, greaterThan(0));
      expect(midway, lessThan(24));
      await frames(tester);
      expect(
        tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!
            .position,
        same(position),
      );
      store.selectTab(0);
      await tester.pump();
      expect(
        tester.widget<Transform>(moving).transform.storage[12],
        lessThan(0),
      );
      await frames(tester);
      expect(tester.widget<Transform>(moving).transform.storage[12], 0);
      expect(tester.state(find.byType(GlassTabBar)), same(bar));
      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'library uses the shared waterfall and favorites retain account filtering',
    (tester) async {
      final store = await launch(tester);
      store.catalog = Catalog(
        items: [
          for (var index = 1; index <= 20; index++)
            Anime(
              id: '$index',
              title: 'Library Anime $index',
              cover: 'https://p2.bahamut.com.tw/$index.jpg',
              sections: [index.isEven ? 'season' : 'hot'],
            ),
        ],
      );
      store.favorites = [
        const Anime(
          id: '99',
          title: 'Account Only Anime',
          cover: 'https://p2.bahamut.com.tw/99.jpg',
        ),
      ];
      store.accountSynced = true;
      store.selectTab(2);
      await frames(tester);
      expect(find.byKey(const ValueKey('library-waterfall')), findsOneWidget);
      final first = tester.getRect(find.byKey(const ValueKey('library-1')));
      final second = tester.getRect(find.byKey(const ValueKey('library-2')));
      expect(first.top, second.top);
      expect(first.left, lessThan(second.left));
      await tester.tap(find.text(store.t('favorites')).first);
      await frames(tester);
      expect(find.text('Account Only Anime'), findsOneWidget);
      expect(find.text('Library Anime 1'), findsNothing);
      await tester.tap(find.text('Account Only Anime'));
      await frames(tester);
      expect(store.selectedAnime?.id, '99');
      store.navigationFailed();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reselecting any bottom tab scrolls its current page to the top',
    (tester) async {
      final store = await launch(tester);
      final day =
          DateTime.now().toUtc().add(const Duration(hours: 8)).weekday % 7;
      store.catalog = Catalog(
        items: [
          for (var index = 1; index <= 40; index++)
            Anime(
              id: '$index',
              title: 'Scrolling Anime $index',
              cover: 'https://p2.bahamut.com.tw/$index.jpg',
              sections: const ['hot', 'season'],
              updateDay: day,
            ),
        ],
      );
      store.history = [
        for (final anime in store.catalog.items)
          WatchEntry.fromJson({
            'anime': anime.toJson(),
            'videoId': '${100 + int.parse(anime.id)}',
            'episodeLabel': '1',
          }),
      ];
      store.accountSynced = true;
      final labels = ['explore', 'schedule', 'library', 'watchHistory'];
      for (var index = 0; index < labels.length; index++) {
        store.selectTab(index);
        await frames(tester);
        final view = find.byType(CustomScrollView);
        await tester.drag(view, const Offset(0, -500));
        await frames(tester);
        final controller = tester.widget<CustomScrollView>(view).controller!;
        expect(controller.offset, greaterThan(0), reason: labels[index]);
        await tester.tap(
          find
              .descendant(
                of: find.byType(GlassTabBar),
                matching: find.text(store.t(labels[index])),
              )
              .hitTestable()
              .first,
        );
        await frames(tester);
        expect(controller.offset, closeTo(0, .1), reason: labels[index]);
      }
      // The separate iOS 26 search orb morphs into the search tab.
      await tester.tap(find.byKey(const ValueKey('pill-collapsed')));
      await frames(tester);
      expect(store.tab, 4);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'home uses a poster carousel and opens an episode timeline distinct from library season posters',
    (tester) async {
      final store = await launch(tester);
      store.catalog = const Catalog(
        items: [
          Anime(
            id: '1',
            title: 'First Seasonal Show',
            cover: 'https://p2.bahamut.com.tw/episode-1.jpg',
            poster: 'https://p2.bahamut.com.tw/poster-1.jpg',
            latestVideoId: '101',
            sections: ['season'],
            updateDate: '2026-11-06',
            updateTime: '10:00',
          ),
          Anime(
            id: '2',
            title: 'Second Seasonal Show',
            cover: 'https://p2.bahamut.com.tw/episode-2.jpg',
            poster: 'https://p2.bahamut.com.tw/poster-2.jpg',
            latestVideoId: '102',
            sections: ['season'],
            updateDate: '2026-11-05',
            updateTime: '09:00',
          ),
          Anime(
            id: '3',
            title: 'Promoted Popular Show',
            cover: 'https://p2.bahamut.com.tw/episode-3.jpg',
            poster: 'https://p2.bahamut.com.tw/poster-3.jpg',
            sections: ['hot'],
          ),
        ],
      );
      store.selectTab(0);
      await frames(tester);
      final carousel = find.byKey(const ValueKey('home-featured-carousel'));
      final pages = tester.widget<PageView>(
        find.descendant(of: carousel, matching: find.byType(PageView)),
      );
      expect(pages.childrenDelegate.estimatedChildCount, 3);
      final heroArt = tester.widgetList<Artwork>(
        find.descendant(
          of: find.byKey(const ValueKey('featured-1')),
          matching: find.byType(Artwork),
        ),
      );
      expect(heroArt, isNotEmpty);
      expect(
        heroArt.every((art) => art.url == store.catalog.items.first.poster),
        isTrue,
      );
      await tester.drag(carousel, const Offset(-280, 0));
      await frames(tester);
      expect(pages.controller!.page, greaterThan(.5));
      final heading = find.descendant(
        of: find.byType(SectionHeading),
        matching: find.text(store.t('recentUpdates')),
      );
      await Scrollable.ensureVisible(tester.element(heading), alignment: .35);
      await frames(tester);
      await tester.tap(
        find.descendant(
          of: find.ancestor(of: heading, matching: find.byType(SectionHeading)),
          matching: find.byType(CupertinoButton),
        ),
      );
      await frames(tester);
      expect(find.byType(SeasonalPage), findsOneWidget);
      expect(store.tab, 0);
      expect(find.text('11/06 週五'), findsOneWidget);
      final timelineImage = find.descendant(
        of: find.byKey(const ValueKey('timeline-1')),
        matching: find.byType(Artwork),
      );
      expect(
        tester.widget<Artwork>(timelineImage).url,
        store.catalog.items.first.cover,
      );
      final imageRect = tester.getRect(timelineImage);
      expect(imageRect.width / imageRect.height, closeTo(16 / 9, .01));
      await tester.tap(find.bySemanticsLabel(store.t('back')));
      await frames(tester);
      store.selectTab(2, filter: 'season');
      await frames(tester);
      final poster = find.descendant(
        of: find.byKey(const ValueKey('library-1')),
        matching: find.byType(Artwork),
      );
      expect(
        tester.widget<Artwork>(poster).url,
        store.catalog.items.first.poster,
      );
      expect(
        tester.getRect(poster).width / tester.getRect(poster).height,
        closeTo(.72, .01),
      );
      store.selectTab(0);
      await frames(tester);
      await Scrollable.ensureVisible(tester.element(heading), alignment: .35);
      await frames(tester);
      await tester.tap(
        find.descendant(
          of: find.ancestor(of: heading, matching: find.byType(SectionHeading)),
          matching: find.byType(CupertinoButton),
        ),
      );
      await frames(tester);
      await tester.tap(find.byKey(const ValueKey('timeline-1')));
      await frames(tester);
      expect(find.byType(DetailPage), findsOneWidget);
      await tester.tap(find.text(store.t('play')));
      await frames(tester);
      expect(find.byType(DetailPage), findsNothing);
      expect(find.byType(SeasonalPage), findsNothing);
      expect(store.playingVideoId, '101');
      expect(store.browserVisible, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'home curated hybrid carousel deduplicates below-the-fold sections and opens CollectionPage',
    (tester) async {
      final store = await launch(tester);
      store.catalog = const Catalog(
        fetchedAt: '2026-11-26T00:00:00Z',
        seasonalPopularIds: ['12', '11'],
        items: [
          Anime(
            id: '11',
            title: 'Latest Update Show',
            cover: 'https://p2.bahamut.com.tw/ep-11.jpg',
            latestVideoId: '211',
            episodeLabel: '第20集',
            updateDate: '2026-11-26',
            updateTime: '01:15',
            sections: ['season'],
          ),
          Anime(
            id: '12',
            title: 'Seasonal Popular #1',
            cover: 'https://p2.bahamut.com.tw/ep-12.jpg',
            poster: 'https://p2.bahamut.com.tw/poster-12.jpg',
            latestVideoId: '212',
            episodeLabel: '第8集',
            updateDate: '2026-11-22',
            updateTime: '01:00',
            views: '192334',
            sections: ['season'],
          ),
          Anime(
            id: '21',
            title: '劇場版 新上架大作',
            cover: 'https://p2.bahamut.com.tw/poster-21.jpg',
            poster: 'https://p2.bahamut.com.tw/poster-21.jpg',
            episodeLabel: '共 1 集',
            addedDate: '11/24',
            sections: ['new'],
          ),
          Anime(
            id: '22',
            title: '新上架補番作品',
            cover: 'https://p2.bahamut.com.tw/poster-22.jpg',
            poster: 'https://p2.bahamut.com.tw/poster-22.jpg',
            episodeLabel: '共 13 集',
            addedDate: '11/25',
            sections: ['new'],
          ),
          Anime(
            id: '31',
            title: 'Popular Evergreen',
            cover: 'https://p2.bahamut.com.tw/poster-31.jpg',
            poster: 'https://p2.bahamut.com.tw/poster-31.jpg',
            episodeLabel: '共 12 集',
            sections: ['hot'],
          ),
        ],
        collections: [
          AnimeCollection(
            id: 'topic-1',
            title: '音樂特輯',
            items: [
              Anime(
                id: '41',
                title: '孤獨搖滾！',
                cover: 'https://p2.bahamut.com.tw/poster-41.jpg',
                poster: 'https://p2.bahamut.com.tw/poster-41.jpg',
                episodeLabel: '共 12 集',
              ),
              Anime(
                id: '42',
                title: 'K-ON！',
                cover: 'https://p2.bahamut.com.tw/poster-42.jpg',
                poster: 'https://p2.bahamut.com.tw/poster-42.jpg',
                episodeLabel: '共 14 集',
              ),
            ],
          ),
          AnimeCollection(
            id: 'topic-2',
            title: '競速特輯',
            items: [
              Anime(
                id: '43',
                title: '強風吹拂',
                cover: 'https://p2.bahamut.com.tw/poster-43.jpg',
                poster: 'https://p2.bahamut.com.tw/poster-43.jpg',
                episodeLabel: '共 23 集',
              ),
            ],
          ),
          AnimeCollection(
            id: 'expiring-3',
            title: '12月份授權到期節目',
            expiring: true,
            items: [
              Anime(
                id: '51',
                title: '櫻花莊的寵物女孩',
                cover: 'https://p2.bahamut.com.tw/poster-51.jpg',
                poster: 'https://p2.bahamut.com.tw/poster-51.jpg',
                episodeLabel: '共 24 集',
              ),
            ],
          ),
        ],
      );
      store.selectTab(0);
      await frames(tester);

      final carousel = find.byKey(const ValueKey('home-featured-carousel'));
      final pages = tester.widget<PageView>(
        find.descendant(of: carousel, matching: find.byType(PageView)),
      );
      expect(pages.childrenDelegate.estimatedChildCount, 4);
      expect(find.byKey(const ValueKey('featured-12')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('featured-carousel-indicators')),
        findsOneWidget,
      );

      Future<void> reveal(Finder target) async {
        for (var step = 0; step < 15 && target.evaluate().isEmpty; step++) {
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -320),
          );
          await frames(tester);
        }
        expect(target, findsOneWidget);
        await Scrollable.ensureVisible(tester.element(target), alignment: .4);
        await frames(tester);
      }

      // Recent updates deduplicates item 12 (shown in Hero) and shows item 11.
      await reveal(find.byKey(const ValueKey('recent-11')));
      expect(find.byKey(const ValueKey('recent-12')), findsNothing);

      // Newly added rail deduplicates movie 21 (shown in Hero) and shows 22.
      final newAddedRail = find.byKey(const ValueKey('home-new-added-rail'));
      await reveal(newAddedRail);
      expect(
        find.descendant(of: newAddedRail, matching: find.text('新上架補番作品')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: newAddedRail, matching: find.text('劇場版 新上架大作')),
        findsNothing,
      );

      // Curated topics rail skips topic-1 (featured in Hero) and opens CollectionPage on tap.
      final topicCard = find.byKey(const ValueKey('home-topic-topic-2'));
      await reveal(topicCard);
      expect(find.byKey(const ValueKey('home-topic-topic-1')), findsNothing);
      await tester.tap(topicCard);
      await frames(tester);
      expect(find.byType(CollectionPage), findsOneWidget);
      expect(find.text('強風吹拂'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel(store.t('back')));
      await frames(tester);
      expect(find.byType(CollectionPage), findsNothing);

      // Popular entry jumps to Library hot filter instead of rendering a waterfall on Home.
      expect(find.byKey(const ValueKey('popular-waterfall')), findsNothing);
      final popularEntry = find.byKey(const ValueKey('home-popular-entry'));
      await reveal(popularEntry);
      await tester.tap(popularEntry);
      await frames(tester);
      expect(store.tab, 2);
      expect(store.libraryFilter, 'hot');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'signed-in account is inert with logout below its portrait and username',
    (tester) async {
      final store = await launch(tester);
      final portal = FakePortal();
      await store.attach(portal);
      store.updateNavigation(
        OfficialSite.home.resolve('mygather.php'),
        canGoBack: false,
      );
      (store.accountApi as FakeAccountApi).accountLoader = () async => {
        'profile': {
          'id': 'fixture-user',
          'displayName': '測試暱稱',
          'avatar':
              'https://avatar2.bahamut.com.tw/avataruserpic/f/i/fixture-user/fixture-user.png',
        },
        'favorites': [],
        'history': [],
      };
      await store.syncAccount();
      await frames(tester);
      final portrait = tester.widget<AccountPortrait>(
        find.descendant(
          of: find.byType(AccountAvatar).hitTestable(),
          matching: find.byType(AccountPortrait),
        ),
      );
      expect(portrait.profile?.id, 'fixture-user');
      await tester.tap(find.byType(AccountAvatar).hitTestable());
      await frames(tester);
      expect(find.text('測試暱稱'), findsOneWidget);
      expect(find.text('@fixture-user'), findsOneWidget);
      expect(find.text(store.t('localProfile')), findsNothing);
      expect(find.text(store.t('connectAccount')), findsNothing);
      expect(find.text(store.t('openOfficial')), findsNothing);
      final logout = find.text(store.t('logout'));
      final sheetPortrait = find.descendant(
        of: find.byType(GlassModalSheet),
        matching: find.byType(AccountPortrait),
      );
      expect(logout, findsOneWidget);
      expect(
        tester.getTopLeft(logout).dy,
        greaterThan(tester.getBottomLeft(sheetPortrait).dy),
      );
      expect(
        tester.getTopLeft(logout).dy,
        greaterThan(tester.getBottomLeft(find.text('@fixture-user')).dy),
      );
      final navigations = portal.visited.length;
      final request = store.operation.id;
      await tester.tap(find.text('測試暱稱'));
      await tester.tap(find.text('@fixture-user'));
      await tester.tap(sheetPortrait);
      await frames(tester);
      expect(find.byType(GlassModalSheet), findsOneWidget);
      expect(store.operation.id, request);
      expect(portal.visited.length, navigations);
      expect(store.accountProfile?.id, 'fixture-user');
      final pendingLogout = Completer<void>();
      final api = store.accountApi as FakeAccountApi;
      api.logoutHandler = () => pendingLogout.future;
      await tester.tap(logout);
      await frames(tester);
      // Destructive confirmation dialog guards against accidental logout.
      expect(find.byType(GlassAlert), findsOneWidget);
      expect(api.logoutCalls, 0);
      await tester.tap(
        find.descendant(
          of: find.byType(GlassAlert),
          matching: find.text(store.t('cancel')),
        ),
      );
      await frames(tester);
      expect(api.logoutCalls, 0);
      expect(store.accountProfile?.id, 'fixture-user');
      await tester.tap(logout);
      await frames(tester);
      await tester.tap(
        find
            .descendant(
              of: find.byType(GlassAlert),
              matching: find.text(store.t('logout')),
            )
            .last,
      );
      await frames(tester);
      expect(api.logoutCalls, 1);
      expect(portal.visited.length, navigations);
      expect(store.loggingOut, isTrue);
      expect(find.text('測試暱稱'), findsNothing);
      pendingLogout.complete();
      await frames(tester);
      expect(find.text('測試暱稱'), findsNothing);
      expect(find.text('@fixture-user'), findsNothing);
      expect(find.text(store.t('localProfile')), findsOneWidget);
      expect(find.text(store.t('connectAccount')), findsOneWidget);
      expect(find.text(store.t('logout')), findsNothing);
      expect(find.byType(GlassModalSheet), findsOneWidget);
      expect(store.loggingOut, isFalse);
      await tester.tap(find.text(store.t('connectAccount')));
      await frames(tester);
      expect(store.browserVisible, isTrue);
      expect(portal.visited.last, OfficialSite.home.resolve('mygather.php'));
      expect(find.byType(GlassModalSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed logout reports the error after clearing local account data',
    (tester) async {
      final store = await launch(tester);
      final portal = FakePortal();
      await store.attach(portal);
      (store.accountApi as FakeAccountApi).logoutHandler = () async {
        throw const CommunityException('network');
      };
      store.accountProfile = const AccountProfile(
        id: 'fixture-user',
        displayName: '測試暱稱',
      );
      await tester.tap(find.byType(AccountAvatar).hitTestable());
      await frames(tester);
      expect(find.text(store.t('connectAccount')), findsNothing);
      await tester.tap(find.text(store.t('logout')));
      await frames(tester);
      expect(find.byType(GlassAlert), findsOneWidget);
      await tester.tap(
        find
            .descendant(
              of: find.byType(GlassAlert),
              matching: find.text(store.t('logout')),
            )
            .last,
      );
      await frames(tester);
      expect(find.text(store.t('logoutFailed')), findsOneWidget);
      expect(store.accountProfile, isNull);
      expect(store.hasAccount, isFalse);
      expect(find.byType(CupertinoAlertDialog), findsNothing);
      expect(find.byType(GlassAlert), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(GlassAlert),
          matching: find.text(store.t('close')),
        ),
      );
      await frames(tester);
      expect(find.text(store.t('connectAccount')), findsOneWidget);
      expect(find.text(store.t('logout')), findsNothing);
      expect(store.hasAccount, isFalse);
      expect(portal.visited, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the entire playback page is native and controls follow the current official episode',
    (tester) async {
      final store = await launch(tester);
      store.accountProfile = const AccountProfile(
        id: 'reader',
        displayName: '讀者',
      );
      final portal = FakePortal()
        ..communityResponse = {
          'ok': true,
          'messageId': '123',
          'total': 0,
          'nextPage': 0,
          'comments': <Json>[],
        };
      await store.attach(portal);
      const anime = Anime(
        id: '10',
        title: 'Test Anime',
        cover: 'https://p2.bahamut.com.tw/10.jpg',
        latestVideoId: '20',
      );
      await playFixture(
        store,
        anime,
        onCommand: (action, value) =>
            portal.recordPlayerCommand(store.operation.id, action, value),
      );
      store.playerDetail = AnimeDetail.fromJson({
        'title': 'Test Anime',
        'description': 'Synopsis',
        'episodes': [
          {'id': '20', 'label': '1'},
          {'id': '21', 'label': '2'},
        ],
        'metadata': [
          {'label': 'Studio', 'value': 'Test'},
        ],
      });
      Navigator.of(tester.element(find.byType(AppRoot))).push(
        CupertinoPageRoute<void>(
          builder: (_) => PlayerPage(
            store: store,
            video: const ColoredBox(
              key: ValueKey('test-video-surface'),
              color: Colors.black,
            ),
          ),
        ),
      );
      await frames(tester);
      Future<void> state(String phase) => Future<void>.sync(
        () => store.updateNativePlayback(
          store.operation.id,
          PlaybackState.fromJson({
            'type': 'player-state',
            'requestId': store.operation.id,
            'id': '10',
            'videoId': '20',
            'phase': phase,
            'surfaceReady': true,
            'paused': false,
            'buffering': false,
            'ended': false,
            'muted': false,
            'position': 37,
            'duration': 1200,
            'buffered': 90,
            'rate': 1,
          }),
        ),
      );
      await state('content');
      await frames(tester);
      expect(find.byKey(const ValueKey('player-inline-close')), findsOneWidget);
      expect(find.text(store.t('episodes')), findsOneWidget);
      expect(find.text('Test Anime'), findsOneWidget);
      final video = tester.getRect(
        find.byKey(const ValueKey('test-video-surface')),
      );
      expect(video.width / video.height, closeTo(16 / 9, .001));
      final danmakuButton = tester.getRect(
        find.byKey(const ValueKey('player-danmaku-button')),
      );
      expect(danmakuButton.top, greaterThan(video.bottom));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('player-danmaku-send'))).dy,
        greaterThan(video.bottom),
      );
      await tester.tap(find.byKey(const ValueKey('player-danmaku-send')));
      await frames(tester);
      expect(find.byKey(const ValueKey('danmaku-composer')), findsOneWidget);
      expect(find.byKey(const ValueKey('community-input-60')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('community-input-60')),
        '測試彈幕',
      );
      await frames(tester);
      await tester.tap(find.byIcon(CupertinoIcons.arrow_up_circle_fill));
      await frames(tester);
      expect(store.nativeHttpPlayback!.danmaku.single.text, '測試彈幕');
      expect(portal.communityRequests, isEmpty);
      expect(find.text('測試彈幕'), findsNothing);
      await tester.tap(find.bySemanticsLabel(store.t('close')).last);
      await frames(tester);
      await tester.tap(find.byKey(const ValueKey('player-danmaku-button')));
      await frames(tester);
      expect(store.danmakuSettings.enabled, isFalse);
      expect(find.byKey(const ValueKey('player-danmaku-send')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('player-danmaku-button')));
      await frames(tester);
      expect(store.danmakuSettings.enabled, isTrue);
      expect(find.byKey(const ValueKey('player-danmaku-send')), findsOneWidget);
      expect(find.byKey(const ValueKey('synopsis-section')), findsOneWidget);
      await tester.tap(find.text(store.t('playerTabComments')));
      await frames(tester);
      expect(
        find.byKey(const ValueKey('compact-comments-preview')),
        findsOneWidget,
      );
      await tester.tap(find.text(store.t('playerTabDetails')));
      await frames(tester);
      expect(find.byKey(const ValueKey('synopsis-section')), findsOneWidget);
      if (find.bySemanticsLabel(store.t('pausePlayback')).hitTestable().evaluate().isEmpty) {
        await tester.tapAt(Offset(video.left + video.width * .22, video.center.dy));
        await frames(tester);
      }
      await tester.tap(find.bySemanticsLabel(store.t('pausePlayback')));
      expect(portal.scripts.last, contains('"pause"'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await frames(tester);
      expect(portal.scripts.last, contains('"pause"'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await frames(tester);
      expect(store.applicationActive, isFalse);
      expect(portal.scripts.last, contains('"pause"'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await frames(tester);
      expect(store.applicationActive, isTrue);
      expect(portal.scripts.last, contains('"pause"'));
      await state('advertisement');
      await frames(tester);
      final before = portal.scripts.length;
      await tester.tap(find.bySemanticsLabel(store.t('forwardTen')));
      expect(portal.scripts.length, before);
      final controlBar = tester.getRect(
        find.byKey(const ValueKey('video-glass-controls')),
      );
      expect(video.contains(controlBar.topLeft), isTrue);
      expect(video.contains(controlBar.bottomRight), isTrue);
      await state('error');
      await frames(tester);
      expect(find.byKey(const ValueKey('video-glass-controls')), findsNothing);
      expect(find.text(store.t('playerPlaybackError')), findsOneWidget);
      expect(find.text(store.t('retry')), findsOneWidget);
      await state('advertisement');
      await frames(tester);
      await tester.tap(find.bySemanticsLabel(store.t('fullScreen')));
      await frames(tester);
      expect(store.playerFullscreen, isTrue);
      expect(find.byKey(const ValueKey('test-video-surface')), findsOneWidget);
      final fullVideo = tester.getRect(
        find.byKey(const ValueKey('test-video-surface')),
      );
      final fullControlBar = tester.getRect(
        find.byKey(const ValueKey('video-glass-controls')),
      );
      final centerControls = tester.getRect(
        find.byKey(const ValueKey('player-center-controls')),
      );
      final topActionsCapsule = tester.getRect(
        find.byKey(const ValueKey('player-top-actions-capsule')),
      );
      expect(fullVideo.contains(fullControlBar.topLeft), isTrue);
      expect(fullVideo.contains(fullControlBar.bottomRight), isTrue);
      expect(fullVideo.contains(centerControls.topLeft), isTrue);
      expect(fullVideo.contains(centerControls.bottomRight), isTrue);
      expect(fullVideo.contains(topActionsCapsule.topLeft), isTrue);
      expect(fullVideo.contains(topActionsCapsule.bottomRight), isTrue);
      expect(fullControlBar.height, lessThanOrEqualTo(68));
      expect(
        tester.getSize(find.bySemanticsLabel(store.t('pausePlayback'))).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        fullVideo.contains(
          tester.getCenter(find.byKey(const ValueKey('player-danmaku-button'))),
        ),
        isTrue,
      );
      tester.view.physicalSize = const Size(850, 400);
      await frames(tester);
      expect(find.byKey(const ValueKey('player-danmaku-send')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('player-danmaku-button')));
      await frames(tester);
      expect(find.byKey(const ValueKey('player-danmaku-send')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('player-danmaku-button')));
      await frames(tester);
      await tester.tap(find.byKey(const ValueKey('player-danmaku-send')));
      await frames(tester);
      expect(find.byKey(const ValueKey('danmaku-composer')), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      await frames(tester);
      expect(find.byKey(const ValueKey('community-input-60')), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await frames(tester);
      await tester.tap(find.bySemanticsLabel(store.t('close')).last);
      tester.view.physicalSize = const Size(400, 850);
      await frames(tester);
      await store.dismissBrowser();
      await frames(tester);
      expect(store.playerFullscreen, isFalse);
      expect(store.browserVisible, isTrue);
      await tester.tap(find.text('2'));
      await frames(tester);
      expect(store.nativeHttpPlayback!.videoId, '21');
      expect(store.playingVideoId, '21');
      expect(store.needsOfficialPortal, isFalse);
      expect(portal.visited, isEmpty);
      expect(store.playerDetail!.episodes.length, 2);
      expect(tester.takeException(), isNull);
      store.detach(portal);
    },
  );
  testWidgets('DLNA menu handles no receivers, manual search and fullscreen', (
    tester,
  ) async {
    final store = await launch(tester);
    await playFixture(
      store,
      const Anime(id: '10', title: 'Sample', cover: '', latestVideoId: '20'),
    );
    store.playback.value = const PlaybackState(
      phase: PlaybackPhase.advertisement,
      surfaceReady: true,
      duration: 30,
    );
    Navigator.of(tester.element(find.byType(AppRoot))).push(
      CupertinoPageRoute<void>(
        builder: (_) =>
            PlayerPage(store: store, video: const SizedBox.expand()),
      ),
    );
    await frames(tester);
    final button = find.byKey(const ValueKey('player-cast'));
    expect(button, findsNothing);
    store.playback.value = const PlaybackState(
      phase: PlaybackPhase.content,
      surfaceReady: true,
      buffering: false,
      duration: 1200,
    );
    await frames(tester);
    await tester.tap(button);
    await frames(tester);
    expect(find.text(store.t('castRetry')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dlna-search')));
    await frames(tester);
    await tester.tap(find.byKey(const ValueKey('dlna-manual')));
    await frames(tester);
    expect(
      tester
          .widget<GlassTextField>(find.byKey(const ValueKey('dlna-ip')))
          .keyboardType,
      TextInputType.url,
    );
    final input = find.descendant(
      of: find.byKey(const ValueKey('dlna-ip')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(input, '8.8.8.8');
    await tester.tap(find.text(store.t('search')).last);
    await frames(tester);
    expect(find.text(store.t('castInvalidIp')), findsOneWidget);
    await tester.enterText(input, '192.168.1.6');
    await tester.tap(find.text(store.t('search')).last);
    await frames(tester);
    expect(find.text(store.t('castNotFound')), findsOneWidget);
    await tester.tap(find.text(store.t('cancel')));
    await frames(tester);
    store.playback.value = const PlaybackState(
      phase: PlaybackPhase.content,
      surfaceReady: true,
      buffering: false,
      duration: 1200,
      castDevice: 'Living Room',
    );
    tester.view.physicalSize = const Size(700, 350);
    store.setPlayerFullscreen(true);
    await frames(tester);
    expect(find.textContaining('Living Room'), findsOneWidget);
    expect(find.byKey(const ValueKey('player-danmaku-button')), findsNothing);
    expect(find.byKey(const ValueKey('player-mute-button')), findsNothing);
    expect(
      find.byKey(const ValueKey('player-bottom-actions-capsule')),
      findsNothing,
    );
    await tester.tap(button);
    await frames(tester);
    expect(find.byKey(const ValueKey('dlna-stop')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dlna-stop')));
    await frames(tester);
    // Unmounting an open DLNA menu must release the menu-hold counter so
    // fullscreen controls can still hide cleanly.
    store.playback.value = const PlaybackState(
      phase: PlaybackPhase.content,
      surfaceReady: true,
      paused: false,
      buffering: false,
      duration: 1200,
    );
    await frames(tester);
    await tester.tap(button);
    await frames(tester);
    store.playback.value = const PlaybackState(
      phase: PlaybackPhase.content,
      surfaceReady: true,
      paused: true,
      buffering: false,
      ended: true,
      duration: 1200,
    );
    await frames(tester);
    store.playback.value = const PlaybackState(
      phase: PlaybackPhase.content,
      surfaceReady: true,
      paused: false,
      buffering: false,
      duration: 1200,
    );
    await frames(tester);
    await tester.tapAt(const Offset(120, 120));
    await frames(tester);
    final topFade = tester.widget<AnimatedOpacity>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('player-fullscreen-close')),
            matching: find.byType(AnimatedOpacity),
          )
          .first,
    );
    expect(topFade.opacity, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player menus remove their barrier promptly when dismissed', (
    tester,
  ) async {
    final store = await launch(tester);
    final portal = FakePortal();
    await store.attach(portal);
    await playFixture(
      store,
      const Anime(
        id: '10',
        title: 'Test Anime',
        cover: 'https://p2.bahamut.com.tw/10.jpg',
        latestVideoId: '20',
      ),

      onCommand: (action, value) =>
          portal.recordPlayerCommand(store.operation.id, action, value),
    );
    store.playback.value = const PlaybackState(
      phase: PlaybackPhase.content,
      surfaceReady: true,
      paused: true,
      duration: 1200,
      qualities: [720, 360],
    );
    Navigator.of(tester.element(find.byType(AppRoot))).push(
      CupertinoPageRoute<void>(
        builder: (_) => PlayerPage(
          store: store,
          video: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    await frames(tester);

    Future<void> expectDismissed() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.byType(CupertinoActionSheet), findsNothing);
      expect(
        find.byKey(const ValueKey('glass-settings-menu-barrier')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('player-menu-refresh')),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is ModalBarrier && widget.dismissible ||
              widget is AnimatedModalBarrier && widget.dismissible,
          description: 'dismissible popup barrier',
        ),
        findsNothing,
      );
      final commands = portal.scripts.length;
      await tester.tap(find.bySemanticsLabel(store.t('rewindTen')));
      expect(portal.scripts.length, commands + 1);
      expect(portal.scripts.last, contains('"seek"'));
    }

    Future<void> openSettings() async {
      await tester.tap(find.bySemanticsLabel(store.t('playbackSettings')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
    }

    await openSettings();
    expect(find.byKey(const ValueKey('player-menu-speed')), findsOneWidget);
    await tester.tapAt(const Offset(10, 100));
    await expectDismissed();

    await openSettings();
    await tester.tap(find.byKey(const ValueKey('player-menu-speed')));
    await frames(tester);
    expect(find.byKey(const ValueKey('player-speed-1.5')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('player-speed-1.0')),
        matching: find.byIcon(CupertinoIcons.checkmark),
      ),
      findsOneWidget,
    );
    await tester.tapAt(const Offset(10, 100));
    await expectDismissed();

    await openSettings();
    await tester.tap(find.byKey(const ValueKey('player-menu-quality')));
    await frames(tester);
    expect(find.byKey(const ValueKey('player-quality-360')), findsOneWidget);
    await tester.tap(find.text('360p'));
    expect(portal.scripts.last, contains('"quality",360.0'));
    await expectDismissed();

    await openSettings();
    await tester.binding.handlePopRoute();
    await expectDismissed();

    await tester.tap(find.bySemanticsLabel(store.t('playbackSettings')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.binding.handlePopRoute();
    await expectDismissed();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'iOS player panels remove their barrier promptly when dismissed',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        final store = await launch(tester);
        final portal = FakePortal();
        await store.attach(portal);
        await playFixture(
          store,
          const Anime(
            id: '10',
            title: 'Test Anime',
            cover: 'https://p2.bahamut.com.tw/10.jpg',
            latestVideoId: '20',
          ),

          onCommand: (action, value) =>
              portal.recordPlayerCommand(store.operation.id, action, value),
        );
        store.playback.value = const PlaybackState(
          phase: PlaybackPhase.content,
          surfaceReady: true,
          paused: true,
          duration: 1200,
          hasDanmaku: true,
        );
        Navigator.of(tester.element(find.byType(AppRoot))).push(
          CupertinoPageRoute<void>(
            builder: (_) => PlayerPage(
              store: store,
              video: const ColoredBox(color: Colors.black),
            ),
          ),
        );
        await frames(tester);

        showDanmakuPanel(tester.element(find.byType(PlayerPage)), store);
        await frames(tester);
        expect(find.byKey(const ValueKey('danmaku-panel')), findsOneWidget);
        await tester.tap(find.bySemanticsLabel(store.t('close')).last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(find.byKey(const ValueKey('danmaku-panel')), findsNothing);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is ModalBarrier && widget.dismissible ||
                widget is AnimatedModalBarrier && widget.dismissible,
            description: 'dismissible player panel barrier',
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        store.detach(portal);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'double tap toggles unlocked portrait and fullscreen content',
    (tester) async {
      final store = await launch(tester);
      final portal = FakePortal();
      await store.attach(portal);
      await playFixture(
        store,
        const Anime(
          id: '10',
          title: 'Test Anime',
          cover: 'https://p2.bahamut.com.tw/10.jpg',
          latestVideoId: '20',
        ),

        onCommand: (action, value) =>
            portal.recordPlayerCommand(store.operation.id, action, value),
      );
      Navigator.of(tester.element(find.byType(AppRoot))).push(
        CupertinoPageRoute<void>(
          builder: (_) => PlayerPage(
            store: store,
            video: const ColoredBox(
              key: ValueKey('test-video-surface'),
              color: Colors.black,
            ),
          ),
        ),
      );

      void playback({
        PlaybackPhase phase = PlaybackPhase.content,
        bool paused = false,
      }) {
        store.playback.value = PlaybackState(
          phase: phase,
          surfaceReady: true,
          paused: paused,
          duration: 1200,
        );
      }

      Future<void> doubleTapVideo() async {
        final rect = tester.getRect(
          find.byKey(const ValueKey('test-video-surface')),
        );
        final target = Offset(rect.left + rect.width * .22, rect.center.dy);
        await tester.tapAt(target);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(target);
        await frames(tester);
      }

      playback();
      await frames(tester);
      var before = portal.scripts.length;
      await doubleTapVideo();
      expect(portal.scripts.length, before + 1);
      expect(portal.scripts.last, contains('"pause"'));

      playback(paused: true);
      await frames(tester);
      before = portal.scripts.length;
      await doubleTapVideo();
      expect(portal.scripts.length, before + 1);
      expect(portal.scripts.last, contains('"play"'));

      tester.view.physicalSize = const Size(850, 400);
      playback();
      await frames(tester);
      before = portal.scripts.length;
      await doubleTapVideo();
      expect(portal.scripts.length, before);

      store.setPlayerFullscreen(true);
      await frames(tester);
      before = portal.scripts.length;
      await doubleTapVideo();
      expect(portal.scripts.length, before + 1);
      expect(portal.scripts.last, contains('"pause"'));

      playback(paused: true);
      await frames(tester);
      before = portal.scripts.length;
      await doubleTapVideo();
      expect(portal.scripts.length, before + 1);
      expect(portal.scripts.last, contains('"play"'));

      store.setPlayerLocked(true);
      await frames(tester);
      before = portal.scripts.length;
      await doubleTapVideo();
      expect(portal.scripts.length, before);

      store.setPlayerLocked(false);
      playback(phase: PlaybackPhase.advertisement);
      await frames(tester);
      before = portal.scripts.length;
      await doubleTapVideo();
      expect(portal.scripts.length, before);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'portrait and fullscreen overlay controls toggle on tap and auto-hide during playback',
    (tester) async {
      final store = await launch(tester);
      final portal = FakePortal()
        ..communityResponse = {
          'ok': true,
          'messageId': '123',
          'total': 0,
          'nextPage': 0,
          'comments': <Json>[],
        };
      await store.attach(portal);
      await playFixture(
        store,
        const Anime(
          id: '10',
          title: 'Test Anime',
          cover: 'https://p2.bahamut.com.tw/10.jpg',
          latestVideoId: '20',
        ),

        onCommand: (action, value) =>
            portal.recordPlayerCommand(store.operation.id, action, value),
      );
      var officialTaps = 0;
      Navigator.of(tester.element(find.byType(AppRoot))).push(
        CupertinoPageRoute<void>(
          builder: (_) => PlayerPage(
            store: store,
            video: GestureDetector(
              onTap: () => officialTaps++,
              child: const ColoredBox(
                key: ValueKey('test-video-surface'),
                color: Colors.black,
              ),
            ),
          ),
        ),
      );
      void playback({
        PlaybackPhase phase = PlaybackPhase.content,
        bool paused = true,
      }) {
        store.playback.value = PlaybackState(
          phase: phase,
          surfaceReady: true,
          paused: paused,
          buffering: false,
          position: 37,
          duration: 1200,
        );
      }

      playback();
      await frames(tester);
      final controls = find.byKey(const ValueKey('video-glass-controls'));
      final rewind = find.bySemanticsLabel(store.t('rewindTen'));
      final surface = find.byKey(const ValueKey('test-video-surface'));
      expect(rewind.hitTestable(), findsOneWidget);
      var video = tester.getRect(surface);
      final background = Offset(
        video.left + video.width * .22,
        video.center.dy,
      );

      tester.view.physicalSize = const Size(320, 850);
      await frames(tester);
      expect(rewind.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(400, 850);
      await frames(tester);

      // Single-tapping portrait video toggles overlay controls cleanly.
      await tester.tapAt(background);
      await frames(tester);
      expect(rewind.hitTestable(), findsNothing);
      expect(controls.hitTestable(), findsNothing);
      await tester.tapAt(background);
      await frames(tester);
      expect(rewind.hitTestable(), findsOneWidget);
      expect(controls.hitTestable(), findsOneWidget);
      expect(officialTaps, 0);

      await tester.tap(find.bySemanticsLabel(store.t('rewindTen')));
      await frames(tester);
      expect(portal.scripts.last, contains('"seek"'));
      expect(rewind.hitTestable(), findsOneWidget);

      // Playing in portrait auto-hides overlay controls after 3s; tap reveals again.
      playback(paused: false);
      await frames(tester);
      expect(rewind.hitTestable(), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await frames(tester);
      expect(rewind.hitTestable(), findsNothing);
      expect(controls.hitTestable(), findsNothing);
      await tester.tapAt(background);
      await frames(tester);
      expect(rewind.hitTestable(), findsOneWidget);
      expect(controls.hitTestable(), findsOneWidget);

      // Age consent phase passes taps directly through to the official surface.
      playback(phase: PlaybackPhase.age);
      await frames(tester);
      await tester.tapAt(background);
      expect(officialTaps, 1);

      playback();
      store.setPlayerFullscreen(true);
      await frames(tester);
      video = tester.getRect(surface);
      final exitFullscreen = find.byKey(
        const ValueKey('player-fullscreen-close'),
      );
      final centerControls = find.byKey(
        const ValueKey('player-center-controls'),
      );
      final danmaku = find.byKey(const ValueKey('player-danmaku-button'));
      final settings = find.bySemanticsLabel(store.t('playbackSettings'));
      final fullscreenBg = Offset(
        video.left + video.width * .22,
        video.center.dy,
      );
      expect(exitFullscreen.hitTestable(), findsOneWidget);
      expect(centerControls.hitTestable(), findsOneWidget);
      expect(danmaku.hitTestable(), findsOneWidget);
      expect(settings.hitTestable(), findsOneWidget);
      await tester.tapAt(fullscreenBg);
      await frames(tester);
      expect(controls.hitTestable(), findsNothing);
      expect(centerControls.hitTestable(), findsNothing);
      expect(exitFullscreen.hitTestable(), findsNothing);
      expect(danmaku.hitTestable(), findsNothing);
      expect(settings.hitTestable(), findsNothing);
      await tester.tapAt(video.center);
      await frames(tester);
      expect(controls.hitTestable(), findsOneWidget);
      expect(centerControls.hitTestable(), findsOneWidget);
      expect(exitFullscreen.hitTestable(), findsOneWidget);
      expect(danmaku.hitTestable(), findsOneWidget);
      expect(settings.hitTestable(), findsOneWidget);
      playback(paused: false);
      await frames(tester);
      await tester.pump(const Duration(seconds: 3));
      await frames(tester);
      expect(controls.hitTestable(), findsNothing);
      expect(centerControls.hitTestable(), findsNothing);
      expect(exitFullscreen.hitTestable(), findsNothing);
      expect(danmaku.hitTestable(), findsNothing);
      expect(settings.hitTestable(), findsNothing);
      await tester.tapAt(video.center);
      await frames(tester);
      expect(controls.hitTestable(), findsOneWidget);
      expect(centerControls.hitTestable(), findsOneWidget);
      expect(exitFullscreen.hitTestable(), findsOneWidget);
      expect(danmaku.hitTestable(), findsOneWidget);
      expect(settings.hitTestable(), findsOneWidget);
      await tester.tap(
        find.bySemanticsLabel(store.t('playbackSettings')).hitTestable(),
      );
      await frames(tester);
      expect(find.byType(CupertinoActionSheet), findsNothing);
      expect(find.byKey(const ValueKey('player-menu-refresh')), findsOneWidget);
      expect(find.text(store.t('connectAccount')), findsNothing);
      await tester.tapAt(const Offset(10, 100));
      await frames(tester);
      expect(find.byKey(const ValueKey('player-menu-refresh')), findsNothing);

      playback(paused: true);
      await frames(tester);
      final lockPosition = tester.getCenter(
        find.byKey(const ValueKey('player-lock')),
      );
      expect(lockPosition.dx, lessThan(video.center.dx));
      expect(lockPosition.dy, closeTo(video.center.dy, 1));
      await tester.tap(find.byKey(const ValueKey('player-lock')));
      await frames(tester);
      expect(store.playerLocked, isTrue);
      expect(controls, findsNothing);
      expect(exitFullscreen, findsNothing);
      expect(settings, findsNothing);
      final unlock = find.byKey(const ValueKey('player-unlock'));
      expect(unlock.hitTestable(), findsOneWidget);
      expect(tester.getCenter(unlock), lockPosition);
      final scriptsBeforeLockedTap = portal.scripts.length;
      await tester.tapAt(video.center);
      await frames(tester);
      expect(unlock.hitTestable(), findsNothing);
      expect(portal.scripts.length, scriptsBeforeLockedTap);
      expect(officialTaps, 1);
      await store.dismissBrowser();
      expect(store.playerFullscreen, isTrue);
      await tester.tapAt(video.center);
      await frames(tester);
      expect(unlock.hitTestable(), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await frames(tester);
      expect(unlock.hitTestable(), findsNothing);
      await tester.tapAt(video.center);
      await frames(tester);
      await tester.tap(unlock);
      await frames(tester);
      expect(store.playerLocked, isFalse);
      expect(controls.hitTestable(), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('player-lock')));
      await frames(tester);
      playback(phase: PlaybackPhase.age);
      await frames(tester);
      expect(store.playerLocked, isFalse);
      await tester.tapAt(video.center);
      expect(officialTaps, 2);
      store.setPlayerFullscreen(false);
      await frames(tester);
      expect(tester.takeException(), isNull);
    },
  );
}
