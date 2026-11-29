import 'package:flutter/cupertino.dart';
import '../core/models.dart';
import '../data/app_store.dart';
import 'chrome.dart';
import 'comments_preview.dart';
import 'synopsis_section.dart';

class PlayerCompanionSection extends StatelessWidget {
  const PlayerCompanionSection({
    required this.store,
    required this.anime,
    required this.detail,
    required this.playingVideoId,
    required this.episodeLabel,
    required this.maxEpisodeColumns,
    super.key,
  });

  final AppStore store;
  final Anime anime;
  final AnimeDetail? detail;
  final String? playingVideoId;
  final String episodeLabel;
  final int maxEpisodeColumns;

  @override
  Widget build(BuildContext context) {
    final detail = this.detail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeading(store.t('episodes')),
        const SizedBox(height: 16),
        if (detail == null)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CupertinoActivityIndicator()),
          )
        else if (detail.episodes.isEmpty)
          Text(
            store.t('detailUnavailable'),
            style: TextStyle(color: secondary(context)),
          )
        else
          _VirtualizedEpisodeGrid(
            store: store,
            anime: anime,
            episodes: detail.episodes,
            playingVideoId: playingVideoId,
            maxEpisodeColumns: maxEpisodeColumns,
          ),
        if (detail != null && detail.description.isNotEmpty) ...[
          const SizedBox(height: 30),
          SynopsisSection(
            store: store,
            title: anime.title,
            description: detail.description,
          ),
        ],
        if (playingVideoId != null) ...[
          const SizedBox(height: 28),
          CompactCommentsPreview(
            key: ValueKey('player-board-$playingVideoId'),
            store: store,
            videoId: playingVideoId!,
            title: anime.title,
            rating: detail?.rating,
            episodes: detail?.episodes ?? const [],
            episodeLabel: episodeLabel,
          ),
        ],
        if (detail != null && detail.metadata.isNotEmpty) ...[
          const SizedBox(height: 22),
          AnimeMetadataSection(
            title: store.t('metadata'),
            items: detail.metadata,
          ),
        ],
      ],
    );
  }
}

class _VirtualizedEpisodeGrid extends StatefulWidget {
  const _VirtualizedEpisodeGrid({
    required this.store,
    required this.anime,
    required this.episodes,
    required this.playingVideoId,
    required this.maxEpisodeColumns,
  });

  final AppStore store;
  final Anime anime;
  final List<Episode> episodes;
  final String? playingVideoId;
  final int maxEpisodeColumns;

  @override
  State<_VirtualizedEpisodeGrid> createState() =>
      _VirtualizedEpisodeGridState();
}

class _VirtualizedEpisodeGridState extends State<_VirtualizedEpisodeGrid> {
  static const _scrollableThreshold = 60;
  ScrollController? _controller;
  String? _scrolledForVideoId;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _ensureScrollToCurrent(int columns) {
    if (widget.episodes.length <= _scrollableThreshold) return;
    _controller ??= ScrollController();
    final targetId = widget.playingVideoId;
    if (targetId == null || _scrolledForVideoId == targetId) return;
    _scrolledForVideoId = targetId;
    scheduleScrollToCurrentEpisode(
      controller: () => _controller,
      mounted: () => mounted,
      episodes: widget.episodes,
      currentId: targetId,
      columns: columns,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final count = (bounds.maxWidth / 62)
          .floor()
          .clamp(3, widget.maxEpisodeColumns);
      final scrollable = widget.episodes.length > _scrollableThreshold;
      _ensureScrollToCurrent(count);
      final grid = GridView.builder(
        controller: scrollable ? _controller : null,
        shrinkWrap: !scrollable,
        physics: scrollable
            ? const BouncingScrollPhysics()
            : const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: widget.episodes.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: count,
          mainAxisSpacing: episodeGridSpacing,
          crossAxisSpacing: episodeGridSpacing,
          mainAxisExtent: episodeGridChipHeight,
        ),
        itemBuilder: (context, index) {
          final episode = widget.episodes[index];
          final selected = episode.id == widget.playingVideoId;
          return EpisodeChipButton(
            label: episode.label,
            selected: selected,
            onTap: selected
                ? null
                : () => widget.store.play(widget.anime, episode: episode),
          );
        },
      );
      return scrollable ? SizedBox(height: 264, child: grid) : grid;
    },
  );
}
