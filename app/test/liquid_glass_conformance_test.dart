import 'dart:convert';
import 'dart:io';

import 'package:baha_plus/ui/chrome.dart';
import 'package:baha_plus/ui/glass_alert.dart';
import 'package:baha_plus/ui/layout.dart';
import 'package:baha_plus/ui/native_http_player.dart';
import 'package:baha_plus/ui/player_glass.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

void main() {
  test(
    'UI source files do not regress to banned legacy Cupertino or Material widgets',
    () {
      final uiDir = Directory('lib/ui');
      expect(uiDir.existsSync(), isTrue);

      final banned = <String, RegExp>{
        'CupertinoAlertDialog': RegExp(r'\bCupertinoAlertDialog\b'),
        'showCupertinoDialog': RegExp(r'\bshowCupertinoDialog\b'),
        'AlertDialog': RegExp(r'\bAlertDialog\b'),
        'CupertinoActionSheet': RegExp(r'\bCupertinoActionSheet\b'),
        'CupertinoSwitch': RegExp(r'\bCupertinoSwitch\b'),
        'CupertinoSlidingSegmentedControl': RegExp(
          r'\bCupertinoSlidingSegmentedControl\b',
        ),
        'CupertinoSegmentedControl': RegExp(r'\bCupertinoSegmentedControl\b'),
        'RefreshIndicator': RegExp(r'\bRefreshIndicator\b'),
        'LinearProgressIndicator': RegExp(r'\bLinearProgressIndicator\b'),
        'CircularProgressIndicator': RegExp(r'\bCircularProgressIndicator\b'),
        'CupertinoButton.filled': RegExp(r'\bCupertinoButton\.filled\b'),
        'LiquidRoundedRectangle': RegExp(r'\bLiquidRoundedRectangle\b'),
        'Material Icons.*': RegExp(r'(?<!Cupertino)\bIcons\.'),
      };

      final violations = <String>[];
      for (final entity in uiDir.listSync().whereType<File>()) {
        if (!entity.path.endsWith('.dart')) continue;
        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.trimLeft().startsWith('//')) continue;
          for (final entry in banned.entries) {
            if (entry.value.hasMatch(line)) {
              violations.add('${entity.path}:${i + 1}: uses ${entry.key}');
            }
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason:
            'UI regressions against docs/liquid-glass.md:\n${violations.join('\n')}',
      );
    },
  );

  testWidgets(
    'showGlassConfirmDialog supports destructive Liquid Glass capsule actions',
    (tester) async {
      bool? result;
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          brightnessResolver: Theme.maybeBrightnessOf,
          theme: GlassThemeData.simple(quality: GlassQuality.standard),
          child: MaterialApp(
            home: Builder(
              builder: (context) => Center(
                child: CupertinoButton(
                  onPressed: () async {
                    result = await showGlassConfirmDialog(
                      context: context,
                      title: '清除日志',
                      message: '确定要删除全部诊断记录吗？',
                      cancelLabel: '取消',
                      confirmLabel: '清除',
                      destructive: true,
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('open'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }

      expect(find.byType(CupertinoAlertDialog), findsNothing);
      expect(find.byType(GlassAlert), findsOneWidget);
      final surface = tester.widget<GlassContainer>(
        find.byKey(const ValueKey('glass-alert-surface')),
      );
      expect(surface.useOwnLayer, isTrue);
      expect(surface.shape, isA<LiquidRoundedSuperellipse>());

      final confirmButton = tester.widget<GlassAlertActionButton>(
        find.ancestor(
          of: find.text('清除'),
          matching: find.byType(GlassAlertActionButton),
        ),
      );
      expect(confirmButton.action.isDestructive, isTrue);
      expect(confirmButton.action.isPrimary, isFalse);

      await tester.tap(find.text('清除'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(result, isTrue);
      expect(find.byType(GlassAlert), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('PipIcon paints without Material Icons dependency', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: PipIcon(size: 18, color: Colors.white)),
      ),
    );
    expect(find.byType(PipIcon), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AdSkipCapsule renders Liquid Glass capsule for countdown & skip', (
    tester,
  ) async {
    var skipped = 0;
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        brightnessResolver: Theme.maybeBrightnessOf,
        theme: GlassThemeData.simple(quality: GlassQuality.standard),
        child: MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: AdSkipCapsule(
                key: const ValueKey('http-skip-ad'),
                canSkip: false,
                label: '广告 15 秒',
                onSkip: () => skipped++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final capsule = find.byKey(const ValueKey('http-skip-ad'));
    final glass = tester.widget<GlassContainer>(
      find.descendant(of: capsule, matching: find.byType(GlassContainer)),
    );
    expect(glass.useOwnLayer, isTrue);
    expect(glass.platformViewBackdrop, isTrue);
    expect(glass.shape, isA<LiquidRoundedSuperellipse>());
    expect(glass.quality, isNull);
    expect(glass.settings?.bodyMode, GlassBodyMode.clear);
    expect(glass.settings?.backerColor, isNull);
    expect(glass.settings?.blur, lessThanOrEqualTo(3.0));
    expect(find.byIcon(CupertinoIcons.forward_end_fill), findsNothing);
    await tester.tap(capsule);
    expect(skipped, 0);

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        brightnessResolver: Theme.maybeBrightnessOf,
        theme: GlassThemeData.simple(quality: GlassQuality.standard),
        child: MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: AdSkipCapsule(
                key: const ValueKey('http-skip-ad'),
                canSkip: true,
                label: '跳过广告',
                onSkip: () => skipped++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(CupertinoIcons.forward_end_fill), findsOneWidget);
    await tester.tap(capsule);
    expect(skipped, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'PlayerLiquidGlass and PlayerGlassCircleButton render clear iOS 26 glass optics across tones, tiers, and accessibility modes',
    (tester) async {
      var taps = 0;
      var longPresses = 0;

      for (final quality in GlassQuality.values) {
        for (final highContrast in [false, true]) {
          await tester.pumpWidget(
            LiquidGlassWidgets.wrap(
              brightnessResolver: Theme.maybeBrightnessOf,
              theme: GlassThemeData.simple(quality: quality),
              child: MediaQuery(
                data: MediaQueryData(
                  highContrast: highContrast,
                  disableAnimations: highContrast,
                ),
                child: MaterialApp(
                  home: Scaffold(
                    backgroundColor: Colors.black,
                    body: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final tone in PlayerGlassTone.values)
                            PlayerLiquidGlass(
                              key: ValueKey('tone-${tone.name}'),
                              tone: tone,
                              shape: const LiquidRoundedSuperellipse(
                                borderRadius: 18,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              child: Text(tone.name),
                            ),
                          PlayerGlassCircleButton(
                            key: const ValueKey('test-circle-btn'),
                            size: 52,
                            iconSize: 24,
                            icon: CupertinoIcons.play_fill,
                            opticalOffset: const Offset(2, 0),
                            semanticLabel: 'play',
                            onPressed: () => taps++,
                            onLongPress: () => longPresses++,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          final clearGlass = tester.widget<GlassContainer>(
            find.descendant(
              of: find.byKey(const ValueKey('tone-clear')),
              matching: find.byType(GlassContainer),
            ),
          );
          expect(clearGlass.useOwnLayer, isTrue);
          expect(clearGlass.platformViewBackdrop, isTrue);
          expect(clearGlass.quality, isNull);
          expect(clearGlass.settings?.bodyMode, GlassBodyMode.clear);
          expect(clearGlass.settings?.backerColor, isNull);
          expect(clearGlass.settings?.saturation, 1.0);
          expect(clearGlass.settings?.blur, lessThanOrEqualTo(3.0));
          expect(
            clearGlass.settings!.glassColor.a,
            highContrast ? greaterThan(0.35) : lessThan(0.25),
          );

          final scrubberGlass = tester.widget<GlassContainer>(
            find.descendant(
              of: find.byKey(const ValueKey('tone-scrubber')),
              matching: find.byType(GlassContainer),
            ),
          );
          expect(scrubberGlass.settings?.blur, lessThanOrEqualTo(2.0));
          expect(tester.takeException(), isNull);
        }
      }

      final circleBtn = find.byKey(const ValueKey('test-circle-btn'));
      expect(tester.getSize(circleBtn), const Size(52, 52));
      final buttonGlass = tester.widget<GlassContainer>(
        find.descendant(of: circleBtn, matching: find.byType(GlassContainer)),
      );
      expect(
        buttonGlass.shape,
        const LiquidRoundedSuperellipse(borderRadius: 26),
      );
      await tester.tap(circleBtn);
      await tester.pump();
      await tester.longPress(circleBtn);
      await tester.pump();
      expect(taps, 1);
      expect(longPresses, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(taps, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EpisodeChipButton, GlassActionPill, and GlassNavigationRail use superellipse glass styling',
    (tester) async {
      var selectedEpisode = 1;
      var retried = 0;
      var railTab = 0;
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          brightnessResolver: Theme.maybeBrightnessOf,
          theme: GlassThemeData.simple(quality: GlassQuality.minimal),
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 84,
                    child: EpisodeChipButton(
                      label: '2',
                      selected: false,
                      onTap: () => selectedEpisode = 2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  GlassActionPill(label: '重试', onTap: () => retried++),
                  const SizedBox(height: 12),
                  GlassNavigationRail(
                    width: 84,
                    settings: LiquidGlassSettings.ios27Light,
                    selectedIndex: railTab,
                    onSelected: (index) => railTab = index,
                    selectedColor: brandBlue,
                    indicatorColor: const Color(0x268e8e93),
                    destinations: const [
                      GlassNavigationRailDestination(
                        icon: CupertinoIcons.square_stack_fill,
                        label: '探索',
                      ),
                      GlassNavigationRailDestination(
                        icon: CupertinoIcons.calendar,
                        label: '排期',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('2'));
      await tester.tap(find.text('重试'));
      await tester.tap(find.byKey(const ValueKey('rail-tab-1')));
      await tester.pump();

      expect(selectedEpisode, 2);
      expect(retried, 1);
      expect(railTab, 1);
      expect(
        find.byKey(const ValueKey('rail-sliding-indicator')),
        findsOneWidget,
      );
      final railContainer = tester.widget<GlassContainer>(
        find.descendant(
          of: find.byType(GlassNavigationRail),
          matching: find.byType(GlassContainer),
        ),
      );
      expect(railContainer.quality, GlassQuality.minimal);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'iOS 26 multi-layer Liquid Glass AppIcon.icon is valid and wired in Runner.xcodeproj',
    () {
      final iconDir = Directory('ios/Runner/AppIcon.icon');
      final iconJsonFile = File('${iconDir.path}/icon.json');
      expect(iconDir.existsSync(), isTrue);
      expect(iconJsonFile.existsSync(), isTrue);

      final parsed =
          jsonDecode(iconJsonFile.readAsStringSync()) as Map<String, dynamic>;
      final fills = (parsed['fill-specializations'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(fills.length, greaterThanOrEqualTo(3));
      expect(fills.any((entry) => entry['appearance'] == 'dark'), isTrue);
      expect(fills.any((entry) => entry['appearance'] == 'tinted'), isTrue);

      final groups = (parsed['groups'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(groups.length, greaterThanOrEqualTo(3));
      for (final group in groups) {
        expect(group['specular'], isTrue);
        final layers = (group['layers'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(layers, isNotEmpty);
        for (final layer in layers) {
          expect(layer['glass'], isTrue);
          final imageName = layer['image-name'] as String;
          final assetFile = File('${iconDir.path}/Assets/$imageName');
          expect(
            assetFile.existsSync(),
            isTrue,
            reason: 'Missing AppIcon.icon layer asset: $imageName',
          );
        }
      }

      final pbxproj = File(
        'ios/Runner.xcodeproj/project.pbxproj',
      ).readAsStringSync();
      expect(pbxproj, contains('lastKnownFileType = folder.iconcomposer.icon'));
      expect(pbxproj, contains('path = AppIcon.icon;'));
      expect(pbxproj, contains('AppIcon.icon in Resources'));
      expect(pbxproj, contains('ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;'));
    },
  );

  test(
    'iOS 18+ AppIcon.appiconset defines Light, Dark, and Tinted icons with no unassigned PNGs',
    () {
      final iconSetDir = Directory(
        'ios/Runner/Assets.xcassets/AppIcon.appiconset',
      );
      final contentsFile = File('${iconSetDir.path}/Contents.json');
      expect(iconSetDir.existsSync(), isTrue);
      expect(contentsFile.existsSync(), isTrue);

      final manifest =
          jsonDecode(contentsFile.readAsStringSync()) as Map<String, dynamic>;
      final images = (manifest['images'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(images.length, 3);

      String? luminosityOf(Map<String, dynamic> entry) {
        final appearances = entry['appearances'] as List<dynamic>?;
        if (appearances == null) return null;
        for (final item in appearances.cast<Map<String, dynamic>>()) {
          if (item['appearance'] == 'luminosity') {
            return item['value'] as String?;
          }
        }
        return null;
      }

      expect(images.any((entry) => luminosityOf(entry) == null), isTrue);
      expect(images.any((entry) => luminosityOf(entry) == 'dark'), isTrue);
      expect(images.any((entry) => luminosityOf(entry) == 'tinted'), isTrue);

      final referenced = <String>{};
      for (final entry in images) {
        expect(entry['idiom'], 'universal');
        expect(entry['platform'], 'ios');
        expect(entry['size'], '1024x1024');
        final filename = entry['filename'] as String;
        referenced.add(filename);
        final file = File('${iconSetDir.path}/$filename');
        expect(file.existsSync(), isTrue, reason: 'Missing $filename');
        expect(file.lengthSync(), greaterThan(0));
      }

      final diskPngs = iconSetDir
          .listSync()
          .whereType<File>()
          .map((file) => file.uri.pathSegments.last)
          .where((name) => name.endsWith('.png'))
          .toSet();
      expect(diskPngs, equals(referenced));
    },
  );

  test(
    'Android adaptive launcher icon provides Light, Night, and Monochrome layers',
    () {
      const resRoot = 'android/app/src/main/res';
      final dayXml = File('$resRoot/mipmap-anydpi-v26/ic_launcher.xml');
      final nightXml = File('$resRoot/mipmap-night-anydpi-v26/ic_launcher.xml');
      final dayBg = File('$resRoot/drawable/ic_launcher_background.xml');
      final nightBg = File('$resRoot/drawable-night/ic_launcher_background.xml');

      expect(dayXml.existsSync(), isTrue);
      expect(nightXml.existsSync(), isTrue);
      expect(dayBg.existsSync(), isTrue);
      expect(nightBg.existsSync(), isTrue);

      final dayContent = dayXml.readAsStringSync();
      expect(dayContent, contains('@drawable/ic_launcher_background'));
      expect(dayContent, contains('@mipmap/ic_launcher_foreground'));
      expect(dayContent, contains('@mipmap/ic_launcher_monochrome'));

      final nightContent = nightXml.readAsStringSync();
      expect(nightContent, contains('@drawable/ic_launcher_background'));
      expect(nightContent, contains('@mipmap/ic_launcher_foreground_dark'));
      expect(nightContent, contains('@mipmap/ic_launcher_monochrome'));

      for (final density in const ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        for (final name in const [
          'ic_launcher.png',
          'ic_launcher_foreground.png',
          'ic_launcher_foreground_dark.png',
          'ic_launcher_monochrome.png',
        ]) {
          final file = File('$resRoot/mipmap-$density/$name');
          expect(file.existsSync(), isTrue, reason: 'Missing mipmap-$density/$name');
          expect(file.lengthSync(), greaterThan(0));
        }
      }
    },
  );
}
