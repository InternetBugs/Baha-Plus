import 'fake_playback.dart';
import 'fake_metadata.dart';
import 'dart:async';
import 'dart:ui' as ui;
import 'dart:io';
import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:baha_plus/data/app_store.dart';
import 'package:baha_plus/core/models.dart';
import 'package:baha_plus/core/playback_state.dart';
import 'package:baha_plus/ui/comments_page.dart';
import 'package:baha_plus/ui/comments_preview.dart';
import 'package:baha_plus/ui/community_images.dart';
import 'package:baha_plus/ui/community_widgets.dart';
import 'package:baha_plus/ui/danmaku_panel.dart';
import 'package:baha_plus/ui/notifications_page.dart';
import 'package:baha_plus/ui/player_page.dart';
import 'package:baha_plus/ui/synopsis_section.dart';
import 'package:baha_plus/ui/detail_page.dart';
import 'core_test.dart' show FakePortal, FakeSearch, MemoryStorage;
import 'community_test.dart'
    show commentPageJson, commentJson, notificationJson;

void main() {
  Future<void> frames(WidgetTester tester) async {
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<(AppStore, FakePortal)> setup(WidgetTester tester) async {
    final portal = FakePortal();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = (await tester.runAsync(
      () => AppStore.create(
        nativeHttpApiFactory: PendingNativeHttpApi.new,
        metadataApi: FakeMetadata(),
        accountApi: portal.accountApi,
        storage: MemoryStorage(),
        animeSearch: FakeSearch(),
      ),
    ))!;
    addTearDown(store.dispose);
    await store.attach(portal);
    store
        .navigationFailed(); // The fake portal has no catalog navigation to finish.
    return (store, portal);
  }

  Future<void> mount(
    WidgetTester tester,
    Widget page, {
    double scale = 1,
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('community-preview'),
        child: LiquidGlassWidgets.wrap(
          brightnessResolver: Theme.maybeBrightnessOf,
          theme: GlassThemeData.simple(quality: GlassQuality.standard),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              brightness: brightness,
              useMaterial3: true,
              fontFamily: 'BahaSans',
              scaffoldBackgroundColor: brightness == Brightness.dark
                  ? const Color(0xff111113)
                  : const Color(0xfff2f2f7),
            ),
            builder: (context, child) => DefaultTextStyle(
              style: TextStyle(
                fontFamily: 'BahaSans',
                fontFamilyFallback: const ['BahaSansSC'],
                fontSize: 16,
                color: Theme.of(context).colorScheme.onSurface,
                decoration: TextDecoration.none,
              ),
              child: CupertinoTheme(
                data: CupertinoThemeData(
                  brightness: brightness,
                  textTheme: CupertinoTextThemeData(
                    textStyle: const TextStyle(fontFamily: 'BahaSans'),
                    actionTextStyle: const TextStyle(fontFamily: 'BahaSans'),
                    navActionTextStyle: const TextStyle(fontFamily: 'BahaSans'),
                    navTitleTextStyle: TextStyle(
                      fontFamily: 'BahaSans',
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                child: MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
              ),
            ),
            home: page,
          ),
        ),
      ),
    );
    await frames(tester);
  }

  testWidgets(
    'message board loads official rows, changes sort and deduplicates paginated results',
    (tester) async {
      final (store, portal) = await setup(tester);
      portal.communityHandler = (action, args) async => commentPageJson(
        id: args['page'] == 0 ? '1' : '2',
        nextPage: args['page'] == 0 ? 2 : 0,
      );
      await mount(
        tester,
        CommentsPage(store: store, videoId: '20', title: '測試動畫 · 第 6 集'),
      );
      expect(find.byKey(const ValueKey('comment-1')), findsOneWidget);
      expect(find.text('建議排序'), findsOneWidget);
      expect(find.byType(GlassContainer), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('comments-more')));
      await frames(tester);
      expect(find.byKey(const ValueKey('comment-2')), findsOneWidget);
      expect(portal.communityRequests.last['page'], 2);
      expect(find.byType(RefreshIndicator), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('comment-order-control')),
          matching: find.text(store.t('timeOrder')),
        ),
      );
      await frames(tester);
      expect(portal.communityRequests.last['order'], 0);
      expect(find.byKey(const ValueKey('comment-2')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a synopsis stops at 200 characters and opens the unabridged text on a second page',
    (tester) async {
      final (store, _) = await setup(tester);
      final description = '${'🧑‍🚀故事' * 70}最後的完整內容';
      await mount(
        tester,
        SingleChildScrollView(
          child: SynopsisSection(
            store: store,
            title: '測試動畫',
            description: description,
          ),
        ),
      );
      final preview = tester.widget<Text>(
        find.byKey(const ValueKey('synopsis-preview')),
      );
      expect(preview.data!.characters.length, SynopsisSection.previewLimit + 1);
      expect(preview.data!.endsWith('…'), isTrue);
      expect(find.text(description), findsNothing);
      await tester.ensureVisible(
        find.byKey(const ValueKey('open-full-synopsis')),
      );
      await tester.tap(find.byKey(const ValueKey('open-full-synopsis')));
      await frames(tester);
      expect(find.byKey(const ValueKey('full-synopsis-page')), findsOneWidget);
      expect(find.text(description), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'detail shows the series rating below metadata without loading an episode board',
    (tester) async {
      final (store, portal) = await setup(tester);
      portal.communityResponse = commentPageJson();
      store.detail = AnimeDetail.fromJson({
        'title': '測試動畫',
        'description': '完整的短篇故事介紹',
        'episodes': [
          {'id': '20', 'label': '1'},
        ],
        'metadata': [
          {'label': '製作廠商', 'value': '測試製作'},
        ],
        'rating': {
          'value': 4.7,
          'count': 10,
          'distribution': [0, 0, 0, 3, 7],
        },
      });
      await mount(
        tester,
        DetailPage(
          store: store,
          anime: const Anime(
            id: '10',
            title: '測試動畫',
            cover: 'https://p2.bahamut.com.tw/10.jpg',
            latestVideoId: '20',
          ),
        ),
      );
      expect(find.byKey(const ValueKey('open-full-synopsis')), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('synopsis-section'))).dy,
        lessThan(tester.getTopLeft(find.text(store.t('ratingTitle'))).dy),
      );
      expect(find.text('4.7'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.text('測試製作')).dy,
        lessThan(tester.getTopLeft(find.byType(RatingSummaryCard)).dy),
      );
      expect(
        find.byKey(const ValueKey('compact-comments-preview')),
        findsNothing,
      );
      expect(portal.communityRequests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'offline failed sends keep the draft, and an acknowledged send clears it once',
    (tester) async {
      final (store, portal) = await setup(tester);
      var accepted = false;
      portal.communityHandler = (action, args) async => action == 'comment-send'
          ? accepted
                ? {'ok': true, 'id': '55'}
                : {'ok': false, 'code': 'rejected'}
          : commentPageJson();
      await mount(
        tester,
        CommentsPage(store: store, videoId: '20', title: '測試動畫'),
      );
      await tester.enterText(find.byType(TextField), '這是一份離線草稿');
      await frames(tester);
      await tester.tap(find.byIcon(CupertinoIcons.arrow_up_circle_fill));
      await frames(tester);
      expect(find.text('這是一份離線草稿'), findsOneWidget);
      expect(find.text(store.t('communityRejected')), findsOneWidget);
      accepted = true;
      await tester.tap(find.byIcon(CupertinoIcons.arrow_up_circle_fill));
      await frames(tester);
      expect(find.text('這是一份離線草稿'), findsNothing);
      expect(
        portal.communityRequests
            .where((r) => r['action'] == 'comment-send')
            .length,
        2,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'official folded content remains hidden until expanded and reply reads use the parent comment',
    (tester) async {
      final (store, portal) = await setup(tester);
      portal.communityHandler = (action, args) async => action == 'replies'
          ? {
              'ok': true,
              'comments': [commentJson('2')],
            }
          : {
              ...commentPageJson(),
              'comments': [
                {
                  ...commentJson('1'),
                  'text': '官方折疊的內容',
                  'folded': true,
                  'replies': 1,
                },
              ],
            };
      await mount(
        tester,
        CommentsPage(store: store, videoId: '20', title: '測試動畫'),
      );
      expect(find.text('官方折疊的內容'), findsNothing);
      await tester.tap(find.text(store.t('foldedComment')));
      await frames(tester);
      expect(find.text('官方折疊的內容'), findsOneWidget);
      await tester.tap(find.byIcon(CupertinoIcons.chat_bubble));
      await frames(tester);
      expect(portal.communityRequests.last['commentId'], '1');
      expect(find.byKey(const ValueKey('comment-2')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'player preview shows the official rating above the message board',
    (tester) async {
      final (store, portal) = await setup(tester);
      portal.communityResponse = commentPageJson();
      await mount(
        tester,
        CompactCommentsPreview(
          store: store,
          videoId: '20',
          title: '測試動畫',
          rating: RatingSummary.fromJson({
            'value': 4.7,
            'count': 894,
            'distribution': [23, 15, 42, 81, 733],
          }),
        ),
      );
      expect(
        find.byKey(const ValueKey('compact-comments-preview')),
        findsOneWidget,
      );
      expect(find.text('4.7'), findsOneWidget);
      expect(find.textContaining('894'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.byType(RatingSummaryCard)).dy,
        lessThan(
          tester
              .getTopLeft(
                find.byKey(const ValueKey('comments-preview-heading')),
              )
              .dy,
        ),
      );
      expect(find.text(store.t('viewAllRatings')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('comments-preview-heading')));
      await frames(tester);
      expect(find.byKey(const ValueKey('comments-page')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GlassLargeTitle),
          matching: find.text(store.t('messageBoard')),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('board follows the current episode without an episode selector', (
    tester,
  ) async {
    final (store, portal) = await setup(tester);
    portal.communityHandler = (action, args) async =>
        commentPageJson(id: args['videoId'] == '20' ? '1' : '2');
    var videoId = '20';
    late StateSetter update;
    await mount(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          update = setState;
          return CompactCommentsPreview(
            store: store,
            videoId: videoId,
            title: '測試動畫',
            episodes: const [
              Episode(id: '20', label: '1'),
              Episode(id: '21', label: '2'),
            ],
          );
        },
      ),
    );
    expect(find.byKey(const ValueKey('preview-comment-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('board-episode-selector')), findsNothing);
    update(() => videoId = '21');
    await frames(tester);
    expect(find.byKey(const ValueKey('preview-comment-1')), findsNothing);
    expect(find.byKey(const ValueKey('preview-comment-2')), findsOneWidget);
    expect(portal.communityRequests.last['videoId'], '21');
    await tester.tap(find.byKey(const ValueKey('open-full-comments')));
    await frames(tester);
    expect(portal.communityRequests.last['videoId'], '21');
    expect(find.byKey(const ValueKey('board-episode-selector')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('comment attachments wait for a usable physical width', (
    tester,
  ) async {
    final (store, _) = await setup(tester);
    const url = 'https://wall.bahamut.com.tw/panorama.png';
    Future<void> layout(double width) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 2),
          child: Center(
            child: SizedBox(
              width: width,
              child: CommentAttachment(store: store, url: url),
            ),
          ),
        ),
      ),
    );

    for (final width in [0.0, 0.5]) {
      await layout(width);
      expect(find.byType(Image), findsNothing);
    }
    await layout(160);
    expect(
      tester.widget<Image>(find.byType(Image)).image,
      const CachedNetworkImageProvider(url, maxWidth: 320, maxHeight: 520),
    );
  });

  testWidgets(
    'avatar and attachment bytes decode in the preview and the attachment viewer',
    (tester) async {
      final (store, portal) = await setup(tester);
      const avatar = 'https://avatar2.bahamut.com.tw/test-avatar.png';
      const image = 'https://wall.bahamut.com.tw/test-attachment.png';
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawColor(const Color(0xff67b8d3), ui.BlendMode.src);
        final picture = recorder.endRecording();
        final decoded = await picture.toImage(64, 64);
        for (final provider in <ImageProvider>[
          const CachedNetworkImageProvider(avatar, maxWidth: 36, maxHeight: 36),
          const CachedNetworkImageProvider(image, maxWidth: 56, maxHeight: 56),
          const CachedNetworkImageProvider(image),
        ]) {
          PaintingBinding.instance.imageCache.putIfAbsent(
            provider,
            () => OneFrameImageStreamCompleter(
              Future.value(ImageInfo(image: decoded.clone())),
            ),
          );
        }
        decoded.dispose();
        picture.dispose();
      });
      portal.communityResponse = {
        ...commentPageJson(),
        'comments': [
          {...commentJson('1'), 'avatar': avatar, 'image': image},
        ],
      };
      await mount(
        tester,
        CompactCommentsPreview(store: store, videoId: '20', title: '測試動畫'),
      );
      bool decoded(Finder parent) => find
          .descendant(of: parent, matching: find.byType(RawImage))
          .evaluate()
          .any((element) => (element.widget as RawImage).image != null);
      expect(decoded(find.byType(CommentAvatar)), isTrue);
      expect(decoded(find.byType(CommentAttachment)), isTrue);
      await tester.tap(find.byKey(const ValueKey('comment-attachment-$image')));
      await frames(tester);
      expect(
        find.byKey(const ValueKey('comment-image-viewer')),
        findsOneWidget,
      );
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(decoded(find.byType(InteractiveViewer)), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'inline comments scroll horizontally in official order with a button below',
    (tester) async {
      final (store, portal) = await setup(tester);
      const order = [
        '8',
        '3',
        '17',
        '2',
        '9',
        '30',
        '1',
        '24',
        '6',
        '25',
        '77',
        '88',
      ];
      portal.communityResponse = {
        ...commentPageJson(nextPage: 2),
        'comments': [
          for (final id in order)
            {...commentJson(id), 'text': '官方建議順序的留言 $id。這段內容保留在詳情頁預覽中。'},
        ],
      };
      await mount(
        tester,
        CompactCommentsPreview(store: store, videoId: '20', title: '測試動畫'),
      );
      final list = find.byKey(const ValueKey('inline-comments-20'));
      final openAll = find.byKey(const ValueKey('open-full-comments'));
      expect(tester.getSize(list).height, lessThan(330));
      expect(
        tester.widget<ListView>(list).scrollDirection,
        Axis.horizontal,
      );
      expect(
        find.byKey(const ValueKey('preview-comment-8')).hitTestable(),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('preview-comment-8'))).dx,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('preview-comment-3'))).dx,
        ),
      );
      expect(openAll.hitTestable(), findsOneWidget);
      for (
        var step = 0;
        step < 20 &&
            find.byKey(const ValueKey('preview-comment-25')).evaluate().isEmpty;
        step++
      ) {
        await tester.drag(list, const Offset(-300, 0));
        await frames(tester);
      }
      expect(openAll.hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-comment-25')), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-comment-77')), findsNothing);
      expect(find.byKey(const ValueKey('preview-comment-88')), findsNothing);
      expect(
        find.descendant(of: openAll, matching: find.byType(GlassButton)),
        findsOneWidget,
      );
      expect(portal.communityRequests.length, 1);
      expect(portal.communityRequests.single['order'], 1);
      expect(portal.communityRequests.single['page'], 0);
      await tester.tap(openAll);
      await frames(tester);
      expect(find.byKey(const ValueKey('comments-page')), findsOneWidget);
      expect(find.byKey(const ValueKey('comment-8')), findsOneWidget);
      expect(portal.communityRequests.length, 1);
      expect(portal.communityRequests.last['order'], 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('preview cards stay equally tall and truncate long text', (
    tester,
  ) async {
    final (store, portal) = await setup(tester);
    final longText = List.filled(12, '這是一段比較長的留言內容。').join();
    portal.communityResponse = {
      ...commentPageJson(),
      'comments': [
        {...commentJson('1'), 'text': '短留言'},
        {...commentJson('2'), 'text': longText},
      ],
    };
    await mount(
      tester,
      SingleChildScrollView(
        child: CompactCommentsPreview(
          store: store,
          videoId: '20',
          title: '測試動畫',
        ),
      ),
    );
    final short = find.byKey(const ValueKey('preview-comment-1'));
    final long = find.byKey(const ValueKey('preview-comment-2'));
    expect(tester.getSize(short).height, tester.getSize(long).height);
    final body = tester.renderObject<RenderParagraph>(find.text(longText));
    expect(body.maxLines, 3);
    expect(body.didExceedMaxLines, isTrue);
    expect(body.overflow, TextOverflow.ellipsis);
    expect(find.text(store.t('showMore')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('board expands only the selected overflowing comment', (
    tester,
  ) async {
    final (store, portal) = await setup(tester);
    const exactLimit = '一\n二\n三';
    const longText = '$exactLimit\n四';
    final wrapped = '換行的長留言' * 25;
    portal.communityResponse = {
      ...commentPageJson(),
      'comments': [
        {...commentJson('1'), 'text': longText},
        {...commentJson('2'), 'text': wrapped},
        {...commentJson('3'), 'text': exactLimit},
      ],
    };
    await mount(
      tester,
      CommentsPage(store: store, videoId: '20', title: '測試動畫'),
    );
    Finder toggle(String id, String label) => find.descendant(
      of: find.byKey(ValueKey('comment-$id')),
      matching: find.text(store.t(label)),
    );
    final expand = toggle('1', 'showMore');
    expect(expand, findsOneWidget);
    expect(toggle('2', 'showMore'), findsOneWidget);
    expect(toggle('3', 'showMore'), findsNothing);
    expect(tester.widget<Text>(find.text(longText)).maxLines, 3);
    await tester.tap(expand);
    await frames(tester);
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(tester.widget<Text>(find.text(longText)).maxLines, isNull);
    expect(toggle('2', 'showMore'), findsOneWidget);
    await tester.tap(toggle('1', 'showLess'));
    await frames(tester);
    expect(tester.widget<Text>(find.text(longText)).maxLines, 3);
    expect(expand, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unfolding a long folded comment keeps folded and text-collapse states separate',
    (tester) async {
      final (store, portal) = await setup(tester);
      const longFolded = '一\n二\n三\n四';
      portal.communityResponse = {
        ...commentPageJson(),
        'comments': [
          {...commentJson('1'), 'text': longFolded, 'folded': true},
        ],
      };
      await mount(
        tester,
        CommentsPage(store: store, videoId: '20', title: '測試動畫'),
      );
      expect(find.text(store.t('foldedComment')), findsOneWidget);
      expect(find.text(longFolded), findsNothing);

      await tester.tap(find.text(store.t('foldedComment')));
      await frames(tester);
      expect(find.text(store.t('foldedComment')), findsNothing);
      expect(tester.widget<Text>(find.text(longFolded)).maxLines, 3);
      expect(find.text(store.t('showMore')), findsOneWidget);

      await tester.tap(find.text(store.t('showMore')));
      await frames(tester);
      expect(tester.widget<Text>(find.text(longFolded)).maxLines, isNull);
      expect(find.text(store.t('showLess')), findsOneWidget);

      await tester.tap(find.text(store.t('showLess')));
      await frames(tester);
      expect(find.text(store.t('foldedComment')), findsNothing);
      expect(tester.widget<Text>(find.text(longFolded)).maxLines, 3);
      expect(find.text(store.t('showMore')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'refresh clears in-flight reply loading and never deadlocks the reply button',
    (tester) async {
      final (store, portal) = await setup(tester);
      final pendingReply = Completer<Json>();
      portal.communityHandler = (action, args) {
        if (action == 'replies') return pendingReply.future;
        return Future.value({
          ...commentPageJson(),
          'comments': [
            {...commentJson('1'), 'replies': 2},
          ],
        });
      };
      await mount(
        tester,
        CommentsPage(store: store, videoId: '20', title: '測試動畫'),
      );
      await tester.tap(find.byIcon(CupertinoIcons.chat_bubble));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('comment-1')),
          matching: find.byType(CupertinoActivityIndicator),
        ),
        findsOneWidget,
      );

      await tester.tap(find.bySemanticsLabel(store.t('refresh')));
      await frames(tester);
      pendingReply.complete({
        'ok': true,
        'comments': [commentJson('2')],
      });
      await frames(tester);

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('comment-1')),
          matching: find.byType(CupertinoActivityIndicator),
        ),
        findsNothing,
      );
      portal.communityHandler = (action, args) async => action == 'replies'
          ? {
              'ok': true,
              'comments': [commentJson('2'), commentJson('3')],
            }
          : {
              ...commentPageJson(),
              'comments': [
                {...commentJson('1'), 'replies': 2},
              ],
            };
      await tester.tap(find.byIcon(CupertinoIcons.chat_bubble));
      await frames(tester);
      expect(find.byKey(const ValueKey('comment-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('comment-3')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pagination errors stay at the bottom and single-page refresh retries refresh',
    (tester) async {
      final (store, portal) = await setup(tester);
      var failPage2 = true;
      portal.communityHandler = (action, args) async {
        if (args['page'] == 2) {
          if (failPage2) return {'ok': false, 'code': 'network'};
          return commentPageJson(id: '2', nextPage: 0);
        }
        return commentPageJson(id: '1', nextPage: 2);
      };
      await mount(
        tester,
        CommentsPage(store: store, videoId: '20', title: '測試動畫'),
      );
      await tester.tap(find.byKey(const ValueKey('comments-more')));
      await frames(tester);
      expect(find.byKey(const ValueKey('comments-more-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('comments-retry')), findsNothing);
      expect(find.byKey(const ValueKey('comment-1')), findsOneWidget);

      failPage2 = false;
      await tester.tap(find.byKey(const ValueKey('comments-more-retry')));
      await frames(tester);
      expect(find.byKey(const ValueKey('comments-more-error')), findsNothing);
      expect(find.byKey(const ValueKey('comment-2')), findsOneWidget);

      var failRefresh = true;
      portal.communityHandler = (action, args) async {
        if (failRefresh) return {'ok': false, 'code': 'network'};
        return commentPageJson(id: '3', nextPage: 0);
      };
      await tester.tap(find.bySemanticsLabel(store.t('refresh')));
      await frames(tester);
      expect(find.byKey(const ValueKey('comments-retry')), findsOneWidget);
      expect(find.byKey(const ValueKey('comment-1')), findsOneWidget);

      failRefresh = false;
      await tester.tap(find.byKey(const ValueKey('comments-retry')));
      await frames(tester);
      expect(find.byKey(const ValueKey('comments-retry')), findsNothing);
      expect(find.byKey(const ValueKey('comment-3')), findsOneWidget);
      expect(portal.communityRequests.last['page'], 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'voting updates in place across pages and replies without reloading the board',
    (tester) async {
      final (store, portal) = await setup(tester);
      portal.communityHandler = (action, args) async {
        if (action == 'comment-vote') return {'ok': true};
        if (action == 'replies') {
          return {
            'ok': true,
            'comments': [
              {...commentJson('10'), 'likes': 1, 'vote': 0},
            ],
          };
        }
        if (args['page'] == 2) {
          return {
            ...commentPageJson(id: '2', nextPage: 0),
            'comments': [
              {...commentJson('2'), 'likes': 5, 'vote': 0},
            ],
          };
        }
        return {
          ...commentPageJson(id: '1', nextPage: 2),
          'comments': [
            {...commentJson('1'), 'likes': 3, 'replies': 1, 'vote': 0},
          ],
        };
      };
      await mount(
        tester,
        CommentsPage(store: store, videoId: '20', title: '測試動畫'),
      );
      await tester.tap(find.byKey(const ValueKey('comments-more')));
      await frames(tester);
      await tester.tap(find.byIcon(CupertinoIcons.chat_bubble));
      await frames(tester);
      expect(find.byKey(const ValueKey('comment-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('comment-10')), findsOneWidget);

      final readsBefore = portal.communityRequests
          .where((r) => r['action'] == 'comments')
          .length;
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('comment-2')),
          matching: find.byIcon(CupertinoIcons.arrow_up),
        ),
      );
      await frames(tester);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('comment-10')),
          matching: find.byIcon(CupertinoIcons.arrow_up),
        ),
      );
      await frames(tester);

      expect(
        portal.communityRequests.where((r) => r['action'] == 'comments').length,
        readsBefore,
      );
      expect(find.byKey(const ValueKey('comment-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('comment-10')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('comment-2')),
          matching: find.text('6'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('comment-10')),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'replies toggle expand/collapse from cache and sub-replying targets author while syncing parent count',
    (tester) async {
      final (store, portal) = await setup(tester);
      var replyList = <Json>[
        {...commentJson('2'), 'name': '子樓作者'},
      ];
      portal.communityHandler = (action, args) async {
        if (action == 'replies') {
          return {'ok': true, 'comments': replyList};
        }
        if (action == 'comment-send') {
          replyList = [
            ...replyList,
            {...commentJson('3'), 'name': '我', 'text': args['text']},
          ];
          return {'ok': true, 'id': '3'};
        }
        return {
          ...commentPageJson(),
          'comments': [
            {...commentJson('1'), 'name': '樓主', 'replies': 1},
          ],
        };
      };
      await mount(
        tester,
        CommentsPage(store: store, videoId: '20', title: '測試動畫'),
      );
      await tester.tap(find.byIcon(CupertinoIcons.chat_bubble));
      await frames(tester);
      expect(find.byKey(const ValueKey('comment-2')), findsOneWidget);
      expect(
        portal.communityRequests.where((r) => r['action'] == 'replies').length,
        1,
      );

      // Second tap collapses without re-fetching.
      await tester.tap(find.byIcon(CupertinoIcons.chat_bubble));
      await frames(tester);
      expect(find.byKey(const ValueKey('comment-2')), findsNothing);
      expect(
        portal.communityRequests.where((r) => r['action'] == 'replies').length,
        1,
      );

      // Third tap expands again from memory without re-fetching.
      await tester.tap(find.byIcon(CupertinoIcons.chat_bubble));
      await frames(tester);
      expect(find.byKey(const ValueKey('comment-2')), findsOneWidget);
      expect(
        portal.communityRequests.where((r) => r['action'] == 'replies').length,
        1,
      );

      // Replying to a sub-reply shows the sub-reply author in composer but submits parent commentId.
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('comment-2')),
          matching: find.byIcon(CupertinoIcons.arrowshape_turn_up_left),
        ),
      );
      await frames(tester);
      expect(
        find.text(store.t('replyingTo').replaceAll('{name}', '子樓作者')),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), '同意你的看法');
      await frames(tester);
      await tester.tap(find.byIcon(CupertinoIcons.arrow_up_circle_fill));
      await frames(tester);

      final sendReq = portal.communityRequests.lastWhere(
        (r) => r['action'] == 'comment-send',
      );
      expect(sendReq['commentId'], '1');
      expect(find.byKey(const ValueKey('comment-3')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('comment-1')),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(store.notice, store.t('replySent'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'draft survives closing comments page, login error shows shortcut, and rune limit is enforced',
    (tester) async {
      final (store, portal) = await setup(tester);
      portal.communityHandler = (action, args) async => action == 'comment-send'
          ? {'ok': false, 'code': 'login'}
          : commentPageJson();
      await mount(
        tester,
        CompactCommentsPreview(store: store, videoId: '20', title: '測試動畫'),
      );
      await tester.tap(find.byKey(const ValueKey('open-full-comments')));
      await frames(tester);

      await tester.enterText(find.byType(TextField), '未登入草稿');
      await frames(tester);
      await tester.tap(find.byIcon(CupertinoIcons.arrow_up_circle_fill));
      await frames(tester);
      expect(
        find.byKey(const ValueKey('composer-login-action')),
        findsOneWidget,
      );

      // Closing and reopening restores the saved draft from AppStore.
      await tester.tap(find.bySemanticsLabel(store.t('close')));
      await frames(tester);
      await tester.tap(find.byKey(const ValueKey('open-full-comments')));
      await frames(tester);
      expect(find.text('未登入草稿'), findsOneWidget);

      // Exceeding 2000 runes shows the counter and disables send.
      await tester.enterText(find.byType(TextField), '🧑‍🚀' * 700);
      await frames(tester);
      expect(
        find.byKey(const ValueKey('community-rune-counter')),
        findsOneWidget,
      );
      final sendRequests = portal.communityRequests
          .where((r) => r['action'] == 'comment-send')
          .length;
      await tester.tap(find.byIcon(CupertinoIcons.arrow_up_circle_fill));
      await frames(tester);
      expect(
        portal.communityRequests
            .where((r) => r['action'] == 'comment-send')
            .length,
        sendRequests,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'image-only comment shows placeholder text in preview and syncs after posting in full board',
    (tester) async {
      final (store, portal) = await setup(tester);
      const image = 'https://wall.bahamut.com.tw/only-image.png';
      var comments = <Json>[
        {...commentJson('1'), 'text': '', 'image': image},
      ];
      portal.communityHandler = (action, args) async {
        if (action == 'comment-send') {
          comments = [
            {...commentJson('9'), 'text': '全新留言'},
            ...comments,
          ];
          return {'ok': true, 'id': '9'};
        }
        return {...commentPageJson(), 'comments': comments};
      };
      await mount(
        tester,
        CompactCommentsPreview(store: store, videoId: '20', title: '測試動畫'),
      );
      expect(find.text(store.t('commentImageOnly')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('open-full-comments')));
      await frames(tester);
      await tester.enterText(find.byType(TextField), '全新留言');
      await frames(tester);
      await tester.tap(find.byIcon(CupertinoIcons.arrow_up_circle_fill));
      await frames(tester);
      await tester.tap(find.bySemanticsLabel(store.t('close')));
      await frames(tester);

      expect(find.byKey(const ValueKey('preview-comment-9')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'notification center shows subscribed updates and supports read filtering',
    (tester) async {
      final (store, portal) = await setup(tester);
      portal.communityResponse = {
        'ok': true,
        'owner': 'reader',
        'items': [notificationJson('20'), notificationJson('21')],
      };
      await mount(tester, NotificationsPage(store: store));
      expect(find.byKey(const ValueKey('notification-20')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GlassLargeTitle),
          matching: find.text(store.t('notifications')),
        ),
        findsOneWidget,
      );
      expect(store.unreadNotifications, 2);
      final first = find.byKey(const ValueKey('notification-20'));
      final second = find.byKey(const ValueKey('notification-21'));
      final markFirst = find.byKey(
        const ValueKey('notification-mark-read-episode:20'),
      );
      final cover = find.descendant(
        of: first,
        matching: find.byType(ClipRSuperellipse),
      );
      final firstCover = tester.element(cover);
      expect(find.bySemanticsLabel(store.t('markRead')), findsNWidgets(2));
      expect(tester.getSize(markFirst), const Size.square(44));
      await tester.tap(markFirst);
      await frames(tester);
      expect(store.unreadNotifications, 1);
      expect(store.notificationRead(store.notifications.first), isTrue);
      expect(store.notificationRead(store.notifications.last), isFalse);
      expect(markFirst, findsNothing);
      expect(store.browserVisible, isFalse);

      expect(tester.element(cover), same(firstCover));
      await tester.tap(find.text('${store.t('unread')} 1'));
      await frames(tester);
      expect(first, findsNothing);
      expect(second, findsOneWidget);
      await tester.tap(find.text(store.t('all')));
      await tester.pump();
      expect(tester.element(cover), same(firstCover));
      await frames(tester);
      expect(portal.communityRequests.single['action'], 'notifications');

      await tester.tap(find.bySemanticsLabel(store.t('markAllRead')));
      await frames(tester);
      expect(store.unreadNotifications, 0);
      await tester.tap(find.text('${store.t('unread')} 0'));
      await frames(tester);
      expect(find.text(store.t('noUnreadNotifications')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'marking one unread update removes just that row without opening a video',
    (tester) async {
      final (store, portal) = await setup(tester);
      tester.view.physicalSize = const Size(320, 680);
      portal.communityResponse = {
        'ok': true,
        'owner': 'reader',
        'items': [notificationJson('20'), notificationJson('21')],
      };
      await store.refreshNotifications();
      await mount(
        tester,
        NotificationsPage(store: store),
        brightness: Brightness.dark,
        scale: 1.8,
      );
      final control = tester.widget<GlassSegmentedControl>(
        find.byType(GlassSegmentedControl),
      );
      expect(control.indicatorExpansion, EdgeInsets.zero);
      await tester.tap(find.text('${store.t('unread')} 2'));
      await frames(tester);
      await tester.tap(
        find.byKey(const ValueKey('notification-mark-read-episode:20')),
      );
      await frames(tester);
      expect(find.byKey(const ValueKey('notification-20')), findsNothing);
      expect(find.byKey(const ValueKey('notification-21')), findsOneWidget);
      expect(find.text('${store.t('unread')} 1'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel(store.t('markRead')));
      await frames(tester);
      expect(find.text(store.t('noUnreadNotifications')), findsOneWidget);
      expect(store.unreadNotifications, 0);
      expect(store.playingAnime, isNull);
      expect(portal.communityRequests.single['action'], 'notifications');
      await tester.tap(find.bySemanticsLabel(store.t('refresh')));
      await frames(tester);
      expect(portal.communityRequests, hasLength(2));
      expect(store.unreadNotifications, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'danmaku settings and composer remain usable on a small display with large text',
    (tester) async {
      final (store, portal) = await setup(tester);
      tester.view.physicalSize = const Size(320, 640);
      store.playingAnime = const Anime(
        id: '10',
        title: '測試動畫',
        cover: 'https://p2.bahamut.com.tw/10.jpg',
      );
      store.playingVideoId = '20';
      store.playback.value = const PlaybackState(
        phase: PlaybackPhase.content,
        surfaceReady: true,
        duration: 1200,
      );
      // A real send remains disabled without an active player operation.
      portal.communityResponse = {'ok': false, 'code': 'rejected'};
      await mount(tester, DanmakuPanel(store: store), scale: 1.8);
      expect(find.byType(GlassSlider), findsNWidgets(2));
      await mount(
        tester,
        DanmakuPanel(store: store, composerOnly: true),
        scale: 1.8,
      );
      await tester.enterText(find.byType(TextField), '離線草稿');
      expect(find.text('離線草稿'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('render community interface previews in both appearances', (
    tester,
  ) async {
    final (store, portal) = await setup(tester);
    await tester.runAsync(() async {
      final manifest =
          jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final font in manifest) {
        final loader = FontLoader(font['family'] as String);
        for (final asset in font['fonts'] as List) {
          loader.addFont(rootBundle.load(asset['asset'] as String));
        }
        await loader.load();
      }
    });
    final comments = {
      ...commentPageJson(),
      'comments': [
        {
          ...commentJson('1'),
          'name': '星野',
          'text': '這一集的光影好漂亮，最後那段配樂也太溫柔了。',
          'likes': 28,
          'replies': 3,
        },
        {
          ...commentJson('2'),
          'name': '夏日放映室',
          'text': '每個星期最期待的時刻。看完又想從第一集重新開始。',
          'likes': 16,
        },
      ],
    };
    final previewComments = {
      ...comments,
      'comments': [
        ...(comments['comments'] as List),
        for (var index = 3; index <= 12; index++)
          {
            ...commentJson('$index'),
            'name': '星光旅人 $index',
            'text': '這段旅程有好多細節值得回看，期待下一集繼續相遇。',
            'time': '$index 天前',
          },
      ],
    };
    final output = Directory('../artifacts/community-previews')
      ..createSync(recursive: true);
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => output.absolute.path,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
    Future<void> capture(String name) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('community-preview')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${output.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    final notifications = {
      'ok': true,
      'owner': 'reader',
      'items': [
        {...notificationJson('20'), 'title': '星光下的旅程 [6] 更新囉！'},
        {
          ...notificationJson('21'),
          'title': '轉生之後，繼續冒險 第二季 [5] 更新囉！',
          'time': '2天前',
        },
      ],
    };
    const ratingAnime = Anime(
      id: '10',
      title: '星光下的旅程',
      cover: 'https://p2.bahamut.com.tw/10.jpg',
      latestVideoId: '25',
    );
    final ratingDetail = AnimeDetail.fromJson({
      'title': ratingAnime.title,
      'description': '在星光照耀的海邊小鎮，少年與夥伴們踏上一段尋找記憶的旅程。',
      'episodes': [
        for (var index = 1; index <= 12; index++)
          {'id': '${19 + index}', 'label': '$index'},
      ],
      'metadata': [
        {'label': '作品類型', 'value': '奇幻、冒險'},
        {'label': '製作廠商', 'value': '星光動畫工作室'},
      ],
      'rating': {
        'value': 4.7,
        'count': 894,
        'distribution': [23, 15, 42, 81, 733],
      },
    });
    for (final brightness in Brightness.values) {
      portal.communityResponse = previewComments;
      await mount(
        tester,
        Builder(
          builder: (context) => GlassScaffold(
            extendBody: false,
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            body: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 40, 20, 24),
              child: CompactCommentsPreview(
                store: store,
                videoId: '20',
                title: '星光下的旅程 · 第 6 集',
                rating: RatingSummary.fromJson({
                  'value': 4.7,
                  'count': 894,
                  'distribution': [23, 15, 42, 81, 733],
                }),
              ),
            ),
          ),
        ),
        brightness: brightness,
      );
      await capture('comment-preview-${brightness.name}');
      final openAll = find.byKey(const ValueKey('open-full-comments'));
      await tester.ensureVisible(openAll);
      await frames(tester);
      expect(openAll.hitTestable(), findsOneWidget);
      await capture('comment-preview-end-${brightness.name}');
      await tester.pumpWidget(const SizedBox());
      store
        ..playingAnime = ratingAnime
        ..playingVideoId = '25'
        ..playerDetail = ratingDetail;
      await mount(
        tester,
        PlayerPage(
          store: store,
          video: const ColoredBox(color: CupertinoColors.black),
        ),
        brightness: brightness,
      );
      await tester.tap(find.text(store.t('playerTabComments')));
      await frames(tester);
      await Scrollable.ensureVisible(
        tester.element(find.byType(RatingSummaryCard)),
        alignment: .22,
      );
      await frames(tester);
      await capture('player-rating-${brightness.name}');
      await tester.pumpWidget(const SizedBox());
      store.detail = ratingDetail;
      await mount(
        tester,
        DetailPage(store: store, anime: ratingAnime),
        brightness: brightness,
      );
      final detailScroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(DetailPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      detailScroll.position.jumpTo(detailScroll.position.maxScrollExtent);
      await frames(tester);
      await capture('episodes-rating-${brightness.name}');
      await tester.pumpWidget(const SizedBox());
      portal.communityResponse = comments;
      await mount(
        tester,
        CommentsPage(store: store, videoId: '20', title: '星光下的旅程 · 第 6 集'),
        brightness: brightness,
      );
      await capture('comments-${brightness.name}');
      await tester.pumpWidget(const SizedBox());
      portal.communityResponse = notifications;
      await mount(
        tester,
        NotificationsPage(store: store),
        brightness: brightness,
      );
      await capture('notifications-${brightness.name}');
      await tester.pumpWidget(const SizedBox());
      await mount(tester, DanmakuPanel(store: store), brightness: brightness);
      await capture('danmaku-${brightness.name}');
      await tester.pumpWidget(const SizedBox());
      store
        ..accountProfile = const AccountProfile(
          id: 'reader',
          displayName: '星野',
        )
        ..playingAnime = ratingAnime
        ..playingVideoId = '25'
        ..playback.value = const PlaybackState(
          phase: PlaybackPhase.content,
          surfaceReady: true,
          duration: 1200,
        );
      await mount(
        tester,
        Navigator(
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            pageBuilder: (context, _, _) => ColoredBox(
              color: const Color(0xff0b1220),
              child: Center(
                child: CupertinoButton(
                  key: const ValueKey('preview-open-composer'),
                  onPressed: () => showDanmakuComposer(context, store),
                  child: const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
        brightness: brightness,
      );
      showDanmakuComposer(
        tester.element(find.byKey(const ValueKey('preview-open-composer'))),
        store,
      );
      await frames(tester);
      await tester.tap(find.byKey(const ValueKey('danmaku-color-#FFD166')));
      await frames(tester);
      await tester.enterText(
        find.byKey(const ValueKey('community-input-60')),
        '這一幕光影太美了！',
      );
      await frames(tester);
      await capture('danmaku-composer-${brightness.name}');
      Navigator.of(tester.element(find.byType(DanmakuPanel))).pop();
      await frames(tester);
      await tester.pumpWidget(const SizedBox());
    }
    tester.view.physicalSize = const Size(844, 390);
    await mount(
      tester,
      DanmakuPanel(store: store),
      brightness: Brightness.dark,
    );
    await capture('danmaku-landscape-dark');
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(const SizedBox());
    // Let the artwork cache finish its deferred cleanup after unmounting.
    await tester.pump(const Duration(seconds: 11));
    expect(tester.takeException(), isNull);
  });
}
