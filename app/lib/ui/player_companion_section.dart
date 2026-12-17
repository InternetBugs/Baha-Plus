import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../core/models.dart';
import '../data/app_store.dart';
import 'chrome.dart';
import 'comments_preview.dart';
import 'community_widgets.dart';
import 'player_episodes_dialog.dart';
import 'synopsis_section.dart';

class PlayerCompanionSection extends StatelessWidget {
  const PlayerCompanionSection({
    required this.store,
    required this.anime,
    required this.detail,
    required this.playingVideoId,
    required this.episodeLabel,
    required this.selectedTab,
    required this.onTabSelected,
    this.showTabControl = true,
    super.key,
  });

  final AppStore store;
  final Anime anime;
  final AnimeDetail? detail;
  final String? playingVideoId;
  final String episodeLabel;
  final int selectedTab;
  final ValueChanged<int> onTabSelected;
  final bool showTabControl;

  @override
  Widget build(BuildContext context) {
    final tabIndex = selectedTab.clamp(0, 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showTabControl) ...[
          BahaSegmentedControl(
            key: const ValueKey('player-companion-tabs'),
            segments: [
              GlassSegment(label: store.t('playerTabDetails')),
              GlassSegment(label: store.t('playerTabComments')),
            ],
            selectedIndex: tabIndex,
            onSegmentSelected: onTabSelected,
          ),
          const SizedBox(height: 20),
        ],
        if (tabIndex == 0) _detailsTab(context) else _commentsTab(context),
      ],
    );
  }

  Widget _detailsTab(BuildContext context) {
    final detail = this.detail;
    final episodes = detail?.episodes ?? const <Episode>[];
    return Column(
      key: const ValueKey('player-details-tab'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                store.t('episodes'),
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (episodes.length > 1)
              CupertinoButton(
                key: const ValueKey('player-all-episodes'),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                minimumSize: const Size(44, 34),
                onPressed: () => unawaited(
                  showPortraitEpisodesSheet(
                    context: context,
                    store: store,
                    anime: anime,
                    episodes: episodes,
                    currentId: playingVideoId,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      store
                          .t('allEpisodes')
                          .replaceAll('{n}', '${episodes.length}'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: secondary(context),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 14,
                      color: secondary(context),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (detail == null)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CupertinoActivityIndicator()),
          )
        else if (episodes.isEmpty)
          Text(
            store.t('detailUnavailable'),
            style: TextStyle(color: secondary(context)),
          )
        else
          _HorizontalEpisodeStrip(
            store: store,
            anime: anime,
            episodes: episodes,
            playingVideoId: playingVideoId,
          ),
        if (detail != null && detail.description.isNotEmpty) ...[
          const SizedBox(height: 26),
          SynopsisSection(
            store: store,
            title: anime.title,
            description: detail.description,
          ),
        ],
        if (detail != null && detail.metadata.isNotEmpty) ...[
          const SizedBox(height: 24),
          AnimeMetadataSection(
            title: store.t('metadata'),
            items: detail.metadata,
          ),
        ],
      ],
    );
  }

  Widget _commentsTab(BuildContext context) {
    final detail = this.detail;
    return KeyedSubtree(
      key: const ValueKey('player-comments-tab'),
      child: playingVideoId != null
          ? CompactCommentsPreview(
              key: ValueKey('player-board-$playingVideoId'),
              store: store,
              videoId: playingVideoId!,
              title: anime.title,
              rating: detail?.rating,
              episodes: detail?.episodes ?? const [],
              episodeLabel: episodeLabel,
              vertical: true,
            )
          : detail?.rating != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeading(store.t('ratingTitle')),
                const SizedBox(height: 10),
                RatingSummaryCard(rating: detail!.rating!, store: store),
              ],
            )
          : Text(
              store.t('noComments'),
              style: TextStyle(color: secondary(context), height: 1.6),
            ),
    );
  }
}

class _HorizontalEpisodeStrip extends StatefulWidget {
  const _HorizontalEpisodeStrip({
    required this.store,
    required this.anime,
    required this.episodes,
    required this.playingVideoId,
  });

  final AppStore store;
  final Anime anime;
  final List<Episode> episodes;
  final String? playingVideoId;

  @override
  State<_HorizontalEpisodeStrip> createState() =>
      _HorizontalEpisodeStripState();
}

class _HorizontalEpisodeStripState extends State<_HorizontalEpisodeStrip> {
  final _controller = ScrollController();
  String? _scrolledForVideoId;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _ensureScrollToCurrent() {
    final targetId = widget.playingVideoId;
    if (targetId == null || _scrolledForVideoId == targetId) return;
    _scrolledForVideoId = targetId;
    final index = widget.episodes.indexWhere((ep) => ep.id == targetId);
    if (index <= 1) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final maxExtent = _controller.position.maxScrollExtent;
      if (maxExtent <= 0) return;
      const estimatedItemExtent = 74.0;
      final target = math.max(0.0, (index - 1) * estimatedItemExtent);
      _controller.jumpTo(target.clamp(0.0, maxExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    _ensureScrollToCurrent();
    final textScaler = MediaQuery.textScalerOf(context);
    final chipHeight = (textScaler.scale(13.5) * 1.35 + 24).clamp(44.0, 66.0);
    final minChipWidth = (textScaler.scale(13.5) * 2.5 + 28).clamp(62.0, 92.0);
    return SizedBox(
      key: const ValueKey('player-episode-strip'),
      height: chipHeight,
      child: ListView.separated(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        primary: false,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        itemCount: widget.episodes.length,
        separatorBuilder: (_, _) => const SizedBox(width: 9),
        itemBuilder: (context, index) {
          final episode = widget.episodes[index];
          final selected = episode.id == widget.playingVideoId;
          return ConstrainedBox(
            constraints: BoxConstraints(minWidth: minChipWidth),
            child: IntrinsicWidth(
              child: EpisodeChipButton(
                label: episode.label,
                selected: selected,
                horizontalPadding: 12,
                onTap: selected
                    ? null
                    : () => widget.store.play(widget.anime, episode: episode),
              ),
            ),
          );
        },
      ),
    );
  }
}
