import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/browse_client.dart';
import '../../data/yt_repository.dart';
import '../watch_page.dart';
import 'hashtag_text.dart';
import 'video_tile.dart';

/// A channel's Posts tab, drawn as YouTube draws it: the channel and the
/// age, the text (four lines, then "Read more"), the picture or a swipeable
/// set of them, an attached video or a poll, then likes and comments.
class ChannelPostsTab extends StatefulWidget {
  const ChannelPostsTab({super.key, required this.channelId});

  final String channelId;

  @override
  State<ChannelPostsTab> createState() => _ChannelPostsTabState();
}

class _ChannelPostsTabState extends State<ChannelPostsTab>
    with AutomaticKeepAliveClientMixin {
  List<ChannelPost> _posts = const [];
  String? _continuation;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.read<YtRepository>().channelPosts(
        widget.channelId,
      );
      if (!mounted) return;
      setState(() {
        _posts = page.posts;
        _continuation = page.continuation;
        _loading = false;
      });
    } catch (e) {
      debugPrint('AI BIT: channel posts failed — $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load posts.';
      });
    }
  }

  Future<void> _more() async {
    final token = _continuation;
    if (token == null || _loadingMore) return;
    _loadingMore = true;
    try {
      final page = await context.read<YtRepository>().channelPostsMore(token);
      if (!mounted) return;
      final seen = _posts.map((p) => p.id).toSet();
      setState(() {
        _posts = [..._posts, ...page.posts.where((p) => seen.add(p.id))];
        _continuation = page.posts.isEmpty ? null : page.continuation;
      });
    } catch (e) {
      debugPrint('AI BIT: channel posts paging failed — $e');
      if (mounted) setState(() => _continuation = null);
    } finally {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_posts.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 60),
          EmptyState(
            icon: Icons.forum_outlined,
            title: _error ?? 'No posts',
            message: _error == null
                ? 'This channel has not posted anything.'
                : null,
            action: _error == null
                ? null
                : FilledButton(onPressed: _load, child: const Text('Retry')),
          ),
        ],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 32),
      itemCount: _posts.length + 1,
      separatorBuilder: (_, _) => const Divider(height: 1, thickness: 6),
      itemBuilder: (context, i) {
        if (i == _posts.length) {
          if (_continuation == null) return const SizedBox(height: 24);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _more();
          });
          return const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return PostCard(post: _posts[i]);
      },
    );
  }
}

class PostCard extends StatefulWidget {
  const PostCard({super.key, required this.post});

  final ChannelPost post;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  bool _expanded = false;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    final body = theme.textTheme.bodyMedium?.copyWith(height: 1.4);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
                backgroundImage: post.avatarUrl == null
                    ? null
                    : CachedNetworkImageProvider(post.avatarUrl!),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  post.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                post.published,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
          ),
          if (post.text.isNotEmpty) ...[
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, box) {
                final painter = TextPainter(
                  text: TextSpan(text: post.text, style: body),
                  maxLines: 4,
                  textDirection: Directionality.of(context),
                )..layout(maxWidth: box.maxWidth);
                final long = painter.didExceedMaxLines;
                painter.dispose();
                return GestureDetector(
                  onTap: long ? () => setState(() => _expanded = !_expanded) : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      HashtagText(
                        post.text,
                        style: body,
                        maxLines: _expanded ? null : 4,
                        overflow: _expanded ? null : TextOverflow.ellipsis,
                      ),
                      if (long)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            _expanded ? 'Show less' : 'Read more',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
          if (post.images.isNotEmpty) ...[
            const SizedBox(height: 12),
            _images(post.images, theme),
          ],
          if (post.video != null) ...[
            const SizedBox(height: 12),
            VideoRow(
              video: post.video!,
              onTap: () => WatchPage.open(context, post.video!),
            ),
          ],
          if (post.poll.isNotEmpty) ...[
            const SizedBox(height: 12),
            if (post.pollVotes != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  post.pollVotes!,
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              ),
            for (final choice in post.poll)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  border: Border.all(color: theme.dividerColor),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(choice, style: theme.textTheme.bodyMedium),
              ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(Icons.thumb_up_outlined, size: 18, color: muted),
              const SizedBox(width: 6),
              Text(post.likes, style: theme.textTheme.bodySmall),
              const SizedBox(width: 20),
              Icon(Icons.thumb_down_outlined, size: 18, color: muted),
              const SizedBox(width: 20),
              Icon(Icons.comment_outlined, size: 18, color: muted),
              if (post.comments != null) ...[
                const SizedBox(width: 6),
                Text(post.comments!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  Widget _images(List<String> images, ThemeData theme) {
    Widget image(String url) => ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: CachedNetworkImage(
        imageUrl: _large(url),
        fit: BoxFit.cover,
        placeholder: (_, _) =>
            ColoredBox(color: theme.colorScheme.surfaceContainerHighest),
        errorWidget: (_, _, _) =>
            ColoredBox(color: theme.colorScheme.surfaceContainerHighest),
      ),
    );
    if (images.length == 1) {
      return AspectRatio(aspectRatio: 1, child: image(images.first));
    }
    return AspectRatio(
      aspectRatio: 1,
      child: Stack(
        children: [
          PageView.builder(
            itemCount: images.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: image(images[i]),
            ),
          ),
          Positioned(
            right: 10,
            top: 10,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(
                  '${_page + 1}/${images.length}',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The post images come as small crops (s288 … s1080); ask for the
  /// phone-width one.
  static String _large(String url) =>
      url.replaceFirst(RegExp(r'=s\d+-'), '=s1080-');
}
