import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../core/models.dart';
import '../data/app_store.dart';
import 'chrome.dart';
import 'layout.dart';
import 'player_glass.dart';

/// Right-side translucent Liquid Glass drawer for picking episodes while
/// keeping the fullscreen video visible on the left.
Future<void> showFullscreenEpisodesDialog({
  required BuildContext context,
  required AppStore store,
  required Anime anime,
  required List<Episode> episodes,
  required String? currentId,
}) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: CupertinoLocalizations.of(context).modalBarrierDismissLabel,
  barrierColor: const Color(0x45000000),
  transitionDuration: const Duration(milliseconds: 200),
  pageBuilder: (dialogContext, _, _) => _FullscreenEpisodesDrawer(
    store: store,
    anime: anime,
    episodes: episodes,
    currentId: currentId,
  ),
  transitionBuilder: (dialogContext, animation, _, child) {
    if (MediaQuery.disableAnimationsOf(dialogContext)) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.18, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  },
);

/// Adaptive Liquid Glass modal sheet for browsing the full episode grid from
/// the portrait or split-theater player.
Future<void> showPortraitEpisodesSheet({
  required BuildContext context,
  required AppStore store,
  required Anime anime,
  required List<Episode> episodes,
  required String? currentId,
}) => showAdaptiveGlassSheet<void>(
  context: context,
  fullSize: .72,
  topBorderRadius: 32,
  tabletMaxWidth: 560,
  tabletMaxHeightFraction: .74,
  tabletMaxHeight: 540,
  builder: (_) => _PortraitEpisodesSheet(
    store: store,
    anime: anime,
    episodes: episodes,
    currentId: currentId,
  ),
);

class _FullscreenEpisodesDrawer extends StatefulWidget {
  const _FullscreenEpisodesDrawer({
    required this.store,
    required this.anime,
    required this.episodes,
    required this.currentId,
  });

  final AppStore store;
  final Anime anime;
  final List<Episode> episodes;
  final String? currentId;

  @override
  State<_FullscreenEpisodesDrawer> createState() =>
      _FullscreenEpisodesDrawerState();
}

class _FullscreenEpisodesDrawerState extends State<_FullscreenEpisodesDrawer> {
  final _scrollController = ScrollController();
  bool _scrolledToCurrent = false;

  void _scheduleInitialScroll(int columns) {
    if (_scrolledToCurrent) return;
    _scrolledToCurrent = true;
    scheduleScrollToCurrentEpisode(
      controller: () => _scrollController,
      mounted: () => mounted,
      episodes: widget.episodes,
      currentId: widget.currentId,
      columns: columns,
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final rightInset = math.max(12.0, safe.right + 8.0);
    final leftMin = math.max(12.0, safe.left + 8.0);
    final maxDrawerWidth = math.max(220.0, size.width - rightInset - leftMin);
    final drawerWidth = math.min(
      maxDrawerWidth,
      (size.width * 0.42).clamp(276.0, 360.0),
    );
    const shape = LiquidRoundedSuperellipse(borderRadius: 26);
    final episodes = widget.episodes;
    final currentId = widget.currentId;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        leftMin,
        math.max(12.0, safe.top + 8.0),
        rightInset,
        math.max(12.0, safe.bottom + 8.0),
      ),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: SizedBox(
          key: const ValueKey('player-fullscreen-episodes-dialog'),
          width: drawerWidth,
          height: double.infinity,
          child: PlayerLiquidGlass(
            tone: PlayerGlassTone.panel,
            shape: shape,
            child: Theme(
              data: Theme.of(context).copyWith(
                brightness: Brightness.dark,
                colorScheme: const ColorScheme.dark(
                  surface: Color(0xff1c1c1e),
                  onSurface: Colors.white,
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 14, 12, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    widget.store.t('episodes'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${episodes.length}',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: .52),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PlayerGlassCircleButton(
                            size: 34,
                            iconSize: 16,
                            semanticLabel: widget.store.t('close'),
                            icon: CupertinoIcons.xmark,
                            onPressed: () => Navigator.pop(context),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, bounds) {
                          final gridWidth = math.max(
                            120.0,
                            bounds.maxWidth - 36.0,
                          );
                          final count = (gridWidth / 64).floor().clamp(3, 5);
                          _scheduleInitialScroll(count);
                          return GridView.builder(
                            controller: _scrollController,
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                            itemCount: episodes.length,
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: count,
                                  mainAxisSpacing: episodeGridSpacing,
                                  crossAxisSpacing: episodeGridSpacing,
                                  mainAxisExtent: episodeGridChipHeight,
                                ),
                            itemBuilder: (context, index) {
                              final episode = episodes[index];
                              final selected = episode.id == currentId;
                              return EpisodeChipButton(
                                key: ValueKey('fullscreen-ep-${episode.id}'),
                                label: episode.label,
                                selected: selected,
                                onTap: selected
                                    ? null
                                    : () {
                                        Navigator.pop(context);
                                        widget.store.play(
                                          widget.anime,
                                          episode: episode,
                                        );
                                      },
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PortraitEpisodesSheet extends StatefulWidget {
  const _PortraitEpisodesSheet({
    required this.store,
    required this.anime,
    required this.episodes,
    required this.currentId,
  });

  final AppStore store;
  final Anime anime;
  final List<Episode> episodes;
  final String? currentId;

  @override
  State<_PortraitEpisodesSheet> createState() => _PortraitEpisodesSheetState();
}

class _PortraitEpisodesSheetState extends State<_PortraitEpisodesSheet> {
  final _scrollController = ScrollController();
  bool _scrolledToCurrent = false;

  void _scheduleInitialScroll(int columns) {
    if (_scrolledToCurrent) return;
    _scrolledToCurrent = true;
    scheduleScrollToCurrentEpisode(
      controller: () => _scrollController,
      mounted: () => mounted,
      episodes: widget.episodes,
      currentId: widget.currentId,
      columns: columns,
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final safe = MediaQuery.paddingOf(context);
    final episodes = widget.episodes;
    final currentId = widget.currentId;
    return GlassScaffold(
      key: const ValueKey('player-portrait-episodes-sheet'),
      extendBody: false,
      enableBackgroundSampling: false,
      backgroundColor: dark ? const Color(0xff111113) : const Color(0xfff2f2f7),
      statusBarStyle: GlassStatusBarStyle.auto,
      appBar: GlassAppBar(
        centerTitle: false,
        toolbarHeight: 62,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                widget.store.t('episodes'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 17,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${episodes.length}',
              style: TextStyle(
                color: secondary(context),
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        actions: [
          GlassIconButton(
            size: 40,
            semanticLabel: widget.store.t('close'),
            icon: const Icon(CupertinoIcons.xmark, size: 20),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, bounds) {
          final hPad = 20.0 + math.max(safe.left, safe.right);
          final gridWidth = math.max(120.0, bounds.maxWidth - hPad * 2);
          final count = (gridWidth / 64).floor().clamp(4, 8);
          _scheduleInitialScroll(count);
          return GridView.builder(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            padding: EdgeInsets.fromLTRB(hPad, 8, hPad, safe.bottom + 24),
            itemCount: episodes.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: count,
              mainAxisSpacing: episodeGridSpacing,
              crossAxisSpacing: episodeGridSpacing,
              mainAxisExtent: episodeGridChipHeight,
            ),
            itemBuilder: (context, index) {
              final episode = episodes[index];
              final selected = episode.id == currentId;
              return EpisodeChipButton(
                key: ValueKey('sheet-ep-${episode.id}'),
                label: episode.label,
                selected: selected,
                onTap: selected
                    ? null
                    : () {
                        Navigator.pop(context);
                        widget.store.play(widget.anime, episode: episode);
                      },
              );
            },
          );
        },
      ),
    );
  }
}
