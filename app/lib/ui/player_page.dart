import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart'
    show DragStartBehavior, HorizontalDragGestureRecognizer, kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../core/models.dart';
import '../core/playback_state.dart';
import '../data/app_store.dart';
import 'chrome.dart';
import 'danmaku_panel.dart';
import 'dlna_menu.dart';
import 'glass_alert.dart';
import 'glass_settings_menu.dart';
import 'layout.dart';
import 'player_companion_section.dart';
import 'player_controls.dart';
import 'player_episodes_dialog.dart';
import 'player_glass.dart';

/// The complete app playback page. The session-owned video surface is passed
/// in so changing layouts never creates a second official player or session.
class PlayerPage extends StatefulWidget {
  const PlayerPage({
    required this.store,
    required this.video,
    this.videoOnly = false,
    this.allowCasting = true,
    this.onEnterPictureInPicture,
    super.key,
  });
  final AppStore store;
  final Widget video;
  final bool videoOnly;
  final bool allowCasting;
  final Future<bool> Function(Rect surface)? onEnterPictureInPicture;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  AppStore get store => widget.store;
  final _scrubPosition = ValueNotifier<double?>(null);
  final _controlsVisible = ValueNotifier<bool>(true);
  final _holdingSpeed = ValueNotifier<bool>(false);
  final _swipeStart = ValueNotifier<double?>(null);
  final _toggleFlashIcon = ValueNotifier<IconData?>(null);
  final _opSkipVideoId = ValueNotifier<String?>(null);
  final _videoScrolledOut = ValueNotifier<bool>(false);
  final _portraitScrollController = ScrollController();
  late final Listenable _surfaceHudListenable;
  String? _scrubDocument;
  int _scrubRevision = 0;
  int _companionTab = 0;
  bool _activelyScrubbing = false;
  bool _isHoldingSpeed = false;
  double _swipeLastX = 0;
  double _swipeSecondsPerPixel = 0;
  Size? _swipeViewport;
  double? _holdOriginalRate;
  String? _holdDocument;
  Size? _holdViewport;
  Future<void>? _holdStart;
  bool _restoringHoldSpeed = false;
  bool _fullscreen = false;
  bool _isTablet = false;
  bool _portraitPinned = false;
  double _portraitStageThreshold = 200;
  int _openMenus = 0;
  bool get _menuOpen => _openMenus > 0;
  bool _episodesDrawerOpen = false;
  bool _apronScrubbing = false;
  bool? _silentPauseToggleTarget;
  PlaybackPhase? _controlPhase;
  bool? _controlPaused;
  Timer? _hideTimer;
  Timer? _toggleFlashTimer;
  double? _pendingRelativeTarget;
  int _relativeSeekToken = 0;
  Object? _companionCacheKey;
  Widget? _companionCacheWidget;
  final _settingsMenuController = GlassSettingsMenuController();
  final _dlnaMenuController = GlassSettingsMenuController();
  final _inlinePlayerKey = GlobalKey(debugLabel: 'inline-player');
  final _videoSurfaceKey = GlobalKey(debugLabel: 'player-video-surface');
  final _fullscreenSliderKey = GlobalKey(debugLabel: 'fullscreen-slider');
  late final ValueNotifier<PlayerChromeState> _chromeState;
  // The top strip of the landscape surface never starts a seek. Pulling down
  // from the screen edge belongs to the system panel (status bar, notification
  // shade, Control Center), so a slightly slanted pull must not fast-forward.
  static const double _topSeekExemptHeight = 56;

  @override
  void initState() {
    super.initState();
    _chromeState = ValueNotifier(
      PlayerChromeState.fromPlayback(
        store.playback.value,
        browserError: store.browserError,
      ),
    );
    _surfaceHudListenable = Listenable.merge([
      _chromeState,
      _swipeStart,
      _opSkipVideoId,
    ]);
    _portraitScrollController.addListener(_onPortraitScroll);
    WidgetsBinding.instance.addObserver(this);
    store.addListener(_syncFullscreen);
    store.playback.addListener(_playbackChanged);
    _playbackChanged();
  }

  void _onPortraitScroll() {
    if (!_portraitScrollController.hasClients) return;
    final scrolledOut =
        !_portraitPinned &&
        _portraitScrollController.offset > _portraitStageThreshold;
    if (_videoScrolledOut.value != scrolledOut) {
      _videoScrolledOut.value = scrolledOut;
    }
  }

  void _playbackChanged() {
    final state = store.playback.value;
    if (_opSkipVideoId.value != null &&
        _opSkipVideoId.value == store.playingVideoId &&
        state.position < 30) {
      _opSkipVideoId.value = null;
    }
    _chromeState.value = PlayerChromeState.fromPlayback(
      state,
      browserError: store.browserError,
    );
    if (_isHoldingSpeed && !_canHoldSpeed) _stopHoldSpeed();
    _scheduleHoldSpeedRestore();
    if (_scrubPosition.value != null &&
        (!state.canControl || _scrubDocument != store.operation.id)) {
      _cancelScrub();
    }
    if (store.playerLocked &&
        state.phase != PlaybackPhase.content &&
        state.phase != PlaybackPhase.loading) {
      store.setPlayerLocked(false);
    }
    if (state.phase == _controlPhase && state.paused == _controlPaused) return;
    final phaseChanged = state.phase != _controlPhase;
    _controlPhase = state.phase;
    _controlPaused = state.paused;
    if (!phaseChanged &&
        !_controlsVisible.value &&
        state.phase == PlaybackPhase.content &&
        _silentPauseToggleTarget == state.paused) {
      _silentPauseToggleTarget = null;
      return;
    }
    _silentPauseToggleTarget = null;
    _revealControls();
  }

  void _revealControls() {
    if (!mounted || _episodesDrawerOpen) return;
    _silentPauseToggleTarget = null;
    _hideTimer?.cancel();
    if (!_controlsVisible.value) _controlsVisible.value = true;
    final state = store.playback.value;
    if (!_menuOpen &&
        _scrubPosition.value == null &&
        (store.playerLocked ||
            (state.phase == PlaybackPhase.content &&
                !state.paused &&
                !state.ended))) {
      _hideTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) _controlsVisible.value = false;
      });
    }
  }

  void _hideControls() {
    if (_menuOpen || !mounted) return;
    _hideTimer?.cancel();
    if (_controlsVisible.value) _controlsVisible.value = false;
  }

  void _toggleControls() {
    if (_controlsVisible.value) {
      _hideControls();
    } else {
      _revealControls();
    }
  }

  void _flashToggleIcon(IconData icon) {
    _toggleFlashTimer?.cancel();
    _toggleFlashIcon.value = icon;
    _toggleFlashTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) _toggleFlashIcon.value = null;
    });
  }

  Future<void> _withMenuHold(Future<void> Function() action) async {
    _onMenuOpen();
    try {
      await action();
    } finally {
      _onMenuClose();
    }
  }

  void _setLocked(bool locked) {
    _silentPauseToggleTarget = null;
    if (locked) {
      _settingsMenuController.close();
      _dlnaMenuController.close();
    }
    store.setPlayerLocked(locked);
    _revealControls();
  }

  void _syncFullscreen() {
    _chromeState.value = PlayerChromeState.fromPlayback(
      store.playback.value,
      browserError: store.browserError,
    );
    if (_isHoldingSpeed &&
        (store.playerLocked ||
            _holdDocument != store.operation.id ||
            _fullscreen != store.playerFullscreen)) {
      _stopHoldSpeed();
    }
    _scheduleHoldSpeedRestore();
    if (_scrubPosition.value != null &&
        (store.playerLocked ||
            _scrubDocument != store.operation.id ||
            _fullscreen != store.playerFullscreen)) {
      _cancelScrub();
    }
    if (_fullscreen == store.playerFullscreen) return;
    _silentPauseToggleTarget = null;
    _settingsMenuController.close();
    _dlnaMenuController.close();
    _fullscreen = store.playerFullscreen;
    _revealControls();
    unawaited(_screenMode(_fullscreen));
  }

  bool get _canSwipeSeek =>
      (MediaQuery.orientationOf(context) == Orientation.landscape ||
          (store.playerFullscreen && AppLayout.of(context).isTablet)) &&
      !store.playerLocked &&
      store.playback.value.canControl;

  bool get _canHoldSpeed {
    final state = store.playback.value;
    return store.applicationActive &&
        !store.playerLocked &&
        state.castDevice == null &&
        state.canControl &&
        !state.paused &&
        !state.ended &&
        _scrubPosition.value == null;
  }

  bool get _canSkipOp {
    final state = store.playback.value;
    return store.skipOpLongPress &&
        store.applicationActive &&
        !store.playerLocked &&
        state.canControl &&
        state.duration >= 300 &&
        state.position < 240 &&
        _opSkipVideoId.value != store.playingVideoId;
  }

  void _startHoldSpeed() {
    if (!_canHoldSpeed || _holdOriginalRate != null) return;
    _isHoldingSpeed = true;
    _holdOriginalRate = store.playback.value.rate;
    _holdDocument = store.operation.id;
    _holdViewport = MediaQuery.sizeOf(context);
    _holdingSpeed.value = true;
    _holdStart = store.controlPlayer('rate', 2);
  }

  void _stopHoldSpeed({bool rebuild = true}) {
    if (_isHoldingSpeed) {
      _isHoldingSpeed = false;
      _holdViewport = null;
      if (rebuild && mounted) {
        _holdingSpeed.value = false;
      }
    }
    _scheduleHoldSpeedRestore();
  }

  void _scheduleHoldSpeedRestore() {
    if (!_isHoldingSpeed &&
        _holdOriginalRate != null &&
        !_restoringHoldSpeed) {
      unawaited(_restoreHoldSpeed());
    }
  }

  Future<void> _restoreHoldSpeed() async {
    if (_isHoldingSpeed ||
        _holdOriginalRate == null ||
        _restoringHoldSpeed) {
      return;
    }
    _restoringHoldSpeed = true;
    try {
      // A quick release must restore after the initial rate command finishes.
      await _holdStart;
      if (_holdDocument == store.operation.id) {
        // Lifecycle and player transitions can temporarily reject commands.
        // Keep the original rate until this same session can accept it again.
        if (!store.applicationActive || !store.playback.value.canControl) {
          return;
        }
        await store.controlPlayer('rate', _holdOriginalRate);
      }
      _holdOriginalRate = null;
      _holdDocument = null;
      _holdStart = null;
    } finally {
      _restoringHoldSpeed = false;
    }
  }

  bool get _canContinueScrub =>
      _scrubDocument == store.operation.id &&
      store.playback.value.canControl &&
      !store.playerLocked;

  void _beginScrub(double position, {bool revealControls = true}) {
    if (!store.playback.value.canControl || store.playerLocked) return;
    _scrubRevision++;
    _activelyScrubbing = true;
    _scrubDocument = store.operation.id;
    _scrubPosition.value = position.clamp(0.0, store.playback.value.duration);
    if (revealControls) {
      _revealControls();
    } else if (_controlsVisible.value) {
      _hideTimer?.cancel();
    }
  }

  void _updateScrub(double position) {
    if (_scrubPosition.value == null) {
      _beginScrub(position);
      return;
    }
    if (!_canContinueScrub) {
      _cancelScrub();
      return;
    }
    _scrubPosition.value = position.clamp(0.0, store.playback.value.duration);
  }

  Future<void> _commitScrub() async {
    final target = _scrubPosition.value;
    _activelyScrubbing = false;
    if (target == null) return;
    if (!_canContinueScrub) {
      _cancelScrub();
      return;
    }
    final revision = _scrubRevision;
    _swipeViewport = null;
    if (_swipeStart.value != null) _swipeStart.value = null;
    // Keep both progress displays at the target until the player command has
    // finished. Native seeks publish their new position before completing.
    try {
      await store.controlPlayer('seek', target);
    } catch (_) {
      // A failed seek keeps the decoder's actual position.
    } finally {
      if (mounted && revision == _scrubRevision) _cancelScrub();
    }
  }

  void _cancelScrub() {
    _apronScrubbing = false;
    _activelyScrubbing = false;
    if (_scrubPosition.value == null && _swipeStart.value == null) return;
    _scrubRevision++;
    _scrubDocument = null;
    _swipeViewport = null;
    _swipeStart.value = null;
    _scrubPosition.value = null;
    if (_controlsVisible.value) _revealControls();
  }

  double? _sliderPositionForGlobalX(
    double globalX, {
    required double thumbRadius,
  }) {
    final box = _fullscreenSliderKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final trackWidth = box.size.width - thumbRadius * 2;
    if (trackWidth <= 0) return null;
    final localX = box.globalToLocal(Offset(globalX, 0)).dx;
    final raw = ((localX - thumbRadius) / trackWidth).clamp(0.0, 1.0);
    final normalized = Directionality.of(context) == TextDirection.rtl
        ? 1.0 - raw
        : raw;
    return normalized * store.playback.value.duration;
  }

  void _startScrubberApron(DragStartDetails details, double thumbRadius) {
    final target = _sliderPositionForGlobalX(
      details.globalPosition.dx,
      thumbRadius: thumbRadius,
    );
    if (target == null) return;
    _apronScrubbing = true;
    _beginScrub(target);
  }

  void _updateScrubberApron(DragUpdateDetails details, double thumbRadius) {
    if (!_apronScrubbing) return;
    final target = _sliderPositionForGlobalX(
      details.globalPosition.dx,
      thumbRadius: thumbRadius,
    );
    if (target != null) _updateScrub(target);
  }

  void _endScrubberApron(DragEndDetails details) {
    if (!_apronScrubbing) return;
    _apronScrubbing = false;
    unawaited(_commitScrub());
  }

  void _cancelScrubberApron() {
    if (!_apronScrubbing) return;
    _cancelScrub();
  }

  void _startSwipe(DragStartDetails details) {
    if (!_canSwipeSeek || _activelyScrubbing) return;
    final surface = _videoSurfaceKey.currentContext?.findRenderObject();
    if (surface is! RenderBox || !surface.hasSize || surface.size.width <= 0) {
      return;
    }
    // DragStartBehavior.down reports where the finger landed. Ignore the top
    // screen strip so a pull-down for the system panel is never read as a seek.
    if (details.globalPosition.dy <
        MediaQuery.paddingOf(context).top + _topSeekExemptHeight) {
      return;
    }
    final state = store.playback.value;
    final startPosition = (_scrubPosition.value ?? state.position).clamp(
      0.0,
      state.duration,
    );
    _swipeLastX = details.globalPosition.dx;
    _swipeViewport = MediaQuery.sizeOf(context);
    // One video width moves at most two minutes, regardless of episode length.
    // Keep fractional seconds so small reversals can refine the target.
    _swipeSecondsPerPixel =
        state.duration.clamp(0.0, 120.0) / surface.size.width;
    _beginScrub(startPosition, revealControls: false);
    _swipeStart.value = startPosition;
  }

  void _updateSwipe(DragUpdateDetails details) {
    if (_swipeStart.value == null) return;
    if (!_canSwipeSeek) {
      _cancelScrub();
      return;
    }
    final distance = details.globalPosition.dx - _swipeLastX;
    _swipeLastX = details.globalPosition.dx;
    final current = _scrubPosition.value;
    if (current == null) return;
    _updateScrub(current + distance * _swipeSecondsPerPixel);
  }

  void _endSwipe(DragEndDetails details) {
    if (_swipeStart.value == null) return;
    if (_canSwipeSeek) {
      unawaited(_commitScrub());
    } else {
      _cancelScrub();
    }
  }

  void _cancelSwipe() {
    if (_swipeStart.value != null) _cancelScrub();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isTablet = AppLayout.of(context).isTablet;
    _syncFullscreen();
    if (_isHoldingSpeed && _holdViewport != MediaQuery.sizeOf(context)) {
      _stopHoldSpeed();
    }
    if (_swipeStart.value != null &&
        _swipeViewport != MediaQuery.sizeOf(context)) {
      _cancelScrub();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _stopHoldSpeed();
    } else {
      _scheduleHoldSpeedRestore();
    }
  }

  Future<void> _screenMode(bool expanded) async {
    await SystemChrome.setPreferredOrientations(
      expanded && !_isTablet
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : DeviceOrientation.values,
    );
    await SystemChrome.setEnabledSystemUIMode(
      expanded ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(_syncFullscreen);
    store.playback.removeListener(_playbackChanged);
    _portraitScrollController
      ..removeListener(_onPortraitScroll)
      ..dispose();
    _stopHoldSpeed(rebuild: false);
    _hideTimer?.cancel();
    _toggleFlashTimer?.cancel();
    _chromeState.dispose();
    _scrubPosition.dispose();
    _controlsVisible.dispose();
    _holdingSpeed.dispose();
    _swipeStart.dispose();
    _toggleFlashIcon.dispose();
    _opSkipVideoId.dispose();
    _videoScrolledOut.dispose();
    if (_fullscreen) unawaited(_screenMode(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, child) => _page(context),
  );

  Widget _page(BuildContext context) {
    if (widget.videoOnly) return SizedBox.expand(child: _video());
    if (store.playingAnime == null) return const SizedBox.shrink();
    if (store.playerFullscreen) return _cinema(context);
    final layout = AppLayout.of(context);
    if (layout.useSplitPlayer) {
      return GlassScaffold(
        key: const ValueKey('native-player-page'),
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        statusBarStyle: GlassStatusBarStyle.auto,
        body: _splitTheaterBody(context, layout),
      );
    }

    final safe = MediaQuery.paddingOf(context);
    final hPad = layout.pageHorizontalPadding(maxWidth: 820);
    return ValueListenableBuilder<bool>(
      valueListenable: _videoScrolledOut,
      builder: (context, scrolledOut, body) => GlassScaffold(
        key: const ValueKey('native-player-page'),
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        statusBarStyle: scrolledOut
            ? GlassStatusBarStyle.auto
            : GlassStatusBarStyle.light,
        bodyOverlays: [
          if (scrolledOut)
            Positioned(
              top: safe.top + 8,
              left: math.max(12.0, safe.left + 12.0),
              child: glassCloseButton(
                context,
                store,
                key: const ValueKey('player-scrolled-close'),
                onPressed: store.closeBrowser,
              ),
            ),
        ],
        body: body!,
      ),
      child: CustomScrollView(
        controller: _portraitScrollController,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          _inlinePlayer(context, layout),
          SliverPadding(
            padding: EdgeInsets.only(bottom: safe.bottom + 40),
            sliver: SliverToBoxAdapter(
              child: _playbackDetails(context, contentPad: hPad),
            ),
          ),
        ],
      ),
    );
  }

  Widget _splitTheaterBody(BuildContext context, AppLayout layout) {
    final safe = MediaQuery.paddingOf(context);
    final hPad = layout.pageHorizontalPadding(maxWidth: 1380);
    final bottomPad = safe.bottom + 24;
    return Padding(
      key: const ValueKey('player-split-layout'),
      padding: EdgeInsets.fromLTRB(hPad.left, safe.top + 16, hPad.right, 0),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final gap = layout.width >= 1120 ? 28.0 : 22.0;
          final sideWidth = (bounds.maxWidth * .36).clamp(332.0, 436.0);
          final leftWidth = math.max(320.0, bounds.maxWidth - sideWidth - gap);
          final maxVideoHeight = math.max(220.0, bounds.maxHeight - 170.0);
          final videoWidth = math.min(leftWidth, maxVideoHeight * (16 / 9));
          final halfGap = (gap - 0.5) / 2;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: leftWidth,
                child: SingleChildScrollView(
                  key: const PageStorageKey('player-theater-left'),
                  padding: EdgeInsets.only(bottom: bottomPad),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: SizedBox(
                          width: videoWidth,
                          child: ClipRSuperellipse(
                            borderRadius: BorderRadius.circular(22),
                            child: AspectRatio(
                              aspectRatio: 16 / 9,
                              child: _surface(showInlineClose: false),
                            ),
                          ),
                        ),
                      ),
                      _status(),
                      const SizedBox(height: 18),
                      _titleHeader(context),
                      const SizedBox(height: 14),
                      _quickActionBar(context, edgePadding: EdgeInsets.zero),
                    ],
                  ),
                ),
              ),
              SizedBox(width: halfGap),
              Container(
                width: 0.5,
                margin: EdgeInsets.only(bottom: bottomPad),
                color: secondary(context).withValues(alpha: .14),
              ),
              SizedBox(width: halfGap),
              SizedBox(
                width: sideWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: BahaSegmentedControl(
                            key: const ValueKey('player-companion-tabs'),
                            segments: [
                              GlassSegment(label: store.t('playerTabDetails')),
                              GlassSegment(label: store.t('playerTabComments')),
                            ],
                            selectedIndex: _companionTab,
                            onSegmentSelected: _selectCompanionTab,
                          ),
                        ),
                        const SizedBox(width: 10),
                        glassCloseButton(
                          context,
                          store,
                          key: const ValueKey('player-split-close'),
                          onPressed: store.closeBrowser,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: SingleChildScrollView(
                        key: const PageStorageKey('player-theater-sidebar'),
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        padding: EdgeInsets.only(bottom: bottomPad),
                        child: _companionDetails(showTabControl: false),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  void _selectCompanionTab(int index) {
    final next = index.clamp(0, 1);
    if (_companionTab == next) return;
    setState(() => _companionTab = next);
  }

  Widget _inlinePlayer(BuildContext context, AppLayout layout) {
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final media = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final videoWidth = layout.isCompact
        ? media.width
        : math.min(media.width, 820.0);
    final stageHeight = safe.top + videoWidth / (16 / 9);
    _portraitStageThreshold = math.max(80.0, stageHeight - safe.top - 24.0);
    final canPin = portrait && media.height - stageHeight >= 220;
    return ValueListenableBuilder(
      valueListenable: _chromeState,
      builder: (context, chrome, child) {
        final pinned =
            canPin &&
            chrome.phase == PlaybackPhase.content &&
            chrome.surfaceReady &&
            !chrome.paused &&
            !chrome.ended;
        _portraitPinned = pinned;
        if (pinned && _videoScrolledOut.value) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _portraitPinned && _videoScrolledOut.value) {
              _videoScrolledOut.value = false;
            }
          });
        }
        return pinned
            ? PinnedHeaderSliver(child: child)
            : SliverToBoxAdapter(child: child);
      },
      child: ColoredBox(
        key: _inlinePlayerKey,
        color: Colors.black,
        child: Padding(
          padding: EdgeInsets.only(top: safe.top),
          child: Center(
            child: SizedBox(
              width: videoWidth,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _surface(showInlineClose: true),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleHeader(BuildContext context) {
    final anime = store.playingAnime!;
    final rating = store.playerDetail?.rating;
    final metaParts = [
      anime.year,
      _episodeLabel(store.playingEpisodeLabel),
    ].whereType<String>().where((s) => s.isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          anime.title,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w700,
            height: 1.32,
          ),
        ),
        if (metaParts.isNotEmpty || rating != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              if (metaParts.isNotEmpty)
                Flexible(
                  child: Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: secondary(context), fontSize: 13),
                  ),
                ),
              if (rating != null) ...[
                if (metaParts.isNotEmpty)
                  Text(
                    ' · ',
                    style: TextStyle(color: secondary(context), fontSize: 13),
                  ),
                const Icon(
                  CupertinoIcons.star_fill,
                  size: 12,
                  color: CupertinoColors.systemOrange,
                ),
                const SizedBox(width: 3),
                Text(
                  rating.value.toStringAsFixed(1),
                  style: TextStyle(
                    color: secondary(context),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _quickActionBar(
    BuildContext context, {
    required EdgeInsets edgePadding,
  }) {
    final anime = store.playingAnime!;
    final favorited = store.isFavorite(anime);
    return ListenableBuilder(
      listenable: Listenable.merge([
        _chromeState,
        store.danmakuSettingsNotifier,
      ]),
      builder: (context, _) {
        final chrome = _chromeState.value;
        final danmakuSettings = store.danmakuSettingsNotifier.value;
        final danmakuEnabled = danmakuSettings.enabled;
        final casting = chrome.castDevice != null;
        final canCast =
            widget.allowCasting &&
            store.nativeHttpPlayback != null &&
            (casting || (chrome.canControl && !chrome.ended));
        final canPip =
            !casting &&
            widget.onEnterPictureInPicture != null &&
            chrome.canControl &&
            !chrome.ended;
        final pills = <Widget>[
          _PlayerQuickPill(
            key: const ValueKey('player-quick-favorite'),
            icon: favorited
                ? CupertinoIcons.bookmark_fill
                : CupertinoIcons.bookmark,
            label: store.t(favorited ? 'saved' : 'saveShort'),
            semanticLabel: store.t(favorited ? 'unsave' : 'save'),
            active: favorited,
            onTap: () => store.toggleFavorite(anime),
          ),
          if (!casting)
            _PlayerQuickPill(
              key: const ValueKey('player-danmaku-button'),
              icon: danmakuEnabled
                  ? CupertinoIcons.text_bubble_fill
                  : CupertinoIcons.text_bubble,
              label: store.t('danmaku'),
              semanticLabel: store.t(
                danmakuEnabled ? 'hideDanmaku' : 'showDanmaku',
              ),
              active: danmakuEnabled,
              onTap: () => store.setDanmakuSettings(
                danmakuSettings.copyWith(enabled: !danmakuEnabled),
              ),
            ),
          if (!casting && danmakuEnabled)
            _PlayerQuickPill(
              key: const ValueKey('player-danmaku-send'),
              icon: CupertinoIcons.paperplane,
              label: store.t('sendDanmakuShort'),
              semanticLabel: store.t('sendDanmaku'),
              onTap: () => unawaited(
                _withMenuHold(() => showDanmakuComposer(context, store)),
              ),
            ),
          if (canPip)
            _PlayerQuickPill(
              key: const ValueKey('player-picture-in-picture'),
              iconBuilder: (color, size) => PipIcon(size: size, color: color),
              label: store.t('pictureInPicture'),
              semanticLabel: store.t('pictureInPicture'),
              onTap: () => unawaited(_enterPictureInPicture()),
            ),
          if (canCast)
            DlnaMenu(
              key: ObjectKey(store.nativeHttpPlayback),
              controller: _dlnaMenuController,
              store: store,
              casting: casting,
              onOpen: _onMenuOpen,
              onClose: _onMenuClose,
              triggerBuilder: (context, toggle) => _PlayerQuickPill(
                key: const ValueKey('player-cast'),
                icon: casting ? CupertinoIcons.tv_fill : CupertinoIcons.tv,
                label: store.t(casting ? 'castingAction' : 'castAction'),
                semanticLabel: store.t(casting ? 'castStop' : 'castToTv'),
                active: casting,
                onTap: toggle,
              ),
            ),
        ];
        return SingleChildScrollView(
          key: const ValueKey('player-quick-actions'),
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          physics: const BouncingScrollPhysics(),
          padding: edgePadding,
          child: Row(
            children: [
              for (var i = 0; i < pills.length; i++) ...[
                if (i > 0) const SizedBox(width: 7),
                pills[i],
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _companionDetails({bool showTabControl = true}) {
    final anime = store.playingAnime!;
    final detail = store.playerDetail;
    final videoId = store.playingVideoId;
    final episodeLabel = store.playingEpisodeLabel;
    final key = (
      anime,
      detail,
      videoId,
      episodeLabel,
      store.language,
      _companionTab,
      showTabControl,
    );
    if (_companionCacheKey == key && _companionCacheWidget != null) {
      return _companionCacheWidget!;
    }
    final built = RepaintBoundary(
      child: PlayerCompanionSection(
        store: store,
        anime: anime,
        detail: detail,
        playingVideoId: videoId,
        episodeLabel: episodeLabel,
        selectedTab: _companionTab,
        onTabSelected: _selectCompanionTab,
        showTabControl: showTabControl,
      ),
    );
    _companionCacheKey = key;
    _companionCacheWidget = built;
    return built;
  }

  Widget _playbackDetails(
    BuildContext context, {
    required EdgeInsets contentPad,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(contentPad.left, 0, contentPad.right, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [_status(), const SizedBox(height: 16), _titleHeader(context)],
        ),
      ),
      const SizedBox(height: 14),
      _quickActionBar(context, edgePadding: contentPad),
      Padding(
        padding: EdgeInsets.fromLTRB(contentPad.left, 18, contentPad.right, 0),
        child: _companionDetails(),
      ),
    ],
  );

  String _episodeLabel(String value) => formatEpisodeNumberLabel(store, value);

  Episode? _nextEpisode() {
    final detail = store.playerDetail;
    final currentId = store.playingVideoId;
    if (detail == null || currentId == null || detail.episodes.length < 2) {
      return null;
    }
    final index = detail.episodes.indexWhere((ep) => ep.id == currentId);
    if (index < 0 || index + 1 >= detail.episodes.length) return null;
    return detail.episodes[index + 1];
  }

  Future<void> _showFullscreenEpisodes(BuildContext context) async {
    final detail = store.playerDetail;
    final anime = store.playingAnime;
    if (detail == null || anime == null || detail.episodes.isEmpty) return;
    _episodesDrawerOpen = true;
    _hideTimer?.cancel();
    if (_controlsVisible.value) _controlsVisible.value = false;
    try {
      await _withMenuHold(
        () => showFullscreenEpisodesDialog(
          context: context,
          store: store,
          anime: anime,
          episodes: detail.episodes,
          currentId: store.playingVideoId,
        ),
      );
    } finally {
      _episodesDrawerOpen = false;
      if (mounted) _revealControls();
    }
  }

  Widget _gestureSurface() => Listener(
    // An accepted Flutter drag reports onEnd for PointerCancelEvent as well.
    // Cancel first so an interrupted touch cannot commit its preview target.
    onPointerCancel: (_) {
      _cancelSwipe();
      _stopHoldSpeed();
    },
    child: RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        if (_canSwipeSeek)
          HorizontalDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                HorizontalDragGestureRecognizer
              >(
                () => HorizontalDragGestureRecognizer(debugOwner: this),
                (instance) => instance
                  // A vertical movement can eliminate the tap recognizer,
                  // leaving a horizontal recognizer as the arena's default
                  // winner. It must still meet its own horizontal threshold.
                  ..onlyAcceptDragOnThreshold = true
                  ..dragStartBehavior = DragStartBehavior.down
                  ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                  ..onStart = _startSwipe
                  ..onUpdate = _updateSwipe
                  ..onEnd = _endSwipe
                  ..onCancel = _cancelSwipe,
              ),
      },
      child: GestureDetector(
        key: const ValueKey('player-controls-toggle'),
        behavior: HitTestBehavior.opaque,
        onTap: _toggleControls,
        onDoubleTap:
            store.playerFullscreen ||
                MediaQuery.orientationOf(context) == Orientation.portrait ||
                AppLayout.of(context).isTablet
            ? () {
                final playback = store.playback.value;
                if (!store.playerLocked && playback.canControl) {
                  final targetPaused = !playback.paused;
                  if (!_controlsVisible.value) {
                    _silentPauseToggleTarget = targetPaused;
                    _flashToggleIcon(
                      targetPaused
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                    );
                  }
                  store.controlPlayer(targetPaused ? 'pause' : 'play');
                }
              }
            : null,
        onLongPressStart: _canHoldSpeed ? (_) => _startHoldSpeed() : null,
        onLongPressMoveUpdate: _canHoldSpeed
            ? (details) {
                final slop =
                    MediaQuery.maybeGestureSettingsOf(context)?.touchSlop ??
                    kTouchSlop;
                if (details.offsetFromOrigin.distance > slop) _stopHoldSpeed();
              }
            : null,
        onLongPressEnd: _canHoldSpeed ? (_) => _stopHoldSpeed() : null,
        onLongPressCancel: _canHoldSpeed ? _stopHoldSpeed : null,
      ),
    ),
  );

  Widget _video() => KeyedSubtree(key: _videoSurfaceKey, child: widget.video);

  Widget _fadeWithControls({required Widget child, bool interactive = true}) =>
      ValueListenableBuilder<bool>(
        valueListenable: _controlsVisible,
        child: child,
        builder: (context, visible, child) => IgnorePointer(
          ignoring: !interactive || !visible,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 140),
            child: child,
          ),
        ),
      );

  Widget _surface({bool showInlineClose = true}) => Stack(
    fit: StackFit.expand,
    children: [
      ValueListenableBuilder(
        valueListenable: _chromeState,
        child: _video(),
        builder: (context, chrome, video) => chrome.castDevice == null
            ? video!
            : const ColoredBox(color: Color(0xff101114)),
      ),
      ListenableBuilder(
        listenable: _surfaceHudListenable,
        builder: (context, child) {
          final chrome = _chromeState.value;
          final swipeStart = _swipeStart.value;
          final layout = AppLayout.of(context);
          final tablet = layout.isTablet;
          final fullscreen = store.playerFullscreen;
          final safe = fullscreen
              ? MediaQuery.paddingOf(context)
              : EdgeInsets.zero;
          final showLoading =
              !store.browserError &&
              chrome.castDevice == null &&
              !chrome.ended &&
              (chrome.phase == PlaybackPhase.loading ||
                  (chrome.phase == PlaybackPhase.content &&
                      chrome.buffering &&
                      !chrome.paused));
          final showSeekPreview =
              swipeStart != null && _scrubPosition.value != null;
          final nextEpisode = chrome.ended ? _nextEpisode() : null;
          final showCenterControls =
              chrome.canOperate &&
              !store.playerLocked &&
              !showLoading &&
              !showSeekPreview;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (chrome.castDevice case final name?)
                Positioned.fill(
                  top: fullscreen ? safe.top + (tablet ? 62 : 58) : 0,
                  bottom: fullscreen ? (tablet ? 86 : 74) : 0,
                  child: Align(
                    alignment: fullscreen
                        ? const Alignment(0, -.52)
                        : const Alignment(0, -.06),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: PlayerLiquidGlass(
                        key: const ValueKey('dlna-status'),
                        tone: PlayerGlassTone.clear,
                        shape: const LiquidRoundedSuperellipse(
                          borderRadius: 22,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (chrome.buffering)
                              const CupertinoActivityIndicator(
                                color: Colors.white,
                              )
                            else
                              const Icon(
                                CupertinoIcons.tv_fill,
                                size: 19,
                                color: Colors.white,
                                shadows: playerGlassGlyphShadows,
                              ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                store
                                    .t(
                                      chrome.surfaceReady
                                          ? 'castPlaying'
                                          : 'castConnecting',
                                    )
                                    .replaceAll('{name}', name),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14.5,
                                  shadows: playerGlassGlyphShadows,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (chrome.canControl) _gestureSurface(),
              if (!store.playerLocked && (fullscreen || chrome.canOperate))
                _fadeWithControls(
                  interactive: false,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: fullscreen
                            ? safe.top + (tablet ? 86 : 74)
                            : 56,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x52000000), Colors.transparent],
                            ),
                          ),
                        ),
                      ),
                      if (chrome.canOperate)
                        Positioned(
                          bottom: 0,
                          left: 0,
                          right: 0,
                          height: fullscreen
                              ? (tablet ? 112.0 : 96.0) + safe.bottom
                              : 76.0,
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: [Color(0x6B000000), Colors.transparent],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ValueListenableBuilder<bool>(
                valueListenable: _holdingSpeed,
                builder: (context, holding, _) {
                  if (!holding) return const SizedBox.shrink();
                  return Positioned(
                    top: safe.top + (fullscreen ? 16 : 10),
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: Semantics(
                          liveRegion: true,
                          child: PlayerLiquidGlass(
                            key: const ValueKey('player-hold-speed-indicator'),
                            tone: PlayerGlassTone.clear,
                            shape: const LiquidRoundedSuperellipse(
                              borderRadius: 20,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  CupertinoIcons.forward_fill,
                                  color: Colors.white,
                                  size: 16,
                                  shadows: playerGlassGlyphShadows,
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  store.t('holdSpeedActive'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    shadows: playerGlassGlyphShadows,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (showSeekPreview)
                Center(
                  child: IgnorePointer(
                    child: Semantics(
                      label: store.t('playbackProgress'),
                      child: PlayerLiquidGlass(
                        key: const ValueKey('player-seek-preview'),
                        tone: PlayerGlassTone.hud,
                        shape: const LiquidRoundedSuperellipse(
                          borderRadius: 24,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        child: RepaintBoundary(
                          child: ValueListenableBuilder<double?>(
                            valueListenable: _scrubPosition,
                            builder: (context, scrub, _) {
                              final target = scrub ?? swipeStart;
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    target >= swipeStart
                                        ? CupertinoIcons.forward_fill
                                        : CupertinoIcons.backward_fill,
                                    color: Colors.white,
                                    size: 24,
                                    shadows: playerGlassGlyphShadows,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${formatPlaybackTime(target)} / ${formatPlaybackTime(chrome.duration)}',
                                    key: const ValueKey('player-seek-target'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 19,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                      shadows: playerGlassGlyphShadows,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${target >= swipeStart ? '+' : '−'}'
                                    '${formatPlaybackTime((target - swipeStart).abs())}',
                                    key: const ValueKey('player-seek-offset'),
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 13,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                      shadows: playerGlassGlyphShadows,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  SizedBox(
                                    key: const ValueKey(
                                      'player-seek-preview-bar',
                                    ),
                                    width: 148,
                                    height: 4,
                                    child: ClipRSuperellipse(
                                      borderRadius: BorderRadius.circular(2),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          const ColoredBox(
                                            color: Color(0x38FFFFFF),
                                          ),
                                          FractionallySizedBox(
                                            alignment: AlignmentDirectional
                                                .centerStart,
                                            widthFactor: chrome.duration > 0
                                                ? (target / chrome.duration)
                                                      .clamp(0.0, 1.0)
                                                : 0.0,
                                            child: const ColoredBox(
                                              color: Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (showLoading)
                Center(
                  child: IgnorePointer(
                    child: Semantics(
                      label: store.t('loading'),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CupertinoActivityIndicator(
                            key: ValueKey('player-loading-indicator'),
                            color: Colors.white,
                            radius: 12,
                          ),
                          const SizedBox(height: 10),
                          PlaybackLoadingSpeed(playback: store.playback),
                        ],
                      ),
                    ),
                  ),
                ),
              if (!showLoading && !showSeekPreview)
                ValueListenableBuilder<IconData?>(
                  valueListenable: _toggleFlashIcon,
                  builder: (context, flashIcon, _) {
                    if (flashIcon == null || _controlsVisible.value) {
                      return const SizedBox.shrink();
                    }
                    final flashSize = fullscreen ? 60.0 : 48.0;
                    return Center(
                      child: IgnorePointer(
                        child: PlayerLiquidGlass(
                          key: const ValueKey('player-toggle-flash'),
                          tone: PlayerGlassTone.clear,
                          width: flashSize,
                          height: flashSize,
                          shape: LiquidRoundedSuperellipse(
                            borderRadius: flashSize / 2,
                          ),
                          alignment: Alignment.center,
                          child: Transform.translate(
                            offset: flashIcon == CupertinoIcons.play_fill
                                ? const Offset(2, 0)
                                : Offset.zero,
                            child: Icon(
                              flashIcon,
                              color: Colors.white,
                              size: fullscreen ? 27 : 22,
                              shadows: playerGlassGlyphShadows,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              if (showCenterControls)
                ValueListenableBuilder<bool>(
                  valueListenable: _controlsVisible,
                  builder: (context, visible, _) {
                    final showEndedNext = nextEpisode != null && visible;
                    return Center(
                      child: IgnorePointer(
                        ignoring: !visible,
                        child: AnimatedOpacity(
                          opacity: visible ? 1 : 0,
                          duration: const Duration(milliseconds: 140),
                          child: Listener(
                            onPointerDown: (_) => _revealControls(),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _centerControls(
                                  chrome,
                                  fullscreen: fullscreen,
                                  tablet: tablet,
                                  viewportWidth: layout.width,
                                ),
                                if (showEndedNext) ...[
                                  SizedBox(height: fullscreen ? 16 : 12),
                                  _endedNextEpisodePill(nextEpisode),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                )
              else if (!fullscreen &&
                  nextEpisode != null &&
                  !store.playerLocked &&
                  !showLoading &&
                  !showSeekPreview)
                Center(child: _endedNextEpisodePill(nextEpisode)),
              if (!fullscreen)
                _inlineTopOverlay(
                  chrome: chrome,
                  showInlineClose: showInlineClose,
                ),
              if (!fullscreen && chrome.canOperate)
                _inlineBottomOverlay(chrome: chrome),
              if (fullscreen && chrome.canOperate && !store.playerLocked)
                _fullscreenBottomOverlay(
                  chrome: chrome,
                  tablet: tablet,
                  layout: layout,
                  safe: safe,
                  swipeStart: swipeStart,
                ),
            ],
          );
        },
      ),
    ],
  );

  Widget _inlineTopOverlay({
    required PlayerChromeState chrome,
    required bool showInlineClose,
  }) {
    final row = Listener(
      onPointerDown: (_) => _revealControls(),
      child: Row(
        children: [
          if (showInlineClose)
            PlayerGlassCircleButton(
              key: const ValueKey('player-inline-close'),
              size: 36,
              iconSize: 17,
              semanticLabel: store.t('close'),
              icon: CupertinoIcons.xmark,
              onPressed: store.closeBrowser,
            ),
          const Spacer(),
          if (!chrome.canOperate)
            PlayerLiquidGlass(
              key: const ValueKey('player-portrait-actions-capsule'),
              tone: PlayerGlassTone.clear,
              shape: const LiquidRoundedSuperellipse(borderRadius: 18),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _iconAction(
                    icon: CupertinoIcons.arrow_up_left_arrow_down_right,
                    label: 'fullScreen',
                    onPressed: () => store.setPlayerFullscreen(true),
                    width: 34,
                    height: 36,
                    iconSize: 17,
                  ),
                  _settingsButton(
                    chrome: chrome,
                    fullscreen: false,
                    capsuleSlotWidth: 34,
                    capsuleSlotHeight: 36,
                    capsuleIconSize: 18,
                  ),
                ],
              ),
            )
          else
            _settingsButton(
              chrome: chrome,
              fullscreen: false,
              capsuleSlotWidth: 36,
              capsuleSlotHeight: 36,
              capsuleIconSize: 18,
              circularTrigger: true,
            ),
        ],
      ),
    );
    return Positioned(
      top: 10,
      left: 12,
      right: 12,
      child: chrome.canOperate ? _fadeWithControls(child: row) : row,
    );
  }

  Widget _inlineBottomOverlay({required PlayerChromeState chrome}) {
    final seekable = chrome.canControl && _swipeStart.value == null;
    final casting = chrome.castDevice != null;
    const timeStyle = TextStyle(
      color: Colors.white,
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
      fontFeatures: [FontFeature.tabularFigures()],
      shadows: playerGlassGlyphShadows,
    );
    return Positioned(
      left: 12,
      right: 12,
      bottom: 6,
      child: ValueListenableBuilder<bool>(
        valueListenable: _controlsVisible,
        builder: (context, visible, _) => IgnorePointer(
          ignoring: !visible,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 140),
            child: Listener(
              key: const ValueKey('video-glass-controls'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => _revealControls(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PlaybackProgressBar(
                    playback: store.playback,
                    active: visible,
                    seekable: seekable,
                    thumbRadius: 5.0,
                    trackHeight: 3.0,
                    scrubTrackHeight: 4.5,
                    height: 22,
                    color: Colors.white,
                    trackColor: const Color(0x30FFFFFF),
                    bufferColor: const Color(0x64FFFFFF),
                    label: store.t('playbackProgress'),
                    scrub: _scrubPosition,
                    onBeginScrub: _beginScrub,
                    onUpdateScrub: _updateScrub,
                    onCommitScrub: () => unawaited(_commitScrub()),
                    onCancelScrub: _cancelScrub,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      PlaybackTimeText(
                        playback: store.playback,
                        active: visible,
                        scrub: _scrubPosition,
                        format: PlaybackTimeFormat.position,
                        style: timeStyle,
                      ),
                      Text(
                        ' / ',
                        style: timeStyle.copyWith(
                          color: Colors.white.withValues(alpha: .58),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      PlaybackTimeText(
                        playback: store.playback,
                        active: visible,
                        scrub: _scrubPosition,
                        format: PlaybackTimeFormat.duration,
                        style: timeStyle.copyWith(
                          color: Colors.white.withValues(alpha: .76),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if ((chrome.rate - 1.0).abs() >= 0.01) ...[
                        const SizedBox(width: 8),
                        _rateBadge(chrome.rate, compact: true),
                      ],
                      const Spacer(),
                      PlayerLiquidGlass(
                        key: const ValueKey('player-inline-bottom-capsule'),
                        tone: PlayerGlassTone.clear,
                        height: 30,
                        shape: const LiquidRoundedSuperellipse(
                          borderRadius: 15,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!casting)
                              _iconAction(
                                key: const ValueKey('player-mute-button'),
                                icon: chrome.muted
                                    ? CupertinoIcons.speaker_slash_fill
                                    : CupertinoIcons.speaker_2_fill,
                                label: chrome.muted
                                    ? 'unmutePlayback'
                                    : 'mutePlayback',
                                onPressed: () => store.controlPlayer('mute'),
                                width: 32,
                                height: 30,
                                iconSize: 16,
                              ),
                            _iconAction(
                              icon:
                                  CupertinoIcons.arrow_up_left_arrow_down_right,
                              label: 'fullScreen',
                              onPressed: () => store.setPlayerFullscreen(true),
                              width: 32,
                              height: 30,
                              iconSize: 15.5,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fullscreenBottomOverlay({
    required PlayerChromeState chrome,
    required bool tablet,
    required AppLayout layout,
    required EdgeInsets safe,
    required double? swipeStart,
  }) => ValueListenableBuilder<bool>(
    valueListenable: _controlsVisible,
    builder: (context, visible, _) {
      final visualBottom = tablet
          ? (safe.bottom > 0 ? math.max(14.0, safe.bottom - 4.0) : 14.0)
          : (safe.bottom > 0 ? math.max(10.0, safe.bottom - 10.0) : 10.0);
      const topApron = 12.0;
      const bottomApron = 4.0;
      final hitBottom = math.max(0.0, visualBottom - bottomApron);
      final thumbRadius = tablet ? 6.0 : 5.5;
      final seekable = chrome.canControl && swipeStart == null;
      final minSide = tablet ? 28.0 : (layout.width < 500 ? 14.0 : 22.0);
      final sideMargin = tablet ? 16.0 : 10.0;
      final barContent = Listener(
        onPointerDown: (_) => _revealControls(),
        onPointerCancel: (_) => _cancelScrubberApron(),
        child: Stack(
          alignment: Alignment.bottomCenter,
          children: [
            Positioned.fill(
              child: GestureDetector(
                key: const ValueKey('player-scrubber-hit-target'),
                behavior: HitTestBehavior.opaque,
                onTap: _revealControls,
                onHorizontalDragStart: seekable
                    ? (details) => _startScrubberApron(details, thumbRadius)
                    : null,
                onHorizontalDragUpdate: seekable
                    ? (details) => _updateScrubberApron(details, thumbRadius)
                    : null,
                onHorizontalDragEnd: seekable ? _endScrubberApron : null,
                onHorizontalDragCancel: seekable ? _cancelScrubberApron : null,
              ),
            ),
            Padding(
              padding: EdgeInsets.only(
                top: topApron,
                bottom: visualBottom - hitBottom,
              ),
              child: _fullscreenBottomControls(
                chrome: chrome,
                tablet: tablet,
                narrow: !tablet && layout.width < 420,
                visible: visible,
                thumbRadius: thumbRadius,
                seekable: seekable,
              ),
            ),
          ],
        ),
      );
      return Positioned(
        left: math.max(minSide, safe.left + sideMargin),
        right: math.max(minSide, safe.right + sideMargin),
        bottom: hitBottom,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: IgnorePointer(
            ignoring: !visible,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: const Duration(milliseconds: 140),
              child: tablet
                  ? ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 960),
                      child: barContent,
                    )
                  : barContent,
            ),
          ),
        ),
      );
    },
  );

  Widget _fullscreenBottomControls({
    required PlayerChromeState chrome,
    required bool tablet,
    required bool narrow,
    required bool visible,
    required double thumbRadius,
    required bool seekable,
  }) {
    final hasEpisodes = (store.playerDetail?.episodes.length ?? 0) > 1;
    final casting = chrome.castDevice != null;
    final timeFontSize = tablet ? 13.5 : (narrow ? 11.5 : 12.5);
    final timeStyle = TextStyle(
      color: Colors.white,
      fontSize: timeFontSize,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
      shadows: playerGlassGlyphShadows,
    );
    final capsuleHeight = tablet ? 38.0 : (narrow ? 32.0 : 36.0);
    final slotWidth = tablet ? 38.0 : (narrow ? 31.0 : 35.0);
    final iconSize = tablet ? 19.0 : (narrow ? 16.5 : 18.0);
    return Listener(
      key: const ValueKey('video-glass-controls'),
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _revealControls(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
        KeyedSubtree(
          key: const ValueKey('player-fullscreen-scrubber'),
          child: PlaybackProgressBar(
            key: _fullscreenSliderKey,
            playback: store.playback,
            active: visible,
            seekable: seekable,
            thumbRadius: thumbRadius,
            trackHeight: 3.5,
            scrubTrackHeight: 5.5,
            height: 24,
            color: Colors.white,
            trackColor: const Color(0x30FFFFFF),
            bufferColor: const Color(0x66FFFFFF),
            label: store.t('playbackProgress'),
            scrub: _scrubPosition,
            onBeginScrub: _beginScrub,
            onUpdateScrub: _updateScrub,
            onCommitScrub: () => unawaited(_commitScrub()),
            onCancelScrub: _cancelScrub,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            PlaybackTimeText(
              playback: store.playback,
              active: visible,
              scrub: _scrubPosition,
              format: PlaybackTimeFormat.position,
              style: timeStyle,
            ),
            Text(
              ' / ',
              style: timeStyle.copyWith(
                color: Colors.white.withValues(alpha: .54),
                fontWeight: FontWeight.w500,
              ),
            ),
            PlaybackTimeText(
              playback: store.playback,
              active: visible,
              scrub: _scrubPosition,
              format: PlaybackTimeFormat.duration,
              style: timeStyle.copyWith(
                color: Colors.white.withValues(alpha: .76),
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
            ValueListenableBuilder(
              valueListenable: store.danmakuSettingsNotifier,
              builder: (context, danmakuSettings, _) {
                final enabled = danmakuSettings.enabled;
                final actions = <Widget>[
                  if (!casting)
                    _iconAction(
                      key: const ValueKey('player-mute-button'),
                      icon: chrome.muted
                          ? CupertinoIcons.speaker_slash_fill
                          : CupertinoIcons.speaker_2_fill,
                      label: chrome.muted ? 'unmutePlayback' : 'mutePlayback',
                      onPressed: () => store.controlPlayer('mute'),
                      width: slotWidth,
                      height: capsuleHeight,
                      iconSize: iconSize,
                    ),
                  if (!casting)
                    _iconAction(
                      key: const ValueKey('player-danmaku-button'),
                      icon: enabled
                          ? CupertinoIcons.text_bubble_fill
                          : CupertinoIcons.text_bubble,
                      label: enabled ? 'hideDanmaku' : 'showDanmaku',
                      onPressed: () => store.setDanmakuSettings(
                        danmakuSettings.copyWith(enabled: !enabled),
                      ),
                      width: slotWidth,
                      height: capsuleHeight,
                      iconSize: iconSize,
                      color: enabled ? Colors.white : Colors.white54,
                      glyphShadows: enabled,
                    ),
                  if (!casting && enabled)
                    _iconAction(
                      key: const ValueKey('player-danmaku-send'),
                      icon: CupertinoIcons.paperplane,
                      label: 'sendDanmaku',
                      onPressed: () => unawaited(
                        _withMenuHold(() => showDanmakuComposer(context, store)),
                      ),
                      width: slotWidth,
                      height: capsuleHeight,
                      iconSize: iconSize - 0.5,
                    ),
                  if (hasEpisodes)
                    _iconAction(
                      key: const ValueKey('player-fullscreen-episodes'),
                      icon: CupertinoIcons.list_bullet,
                      label: 'episodes',
                      onPressed: () =>
                          unawaited(_showFullscreenEpisodes(context)),
                      width: slotWidth,
                      height: capsuleHeight,
                      iconSize: iconSize,
                    ),
                ];
                if (actions.isEmpty) return const SizedBox.shrink();
                return PlayerLiquidGlass(
                  key: const ValueKey('player-bottom-actions-capsule'),
                  tone: PlayerGlassTone.clear,
                  height: capsuleHeight,
                  shape: LiquidRoundedSuperellipse(
                    borderRadius: capsuleHeight / 2,
                  ),
                  padding: EdgeInsets.symmetric(horizontal: narrow ? 3 : 5),
                  child: Row(mainAxisSize: MainAxisSize.min, children: actions),
                );
              },
            ),
          ],
        ),
      ],
      ),
    );
  }

  void _seekRelative(double deltaSeconds) {
    final playback = store.playback.value;
    final base = _pendingRelativeTarget ?? playback.position;
    final target = (base + deltaSeconds).clamp(0.0, playback.duration);
    _pendingRelativeTarget = target;
    final token = ++_relativeSeekToken;
    unawaited(
      store.controlPlayer('seek', target).whenComplete(() {
        if (token == _relativeSeekToken) {
          _pendingRelativeTarget = null;
        }
      }),
    );
  }

  void _skipOp() {
    if (!mounted || !_canSkipOp) return;
    HapticFeedback.mediumImpact();
    final playback = store.playback.value;
    _opSkipVideoId.value = store.playingVideoId;
    store.notice = store.t('skippedOpHint');
    store.controlPlayer(
      'seek',
      (playback.position + 85).clamp(0, playback.duration),
    );
  }

  Widget _centerControls(
    PlayerChromeState chrome, {
    required bool fullscreen,
    required bool tablet,
    required double viewportWidth,
  }) {
    final seekable = chrome.canControl && _swipeStart.value == null;
    final narrow = !tablet && viewportWidth < 420;
    final double primarySize;
    final double secondarySize;
    final double primaryIcon;
    final double secondaryIcon;
    final double gap;
    if (!fullscreen) {
      primarySize = 46;
      secondarySize = 36;
      primaryIcon = 21;
      secondaryIcon = 17.5;
      gap = 24;
    } else if (tablet) {
      primarySize = 62;
      secondarySize = 48;
      primaryIcon = 28;
      secondaryIcon = 22;
      gap = 36;
    } else if (narrow) {
      primarySize = 48;
      secondarySize = 38;
      primaryIcon = 22;
      secondaryIcon = 18;
      gap = 20;
    } else {
      primarySize = 56;
      secondarySize = 44;
      primaryIcon = 26;
      secondaryIcon = 21;
      gap = 30;
    }
    return Row(
      key: const ValueKey('player-center-controls'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _centerGlassControl(
          CupertinoIcons.gobackward_10,
          'rewindTen',
          seekable ? () => _seekRelative(-10) : null,
          size: secondarySize,
          iconSize: secondaryIcon,
        ),
        SizedBox(width: gap),
        _centerGlassControl(
          chrome.paused ? CupertinoIcons.play_fill : CupertinoIcons.pause_fill,
          chrome.paused ? 'resumePlayback' : 'pausePlayback',
          () => store.controlPlayer(chrome.paused ? 'play' : 'pause'),
          size: primarySize,
          iconSize: primaryIcon,
        ),
        SizedBox(width: gap),
        _centerGlassControl(
          CupertinoIcons.goforward_10,
          'forwardTen',
          seekable ? () => _seekRelative(10) : null,
          size: secondarySize,
          iconSize: secondaryIcon,
          onLongPress: seekable && chrome.inOpWindow && _canSkipOp
              ? _skipOp
              : null,
        ),
      ],
    );
  }

  Widget _centerGlassControl(
    IconData icon,
    String label,
    VoidCallback? action, {
    required double size,
    required double iconSize,
    VoidCallback? onLongPress,
  }) => PlayerGlassCircleButton(
    icon: icon,
    semanticLabel: store.t(label),
    onPressed: action,
    onLongPress: onLongPress,
    size: size,
    iconSize: iconSize,
    opticalOffset: icon == CupertinoIcons.play_fill
        ? const Offset(1.8, 0)
        : Offset.zero,
  );

  Widget _endedNextEpisodePill(Episode episode) {
    final anime = store.playingAnime!;
    return GlassActionPill(
      key: const ValueKey('player-ended-next-episode'),
      useOwnLayer: true,
      platformViewBackdrop: true,
      playerTone: PlayerGlassTone.prominent,
      foregroundColor: Colors.white,
      height: 40,
      fontSize: 13.5,
      horizontalPadding: 18,
      icon: CupertinoIcons.forward_end_fill,
      label:
          '${store.t('playNextEpisode')} · ${_episodeLabel(episode.label)}',
      onTap: () => store.play(anime, episode: episode),
    );
  }

  Widget _rateBadge(double rate, {bool compact = false}) => PlayerLiquidGlass(
    key: const ValueKey('player-rate-badge'),
    tone: PlayerGlassTone.clear,
    shape: LiquidRoundedSuperellipse(borderRadius: compact ? 9 : 11),
    padding: EdgeInsets.symmetric(
      horizontal: compact ? 7 : 8.5,
      vertical: compact ? 2 : 3,
    ),
    child: Text(
      _rateLabel(rate),
      style: TextStyle(
        color: Colors.white,
        fontSize: compact ? 11 : 12,
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
        shadows: playerGlassGlyphShadows,
      ),
    ),
  );

  Widget _fullscreenTopUtilityCapsule({
    required PlayerChromeState chrome,
    bool narrow = false,
  }) {
    final capsuleHeight = narrow ? 36.0 : 40.0;
    final slotWidth = narrow ? 34.0 : 38.0;
    final iconSize = narrow ? 17.5 : 19.0;
    final hasEpisodes = (store.playerDetail?.episodes.length ?? 0) > 1;
    final casting = chrome.castDevice != null;
    final showCast =
        widget.allowCasting &&
        store.nativeHttpPlayback != null &&
        (casting || (chrome.canControl && !chrome.ended));
    final showPip =
        !casting &&
        widget.onEnterPictureInPicture != null &&
        chrome.canControl &&
        !chrome.ended;
    final showFallbackEpisodes = !chrome.canOperate && hasEpisodes;
    return PlayerLiquidGlass(
      key: const ValueKey('player-top-actions-capsule'),
      tone: PlayerGlassTone.clear,
      shape: LiquidRoundedSuperellipse(borderRadius: capsuleHeight / 2),
      padding: EdgeInsets.symmetric(horizontal: narrow ? 3 : 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showFallbackEpisodes)
            _iconAction(
              key: const ValueKey('player-fullscreen-episodes'),
              icon: CupertinoIcons.list_bullet,
              label: 'episodes',
              onPressed: () => unawaited(_showFullscreenEpisodes(context)),
              width: slotWidth,
              height: capsuleHeight,
              iconSize: iconSize,
            ),
          if (showCast)
            DlnaMenu(
              key: ObjectKey(store.nativeHttpPlayback),
              controller: _dlnaMenuController,
              store: store,
              casting: casting,
              onOpen: _onMenuOpen,
              onClose: _onMenuClose,
              triggerBuilder: (context, toggle) => _iconAction(
                key: const ValueKey('player-cast'),
                icon: casting ? CupertinoIcons.tv_fill : CupertinoIcons.tv,
                label: casting ? 'castStop' : 'castToTv',
                onPressed: toggle,
                width: slotWidth,
                height: capsuleHeight,
                iconSize: iconSize,
              ),
            ),
          if (showPip)
            _iconAction(
              key: const ValueKey('player-picture-in-picture'),
              iconWidget: PipIcon(
                size: iconSize,
                color: Colors.white,
                shadows: playerGlassGlyphShadows,
              ),
              label: 'pictureInPicture',
              onPressed: () => unawaited(_enterPictureInPicture()),
              width: slotWidth,
              height: capsuleHeight,
            ),
          _settingsButton(
            chrome: chrome,
            fullscreen: true,
            capsuleSlotWidth: slotWidth,
            capsuleSlotHeight: capsuleHeight,
            capsuleIconSize: narrow ? 18 : 20,
          ),
        ],
      ),
    );
  }

  Future<void> _enterPictureInPicture() async {
    final enter = widget.onEnterPictureInPicture;
    final surface = _videoSurfaceKey.currentContext?.findRenderObject();
    if (enter == null || surface is! RenderBox || !surface.hasSize) return;
    final document = store.operation.id;
    final started = await enter(
      surface.localToGlobal(Offset.zero) & surface.size,
    );
    if (started ||
        !mounted ||
        !store.applicationActive ||
        document != store.operation.id) {
      return;
    }
    await showGlassMessageDialog(
      context: context,
      title: store.t('pictureInPicture'),
      message: store.t('pictureInPictureUnavailable'),
      closeLabel: store.t('close'),
    );
  }

  Widget _status() => ValueListenableBuilder(
    valueListenable: _chromeState,
    builder: (context, chrome, child) {
      if (chrome.phase != PlaybackPhase.error) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              store.t('playerPlaybackError'),
              style: TextStyle(
                color: secondary(context),
                fontSize: 12.5,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 10),
            GlassActionPill(
              label: store.t('retry'),
              onTap: store.retryPlayback,
            ),
          ],
        ),
      );
    },
  );

  Widget _iconAction({
    Key? key,
    IconData? icon,
    Widget? iconWidget,
    required String label,
    required VoidCallback? onPressed,
    required double width,
    required double height,
    double iconSize = 20,
    Color color = Colors.white,
    bool glyphShadows = true,
    VoidCallback? onLongPress,
  }) => Semantics(
    label: store.t(label),
    button: true,
    child: CupertinoButton(
      key: key,
      minimumSize: Size(width, height),
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      onLongPress: onLongPress,
      child:
          iconWidget ??
          Icon(
            icon,
            color: onPressed == null ? color.withValues(alpha: .25) : color,
            size: iconSize,
            shadows: glyphShadows && onPressed != null
                ? playerGlassGlyphShadows
                : null,
          ),
    ),
  );

  String _rateLabel(double rate) => '$rate×'.replaceAll('.0×', '×');

  String _qualityLabel(int height) =>
      height == 0 ? store.t('automaticQuality') : '${height}p';

  void _onMenuOpen() {
    _openMenus++;
    _hideTimer?.cancel();
  }

  void _onMenuClose() {
    if (_openMenus > 0) _openMenus--;
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _revealControls();
      });
    } else {
      _revealControls();
    }
  }

  Widget _settingsButton({
    required PlayerChromeState chrome,
    required bool fullscreen,
    required double capsuleSlotWidth,
    required double capsuleSlotHeight,
    required double capsuleIconSize,
    bool circularTrigger = false,
  }) {
    final forceDark = fullscreen;
    final items = <Widget>[
      if (chrome.canControl && chrome.qualities.isNotEmpty)
        glassSettingsSubmenuItem(
          context,
          key: const ValueKey('player-menu-quality'),
          icon: CupertinoIcons.slider_horizontal_3,
          title: store.t('videoQuality'),
          value: _qualityLabel(chrome.quality),
          forceDark: forceDark,
          submenu: [
            for (final height in [0, ...chrome.qualities])
              glassSettingsOptionItem(
                context,
                key: ValueKey('player-quality-$height'),
                title: _qualityLabel(height),
                selected: chrome.quality == height,
                forceDark: forceDark,
                onTap: () => store.controlPlayer('quality', height.toDouble()),
              ),
          ],
        ),
      if (chrome.canControl && chrome.castDevice == null)
        glassSettingsSubmenuItem(
          context,
          key: const ValueKey('player-menu-speed'),
          icon: CupertinoIcons.gauge,
          title: store.t('playbackSpeed'),
          value: _rateLabel(chrome.rate),
          forceDark: forceDark,
          submenu: [
            for (final rate in [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0])
              glassSettingsOptionItem(
                context,
                key: ValueKey('player-speed-$rate'),
                title: _rateLabel(rate),
                selected: rate == chrome.rate,
                forceDark: forceDark,
                onTap: () => store.controlPlayer('rate', rate),
              ),
          ],
        ),
      if (chrome.canControl && chrome.hasDanmaku)
        glassSettingsActionItem(
          context,
          key: const ValueKey('player-menu-danmaku'),
          icon: CupertinoIcons.text_bubble,
          title: store.t('danmakuSettings'),
          forceDark: forceDark,
          onTap: () => unawaited(
            _withMenuHold(() => showDanmakuPanel(context, store)),
          ),
        ),
      glassSettingsActionItem(
        context,
        key: const ValueKey('player-menu-refresh'),
        icon: CupertinoIcons.arrow_clockwise,
        title: store.t('refresh'),
        forceDark: forceDark,
        onTap: () => unawaited(store.reloadBrowser()),
      ),
    ];
    return Semantics(
      label: store.t('playbackSettings'),
      button: true,
      child: GlassSettingsMenu(
        controller: _settingsMenuController,
        menuAlignment: GlassMenuAlignment.topRight,
        platformViewBackdrop: true,
        forceDark: forceDark,
        onOpen: _onMenuOpen,
        onClose: _onMenuClose,
        items: items,
        triggerBuilder: (context, toggleMenu) => ExcludeSemantics(
          child: circularTrigger
              ? PlayerGlassCircleButton(
                  key: const ValueKey('player-portrait-settings-button'),
                  size: capsuleSlotHeight,
                  iconSize: capsuleIconSize,
                  semanticLabel: store.t('playbackSettings'),
                  icon: CupertinoIcons.ellipsis,
                  onPressed: toggleMenu,
                )
              : CupertinoButton(
                  minimumSize: Size(capsuleSlotWidth, capsuleSlotHeight),
                  padding: EdgeInsets.zero,
                  onPressed: toggleMenu,
                  child: Icon(
                    CupertinoIcons.ellipsis,
                    color: Colors.white,
                    size: capsuleIconSize,
                    shadows: playerGlassGlyphShadows,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _cinema(BuildContext context) {
    final layout = AppLayout.of(context);
    final tablet = layout.isTablet;
    final narrow = !tablet && layout.width < 420;
    final safe = MediaQuery.paddingOf(context);
    final actionSize = narrow ? 36.0 : 40.0;
    final actionIconSize = narrow ? 17.5 : 19.0;
    final edgeMin = tablet ? 20.0 : 16.0;
    final edgeSafePad = tablet ? 14.0 : 10.0;
    final leftMargin = math.max(edgeMin, safe.left + edgeSafePad);
    final rightMargin = math.max(edgeMin, safe.right + edgeSafePad);
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(excluding: store.playerLocked, child: _surface()),
          if (!store.playerLocked)
            Positioned(
              top: safe.top + (tablet ? 14.0 : 10.0),
              left: leftMargin,
              right: rightMargin,
              child: _fadeWithControls(
                child: Listener(
                  onPointerDown: (_) => _revealControls(),
                  child: Row(
                    children: [
                      PlayerGlassCircleButton(
                        key: const ValueKey('player-fullscreen-close'),
                        size: actionSize,
                        iconSize: actionIconSize,
                        semanticLabel: store.t('exitFullScreen'),
                        onPressed: () => store.setPlayerFullscreen(false),
                        icon: CupertinoIcons.xmark,
                      ),
                      SizedBox(width: narrow ? 10 : 12),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                store.playingEpisodeLabel.isEmpty
                                    ? store.playingAnime!.title
                                    : '${store.playingAnime!.title} · ${_episodeLabel(store.playingEpisodeLabel)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: tablet
                                      ? 16.5
                                      : (narrow ? 14 : 15.5),
                                  shadows: playerGlassGlyphShadows,
                                ),
                              ),
                            ),
                            ValueListenableBuilder(
                              valueListenable: _chromeState,
                              builder: (context, chrome, _) {
                                if ((chrome.rate - 1.0).abs() < 0.01) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(left: 8),
                                  child: _rateBadge(chrome.rate),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      SizedBox(width: narrow ? 10 : 12),
                      ValueListenableBuilder(
                        valueListenable: _chromeState,
                        builder: (context, chrome, _) =>
                            _fullscreenTopUtilityCapsule(
                              chrome: chrome,
                              narrow: narrow,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (store.playerLocked)
            Positioned.fill(
              child: GestureDetector(
                key: const ValueKey('player-locked-surface'),
                behavior: HitTestBehavior.opaque,
                onTap: _toggleControls,
              ),
            ),
          Positioned(
            left: leftMargin,
            top: 0,
            bottom: 0,
            child: Center(
              child: ValueListenableBuilder(
                valueListenable: _chromeState,
                builder: (context, chrome, child) {
                  if (!store.playerLocked && !chrome.canControl) {
                    return const SizedBox.shrink();
                  }
                  return _fadeWithControls(
                    child: PlayerGlassCircleButton(
                      key: ValueKey(
                        store.playerLocked ? 'player-unlock' : 'player-lock',
                      ),
                      size: actionSize,
                      iconSize: actionIconSize,
                      semanticLabel: store.t(
                        store.playerLocked ? 'unlockPlayer' : 'lockPlayer',
                      ),
                      onPressed: () => _setLocked(!store.playerLocked),
                      icon: store.playerLocked
                          ? CupertinoIcons.lock_fill
                          : CupertinoIcons.lock_open,
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact Apple-style superellipse pill button for the portrait / split-theater
/// quick action bar below the title.
class _PlayerQuickPill extends StatelessWidget {
  const _PlayerQuickPill({
    this.icon,
    this.iconBuilder,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.active = false,
    super.key,
  }) : assert(icon != null || iconBuilder != null);

  final IconData? icon;
  final Widget Function(Color color, double size)? iconBuilder;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final height = (textScaler.scale(12.5) + 21).clamp(34.0, 50.0);
    final iconSize = (textScaler.scale(14.5)).clamp(14.5, 20.0);
    final fg = active
        ? brandBlue
        : (dark ? const Color(0xEBFFFFFF) : const Color(0xDD1C1C1E));
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(height / 2),
      side: BorderSide(
        color: active
            ? brandBlue.withValues(alpha: dark ? .36 : .24)
            : (dark ? const Color(0x16FFFFFF) : const Color(0x0F000000)),
        width: 0.5,
      ),
    );
    return Semantics(
      button: true,
      selected: active,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: BahaInteractiveRegion(
        onTap: onTap,
        excludeGestureSemantics: true,
        builder: (context, pressed, _, _) {
          final fill = active
              ? brandBlue.withValues(
                  alpha: pressed ? (dark ? .30 : .18) : (dark ? .20 : .11),
                )
              : pressed
              ? (dark ? const Color(0x24FFFFFF) : const Color(0x14000000))
              : (dark ? const Color(0x14FFFFFF) : const Color(0x0A000000));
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
              height: height,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: ShapeDecoration(color: fill, shape: shape),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (iconBuilder != null)
                    iconBuilder!(fg, iconSize)
                  else
                    Icon(icon, size: iconSize, color: fg),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
