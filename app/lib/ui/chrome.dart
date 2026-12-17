import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../core/models.dart';
import '../data/app_store.dart';
import 'player_glass.dart';

const brandBlue = Color(0xff007aff);
final _numericEpisodeRe = RegExp(r'^\d+(?:\.\d+)?$');

/// Shared numeric episode label formatter used across watch history, player,
/// and community boards.
String formatEpisodeNumberLabel(AppStore store, String rawLabel) =>
    _numericEpisodeRe.hasMatch(rawLabel)
    ? store.t('episodeNumber').replaceAll('{n}', rawLabel)
    : rawLabel;

/// Shared Simplified/Traditional weekday labels ordered Sunday (0) to Saturday (6).
List<String> bahaWeekdayLabels({required bool simplified}) => simplified
    ? const ['周日', '周一', '周二', '周三', '周四', '周五', '周六']
    : const ['週日', '週一', '週二', '週三', '週四', '週五', '週六'];

/// Resolves the active glass quality tier from the app's adaptive scope or
/// glass theme so floating surfaces follow the user's three-tier setting.
GlassQuality resolveGlassQuality(BuildContext context) {
  final adaptiveQuality = GlassAdaptiveScopeData.maybeOf(
    context,
  )?.effectiveQuality;
  final themeQuality = GlassThemeData.of(context).qualityFor(context);
  return adaptiveQuality ?? themeQuality ?? GlassQuality.standard;
}

/// Whether native shader-backed frosted glass is active for floating cards.
bool usesNativeGlassFrost(BuildContext context, {GlassQuality? quality}) =>
    ui.ImageFilter.isShaderFilterSupported &&
    (quality ?? resolveGlassQuality(context)) == GlassQuality.premium;

const _lightAlertShadow = [
  BoxShadow(color: Color(0x14000000), blurRadius: 1, spreadRadius: 0.5),
  BoxShadow(color: Color(0x1E000000), blurRadius: 36, offset: Offset(0, 14)),
  BoxShadow(color: Color(0x0C000000), blurRadius: 10, offset: Offset(0, 3)),
];

/// Optical settings calibrated for iOS 26 floating Liquid Glass alerts & HUDs.
LiquidGlassSettings glassAlertSettings(
  BuildContext context, {
  GlassQuality? quality,
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  if (usesNativeGlassFrost(context, quality: quality)) {
    return dark
        ? LiquidGlassSettings.ios27Dark.copyWith(
            glassColor: const Color(0x2CFFFFFF),
            frost: 18,
            frostOpacity: .86,
            bodyShade: .34,
          )
        : LiquidGlassSettings.ios27Light.copyWith(
            glassColor: const Color(0x98F8F8FA),
            frost: 18,
            frostOpacity: .78,
            shadow: _lightAlertShadow,
          );
  }

  return dark
      ? const LiquidGlassSettings(
          glassColor: Color(0xAD222228),
          backerColor: Color(0x22101014),
          blur: 18,
          thickness: 22,
          saturation: 1.45,
          lightIntensity: .7,
          ambientStrength: .22,
          refractiveIndex: 1.2,
          chromaticAberration: 0,
          shadowElevation: 0,
        )
      : const LiquidGlassSettings(
          glassColor: Color(0xB8FAFAFD),
          blur: 18,
          thickness: 22,
          saturation: 1.75,
          lightIntensity: .9,
          ambientStrength: .35,
          refractiveIndex: 1.22,
          chromaticAberration: 0,
          shadow: _lightAlertShadow,
        );
}

GlassIconButton glassBackButton(
  BuildContext context,
  AppStore store, {
  VoidCallback? onPressed,
}) => GlassIconButton(
  semanticLabel: store.t('back'),
  icon: const Icon(CupertinoIcons.chevron_back),
  onPressed: onPressed ?? () => Navigator.pop(context),
);

GlassIconButton glassCloseButton(
  BuildContext context,
  AppStore store, {
  VoidCallback? onPressed,
  Color? iconColor,
  Key? key,
}) => GlassIconButton(
  key: key,
  semanticLabel: store.t('close'),
  icon: Icon(CupertinoIcons.xmark, color: iconColor),
  onPressed: onPressed ?? () => Navigator.pop(context),
);

/// Platform-native CJK font fallback chain ordered by script so Simplified and
/// Traditional Chinese render with proper regional glyphs without bundling
/// multi-megabyte font files.
List<String> bahaFontFallback({required bool simplified}) => simplified
    ? const [
        'PingFang SC',
        'Noto Sans CJK SC',
        'Source Han Sans SC',
        'Microsoft YaHei',
      ]
    : const [
        'PingFang TC',
        'Noto Sans CJK TC',
        'Source Han Sans TC',
        'Microsoft JhengHei',
      ];

List<String> bahaFontFallbackOf(BuildContext context) => bahaFontFallback(
  simplified: Localizations.maybeLocaleOf(context)?.scriptCode == 'Hans',
);
const mediaGlass = LiquidGlassSettings(
  bodyMode: GlassBodyMode.clear,
  glassColor: Color(0x35ffffff),
  backerColor: Color(0x25ffffff),
  thickness: 12,
  blur: 5,
);

/// Shared continuous-superellipse corner radius tokens across the app.
abstract final class BahaRadius {
  static const double hero = 26;
  static const double card = 22;
  static const double tile = 18;
  static const double thumb = 14;
  static const double chip = 15;
}

Color secondary(BuildContext context) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: .55);

/// Unified opaque content-card surface decoration using continuous superellipse
/// corners, a hairline edge border, and gentle elevation.
ShapeDecoration bahaCardDecoration(
  BuildContext context, {
  double borderRadius = BahaRadius.card,
  double tintAlpha = .055,
  bool elevated = true,
  bool community = false,
  Color? color,
}) {
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  final surfaceColor =
      color ??
      Color.alphaBlend(
        secondary(context).withValues(alpha: tintAlpha),
        theme.scaffoldBackgroundColor,
      );
  return ShapeDecoration(
    color: surfaceColor,
    shape: RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(borderRadius),
      side: BorderSide(
        color: dark ? const Color(0x18ffffff) : const Color(0x0d000000),
        width: 0.5,
      ),
    ),
    shadows: elevated
        ? [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: community ? (dark ? .32 : .10) : (dark ? .28 : .06),
              ),
              blurRadius: community ? 20 : 16,
              offset: Offset(0, community ? 8 : 6),
            ),
            BoxShadow(
              color: Colors.black.withValues(
                alpha: community ? (dark ? .20 : .06) : (dark ? .16 : .03),
              ),
              blurRadius: community ? 4 : 3,
              offset: Offset(0, community ? 2 : 1),
            ),
          ]
        : null,
  );
}

/// Shared keyboard-focus, Enter/Space activation, pointer-hover, and press
/// tracking wrapper for custom interactive surfaces.
class BahaInteractiveRegion extends StatefulWidget {
  const BahaInteractiveRegion({
    required this.onTap,
    required this.builder,
    this.autofocus = false,
    this.gestureKey,
    this.excludeGestureSemantics = false,
    super.key,
  });

  final VoidCallback? onTap;
  final Widget Function(
    BuildContext context,
    bool pressed,
    bool hovered,
    bool focused,
  )
  builder;
  final bool autofocus;
  final Key? gestureKey;
  final bool excludeGestureSemantics;

  @override
  State<BahaInteractiveRegion> createState() => _BahaInteractiveRegionState();
}

class _BahaInteractiveRegionState extends State<BahaInteractiveRegion> {
  bool _pressed = false;
  bool _hovered = false;
  bool _focused = false;

  @override
  void didUpdateWidget(covariant BahaInteractiveRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onTap == null && (_pressed || _hovered)) {
      _pressed = false;
      _hovered = false;
    }
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Focus(
      autofocus: widget.autofocus,
      canRequestFocus: enabled,
      onFocusChange: (focused) {
        if (_focused != focused) setState(() => _focused = focused);
      },
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        child: Actions(
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                if (enabled) widget.onTap?.call();
                return null;
              },
            ),
          },
          child: MouseRegion(
            cursor: enabled
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
            onExit: enabled ? (_) => setState(() => _hovered = false) : null,
            child: GestureDetector(
              key: widget.gestureKey,
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: widget.excludeGestureSemantics,
              onTapDown: enabled ? (_) => _setPressed(true) : null,
              onTapUp: enabled ? (_) => _setPressed(false) : null,
              onTapCancel: enabled ? () => _setPressed(false) : null,
              onTap: widget.onTap,
              child: widget.builder(context, _pressed, _hovered, _focused),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tactile press-scale, keyboard focus, and pointer-hover feedback for
/// interactive cards & rows.
class PressableSurface extends StatelessWidget {
  const PressableSurface({
    required this.onTap,
    required this.child,
    this.pressedScale = 0.975,
    super.key,
  });

  final VoidCallback? onTap;
  final Widget child;
  final double pressedScale;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return BahaInteractiveRegion(
      onTap: onTap,
      builder: (context, pressed, _, _) => AnimatedScale(
        scale: !reduceMotion && pressed ? pressedScale : 1.0,
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: child,
      ),
    );
  }
}

/// Top-inset-aware pull-to-refresh sliver for `GlassScaffold(extendBody: true)`
/// pages so the spinner appears cleanly below the status bar and `GlassAppBar`.
class BahaSliverRefreshControl extends StatelessWidget {
  const BahaSliverRefreshControl({
    required this.topInset,
    required this.onRefresh,
    super.key,
  });

  final double topInset;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: EdgeInsets.only(top: topInset),
    sliver: CupertinoSliverRefreshControl(onRefresh: onRefresh),
  );
}

/// Unified iOS 26 Liquid Glass segmented control with consistent typography,
/// dynamic text-scale sizing, and light/dark highlight tokens.
class BahaSegmentedControl extends StatelessWidget {
  const BahaSegmentedControl({
    required this.segments,
    required this.selectedIndex,
    required this.onSegmentSelected,
    this.fontSize = 13,
    this.minHeight = 38,
    this.insideGlassContainer = false,
    this.insetIndicator = false,
    super.key,
  }) : isScrollable = false,
       labelPadding = null;

  const BahaSegmentedControl.scrollable({
    required this.segments,
    required this.selectedIndex,
    required this.onSegmentSelected,
    this.fontSize = 12.5,
    this.minHeight = 38,
    this.labelPadding = const EdgeInsets.symmetric(horizontal: 14),
    super.key,
  }) : isScrollable = true,
       insetIndicator = false,
       insideGlassContainer = false;

  final List<GlassSegment> segments;
  final int selectedIndex;
  final ValueChanged<int> onSegmentSelected;
  final double fontSize;
  final double minHeight;
  final bool isScrollable;
  final bool insideGlassContainer;

  /// Keeps the moving lens inside its track, even during a fast drag.
  final bool insetIndicator;
  final EdgeInsetsGeometry? labelPadding;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final textScaler = MediaQuery.textScalerOf(context);
    final controlHeight = (textScaler.scale(fontSize) + 22).clamp(
      minHeight,
      58.0,
    );
    final bgColor = insideGlassContainer
        ? (dark ? const Color(0x22ffffff) : const Color(0x14000000))
        : (dark ? const Color(0x1affffff) : const Color(0x14000000));
    final indicatorColor = insideGlassContainer
        ? (dark ? const Color(0x3affffff) : Colors.white)
        : (dark ? const Color(0x30ffffff) : Colors.white);
    final fallback = bahaFontFallbackOf(context);
    final selectedStyle = TextStyle(
      fontFamilyFallback: fallback,
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      color: dark ? Colors.white : brandBlue,
    );
    final unselectedStyle = TextStyle(
      fontFamilyFallback: fallback,
      fontSize: fontSize,
      fontWeight: FontWeight.w500,
      color: secondary(context),
    );
    if (isScrollable) {
      return GlassSegmentedControl.scrollable(
        height: controlHeight,
        borderRadius: controlHeight / 2,
        maskingQuality: MaskingQuality.off,
        labelPadding:
            labelPadding ?? const EdgeInsets.symmetric(horizontal: 14),
        backgroundColor: bgColor,
        indicatorColor: indicatorColor,
        selectedTextStyle: selectedStyle,
        unselectedTextStyle: unselectedStyle,
        selectedIndex: selectedIndex,
        segments: segments,
        onSegmentSelected: onSegmentSelected,
      );
    }
    final reduceMotion =
        insetIndicator && MediaQuery.disableAnimationsOf(context);
    final inset = insideGlassContainer || insetIndicator;
    // The lens stretches vertically by up to 24% during a horizontal drag.
    final padding = insetIndicator ? controlHeight * .11 : 2.0;
    final control = GlassSegmentedControl(
      key: reduceMotion ? ValueKey(selectedIndex) : null,
      height: controlHeight,
      borderRadius: controlHeight / 2,
      padding: EdgeInsets.all(padding),
      indicatorBorderRadius: insetIndicator ? controlHeight / 2 - padding : null,
      backgroundColor: insetIndicator ? CupertinoColors.transparent : bgColor,
      indicatorColor: indicatorColor,
      indicatorExpansion: inset
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      indicatorPinchStrength: inset ? 0.0 : 0.4,
      indicatorSettings: insetIndicator
          ? LiquidGlassSettings(
              glassColor: dark
                  ? const Color(0x30ffffff)
                  : const Color(0x99ffffff),
              thickness: 8,
              refractiveIndex: 1.02,
              lightIntensity: .45,
            )
          : null,
      selectedTextStyle: selectedStyle,
      unselectedTextStyle: unselectedStyle,
      selectedIndex: selectedIndex,
      segments: segments,
      onSegmentSelected: onSegmentSelected,
    );
    if (!insetIndicator) return control;

    final radius = BorderRadius.circular(controlHeight / 2);
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: radius,
          side: BorderSide(
            color: dark ? const Color(0x26ffffff) : const Color(0x14000000),
            width: .5,
          ),
        ),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            CupertinoColors.tertiarySystemFill.resolveFrom(context),
            CupertinoColors.secondarySystemFill.resolveFrom(context),
          ],
        ),
      ),
      child: ClipRSuperellipse(borderRadius: radius, child: control),
    );
  }
}

/// Floating iOS 26 Liquid Glass HUD toast that surfaces [AppStore.notice]
/// updates across all native routes.
class GlassNoticeToast extends StatefulWidget {
  const GlassNoticeToast({required this.store, super.key});

  final AppStore store;

  @override
  State<GlassNoticeToast> createState() => _GlassNoticeToastState();
}

class _GlassNoticeToastState extends State<GlassNoticeToast> {
  late int _seenRevision;
  String? _message;
  bool _visible = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _seenRevision = widget.store.noticeRevision;
    widget.store.noticeEvents.addListener(_onStoreChanged);
  }

  @override
  void didUpdateWidget(covariant GlassNoticeToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.noticeEvents.removeListener(_onStoreChanged);
      _seenRevision = widget.store.noticeRevision;
      _hideTimer?.cancel();
      _hideTimer = null;
      _visible = false;
      widget.store.noticeEvents.addListener(_onStoreChanged);
    }
  }

  void _onStoreChanged() {
    final store = widget.store;
    if (store.noticeRevision == _seenRevision) return;
    _seenRevision = store.noticeRevision;
    final text = store.notice;
    // OfficialBrowser already displays store.notice inline while open.
    if (text == null ||
        text.isEmpty ||
        (store.browserVisible && !store.usesNativeHttpPlayback)) {
      return;
    }
    _hideTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _message = text;
      _visible = true;
    });
    _hideTimer = Timer(const Duration(milliseconds: 2600), _hide);
  }

  void _hide() {
    if (!mounted) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    setState(() {
      _visible = false;
      if (reduceMotion) _message = null;
    });
  }

  void _dismiss() {
    _hideTimer?.cancel();
    _hideTimer = null;
    if (_visible && mounted) _hide();
  }

  @override
  void dispose() {
    widget.store.noticeEvents.removeListener(_onStoreChanged);
    _hideTimer?.cancel();
    super.dispose();
  }

  bool _isPositive(String text) {
    final store = widget.store;
    return text == store.t('added') ||
        text == store.t('removed') ||
        text == store.t('historyCleared') ||
        text == store.t('commentSent') ||
        text == store.t('replySent');
  }

  @override
  Widget build(BuildContext context) {
    final text = _message;
    if (text == null) return const SizedBox.shrink();
    final safe = MediaQuery.paddingOf(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final positive = _isPositive(text);
    final accent = positive ? brandBlue : CupertinoColors.systemOrange;
    final ink = dark ? Colors.white : const Color(0xff1c1c1e);
    return IgnorePointer(
      ignoring: !_visible,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, safe.top + 54, 20, 0),
        child: Align(
          alignment: Alignment.topCenter,
          child: AnimatedSlide(
            offset: _visible ? Offset.zero : const Offset(0, -0.35),
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: AnimatedOpacity(
              opacity: _visible ? 1 : 0,
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              onEnd: () {
                if (!_visible && _message != null && mounted) {
                  setState(() => _message = null);
                }
              },
              child: Semantics(
                liveRegion: true,
                label: text,
                child: GestureDetector(
                  key: const ValueKey('global-notice-toast'),
                  onTap: _dismiss,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: GlassContainer(
                      useOwnLayer: true,
                      settings: glassAlertSettings(context),
                      shape: const LiquidRoundedSuperellipse(borderRadius: 22),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 11,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            positive
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.exclamationmark_circle_fill,
                            size: 18,
                            color: accent,
                          ),
                          const SizedBox(width: 9),
                          Flexible(
                            child: Text(
                              text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ink,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                height: 1.35,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Apple SF Symbols-style Picture-in-Picture glyph matching CupertinoIcons
/// stroke weight and rounded corners without relying on Material Icons.
class PipIcon extends StatelessWidget {
  const PipIcon({this.size, this.color, this.shadows, super.key});

  final double? size;
  final Color? color;
  final List<Shadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final effectiveSize = size ?? theme.size ?? 18.0;
    final effectiveColor = color ?? theme.color ?? CupertinoColors.white;
    return SizedBox.square(
      dimension: effectiveSize,
      child: CustomPaint(
        painter: _PipIconPainter(effectiveColor, shadows: shadows),
      ),
    );
  }
}

class _PipIconPainter extends CustomPainter {
  const _PipIconPainter(this.color, {this.shadows});

  final Color color;
  final List<Shadow>? shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final stroke = (s * 0.095).clamp(1.2, 2.2);
    final frameWidth = s * 0.90;
    final frameHeight = s * 0.72;
    final frameRect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: frameWidth,
      height: frameHeight,
    );
    final frameRRect = RRect.fromRectAndRadius(
      frameRect,
      Radius.circular(s * 0.16),
    );
    final inset = stroke * 1.35;
    final pipWidth = frameWidth * 0.44;
    final pipHeight = frameHeight * 0.42;
    final pipRect = Rect.fromLTWH(
      frameRect.right - inset - pipWidth,
      frameRect.bottom - inset - pipHeight,
      pipWidth,
      pipHeight,
    );
    final pipRRect = RRect.fromRectAndRadius(
      pipRect,
      Radius.circular(s * 0.09),
    );
    if (shadows case final list? when list.isNotEmpty) {
      for (final shadow in list) {
        final blur = shadow.blurSigma > 0
            ? MaskFilter.blur(BlurStyle.normal, shadow.blurSigma)
            : null;
        canvas.drawRRect(
          frameRRect.shift(shadow.offset),
          Paint()
            ..color = shadow.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..maskFilter = blur,
        );
        canvas.drawRRect(
          pipRRect.shift(shadow.offset),
          Paint()
            ..color = shadow.color
            ..maskFilter = blur,
        );
      }
    }
    canvas.drawRRect(
      frameRRect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    canvas.drawRRect(pipRRect, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PipIconPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.shadows != shadows;
}

class Artwork extends StatelessWidget {
  const Artwork(
    this.url, {
    this.width,
    this.height,
    this.minDecodeHeight,
    super.key,
  });
  final String? url;
  final double? width, height, minDecodeHeight;
  @override
  Widget build(BuildContext context) {
    if (url == null) {
      return SizedBox(width: width, height: height, child: _placeholder(context));
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    Widget image(double? displayWidth, double? displayHeight) {
      if (displayWidth != null && displayWidth * dpr <= 1) {
        return SizedBox(width: width, height: height);
      }
      final effectiveHeight = minDecodeHeight ?? displayHeight;
      final bool tallCover =
          displayWidth != null &&
          effectiveHeight != null &&
          effectiveHeight > displayWidth * 0.65;
      // Avoid upscaling blur when a 16:9 cover fills a tall portrait hero box.
      final targetWidth = displayWidth == null
          ? null
          : tallCover
          ? math.max(displayWidth, effectiveHeight * (16 / 9))
          : displayWidth;
      return CachedNetworkImage(
        imageUrl: url!,
        width: width,
        height: height,
        memCacheWidth: targetWidth == null
            ? null
            : math.min(2048, (targetWidth * dpr).ceil()),
        fit: BoxFit.cover,
        fadeInDuration: const Duration(milliseconds: 180),
        fadeOutDuration: Duration.zero,
        placeholder: (context, url) => _placeholder(context),
        errorWidget: (context, url, error) => _placeholder(context),
      );
    }

    if (width != null) return image(width, height);
    return LayoutBuilder(
      builder: (context, constraints) => image(
        constraints.hasBoundedWidth ? constraints.maxWidth : null,
        constraints.hasBoundedHeight ? constraints.maxHeight : height,
      ),
    );
  }

  Widget _placeholder(BuildContext context) => ColoredBox(
    color: secondary(context).withValues(alpha: .08),
    child: Center(
      child: Icon(CupertinoIcons.film, color: secondary(context), size: 32),
    ),
  );
}

class AccountAvatar extends StatelessWidget {
  const AccountAvatar({required this.store, required this.onTap, super.key});
  final AppStore store;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final button = GlassIconButton(
      semanticLabel: store.t('me'),
      onPressed: onTap,
      size: 44,
      icon: AccountPortrait(
        profile: store.accountProfile,
        cacheVersion: store.accountPortraitVersion,
        size: 32,
      ),
    );
    return Semantics(
      identifier: 'account-button',
      child: store.verificationRequired
          ? GlassBadge.dot(
              dotColor: brandBlue,
              semanticLabel: store.t('officialVerification'),
              child: button,
            )
          : button,
    );
  }
}

class CircularAvatarImage extends StatelessWidget {
  const CircularAvatarImage({
    required this.url,
    required this.size,
    this.imageKey,
    this.maxCacheDimension = 256,
    super.key,
  });

  final String? url;
  final double size;
  final Key? imageKey;
  final int maxCacheDimension;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      CupertinoIcons.person_crop_circle_fill,
      size: size,
      color: secondary(context),
    );
    final source = url;
    if (source == null) return fallback;
    final cacheSize = (size * MediaQuery.devicePixelRatioOf(context))
        .ceil()
        .clamp(32, maxCacheDimension);
    return ClipOval(
      child: Image(
        image: CachedNetworkImageProvider(
          source,
          maxWidth: cacheSize,
          maxHeight: cacheSize,
        ),
        key: imageKey,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : fallback,
        errorBuilder: (context, error, stack) => fallback,
      ),
    );
  }
}

class AccountPortrait extends StatelessWidget {
  const AccountPortrait({
    required this.profile,
    this.cacheVersion,
    this.size = 52,
    super.key,
  });
  final AccountProfile? profile;
  final int? cacheVersion;
  final double size;

  @override
  Widget build(BuildContext context) => CircularAvatarImage(
    url: profile?.avatar,
    size: size,
    imageKey: profile == null ? null : ValueKey((profile!.id, cacheVersion)),
  );
}

/// Label/value work-metadata list shared by DetailPage and PlayerPage.
class AnimeMetadataSection extends StatelessWidget {
  const AnimeMetadataSection({
    required this.title,
    required this.items,
    super.key,
  });

  final String title;
  final List<Metadata> items;

  @override
  Widget build(BuildContext context) {
    final labelWidth = MediaQuery.textScalerOf(
      context,
    ).scale(78.0).clamp(90.0, 140.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeading(title),
        const SizedBox(height: 14),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SizedBox(
                  width: labelWidth,
                  child: Text(
                    item.label,
                    style: TextStyle(color: secondary(context), fontSize: 13),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.value,
                    style: const TextStyle(fontSize: 13, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Inline status text with a compact Liquid Glass retry pill.
class InlineRetryMessage extends StatelessWidget {
  const InlineRetryMessage({
    required this.message,
    required this.retryLabel,
    required this.onRetry,
    this.padding = EdgeInsets.zero,
    this.pillHeight = 42,
    this.pillMinWidth,
    super.key,
  });

  final String message;
  final String retryLabel;
  final VoidCallback onRetry;
  final EdgeInsetsGeometry padding;
  final double pillHeight;
  final double? pillMinWidth;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          message,
          style: TextStyle(color: secondary(context), height: 1.6),
        ),
        const SizedBox(height: 12),
        GlassActionPill(
          label: retryLabel,
          height: pillHeight,
          minWidth: pillMinWidth,
          onTap: onRetry,
        ),
      ],
    ),
  );
}

/// Non-scrolling fixed-column grid rendered as rows of equal-width columns.
class FixedColumnGrid extends StatelessWidget {
  const FixedColumnGrid({
    required this.columns,
    required this.itemCount,
    required this.itemBuilder,
    this.columnGap = 14,
    this.rowGap = 18,
    this.crossAxisAlignment = CrossAxisAlignment.start,
    super.key,
  });

  final int columns;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double columnGap;
  final double rowGap;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final rows = (itemCount / columns).ceil();
    return Column(
      children: [
        for (var row = 0; row < rows; row++) ...[
          if (row > 0) SizedBox(height: rowGap),
          Row(
            crossAxisAlignment: crossAxisAlignment,
            children: [
              for (var col = 0; col < columns; col++) ...[
                if (col > 0) SizedBox(width: columnGap),
                Expanded(
                  child: row * columns + col < itemCount
                      ? itemBuilder(context, row * columns + col)
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {this.onTap, this.actionLabel, super.key});
  final String title;
  final VoidCallback? onTap;
  final String? actionLabel;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
      ),
      if (onTap != null)
        Semantics(
          button: true,
          label: actionLabel ?? title,
          excludeSemantics: true,
          onTap: onTap,
          child: CupertinoButton(
            padding: const EdgeInsets.only(left: 12),
            minimumSize: const Size(44, 44),
            onPressed: onTap,
            child: const Icon(CupertinoIcons.chevron_right, size: 17),
          ),
        ),
    ],
  );
}

class AnimeTile extends StatelessWidget {
  const AnimeTile({
    required this.store,
    required this.anime,
    required this.onTap,
    this.poster = false,
    this.titleLines = 2,
    this.showUpdateTime = false,
    super.key,
  });
  final AppStore store;
  final Anime anime;
  final VoidCallback onTap;
  final bool poster;
  final int titleLines;
  final bool showUpdateTime;
  @override
  Widget build(BuildContext context) {
    final subtitle = [
      if (showUpdateTime) anime.updateTime,
      anime.episodeLabel ?? anime.year,
    ].whereType<String>().where((e) => e.isNotEmpty).join(' · ');
    final favorite = store.isFavorite(anime);
    final semanticLabel = [
      anime.title,
      if (subtitle.isNotEmpty) subtitle,
      if (favorite) store.t('saved'),
    ].join(', ');
    return PressableSurface(
      onTap: onTap,
      child: Semantics(
        button: true,
        label: semanticLabel,
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: poster ? .72 : 16 / 9,
              child: ClipRSuperellipse(
                borderRadius: BorderRadius.circular(BahaRadius.tile),
                child: Artwork(poster ? anime.artwork : anime.cover),
              ),
            ),
            const SizedBox(height: 9),
            Text(
              anime.title,
              maxLines: titleLines,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: secondary(context)),
                  ),
                ),
                if (favorite)
                  const Icon(
                    CupertinoIcons.bookmark_fill,
                    color: brandBlue,
                    size: 12,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class AnimeRow extends StatelessWidget {
  const AnimeRow({
    required this.store,
    required this.anime,
    required this.onTap,
    super.key,
  });
  final AppStore store;
  final Anime anime;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final buttonHeight = (textScaler.scale(13) + 23).clamp(36.0, 50.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Row(
        children: [
          Expanded(
            child: PressableSurface(
              pressedScale: 0.985,
              onTap: onTap,
              child: Row(
                children: [
                  ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(BahaRadius.thumb),
                    child: Artwork(anime.artwork, width: 62, height: 62),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          anime.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          anime.episodeLabel ?? anime.year ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: secondary(context),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          GlassActionPill(
            label: store.t('watch'),
            onTap: () => store.play(anime),
            height: buttonHeight,
            minWidth: 70,
            fontSize: 13,
            horizontalPadding: 14,
          ),
        ],
      ),
    );
  }
}

/// Standard iOS 26 Liquid Glass capsule pill button for retries, sign-in
/// prompts, and inline actions. Adapts its height and width cleanly to
/// accessibility text scales.
class GlassActionPill extends StatelessWidget {
  const GlassActionPill({
    required this.label,
    required this.onTap,
    this.width,
    this.minWidth,
    this.height = 42,
    this.fontSize = 14,
    this.horizontalPadding,
    this.icon,
    this.trailingIcon,
    this.useOwnLayer = false,
    this.platformViewBackdrop = false,
    this.playerTone,
    this.settings,
    this.foregroundColor,
    super.key,
  });

  final String label;
  final VoidCallback onTap;
  final double? width;
  final double? minWidth;
  final double height;
  final double fontSize;
  final double? horizontalPadding;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool useOwnLayer;
  final bool platformViewBackdrop;
  final PlayerGlassTone? playerTone;
  final LiquidGlassSettings? settings;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final effectiveHeight = (textScaler.scale(fontSize) + 22)
        .clamp(height, math.max(height, 64.0))
        .toDouble();
    final fg = foregroundColor ?? brandBlue;
    final hPad = horizontalPadding ?? (width == null ? 18.0 : 12.0);
    final shape = LiquidRoundedSuperellipse(borderRadius: effectiveHeight / 2);
    final tone = playerTone;
    final shadows = tone != null ? playerGlassGlyphShadows : null;
    final inner = Padding(
      padding: EdgeInsets.symmetric(horizontal: hPad),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Icon(icon, size: fontSize + 1, color: fg, shadows: shadows),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                shadows: shadows,
              ),
            ),
          ),
          if (trailingIcon != null) ...[
            const SizedBox(width: 6),
            Icon(trailingIcon, size: fontSize - 1, color: fg, shadows: shadows),
          ],
        ],
      ),
    );
    final Widget content = tone != null
        ? SizedBox(
            width: width,
            height: effectiveHeight,
            child: PlayerLiquidGlassOpticalLayer(
              shape: shape,
              tone: tone,
              platformViewBackdrop: platformViewBackdrop,
              child: Center(widthFactor: width == null ? 1.0 : null, child: inner),
            ),
          )
        : inner;
    final effectiveSettings =
        settings ??
        (tone != null ? playerOverlayGlassSettings(context, tone: tone) : null);
    Widget button = GlassButton.custom(
      shape: shape,
      useOwnLayer: useOwnLayer,
      platformViewBackdrop: platformViewBackdrop,
      settings: effectiveSettings,
      label: label,
      onTap: onTap,
      width: width,
      height: effectiveHeight,
      child: content,
    );
    if (tone != null) {
      button = DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape,
          shadows: const [
            BoxShadow(
              color: Color(0x47000000),
              blurRadius: 14,
              blurStyle: BlurStyle.outer,
            ),
          ],
        ),
        child: button,
      );
    }
    if (minWidth != null && width == null) {
      return ConstrainedBox(
        constraints: BoxConstraints(minWidth: minWidth!),
        child: button,
      );
    }
    return button;
  }
}

const episodeGridChipHeight = 40.0;
const episodeGridSpacing = 10.0;

void scheduleScrollToCurrentEpisode({
  required ScrollController? Function() controller,
  required bool Function() mounted,
  required List<Episode> episodes,
  required String? currentId,
  required int columns,
}) {
  if (currentId == null) return;
  final index = episodes.indexWhere((ep) => ep.id == currentId);
  if (index < columns) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final current = controller();
    if (!mounted() || current == null || !current.hasClients) return;
    final row = index ~/ columns;
    final target = math.max(
      0.0,
      (row - 1) * (episodeGridChipHeight + episodeGridSpacing),
    );
    final maxExtent = current.position.maxScrollExtent;
    if (maxExtent > 0) current.jumpTo(target.clamp(0.0, maxExtent));
  });
}

/// Shared continuous-superellipse episode chip used across Detail and Player.
class EpisodeChipButton extends StatelessWidget {
  const EpisodeChipButton({
    required this.label,
    required this.onTap,
    this.selected = false,
    this.horizontalPadding = 4,
    super.key,
  });

  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final enabled = onTap != null;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(BahaRadius.chip),
      side: selected
          ? const BorderSide(color: Color(0x33ffffff), width: 0.5)
          : BorderSide.none,
    );
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      onTap: enabled ? onTap : null,
      child: BahaInteractiveRegion(
        onTap: onTap,
        excludeGestureSemantics: true,
        builder: (context, pressed, _, _) {
          final fill = selected
              ? (pressed ? brandBlue.withValues(alpha: .84) : brandBlue)
              : pressed
              ? (dark ? const Color(0x28ffffff) : const Color(0x1a000000))
              : secondary(context).withValues(alpha: .08);
          return AnimatedScale(
            scale: !reduceMotion && pressed ? 0.96 : 1.0,
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 110),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: reduceMotion || pressed
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.symmetric(
                vertical: 12,
                horizontal: horizontalPadding,
              ),
              decoration: ShapeDecoration(
                color: fill,
                shape: shape,
                shadows: selected
                    ? [
                        BoxShadow(
                          color: brandBlue.withValues(alpha: dark ? .32 : .22),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              alignment: Alignment.center,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  color: selected ? Colors.white : brandBlue,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
