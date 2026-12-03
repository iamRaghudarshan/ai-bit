import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../data/live_chat_client.dart';

/// Polls one stream's chat for as long as something listens, at the pace
/// YouTube asks for, keeping the latest few hundred lines.
class LiveChatFeed extends ChangeNotifier {
  LiveChatFeed(this.videoId);

  final String videoId;
  final _client = LiveChatClient();
  final List<LiveChatMessage> messages = [];
  final _seen = <String>{};
  String? _token;
  Timer? _timer;
  bool _disposed = false;

  /// True once the stream turns out to have no chat (off, or not live).
  bool unavailable = false;
  bool started = false;

  static const _keep = 300;

  void start() {
    if (started) return;
    started = true;
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      _token = await _client.open(videoId);
    } catch (e) {
      debugPrint('AI BIT live chat: open failed — $e');
    }
    if (_disposed) return;
    if (_token == null) {
      unavailable = true;
      notifyListeners();
      return;
    }
    await _poll();
  }

  Future<void> _poll() async {
    final token = _token;
    if (_disposed || token == null) return;
    var wait = 5000;
    try {
      final page = await _client.fetch(token);
      if (_disposed) return;
      final fresh = [
        for (final m in page.messages)
          if (_seen.add(m.id)) m,
      ];
      if (fresh.isNotEmpty) {
        messages.addAll(fresh);
        if (messages.length > _keep) {
          messages.removeRange(0, messages.length - _keep);
        }
        notifyListeners();
      }
      _token = page.continuation ?? token;
      wait = page.waitMs;
    } catch (e) {
      debugPrint('AI BIT live chat: fetch failed — $e');
      wait = 10000;
    }
    if (_disposed) return;
    _timer = Timer(
      Duration(milliseconds: wait.clamp(1500, 10000)),
      () => unawaited(_poll()),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _client.close();
    super.dispose();
  }
}

/// The watch page's chat box for a live stream, in place of the comments
/// teaser: "Live chat" and the newest line, tapped open into the full chat.
class LiveChatPreview extends StatefulWidget {
  const LiveChatPreview({super.key, required this.videoId});

  final String videoId;

  @override
  State<LiveChatPreview> createState() => _LiveChatPreviewState();
}

class _LiveChatPreviewState extends State<LiveChatPreview> {
  late final LiveChatFeed _feed = LiveChatFeed(widget.videoId)..start();

  @override
  void dispose() {
    _feed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    return ListenableBuilder(
      listenable: _feed,
      builder: (context, _) {
        if (_feed.unavailable) return const SizedBox.shrink();
        final last = _feed.messages.lastOrNull;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Material(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => showLiveChatSheet(context, _feed),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Live chat',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        Icon(Icons.unfold_more, size: 20, color: muted),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (last == null)
                      Text(
                        'Loading chat…',
                        style: theme.textTheme.bodySmall?.copyWith(color: muted),
                      )
                    else
                      _ChatLine(message: last, maxLines: 2),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

Future<void> showLiveChatSheet(BuildContext context, LiveChatFeed feed) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.65,
      minChildSize: 0.35,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scroll) => _ChatPanel(feed: feed, scroll: scroll),
    ),
  );
}

class _ChatPanel extends StatelessWidget {
  const _ChatPanel({required this.feed, required this.scroll});

  final LiveChatFeed feed;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
          child: Row(
            children: [
              Text(
                'Top chat',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListenableBuilder(
            listenable: feed,
            builder: (context, _) {
              final list = feed.messages;
              if (list.isEmpty) {
                return Center(
                  child: Text(
                    feed.unavailable ? 'Chat is off for this stream.' : 'Loading chat…',
                    style: TextStyle(color: muted),
                  ),
                );
              }
              // Newest at the bottom, the list anchored there, as YouTube's.
              return ListView.builder(
                controller: scroll,
                reverse: true,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                itemCount: list.length,
                itemBuilder: (_, i) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: _ChatLine(message: list[list.length - 1 - i]),
                ),
              );
            },
          ),
        ),
        const Divider(height: 1),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Text(
              'Chatting needs a YouTube account, which this app does not use.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ),
        ),
      ],
    );
  }
}

class _ChatLine extends StatelessWidget {
  const _ChatLine({required this.message, this.maxLines});

  final LiveChatMessage message;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    final nameColor = message.isOwner
        ? const Color(0xFFFFD600)
        : message.isModerator
        ? const Color(0xFF5E84F1)
        : message.isMember
        ? const Color(0xFF2BA640)
        : muted;
    final line = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 12,
          backgroundColor: theme.colorScheme.surfaceContainerHighest,
          backgroundImage: message.avatarUrl == null
              ? null
              : CachedNetworkImageProvider(message.avatarUrl!),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${message.author}  ',
                  style: TextStyle(
                    color: message.isOwner ? Colors.black : nameColor,
                    backgroundColor: message.isOwner ? nameColor : null,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                TextSpan(text: message.text),
              ],
            ),
            maxLines: maxLines,
            overflow: maxLines == null ? null : TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium,
          ),
        ),
      ],
    );
    if (message.amount == null || message.amount!.isEmpty) return line;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E88E5).withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message.amount!,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          line,
        ],
      ),
    );
  }
}
