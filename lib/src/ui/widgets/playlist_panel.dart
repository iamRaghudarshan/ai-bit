import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/settings.dart';
import '../../player/playback_controller.dart';

/// YouTube's playlist box on the watch page while a playlist plays: the
/// next video and "Playlist · 3/20" collapsed; tapped, the whole list with
/// the loop and shuffle buttons.
class PlaylistPanel extends StatelessWidget {
  const PlaylistPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final playback = context.watch<PlaybackController>();
    final list = playback.playlist;
    final current = playback.current;
    if (list == null || current == null) return const SizedBox.shrink();
    final order = playback.playlistOrder;
    final at = order.indexWhere((v) => v.id == current.id);
    final next = playback.queue.firstOrNull;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Material(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showPlaylistSheet(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        next == null ? list.title : 'Next: ${next.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (next != null) list.title,
                          if (list.owner != null && next == null) list.owner!,
                          '${at < 0 ? 1 : at + 1}/${order.length}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: muted),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.keyboard_arrow_down),
                const SizedBox(width: 6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showPlaylistSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.62,
      minChildSize: 0.35,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scroll) => _PlaylistSheet(scroll: scroll),
    ),
  );
}

class _PlaylistSheet extends StatelessWidget {
  const _PlaylistSheet({required this.scroll});

  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final playback = context.watch<PlaybackController>();
    final list = playback.playlist;
    final current = playback.current;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    if (list == null) {
      return const Center(child: Text('Not playing a playlist'));
    }
    final order = playback.playlistOrder;
    final at = order.indexWhere((v) => v.id == current?.id);
    final loop = playback.repeatMode;
    final shuffled = playback.isQueueShuffled;
    final active = theme.colorScheme.onSurface;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 4, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      list.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        ?list.owner,
                        '${at < 0 ? 1 : at + 1}/${order.length}',
                      ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              IconButton(
                tooltip: switch (loop) {
                  PlaybackRepeat.off => 'Loop playlist',
                  PlaybackRepeat.all => 'Loop video',
                  PlaybackRepeat.one => 'Turn off loop',
                },
                icon: Icon(
                  loop == PlaybackRepeat.one ? Icons.repeat_one : Icons.repeat,
                  color: loop == PlaybackRepeat.off ? muted : active,
                ),
                onPressed: playback.cyclePlaylistLoop,
              ),
              IconButton(
                tooltip: shuffled ? 'Turn off shuffle' : 'Shuffle',
                icon: Icon(Icons.shuffle, color: shuffled ? active : muted),
                onPressed: playback.shuffleQueue,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            controller: scroll,
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: order.length,
            itemBuilder: (context, i) => _Row(
              video: order[i],
              index: i,
              playing: i == at,
              onTap: () {
                if (i == at) return;
                final upNext = order.skip(i + 1).toList();
                playback.play(
                  order[i],
                  upNext: upNext,
                  shuffled: shuffled,
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.video,
    required this.index,
    required this.playing,
    required this.onTap,
  });

  final VideoBrief video;
  final int index;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    return Material(
      color: playing
          ? theme.colorScheme.onSurface.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 12, 6),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: playing
                    ? const Icon(Icons.play_arrow, size: 16)
                    : Text(
                        '${index + 1}',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(color: muted),
                      ),
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 112,
                  height: 63,
                  child: CachedNetworkImage(
                    imageUrl: video.thumbUrl,
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) => const ColoredBox(color: Colors.black12),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      video.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
