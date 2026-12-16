import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'chrome.dart';

/// Subtle contact shadow for white icons and digits over clear Liquid Glass so
/// controls remain legible even when bright video frames pass behind them.
const playerGlassGlyphShadows = [
  Shadow(color: Color(0x75000000), blurRadius: 8, offset: Offset(0, 1)),
];

/// Optical presets calibrated after Apple's iOS 26 clear Liquid Glass media
/// controls (low blur, crystal-clear interior, directional dual-lobe specular
/// rim, and curved Fresnel meniscus depth).
enum PlayerGlassTone {
  /// Crystal-clear media controls: circular buttons, action capsules, wings,
  /// rate badge, double-tap flash, DLNA status, speed indicator, ad countdown.
  clear,

  /// Ultra-sheer slim capsule for the bottom fullscreen scrubber track.
  scrubber,

  /// Higher-luminance interactive CTA pills over video (skip ad, next episode).
  prominent,

  /// Lightly softened crystal lens for dense HUD overlays (swipe seek preview).
  hud,

  /// Translucent smoked crystal panel for fullscreen modal overlays (episodes).
  panel,
}

@immutable
class _PlayerGlassSpec {
  const _PlayerGlassSpec({
    required this.blur,
    required this.tintColor,
    required this.highContrastTintColor,
    required this.surfaceSheenPeak,
    required this.surfaceSheenCounter,
    required this.fresnelEdgePeak,
    required this.rimHairlineAlpha,
    required this.rimPrimaryAlpha,
    required this.rimCounterAlpha,
    required this.rimTopEdgeAlpha,
    required this.rimBottomEdgeAlpha,
    required this.rimStrokeWidth,
    required this.innerBevelAlpha,
    required this.innerBevelWidth,
    required this.outerShadowAlpha,
    required this.outerShadowBlur,
  });

  final double blur;
  final Color tintColor;
  final Color highContrastTintColor;
  final double surfaceSheenPeak;
  final double surfaceSheenCounter;
  final double fresnelEdgePeak;
  final double rimHairlineAlpha;
  final double rimPrimaryAlpha;
  final double rimCounterAlpha;
  final double rimTopEdgeAlpha;
  final double rimBottomEdgeAlpha;
  final double rimStrokeWidth;
  final double innerBevelAlpha;
  final double innerBevelWidth;
  final double outerShadowAlpha;
  final double outerShadowBlur;

  static _PlayerGlassSpec of(PlayerGlassTone tone) => switch (tone) {
    PlayerGlassTone.clear => const _PlayerGlassSpec(
      blur: 2.2,
      tintColor: Color(0x2E0B0F16),
      highContrastTintColor: Color(0x660B0F16),
      surfaceSheenPeak: 0.17,
      surfaceSheenCounter: 0.11,
      fresnelEdgePeak: 0.22,
      rimHairlineAlpha: 0.15,
      rimPrimaryAlpha: 0.64,
      rimCounterAlpha: 0.44,
      rimTopEdgeAlpha: 0.22,
      rimBottomEdgeAlpha: 0.14,
      rimStrokeWidth: 1.15,
      innerBevelAlpha: 0.22,
      innerBevelWidth: 4.0,
      outerShadowAlpha: 0.28,
      outerShadowBlur: 12,
    ),
    PlayerGlassTone.scrubber => const _PlayerGlassSpec(
      blur: 1.8,
      tintColor: Color(0x240B0F16),
      highContrastTintColor: Color(0x590B0F16),
      surfaceSheenPeak: 0.12,
      surfaceSheenCounter: 0.08,
      fresnelEdgePeak: 0.15,
      rimHairlineAlpha: 0.13,
      rimPrimaryAlpha: 0.54,
      rimCounterAlpha: 0.36,
      rimTopEdgeAlpha: 0.20,
      rimBottomEdgeAlpha: 0.12,
      rimStrokeWidth: 1.0,
      innerBevelAlpha: 0.16,
      innerBevelWidth: 2.8,
      outerShadowAlpha: 0.22,
      outerShadowBlur: 10,
    ),
    PlayerGlassTone.prominent => const _PlayerGlassSpec(
      blur: 2.6,
      tintColor: Color(0x360F1520),
      highContrastTintColor: Color(0x700F1520),
      surfaceSheenPeak: 0.23,
      surfaceSheenCounter: 0.15,
      fresnelEdgePeak: 0.26,
      rimHairlineAlpha: 0.20,
      rimPrimaryAlpha: 0.74,
      rimCounterAlpha: 0.52,
      rimTopEdgeAlpha: 0.28,
      rimBottomEdgeAlpha: 0.18,
      rimStrokeWidth: 1.25,
      innerBevelAlpha: 0.26,
      innerBevelWidth: 4.2,
      outerShadowAlpha: 0.32,
      outerShadowBlur: 14,
    ),
    PlayerGlassTone.hud => const _PlayerGlassSpec(
      blur: 3.8,
      tintColor: Color(0x420B0F16),
      highContrastTintColor: Color(0x7A0B0F16),
      surfaceSheenPeak: 0.17,
      surfaceSheenCounter: 0.11,
      fresnelEdgePeak: 0.19,
      rimHairlineAlpha: 0.18,
      rimPrimaryAlpha: 0.64,
      rimCounterAlpha: 0.42,
      rimTopEdgeAlpha: 0.22,
      rimBottomEdgeAlpha: 0.14,
      rimStrokeWidth: 1.2,
      innerBevelAlpha: 0.22,
      innerBevelWidth: 4.5,
      outerShadowAlpha: 0.36,
      outerShadowBlur: 18,
    ),
    PlayerGlassTone.panel => const _PlayerGlassSpec(
      blur: 12.0,
      tintColor: Color(0x780E1118),
      highContrastTintColor: Color(0xAD0E1118),
      surfaceSheenPeak: 0.14,
      surfaceSheenCounter: 0.08,
      fresnelEdgePeak: 0.14,
      rimHairlineAlpha: 0.18,
      rimPrimaryAlpha: 0.60,
      rimCounterAlpha: 0.38,
      rimTopEdgeAlpha: 0.20,
      rimBottomEdgeAlpha: 0.12,
      rimStrokeWidth: 1.15,
      innerBevelAlpha: 0.18,
      innerBevelWidth: 5.0,
      outerShadowAlpha: 0.42,
      outerShadowBlur: 24,
    ),
  };

  /// Base settings passed to [GlassContainer]. Sets `saturation: 1.0` to avoid
  /// a nested second `BackdropFilter` over PlatformViews and `lightIntensity: 0`
  /// so the package's `BlendMode.overlay` fallback stroke (which vanishes over
  /// dark video scenes) does not double-draw beneath the luminous optical rim.
  LiquidGlassSettings toGlassSettings({required bool highContrast}) =>
      LiquidGlassSettings(
        bodyMode: GlassBodyMode.clear,
        glassColor: highContrast ? highContrastTintColor : tintColor,
        blur: blur,
        thickness: 24,
        lightIntensity: 0,
        ambientStrength: 0,
        saturation: 1.0,
        shadowElevation: 0,
      );
}

/// Returns base [LiquidGlassSettings] matching [tone] for surfaces such as
/// [GlassActionPill] that host their own [GlassButton] layer over video.
LiquidGlassSettings playerOverlayGlassSettings(
  BuildContext context, {
  PlayerGlassTone tone = PlayerGlassTone.clear,
}) => _PlayerGlassSpec.of(
  tone,
).toGlassSettings(highContrast: MediaQuery.highContrastOf(context));

/// Optical Liquid Glass settings for the portrait inline control bar sitting on
/// the scaffold background (not over a PlatformView).
LiquidGlassSettings playerInlineGlassSettings({required bool dark}) => dark
    ? const LiquidGlassSettings(
        bodyMode: GlassBodyMode.clear,
        glassColor: Color(0x16FFFFFF),
        backerColor: Colors.transparent,
        thickness: 22,
        blur: 3.5,
        lightIntensity: 0.72,
        ambientStrength: 0.05,
        chromaticAberration: 0.02,
        saturation: 1.25,
        shadowElevation: 0,
      )
    : const LiquidGlassSettings(
        bodyMode: GlassBodyMode.clear,
        glassColor: Color(0x0E767680),
        backerColor: Colors.transparent,
        thickness: 22,
        blur: 3.5,
        lightIntensity: 0.48,
        ambientStrength: 0.04,
        chromaticAberration: 0.02,
        shadow: [
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 20,
            offset: Offset(0, 7),
          ),
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      );

/// Apple iOS 26 clear Liquid Glass surface built on [GlassContainer] with a
/// low-blur optical body, curved Fresnel inner sheen, dual-lobe diagonal
/// specular rim, and outer contrast halo.
class PlayerLiquidGlass extends StatelessWidget {
  const PlayerLiquidGlass({
    required this.shape,
    required this.child,
    this.tone = PlayerGlassTone.clear,
    this.width,
    this.height,
    this.padding,
    this.margin,
    this.alignment,
    this.clipBehavior = Clip.none,
    this.platformViewBackdrop = true,
    this.pressHighlight = 0.0,
    super.key,
  });

  final LiquidRoundedSuperellipse shape;
  final Widget child;
  final PlayerGlassTone tone;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final AlignmentGeometry? alignment;
  final Clip clipBehavior;
  final bool platformViewBackdrop;
  final double pressHighlight;

  @override
  Widget build(BuildContext context) {
    final spec = _PlayerGlassSpec.of(tone);
    final highContrast = MediaQuery.highContrastOf(context);
    final quality = resolveGlassQuality(context);

    var content = child;
    if (padding != null) {
      content = Padding(padding: padding!, child: content);
    }
    if (alignment != null) {
      content = Align(alignment: alignment!, child: content);
    }

    Widget surface = GlassContainer(
      useOwnLayer: true,
      platformViewBackdrop: platformViewBackdrop,
      shape: shape,
      settings: spec.toGlassSettings(highContrast: highContrast),
      clipBehavior: clipBehavior,
      padding: EdgeInsets.zero,
      child: PlayerLiquidGlassOpticalLayer(
        shape: shape,
        tone: tone,
        platformViewBackdrop: platformViewBackdrop,
        quality: quality,
        pressHighlight: pressHighlight,
        child: content,
      ),
    );

    if (spec.outerShadowAlpha > 0) {
      surface = DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape,
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: spec.outerShadowAlpha),
              blurRadius: spec.outerShadowBlur,
              blurStyle: BlurStyle.outer,
            ),
          ],
        ),
        child: surface,
      );
    }

    if (width != null || height != null) {
      surface = SizedBox(width: width, height: height, child: surface);
    }
    if (margin != null) {
      surface = Padding(padding: margin!, child: surface);
    }
    return surface;
  }
}

/// Decorates any clipped glass surface (such as [PlayerLiquidGlass] or a
/// video-overlaid [GlassActionPill]) with Apple's curved Fresnel body sheen
/// and luminous dual-lobe specular rim.
class PlayerLiquidGlassOpticalLayer extends StatelessWidget {
  const PlayerLiquidGlassOpticalLayer({
    required this.shape,
    required this.child,
    this.tone = PlayerGlassTone.clear,
    this.platformViewBackdrop = true,
    this.quality,
    this.pressHighlight = 0.0,
    super.key,
  });

  final LiquidRoundedSuperellipse shape;
  final Widget child;
  final PlayerGlassTone tone;
  final bool platformViewBackdrop;
  final GlassQuality? quality;
  final double pressHighlight;

  @override
  Widget build(BuildContext context) {
    final spec = _PlayerGlassSpec.of(tone);
    final effectiveQuality = quality ?? resolveGlassQuality(context);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: _PlayerGlassClip(
              shape: shape,
              platformViewBackdrop: platformViewBackdrop,
              child: CustomPaint(
                painter: _PlayerGlassBodyPainter(
                  shape: shape,
                  spec: spec,
                  quality: effectiveQuality,
                  pressHighlight: pressHighlight,
                ),
              ),
            ),
          ),
        ),
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: _PlayerGlassClip(
              shape: shape,
              platformViewBackdrop: platformViewBackdrop,
              child: CustomPaint(
                painter: _PlayerGlassRimPainter(
                  shape: shape,
                  spec: spec,
                  pressHighlight: pressHighlight,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Subtle Apple Liquid Glass specular rim for the portrait inline control bar
/// on light and dark scaffold surfaces.
class PlayerInlineGlassRim extends StatelessWidget {
  const PlayerInlineGlassRim({
    required this.shape,
    required this.dark,
    required this.child,
    super.key,
  });

  final LiquidRoundedSuperellipse shape;
  final bool dark;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      Positioned.fill(
        child: IgnorePointer(
          child: _PlayerGlassClip(
            shape: shape,
            platformViewBackdrop: false,
            child: CustomPaint(
              painter: _InlineGlassRimPainter(shape: shape, dark: dark),
            ),
          ),
        ),
      ),
      child,
    ],
  );
}

/// Circular iOS 26 clear Liquid Glass media control button (Play/Pause, ±10s,
/// Close, Lock) with elastic press scale, luminous touch flare, keyboard focus,
/// and optional long-press support.
class PlayerGlassCircleButton extends StatefulWidget {
  const PlayerGlassCircleButton({
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
    this.size = 44,
    this.iconSize,
    this.iconColor = Colors.white,
    this.opticalOffset = Offset.zero,
    this.tone = PlayerGlassTone.clear,
    this.onLongPress,
    super.key,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final double size;
  final double? iconSize;
  final Color iconColor;
  final Offset opticalOffset;
  final PlayerGlassTone tone;
  final VoidCallback? onLongPress;

  @override
  State<PlayerGlassCircleButton> createState() =>
      _PlayerGlassCircleButtonState();
}

class _PlayerGlassCircleButtonState extends State<PlayerGlassCircleButton> {
  bool _pressed = false;

  @override
  void didUpdateWidget(covariant PlayerGlassCircleButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPressed == null && widget.onLongPress == null && _pressed) {
      _pressed = false;
    }
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null || widget.onLongPress != null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final effectiveIconSize = widget.iconSize ?? (widget.size * 0.48);
    final effectiveColor = enabled
        ? widget.iconColor
        : widget.iconColor.withValues(alpha: .32);

    Widget glyph = Icon(
      widget.icon,
      color: effectiveColor,
      size: effectiveIconSize,
      shadows: enabled ? playerGlassGlyphShadows : null,
    );
    if (widget.opticalOffset != Offset.zero) {
      glyph = Transform.translate(offset: widget.opticalOffset, child: glyph);
    }

    return Semantics(
      label: widget.semanticLabel,
      button: true,
      enabled: enabled,
      onTap: widget.onPressed,
      onLongPress: widget.onLongPress,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: enabled ? (_) => _setPressed(true) : null,
          onTapUp: enabled ? (_) => _setPressed(false) : null,
          onTapCancel: enabled ? () => _setPressed(false) : null,
          onTap: widget.onPressed,
          onLongPress: widget.onLongPress,
          child: AnimatedScale(
            scale: !reduceMotion && _pressed ? 0.92 : 1.0,
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 110),
            curve: Curves.easeOutCubic,
            child: PlayerLiquidGlass(
              shape: LiquidRoundedSuperellipse(borderRadius: widget.size / 2),
              tone: widget.tone,
              width: widget.size,
              height: widget.size,
              pressHighlight: _pressed ? 1.0 : 0.0,
              alignment: Alignment.center,
              child: glyph,
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerGlassClip extends StatelessWidget {
  const _PlayerGlassClip({
    required this.shape,
    required this.platformViewBackdrop,
    required this.child,
  });

  final LiquidRoundedSuperellipse shape;
  final bool platformViewBackdrop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = shape.toBorderRadius();
    return platformViewBackdrop
        ? ClipRRect(borderRadius: radius, child: child)
        : ClipRSuperellipse(borderRadius: radius, child: child);
  }
}

bool _isCircular(LiquidRoundedSuperellipse shape, Size size) =>
    size.width == size.height && shape.borderRadius >= size.width / 2;

class _PlayerGlassBodyPainter extends CustomPainter {
  const _PlayerGlassBodyPainter({
    required this.shape,
    required this.spec,
    required this.quality,
    required this.pressHighlight,
  });

  final LiquidRoundedSuperellipse shape;
  final _PlayerGlassSpec spec;
  final GlassQuality quality;
  final double pressHighlight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final path = shape.getOuterPath(bounds);
    final boost = pressHighlight.clamp(0.0, 1.0);

    // 1. Directional curved-glass surface reflection (clear center, luminous shoulders).
    final sheenPeak = (spec.surfaceSheenPeak + boost * 0.12).clamp(0.0, 1.0);
    final sheenCounter = (spec.surfaceSheenCounter + boost * 0.08).clamp(
      0.0,
      1.0,
    );
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: const Alignment(-0.85, -0.95),
          end: const Alignment(0.85, 0.95),
          colors: [
            Colors.white.withValues(alpha: sheenPeak),
            Colors.white.withValues(alpha: sheenPeak * 0.22),
            Colors.transparent,
            Colors.white.withValues(alpha: sheenCounter * 0.25),
            Colors.white.withValues(alpha: sheenCounter),
          ],
          stops: const [0.0, 0.24, 0.50, 0.78, 1.0],
        ).createShader(bounds),
    );

    // 2. Curved 3D Fresnel meniscus: keeps the interior crystal clear while
    //    lifting grazing-angle luminosity toward the curved rim.
    if (quality != GlassQuality.minimal) {
      final circular = _isCircular(shape, size);
      if (circular) {
        final edgePeak = (spec.fresnelEdgePeak + boost * 0.14).clamp(0.0, 1.0);
        canvas.drawPath(
          path,
          Paint()
            ..shader = RadialGradient(
              center: Alignment.center,
              radius: 0.5,
              colors: [
                Colors.transparent,
                Colors.transparent,
                Colors.white.withValues(alpha: edgePeak * 0.24),
                Colors.white.withValues(alpha: edgePeak * 0.62),
                Colors.white.withValues(alpha: edgePeak),
              ],
              stops: const [0.0, 0.56, 0.78, 0.92, 1.0],
            ).createShader(bounds),
        );
      }

      // Soft inner-bevel optical light piping along the exact perimeter.
      final drawBevel = quality == GlassQuality.premium || !circular;
      if (drawBevel &&
          size.width > spec.innerBevelWidth * 2 &&
          size.height > spec.innerBevelWidth * 2) {
        final bevelAlpha = (spec.innerBevelAlpha + boost * 0.12).clamp(
          0.0,
          1.0,
        );
        final bevelPath = shape.getOuterPath(bounds.deflate(1.2));
        canvas.drawPath(
          bevelPath,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = spec.innerBevelWidth
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2)
            ..shader = LinearGradient(
              begin: const Alignment(-0.9, -1.0),
              end: const Alignment(0.9, 1.0),
              colors: [
                Colors.white.withValues(alpha: bevelAlpha),
                Colors.white.withValues(alpha: bevelAlpha * 0.18),
                Colors.white.withValues(alpha: bevelAlpha * 0.14),
                Colors.white.withValues(alpha: bevelAlpha * 0.72),
              ],
              stops: const [0.0, 0.30, 0.70, 1.0],
            ).createShader(bounds),
        );
      }
    }

    // 3. Tactile Liquid Glass touch illumination.
    if (boost > 0.001) {
      canvas.drawPath(
        path,
        Paint()..color = Colors.white.withValues(alpha: 0.14 * boost),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PlayerGlassBodyPainter oldDelegate) =>
      oldDelegate.shape != shape ||
      oldDelegate.spec != spec ||
      oldDelegate.quality != quality ||
      oldDelegate.pressHighlight != pressHighlight;
}

class _PlayerGlassRimPainter extends CustomPainter {
  const _PlayerGlassRimPainter({
    required this.shape,
    required this.spec,
    required this.pressHighlight,
  });

  final LiquidRoundedSuperellipse shape;
  final _PlayerGlassSpec spec;
  final double pressHighlight;

  // Top-left ~10:40 o'clock specular axis matching Apple iOS 26 Liquid Glass.
  static const double _circleLightAngleRad = -130.0 * math.pi / 180.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final boost = pressHighlight.clamp(0.0, 1.0);

    // 1. Continuous crystal perimeter hairline so the glass edge reads cleanly
    //    even over pitch-black backgrounds.
    const hairlineWidth = 0.8;
    final hairlinePath = shape.getOuterPath(
      size.width > hairlineWidth * 2 && size.height > hairlineWidth * 2
          ? bounds.deflate(hairlineWidth / 2)
          : bounds,
    );
    canvas.drawPath(
      hairlinePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = hairlineWidth
        ..color = Colors.white.withValues(
          alpha: (spec.rimHairlineAlpha + boost * 0.12).clamp(0.0, 1.0),
        ),
    );

    // 2. Signature dual-lobe directional specular catchlight.
    final rimW = spec.rimStrokeWidth;
    final rimPath = shape.getOuterPath(
      size.width > rimW * 2 && size.height > rimW * 2
          ? bounds.deflate(rimW / 2)
          : bounds,
    );
    final primary = (spec.rimPrimaryAlpha + boost * 0.14).clamp(0.0, 1.0);
    final counter = (spec.rimCounterAlpha + boost * 0.14).clamp(0.0, 1.0);
    if (_isCircular(shape, size)) {
      canvas.drawPath(
        rimPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = rimW
          ..shader = SweepGradient(
            center: Alignment.center,
            transform: const GradientRotation(_circleLightAngleRad),
            colors: [
              Colors.white.withValues(alpha: primary),
              Colors.white.withValues(alpha: primary * 0.48),
              Colors.transparent,
              Colors.white.withValues(alpha: counter * 0.45),
              Colors.white.withValues(alpha: counter),
              Colors.white.withValues(alpha: counter * 0.45),
              Colors.transparent,
              Colors.white.withValues(alpha: primary * 0.48),
              Colors.white.withValues(alpha: primary),
            ],
            stops: const [0.0, 0.11, 0.25, 0.39, 0.50, 0.61, 0.75, 0.89, 1.0],
          ).createShader(bounds),
      );
      return;
    }

    // For pills and cards: diagonal corner catchlights + subtle top/bottom edge
    // glint so wide capsules shimmer cleanly without aspect-ratio squashing.
    canvas.drawPath(
      rimPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = rimW
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: primary),
            Colors.white.withValues(alpha: primary * 0.30),
            Colors.transparent,
            Colors.white.withValues(alpha: counter * 0.30),
            Colors.white.withValues(alpha: counter),
          ],
          stops: const [0.0, 0.18, 0.50, 0.82, 1.0],
        ).createShader(bounds),
    );

    final topEdge = (spec.rimTopEdgeAlpha + boost * 0.10).clamp(0.0, 1.0);
    final bottomEdge = (spec.rimBottomEdgeAlpha + boost * 0.08).clamp(0.0, 1.0);
    canvas.drawPath(
      rimPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: topEdge),
            Colors.transparent,
            Colors.transparent,
            Colors.white.withValues(alpha: bottomEdge),
          ],
          stops: const [0.0, 0.22, 0.78, 1.0],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(covariant _PlayerGlassRimPainter oldDelegate) =>
      oldDelegate.shape != shape ||
      oldDelegate.spec != spec ||
      oldDelegate.pressHighlight != pressHighlight;
}

class _InlineGlassRimPainter extends CustomPainter {
  const _InlineGlassRimPainter({required this.shape, required this.dark});

  final LiquidRoundedSuperellipse shape;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final path = shape.getOuterPath(
      size.width > 2 && size.height > 2 ? bounds.deflate(0.6) : bounds,
    );
    if (dark) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0x52FFFFFF),
              Color(0x16FFFFFF),
              Color(0x0DFFFFFF),
              Color(0x34FFFFFF),
            ],
            stops: [0.0, 0.28, 0.72, 1.0],
          ).createShader(bounds),
      );
    } else {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = const Color(0x1A000000),
      );
      final inner = shape.getOuterPath(
        size.width > 4 && size.height > 4 ? bounds.deflate(1.3) : bounds,
      );
      canvas.drawPath(
        inner,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xCCFFFFFF), Color(0x18FFFFFF), Color(0x66FFFFFF)],
            stops: [0.0, 0.45, 1.0],
          ).createShader(bounds),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _InlineGlassRimPainter oldDelegate) =>
      oldDelegate.shape != shape || oldDelegate.dark != dark;
}
