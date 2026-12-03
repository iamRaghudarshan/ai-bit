import 'dart:convert';

import 'package:http/http.dart' as http;

/// One chat line.
class LiveChatMessage {
  const LiveChatMessage({
    required this.id,
    required this.author,
    required this.text,
    this.avatarUrl,
    this.isOwner = false,
    this.isModerator = false,
    this.isMember = false,
    this.amount,
  });

  final String id;
  final String author;
  final String text;
  final String? avatarUrl;
  final bool isOwner;
  final bool isModerator;
  final bool isMember;

  /// A Super Chat's amount ("₹100.00"), or null for an ordinary message.
  final String? amount;
}

class LiveChatPage {
  const LiveChatPage({
    required this.messages,
    this.continuation,
    this.waitMs = 5000,
  });

  final List<LiveChatMessage> messages;
  final String? continuation;

  /// How long YouTube asks the client to wait before the next fetch.
  final int waitMs;
}

/// Reads a live stream's chat anonymously, the way YouTube's web client
/// does: the `next` response names the chat, `get_live_chat` pages through
/// it. Read only - sending needs an account. `tool/check_live_chat.dart`.
class LiveChatClient {
  LiveChatClient({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;

  static const _context = {
    'client': {
      'clientName': 'WEB',
      'clientVersion': '2.20251120.01.00',
      'hl': 'en',
      'gl': 'US',
    },
  };

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final r = await _http
        .post(
          Uri.parse('https://www.youtube.com/youtubei/v1/$path?prettyPrint=false'),
          headers: const {
            'Content-Type': 'application/json',
            'Origin': 'https://www.youtube.com',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
          },
          body: jsonEncode({'context': _context, ...body}),
        )
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) {
      throw http.ClientException('live chat: HTTP ${r.statusCode}');
    }
    return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  /// The continuation that opens [videoId]'s chat ("Top chat" - YouTube's
  /// default view), or null when the video has none.
  Future<String?> open(String videoId) async {
    final json = await _post('next', {'videoId': videoId});
    return chatContinuation(json);
  }

  static String? chatContinuation(Map<String, dynamic> next) {
    final renderers = <Map<String, dynamic>>[];
    _collect(next, 'liveChatRenderer', renderers);
    if (renderers.isEmpty) return null;
    final continuations = renderers.first['continuations'];
    if (continuations is List) {
      for (final c in continuations) {
        if (c is! Map) continue;
        for (final v in c.values) {
          if (v is Map && v['continuation'] is String) {
            return v['continuation'] as String;
          }
        }
      }
    }
    return null;
  }

  Future<LiveChatPage> fetch(String continuation) async =>
      parsePage(await _post('live_chat/get_live_chat', {
        'continuation': continuation,
      }));

  static LiveChatPage parsePage(Map<String, dynamic> json) {
    final messages = <LiveChatMessage>[];
    final items = <Map<String, dynamic>>[];
    _collect(json, 'addChatItemAction', items);
    for (final action in items) {
      final item = action['item'];
      if (item is! Map) continue;
      final text = item['liveChatTextMessageRenderer'];
      final paid = item['liveChatPaidMessageRenderer'];
      final r = text is Map ? text : (paid is Map ? paid : null);
      if (r == null) continue;
      final badges = <String>[];
      final rawBadges = r['authorBadges'];
      if (rawBadges is List) {
        for (final b in rawBadges) {
          final badge = b is Map ? b['liveChatAuthorBadgeRenderer'] : null;
          if (badge is! Map) continue;
          final icon = badge['icon'];
          final type = icon is Map ? icon['iconType'] : null;
          badges.add(type is String ? type : 'MEMBER');
        }
      }
      messages.add(LiveChatMessage(
        id: r['id'] is String ? r['id'] as String : '${messages.length}',
        author: _text(r['authorName']),
        text: _text(r['message']),
        avatarUrl: _lastThumb(r['authorPhoto']),
        isOwner: badges.contains('OWNER'),
        isModerator: badges.contains('MODERATOR'),
        isMember: badges.contains('MEMBER'),
        amount: paid is Map ? _text(paid['purchaseAmountText']) : null,
      ));
    }
    String? next;
    var wait = 5000;
    final conts = <Map<String, dynamic>>[];
    _collect(json, 'liveChatContinuation', conts);
    final list = conts.isEmpty ? null : conts.first['continuations'];
    if (list is List) {
      for (final c in list) {
        if (c is! Map) continue;
        for (final v in c.values) {
          if (v is Map && v['continuation'] is String) {
            next = v['continuation'] as String;
            final t = v['timeoutMs'];
            if (t is int) wait = t;
            break;
          }
        }
        if (next != null) break;
      }
    }
    return LiveChatPage(messages: messages, continuation: next, waitMs: wait);
  }

  void close() => _http.close();

  static void _collect(dynamic node, String key, List<Map<String, dynamic>> out) {
    if (node is Map) {
      final hit = node[key];
      if (hit is Map<String, dynamic>) out.add(hit);
      for (final v in node.values) {
        _collect(v, key, out);
      }
    } else if (node is List) {
      for (final v in node) {
        _collect(v, key, out);
      }
    }
  }

  /// `simpleText`, or `runs` with emoji runs written as their shortcut text.
  static String _text(dynamic node) {
    if (node is! Map) return '';
    final simple = node['simpleText'];
    if (simple is String) return simple;
    final runs = node['runs'];
    if (runs is! List) return '';
    final b = StringBuffer();
    for (final r in runs) {
      if (r is! Map) continue;
      if (r['text'] is String) {
        b.write(r['text']);
      } else if (r['emoji'] is Map) {
        final e = r['emoji'] as Map;
        final id = e['emojiId'];
        // A standard emoji's id is the character itself; a channel emoji
        // has a shortcut like :yt:.
        if (id is String && id.runes.length <= 2) {
          b.write(id);
        } else if (e['shortcuts'] is List && (e['shortcuts'] as List).isNotEmpty) {
          b.write((e['shortcuts'] as List).first);
        }
      }
    }
    return b.toString();
  }

  static String? _lastThumb(dynamic node) {
    if (node is! Map) return null;
    final t = node['thumbnails'];
    if (t is! List || t.isEmpty) return null;
    final url = (t.last as Map?)?['url'];
    if (url is! String) return null;
    return url.startsWith('//') ? 'https:$url' : url;
  }
}
