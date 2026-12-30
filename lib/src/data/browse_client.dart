import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Channel and playlist browsing via YouTube's `youtubei/v1/browse` endpoint.
///
/// `youtube_explode_dart` can list a channel's uploads but not its playlists,
/// and its search parser is already known-broken, so browsing is done here for
/// the same reason search is: it can be fixed when YouTube changes shape.
///
/// Parsing recurses for the renderer types rather than following fixed paths.
/// YouTube reshuffles wrappers constantly and has been migrating playlist grids
/// from `gridPlaylistRenderer` to `lockupViewModel`; both are handled.
/// A compact view count — "733K views", "1.2M", "57 लाख व्यूज़" — as a number.
///
/// Indian languages count in lakh (100,000) and crore (10,000,000), written
/// in each script, and YouTube uses them for compact counts in those
/// languages; read as a bare number they made a 5.7-million-view video worth
/// 57 views. Thousand words are covered for the same reason. Pure and tested.
int? parseCompactCount(String label) {
  final match = RegExp(r'([\d.,]+)\s*([^\s\d.,]*)').firstMatch(label.trim());
  if (match == null) return null;
  final number = double.tryParse(match.group(1)!.replaceAll(',', ''));
  if (number == null) return null;
  final unit = match.group(2)!.toLowerCase();
  int multiplier = 1;
  if (unit.startsWith('k')) {
    multiplier = 1000;
  } else if (unit.startsWith('m')) {
    multiplier = 1000000;
  } else if (unit.startsWith('b')) {
    multiplier = 1000000000;
  } else if (_billion.any(unit.startsWith)) {
    multiplier = 1000000000;
  } else if (_lakh.any(unit.startsWith)) {
    multiplier = 100000;
  } else if (_crore.any(unit.startsWith)) {
    multiplier = 10000000;
  } else if (_thousand.any(unit.startsWith)) {
    multiplier = 1000;
  }
  return (number * multiplier).round();
}

// Abbreviated forms too: YouTube writes "2.1 क॰" (crore) and "ला॰" (lakh)
// in Hindi compact counts.
// Every form below was seen in a real related list (hl=hi…ur, gl=IN), down
// to the abbreviations: Bengali writes "50 লা" and "141 কো", Telugu
// "138 కోట్లు". Billions ("arab") appear on the biggest videos.
const _lakh = [
  'लाख', 'ला॰', 'লাখ', 'লা', 'లక్ష', 'லட்ச', 'લાખ', 'ಲಕ್ಷ', 'ലക്ഷ', 'ਲੱਖ',
  'لاکھ',
];
const _crore = [
  'करोड़', 'करोड', 'क॰', 'কোটি', 'কো', 'కోట', 'कोटी', 'கோடி', 'કરોડ',
  'ಕೋಟಿ', 'കോടി', 'ਕਰੋੜ', 'کروڑ',
];
const _thousand = [
  'हज़ार', 'हजार', 'হাজার', 'হা', 'వేల', 'ஆயிர', 'હજાર', 'ಸಾವಿರ', 'ആയിര',
  'ਹਜ਼ਾਰ', 'ہزار',
];
const _billion = ['अ॰', 'अरब', 'अब्ज', 'અબજ', 'ਅਰਬ', 'ارب'];

class YoutubeBrowseClient {
  YoutubeBrowseClient({http.Client? client}) : _http = client ?? http.Client();

  http.Client _http;

  /// Swaps in a fresh connection pool and force-closes the old one. After the
  /// network drops or changes route, iOS can leave a pooled connection open
  /// on an interface that no longer exists, and a request on it waits far
  /// longer than any user will - which is what "keeps loading until I force
  /// close the app" was. Closing aborts anything stuck on the old pool.
  void resetConnection() {
    final old = _http;
    _http = http.Client();
    old.close();
  }

  static final _browse = Uri.parse(
    'https://www.youtube.com/youtubei/v1/browse?prettyPrint=false',
  );

  static final _nextUri = Uri.parse(
    'https://www.youtube.com/youtubei/v1/next?prettyPrint=false',
  );

  /// Language and region asked for, as YouTube's `hl` and `gl`.
  ///
  /// These were hardcoded to en/US, which quietly decided a great deal: `gl`
  /// governs what is popular and what is even available, and `hl` governs what
  /// comes back as text. An app used in India was asking America what was
  /// worth watching and then asking for it in English.
  ///
  /// Mutable rather than constructor-injected because one client instance
  /// lives for the life of the app and the setting can change under it, and a
  /// locale change must not mean rebuilding the HTTP client and losing its
  /// connection pool.
  String _hl = 'en';
  String _gl = 'US';

  void setLocale({required String language, required String region}) {
    if (language.isNotEmpty) _hl = language;
    if (region.isNotEmpty) _gl = region;
  }

  Map<String, dynamic> get _context => {
    'client': {
      'clientName': 'WEB',
      'clientVersion': '2.20250312.04.00',
      'hl': _hl,
      'gl': _gl,
      'timeZone': 'UTC',
      'utcOffsetMinutes': 0,
    },
  };

  /// `params` selecting a channel's Playlists tab. Base64 of the protobuf
  /// YouTube's own web client sends.
  static const _playlistsTab = 'EglwbGF5bGlzdHPyBgQKAkIA';

  void close() => _http.close();

  Future<Map<String, dynamic>> _post(
    Map<String, dynamic> body, {
    Uri? endpoint,
  }) async {
    final response = await _http
        .post(
          endpoint ?? _browse,
          headers: const {
            'Content-Type': 'application/json',
            'Origin': 'https://www.youtube.com',
            'Accept-Language': 'en-US,en;q=0.9',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
          },
          body: jsonEncode({'context': _context, ...body}),
        )
        .timeout(const Duration(seconds: 20));

    if (response.statusCode != 200) {
      throw BrowseException('YouTube returned HTTP ${response.statusCode}');
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  /// Header details for a channel: name, avatar, subscriber line.
  ///
  /// The modern header is a `pageHeaderViewModel` whose subscriber count sits
  /// among free-text `metadataParts` alongside the handle and video count, in
  /// no guaranteed order — so it is picked out by looking for the word rather
  /// than by position. `c4TabbedHeaderRenderer` is the older shape, still
  /// returned for some channels.
  /// Channel name and avatar out of a browse response.
  ///
  /// Every channel-tab response carries the page header already, so the rows
  /// can be labelled from the same request rather than arriving blank. They
  /// used to inherit whatever title the caller happened to pass — an empty
  /// string when a channel was opened directly — and no avatar at all.
  static ({String? title, String? avatar}) _headerOf(
    Map<String, dynamic> json,
  ) {
    final modern = <Map<String, dynamic>>[];
    _collect(json, 'pageHeaderViewModel', modern);
    for (final h in modern) {
      final title = _deepText(h['title'], 'content').nullIfEmpty;
      final avatar = _firstThumbnail(h['image']);
      if (title != null || avatar != null) {
        return (title: title, avatar: avatar);
      }
    }

    final legacy = <Map<String, dynamic>>[];
    _collect(json, 'c4TabbedHeaderRenderer', legacy);
    for (final h in legacy) {
      return (
        title: _text(h['title']).nullIfEmpty,
        avatar: _firstThumbnail(h['avatar']),
      );
    }
    return (title: null, avatar: null);
  }

  Future<ChannelInfo> channel(String channelId) async {
    final json = await _post({'browseId': channelId});
    return parseChannelHeader(json, channelId);
  }

  /// Everything the channel header needs, out of a channel browse response.
  ///
  /// The modern header is a `pageHeaderViewModel`:
  ///
  ///   title.dynamicTextViewModel.text.content            -> name
  ///   image…avatarViewModel.image.sources               -> avatar
  ///   banner.imageBannerViewModel.image.sources         -> banner
  ///   metadata.contentMetadataViewModel.metadataRows    -> [[@handle],
  ///                                                        [subs, videos]]
  ///   description.descriptionPreviewViewModel           -> preview + the
  ///                                                        About token
  ///   attribution.attributionViewModel                  -> links line
  ///
  /// The subscriber and video counts are told apart by their words first and
  /// by position second, so a channel answered in Hindi still gets both.
  /// `c4TabbedHeaderRenderer` is the older shape, still served to some
  /// channels, and fills whatever the modern one left empty — it used to be
  /// read for the title alone, which is how the handle was being discarded.
  /// Pure and public so each shape has a test.
  static ChannelInfo parseChannelHeader(
    Map<String, dynamic> json,
    String channelId,
  ) {
    final modern = <Map<String, dynamic>>[];
    _collect(json['header'] ?? json, 'pageHeaderViewModel', modern);
    final legacy = <Map<String, dynamic>>[];
    _collect(json['header'] ?? json, 'c4TabbedHeaderRenderer', legacy);

    String? title;
    String? avatar;
    String? banner;
    String? subs;
    String? handle;
    String? videos;
    String? description;
    String? aboutToken;
    String? linkLabel;

    for (final h in modern) {
      title ??= _deepText(h['title'], 'content').nullIfEmpty;
      avatar ??= _firstThumbnail(h['image']);
      banner ??= _bannerUrl(h['banner']);

      final rows = _metadataRowsOf(h['metadata']);
      final loose = <String>[];
      for (final row in rows) {
        for (final p in row) {
          final lower = p.toLowerCase();
          if (handle == null && p.startsWith('@')) {
            handle = p;
          } else if (subs == null && lower.contains('subscriber')) {
            subs = p;
          } else if (videos == null && lower.contains('video')) {
            videos = p;
          } else {
            loose.add(p);
          }
        }
      }
      // Not English: the words above never match, but the counts are the
      // only parts that start with a digit.
      final numeric = loose.where((p) => RegExp(r'^\d').hasMatch(p)).toList();
      if (subs == null && numeric.isNotEmpty) subs = numeric.removeAt(0);
      if (videos == null && numeric.isNotEmpty) videos = numeric.removeAt(0);

      final preview = h['description'];
      description ??= _deepText(preview, 'description').nullIfEmpty;
      aboutToken ??= _firstToken(preview);

      final attribution = h['attribution'];
      if (linkLabel == null && attribution is Map) {
        final model = attribution['attributionViewModel'];
        if (model is Map) {
          final first = _text(model['text']).trim();
          final suffix = _text(model['suffix']).trim();
          final joined = [first, suffix].where((s) => s.isNotEmpty).join(' ');
          if (joined.isNotEmpty) linkLabel = joined;
        }
        aboutToken ??= _firstToken(attribution);
      }
    }

    for (final h in legacy) {
      title ??= _text(h['title']).nullIfEmpty;
      subs ??= _text(h['subscriberCountText']).nullIfEmpty;
      videos ??= _text(h['videosCountText']).nullIfEmpty;
      handle ??= _text(h['channelHandleText']).nullIfEmpty;
      avatar ??= _firstThumbnail(h['avatar']);
      banner ??= _firstThumbnail(h['banner']);
      description ??= _text(h['tagline']).nullIfEmpty;
    }

    return ChannelInfo(
      id: channelId,
      title: title ?? '',
      avatarUrl: avatar,
      subscriberLabel: subs,
      bannerUrl: banner,
      handle: handle,
      videoCountLabel: videos,
      description: description,
      aboutToken: aboutToken,
      linkLabel: linkLabel,
      tabs: channelTabsOf(json),
    );
  }

  /// The tabs a channel response offers, by what each tab's `params` selects
  /// rather than by its title, which is translated. Null when the response
  /// lists no tabs at all.
  static Set<String>? channelTabsOf(Map<String, dynamic> json) {
    final tabs = <Map<String, dynamic>>[];
    _collect(json['contents'], 'tabRenderer', tabs);
    if (tabs.isEmpty) return null;
    final out = <String>{};
    for (final t in tabs) {
      final params = <String>[];
      _collectStrings(t['endpoint'], 'params', params);
      if (params.isEmpty) continue;
      final kind = _tabKind(params.first);
      if (kind != null) out.add(kind);
    }
    return out.isEmpty ? null : out;
  }

  /// `videos`, `shorts`, `streams`, `playlists` … out of a tab's `params`,
  /// which is base64 (sometimes URL-encoded) protobuf whose first field is
  /// the tab's name in ASCII.
  static String? _tabKind(String params) {
    try {
      var b64 = Uri.decodeComponent(params).replaceAll('-', '+').replaceAll('_', '/');
      while (b64.length % 4 != 0) {
        b64 += '=';
      }
      final bytes = base64.decode(b64);
      if (bytes.length < 3 || bytes[0] != 0x12) return null;
      final length = bytes[1];
      if (bytes.length < 2 + length) return null;
      return ascii.decode(bytes.sublist(2, 2 + length), allowInvalid: true);
    } catch (_) {
      // Not base64 we understand: the tab is simply not classified.
      return null;
    }
  }

  /// The banner at a phone-friendly size: the source closest to 1280 wide
  /// rather than the 2560 one at the end of the list.
  static String? _bannerUrl(dynamic banner) {
    final sources = <Map<String, dynamic>>[];
    _collect(banner, 'image', sources);
    for (final image in sources) {
      final list = image['sources'];
      if (list is! List || list.isEmpty) continue;
      Map? best;
      for (final s in list) {
        if (s is! Map || s['url'] is! String) continue;
        final w = (s['width'] as num?) ?? 0;
        final bw = (best?['width'] as num?) ?? 0;
        if (best == null || (w - 1280).abs() < (bw - 1280).abs()) best = s;
      }
      final url = best?['url'] as String?;
      if (url != null) return url.startsWith('//') ? 'https:$url' : url;
    }
    return null;
  }

  /// The first `continuationCommand.token` anywhere under [node].
  static String? _firstToken(dynamic node) {
    final commands = <Map<String, dynamic>>[];
    _collect(node, 'continuationCommand', commands);
    for (final c in commands) {
      final token = c['token'];
      if (token is String && token.isNotEmpty) return token;
    }
    return null;
  }

  /// `params` for a channel's Posts (community) tab, which answers an
  /// anonymous browse (`tool/check_channel_posts.dart`).
  static const _postsTab = 'EgVwb3N0c_IGBAoCSgA=';

  /// The first page of a channel's posts.
  Future<ChannelPostsPage> channelPosts(String channelId) async =>
      parseChannelPosts(
        await _post({'browseId': channelId, 'params': _postsTab}),
      );

  /// The next page, from [ChannelPostsPage.continuation].
  Future<ChannelPostsPage> channelPostsMore(String token) async =>
      parseChannelPosts(await _post({'continuation': token}));

  /// Every `backstagePostRenderer` in a Posts response, in order, with the
  /// token for the next page. A shared post is shown as its original.
  static ChannelPostsPage parseChannelPosts(Map<String, dynamic> json) {
    final renderers = <Map<String, dynamic>>[];
    _collect(json, 'backstagePostRenderer', renderers);
    final posts = <ChannelPost>[];
    final seen = <String>{};
    for (final p in renderers) {
      final id = p['postId'];
      if (id is! String || !seen.add(id)) continue;
      final attachment = p['backstageAttachment'];
      final images = <String>[];
      VideoBrief? video;
      List<String> poll = const [];
      String? pollVotes;
      if (attachment is Map) {
        final single = attachment['backstageImageRenderer'];
        final multi = attachment['postMultiImageRenderer'];
        if (single != null) {
          final url = _firstThumbnail(single);
          if (url != null) images.add(url);
        } else if (multi is Map && multi['images'] is List) {
          for (final i in multi['images'] as List) {
            final url = _firstThumbnail(i);
            if (url != null) images.add(url);
          }
        }
        final v = attachment['videoRenderer'];
        if (v is Map && v['videoId'] is String) {
          final owner = <String>[];
          _collectStrings(v['ownerText'], 'browseId', owner);
          video = VideoBrief(
            id: v['videoId'] as String,
            title: _text(v['title']),
            author: _text(v['ownerText']).isNotEmpty
                ? _text(v['ownerText'])
                : _text(p['authorText']),
            channelId: owner.isNotEmpty ? owner.first : '',
            viewCount: _digits(_text(v['viewCountText'])),
            uploadRaw: _text(v['publishedTimeText']).nullIfEmpty,
          );
        }
        final pollRenderer = attachment['pollRenderer'];
        if (pollRenderer is Map) {
          final choices = pollRenderer['choices'];
          if (choices is List) {
            poll = [
              for (final c in choices)
                if (c is Map) _text(c['text']),
            ];
          }
          pollVotes = _text(pollRenderer['totalVotes']).nullIfEmpty;
        }
      }
      final authorIds = <String>[];
      _collectStrings(p['authorEndpoint'], 'browseId', authorIds);
      final replies = <Map<String, dynamic>>[];
      _collect(p['actionButtons'], 'replyButton', replies);
      final replyRenderer =
          replies.isEmpty ? null : replies.first['buttonRenderer'];
      final replyText = replyRenderer is Map
          ? _text(replyRenderer['text']).trim()
          : '';
      posts.add(ChannelPost(
        id: id,
        author: _text(p['authorText']),
        channelId: authorIds.isEmpty ? '' : authorIds.first,
        avatarUrl: _firstThumbnail(p['authorThumbnail']),
        text: _text(p['contentText']),
        published: _text(p['publishedTimeText']),
        likes: _text(p['voteCount']).trim(),
        comments: replyText.isEmpty ? null : replyText,
        images: images,
        video: video,
        poll: poll,
        pollVotes: pollVotes,
      ));
    }
    // The last continuation is the one at the foot of the list.
    final continuations = <Map<String, dynamic>>[];
    _collect(json, 'continuationItemRenderer', continuations);
    return ChannelPostsPage(
      posts: posts,
      continuation:
          continuations.isEmpty ? null : _firstToken(continuations.last),
    );
  }

  /// A channel's About panel, from [ChannelInfo.aboutToken].
  Future<ChannelAbout?> channelAbout(String token) async =>
      parseChannelAbout(await _post({'continuation': token}));

  /// The `aboutChannelViewModel` out of an About continuation, or null.
  static ChannelAbout? parseChannelAbout(Map<String, dynamic> json) {
    final models = <Map<String, dynamic>>[];
    _collect(json, 'aboutChannelViewModel', models);
    if (models.isEmpty) return null;
    final m = models.first;
    final links = <({String title, String url})>[];
    final raw = m['links'];
    if (raw is List) {
      for (final entry in raw) {
        final link = entry is Map ? entry['channelExternalLinkViewModel'] : null;
        if (link is! Map) continue;
        final title = _text(link['title']);
        final display = _text(link['link']);
        final urls = <String>[];
        _collectStrings(link['link'], 'url', urls);
        final url = urls.isEmpty ? '' : unwrapRedirect(urls.first);
        final target = url.isNotEmpty
            ? url
            : display.isEmpty
            ? ''
            : 'https://$display';
        if (target.isEmpty) continue;
        links.add((title: title.isEmpty ? display : title, url: target));
      }
    }
    return ChannelAbout(
      description: _text(m['description']),
      links: links,
      joinedText: _text(m['joinedDateText']).nullIfEmpty,
      viewCountText: _text(m['viewCountText']).nullIfEmpty,
      country: _text(m['country']).nullIfEmpty,
      subscriberText: _text(m['subscriberCountText']).nullIfEmpty,
      videoCountText: _text(m['videoCountText']).nullIfEmpty,
      canonicalUrl: _text(m['canonicalChannelUrl']).nullIfEmpty,
    );
  }

  /// The real destination of a `youtube.com/redirect?…&q=<url>` link, or
  /// [url] unchanged when it is not one.
  static String unwrapRedirect(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    if (uri.path.endsWith('/redirect')) {
      final q = uri.queryParameters['q'];
      if (q != null && q.isNotEmpty) return q;
    }
    return url;
  }

  /// `metadataRows[].metadataParts[].text.content` as rows of strings.
  static List<List<String>> _metadataRowsOf(dynamic metadata) {
    final models = <Map<String, dynamic>>[];
    _collect(metadata, 'contentMetadataViewModel', models);
    if (models.isEmpty) return const [];
    final rows = models.first['metadataRows'];
    if (rows is! List) return const [];
    return [
      for (final row in rows)
        if (row is Map && row['metadataParts'] is List)
          [
            for (final part in row['metadataParts'] as List)
              if (part is Map) ...[
                if (part['text'] is Map &&
                    (part['text'] as Map)['content'] is String)
                  (part['text'] as Map)['content'] as String,
                // The owner line of a playlist is an avatar stack whose text
                // sits one level deeper.
                if (part['avatarStack'] is Map)
                  _deepText(part['avatarStack'], 'text'),
              ],
          ],
    ];
  }

  /// Collects every string stored under [key] anywhere in [node].
  static void _collectStrings(dynamic node, String key, List<String> out) {
    if (node is Map) {
      final v = node[key];
      if (v is String && v.trim().isNotEmpty) out.add(v);
      for (final child in node.values) {
        _collectStrings(child, key, out);
      }
    } else if (node is List) {
      for (final child in node) {
        _collectStrings(child, key, out);
      }
    }
  }

  /// `params` selecting a channel's Videos tab.
  ///
  /// Only this plain form works. The sort variants documented elsewhere
  /// (`…YAyABMAE=` for Popular and so on) return an empty page, so ordering
  /// other than "latest" is done on the fetched set instead.
  static const _videosTab = 'EgZ2aWRlb3PyBgQKAjoA';

  /// `params` for the Live tab, which returns past and current streams under
  /// the same `lockupViewModel` the Videos tab uses.
  static const _liveTab = 'EgdzdHJlYW1z8gYECgJ6AA==';

  /// `params` for the Shorts tab. These come back as `shortsLockupViewModel`
  /// instead, so they need their own parser.
  static const _shortsTab = 'EgZzaG9ydHPyBgUKA5oBAA==';

  /// A channel's uploads.
  ///
  /// Needed because `youtube_explode_dart`'s `channels.getUploads` returns an
  /// empty stream — measured against two channels, zero videos in both. The
  /// channel page uses `richItemRenderer` wrapping `lockupViewModel`, with no
  /// `videoRenderer` anywhere, which is why the package finds nothing.
  Future<List<VideoBrief>> channelVideos(
    String channelId, {
    String channelTitle = '',
    bool live = false,
  }) async =>
      (await channelTab(
        channelId,
        tab: live ? ChannelTab.live : ChannelTab.videos,
        channelTitle: channelTitle,
      )).videos;

  /// First page of one channel tab, with the token for the next page and —
  /// on Videos, Shorts and Live — the Latest / Popular / Oldest chips.
  ///
  /// The sort chips are continuation commands, not `params`: the `params`
  /// sort variants documented elsewhere return an empty page, but posting a
  /// chip's own token back returns the whole tab in that order. Measured
  /// against a real channel in November 2026: Popular came back led by a
  /// 40M-view video from seven years earlier, which is what YouTube shows.
  Future<ChannelTabPage> channelTab(
    String channelId, {
    ChannelTab tab = ChannelTab.videos,
    String channelTitle = '',
  }) async {
    final json = await _post({'browseId': channelId, 'params': tab.params});
    final header = _headerOf(json);
    final title = channelTitle.isNotEmpty ? channelTitle : (header.title ?? '');
    return _tabPage(
      json,
      tab: tab,
      channelId: channelId,
      channelTitle: title,
      avatar: header.avatar,
    );
  }

  /// The next page of a tab, or the tab re-sorted, from a token out of
  /// [ChannelTabPage]. The continuation carries no header, so the channel's
  /// name and avatar are passed back in.
  Future<ChannelTabPage> channelTabMore(
    String token, {
    required ChannelTab tab,
    required String channelId,
    String channelTitle = '',
    String? avatarUrl,
  }) async {
    final json = await _post({'continuation': token});
    return _tabPage(
      json,
      tab: tab,
      channelId: channelId,
      channelTitle: channelTitle,
      avatar: avatarUrl,
    );
  }

  static ChannelTabPage _tabPage(
    Map<String, dynamic> json, {
    required ChannelTab tab,
    required String channelId,
    required String channelTitle,
    String? avatar,
  }) {
    final videos = tab == ChannelTab.shorts
        ? _shortsRows(json, channelId, channelTitle, avatar)
        : _videoLockupRows(json, channelId, channelTitle, avatar);
    return ChannelTabPage(
      videos: videos,
      continuation: listContinuation(json),
      sorts: sortChipsOf(json),
    );
  }

  /// The sort chips of a channel tab, in YouTube's order.
  static List<({String label, String token, bool selected})> sortChipsOf(
    Map<String, dynamic> json,
  ) {
    final chips = <Map<String, dynamic>>[];
    _collect(json, 'chipViewModel', chips);
    final out = <({String label, String token, bool selected})>[];
    for (final c in chips) {
      final token = _firstToken(c['tapCommand']);
      final label = _text(c['text']);
      if (token == null || label.isEmpty) continue;
      out.add((label: label, token: token, selected: c['selected'] == true));
    }
    return out;
  }

  /// Token for the next page of a list, from its trailing continuation item.
  ///
  /// Read from the page's own contents and from the actions a continuation
  /// answers with, and never from the header: the header carries About-panel
  /// continuations of exactly the same shape, and taking one of those as
  /// "page two" would append nothing and stop paging.
  static String? listContinuation(Map<String, dynamic> json) {
    final roots = [
      json['contents'],
      json['onResponseReceivedActions'],
      json['onResponseReceivedEndpoints'],
    ];
    String? last;
    for (final root in roots) {
      for (final key in const [
        'continuationItemRenderer',
        'continuationItemViewModel',
      ]) {
        final items = <Map<String, dynamic>>[];
        _collect(root, key, items);
        for (final item in items) {
          final token = _firstToken(item);
          if (token != null) last = token;
        }
      }
    }
    return last;
  }

  static List<VideoBrief> _videoLockupRows(
    Map<String, dynamic> json,
    String channelId,
    String title,
    String? avatar,
  ) {
    final lockups = <Map<String, dynamic>>[];
    _collect(json, 'lockupViewModel', lockups);

    final out = <VideoBrief>[];
    final seen = <String>{};
    for (final l in lockups) {
      if (l['contentType'] != 'LOCKUP_CONTENT_TYPE_VIDEO') continue;
      final id = l['contentId'];
      if (id is! String || id.isEmpty || !seen.add(id)) continue;

      // metadata reads as [title, "733K views", "1 day ago", …menu items].
      final parts = <String>[];
      _collectStrings(l['metadata'], 'content', parts);
      if (parts.isEmpty) continue;

      var views = parts.firstWhere(
        (p) => p.toLowerCase().contains('view'),
        orElse: () => '',
      );
      var age = parts.firstWhere(
        (p) => p.toLowerCase().contains('ago') || p.toLowerCase().contains('stream'),
        orElse: () => '',
      );
      // Not English: read the stats row by structure. See related().
      if (views.isEmpty && age.isEmpty) {
        final stats = _statsRow(l);
        if (stats != null) (views, age) = stats;
      }

      out.add(VideoBrief(
        id: id,
        title: parts.first,
        author: title,
        avatarUrl: avatar,
        channelId: channelId,
        duration: _durationFromBadge(l['contentImage']),
        viewCount: _parseCompact(views),
        uploadRaw: age.isEmpty ? null : age,
        isLive: views.toLowerCase().contains('watching'),
      ));
    }
    return out;
  }

  /// Related / up-next videos for a watch page, via the `next` endpoint.
  ///
  /// `youtube_explode_dart`'s `getRelatedVideos` throws on YouTube's current
  /// `lockupViewModel` response (it tries to parse "Streamed …" as a date), so
  /// the app was always falling back to same-channel uploads. Parsing the
  /// response here — with the same lockup and duration-badge reading the channel
  /// tabs use — gives real suggestions that carry their **duration**, which the
  /// package's broken path dropped.
  /// Why the last [related] call came back empty, for the log — or null when
  /// it returned rows. Reported on a phone as "No suggestions available" on
  /// every video while the same request from a desktop returned twenty rows,
  /// so an empty answer has to be able to say what YouTube actually sent.
  String? lastRelatedEmptyReason;

  /// YouTube's own autoplay choice for each video [related] has answered,
  /// newest last and bounded. The ranker is told which row it is, so the
  /// viewer's history can reorder the rest of Up next without overruling the
  /// one video YouTube's app would play next.
  final Map<String, String> _autoplayPicks = {};

  /// The video YouTube itself would autoplay after [videoId], when the last
  /// [related] call for it named one.
  String? autoplayPickFor(String videoId) => _autoplayPicks[videoId];

  Future<List<VideoBrief>> related(String videoId) async {
    final json = await _post({'videoId': videoId}, endpoint: _nextUri);

    final lockups = <Map<String, dynamic>>[];
    _collect(json, 'lockupViewModel', lockups);

    final out = <VideoBrief>[];
    final seen = <String>{};
    // The older row shape. YouTube serves it to some clients and networks in
    // place of lockupViewModel — an A/B choice made on its side, invisible
    // from here — and a parser that read only the newer shape returned
    // nothing at all for them.
    final compact = <Map<String, dynamic>>[];
    _collect(json, 'compactVideoRenderer', compact);
    for (final c in compact) {
      final row = compactRendererRow(c);
      if (row == null || row.id == videoId || !seen.add(row.id)) continue;
      out.add(row);
    }
    for (final l in lockups) {
      if (l['contentType'] != 'LOCKUP_CONTENT_TYPE_VIDEO') continue;
      final id = l['contentId'];
      if (id is! String || id.isEmpty || id == videoId || !seen.add(id)) {
        continue;
      }

      // metadata reads as [title, channel, "733K views", "1 day ago", …].
      final parts = <String>[];
      _collectStrings(l['metadata'], 'content', parts);
      if (parts.isEmpty) continue;

      var views = parts.firstWhere(
        (p) => p.toLowerCase().contains('view'),
        orElse: () => '',
      );
      var age = parts.firstWhere(
        (p) =>
            p.toLowerCase().contains('ago') ||
            p.toLowerCase().contains('stream'),
        orElse: () => '',
      );
      // Not English: the keywords above never match, and with the language
      // set to Hindi or any other every related video lost its age and view
      // count — the ranker's freshness and popularity terms with them. The
      // rows are always [title, channel, views, age], so position is the
      // language-free reading. Found on an emulator, measured by
      // tool/check_age_locales.dart.
      if (views.isEmpty && age.isEmpty) {
        // The metadata rows, not the flat string list: that also holds the
        // menu's labels ("Share", "Save to playlist"), so taking the last
        // two strings read "Share" as the upload age.
        final stats = _statsRow(l);
        if (stats != null) (views, age) = stats;
      }
      // The channel name is the metadata line that is neither the title nor the
      // views/age stats.
      final author = parts.skip(1).firstWhere(
        (p) =>
            p != views &&
            p != age &&
            !p.toLowerCase().contains('view') &&
            !p.toLowerCase().contains('watching'),
        orElse: () => '',
      );
      // A UC… browseId points at the video's channel, for tapping through.
      final browseIds = <String>[];
      _collectStrings(l, 'browseId', browseIds);
      final channelId = browseIds.firstWhere(
        (b) => b.startsWith('UC'),
        orElse: () => '',
      );

      out.add(VideoBrief(
        id: id,
        title: parts.first,
        author: author,
        avatarUrl: lockupAvatar(l),
        channelId: channelId,
        duration: _durationFromBadge(l['contentImage']),
        viewCount: _parseCompact(views),
        uploadRaw: age.isEmpty ? null : age,
        isLive: views.toLowerCase().contains('watching'),
      ));
    }
    // YouTube's own autoplay choice, named in the same response. It is not
    // always the first related row — YouTube picks it separately, and it is
    // the one that stays on the subject of the video (after a TED talk it is
    // another TED talk, where the first related row can be anything popular).
    // Autoplay that takes it plays what YouTube itself would play next.
    final pick = autoplayPick(json);
    if (pick != null && pick.id != videoId) {
      final at = out.indexWhere((v) => v.id == pick.id);
      final row = at >= 0 ? out.removeAt(at) : pick;
      out.insert(0, row);
      _autoplayPicks
        ..remove(videoId)
        ..[videoId] = pick.id;
      if (_autoplayPicks.length > 64) {
        _autoplayPicks.remove(_autoplayPicks.keys.first);
      }
    }
    lastRelatedEmptyReason = out.isNotEmpty
        ? null
        : 'next endpoint answered with ${lockups.length} lockups '
            '(${lockups.where((l) => l['contentType'] == 'LOCKUP_CONTENT_TYPE_VIDEO').length} videos), '
            '${compact.length} compact rows; top-level keys: '
            '${json.keys.take(8).join(', ')}';
    return out;
  }

  /// YouTube's autoplay pick from a `next` response
  /// (`playerOverlayAutoplayRenderer`), or null.
  static VideoBrief? autoplayPick(Map<String, dynamic> json) {
    Map? renderer;
    void find(dynamic node) {
      if (renderer != null) return;
      if (node is Map) {
        final r = node['playerOverlayAutoplayRenderer'];
        if (r is Map) {
          renderer = r;
          return;
        }
        node.values.forEach(find);
      } else if (node is List) {
        node.forEach(find);
      }
    }

    find(json);
    final r = renderer;
    if (r == null) return null;
    final id = r['videoId'];
    if (id is! String || id.isEmpty) return null;
    String text(dynamic node) {
      if (node is! Map) return '';
      final simple = node['simpleText'];
      if (simple is String) return simple;
      final runs = node['runs'];
      if (runs is List) {
        return runs.map((x) => x is Map ? (x['text'] ?? '') : '').join();
      }
      return '';
    }

    return VideoBrief(
      id: id,
      title: text(r['videoTitle']),
      author: text(r['byline']),
      channelId: '',
    );
  }

  /// One related row in the older `compactVideoRenderer` shape, or null.
  static VideoBrief? compactRendererRow(Map<String, dynamic> c) {
    final id = c['videoId'];
    if (id is! String || id.isEmpty) return null;
    String? text(dynamic node) {
      if (node is! Map) return null;
      final simple = node['simpleText'];
      if (simple is String) return simple;
      final runs = node['runs'];
      if (runs is List && runs.isNotEmpty && runs.first is Map) {
        return runs.map((r) => (r as Map)['text'] ?? '').join();
      }
      return null;
    }

    final title = text(c['title']);
    if (title == null || title.isEmpty) return null;
    final byline = c['longBylineText'] ?? c['shortBylineText'];
    var channelId = '';
    if (byline is Map && byline['runs'] is List) {
      for (final run in byline['runs'] as List) {
        if (run is! Map) continue;
        final endpoint = run['navigationEndpoint'];
        final browse = endpoint is Map ? endpoint['browseEndpoint'] : null;
        final id = browse is Map ? browse['browseId'] : null;
        if (id is String && id.startsWith('UC')) {
          channelId = id;
          break;
        }
      }
    }
    final views = text(c['viewCountText']) ?? text(c['shortViewCountText']) ?? '';
    final age = text(c['publishedTimeText']);
    final length = text(c['lengthText']);
    return VideoBrief(
      id: id,
      title: title,
      author: text(byline) ?? '',
      avatarUrl: _firstThumbnail(c['channelThumbnail']),
      channelId: channelId,
      duration: length == null ? null : _parseClock(length),
      viewCount: _parseCompact(views),
      uploadRaw: age,
      isLive: views.toLowerCase().contains('watching'),
    );
  }

  /// `1:02:03` or `4:23` as a Duration, or null.
  static Duration? _parseClock(String label) {
    final parts = label.trim().split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    final numbers = parts.map(int.tryParse).toList();
    if (numbers.any((n) => n == null)) return null;
    var seconds = 0;
    for (final n in numbers) {
      seconds = seconds * 60 + n!;
    }
    return Duration(seconds: seconds);
  }

  /// Reads `12:34` out of the thumbnail's duration badge.
  ///
  /// Both key names are collected: the badge stores its label under `text` in
  /// some responses and `content` in others, and looking for only one of them
  /// left every channel video without a duration.
  static Duration? _durationFromBadge(dynamic contentImage) {
    final texts = <String>[];
    _collectStrings(contentImage, 'content', texts);
    _collectStrings(contentImage, 'text', texts);
    for (final t in texts) {
      if (!RegExp(r'^\d{1,2}(:\d{2}){1,2}$').hasMatch(t.trim())) continue;
      final parts = t.trim().split(':').map(int.parse).toList();
      return switch (parts.length) {
        3 => Duration(hours: parts[0], minutes: parts[1], seconds: parts[2]),
        2 => Duration(minutes: parts[0], seconds: parts[1]),
        _ => null,
      };
    }
    return null;
  }

  /// `733K views` -> 733000. The channel page abbreviates where search does
  /// not, so the raw digits alone would be off by a factor of a thousand.
  static int? _parseCompact(String label) => parseCompactCount(label);

  /// `(views, age)` from the last metadata row with at least two parts — the
  /// stats row in every lockup shape seen: `[[channel], [views, age]]` in a
  /// related list, `[[views, age]]` on a channel's Videos tab.
  static (String, String)? _statsRow(Map<String, dynamic> lockup) {
    final rows = _metadataRows(lockup);
    for (final row in rows.reversed) {
      if (row.length >= 2) return (row[0], row[1]);
    }
    return null;
  }

  /// A lockup's metadata rows as text — `[[channel], [views, age]]` — read
  /// from `contentMetadataViewModel.metadataRows[].metadataParts[].text`.
  static List<List<String>> _metadataRows(Map<String, dynamic> lockup) {
    Map? model;
    void find(dynamic node) {
      if (model != null) return;
      if (node is Map) {
        final m = node['contentMetadataViewModel'];
        if (m is Map) {
          model = m;
          return;
        }
        node.values.forEach(find);
      } else if (node is List) {
        node.forEach(find);
      }
    }

    find(lockup['metadata']);
    final rows = model?['metadataRows'];
    if (rows is! List) return const [];
    return [
      for (final row in rows)
        if (row is Map && row['metadataParts'] is List)
          [
            for (final part in row['metadataParts'] as List)
              if (part is Map &&
                  part['text'] is Map &&
                  (part['text'] as Map)['content'] is String)
                (part['text'] as Map)['content'] as String,
          ],
    ];
  }

  /// Videos inside a playlist.
  ///
  /// Needed because `playlists.getVideos` returns an empty stream — zero for
  /// every playlist measured, the same failure as `channels.getUploads`. The
  /// playlist page is browsed as `VL` + the playlist id, and its videos come
  /// back as `lockupViewModel`, not `playlistVideoRenderer`.
  Future<List<VideoBrief>> playlistVideos(String playlistId) async =>
      (await playlistPage(playlistId)).videos;

  /// A playlist's header, its first page of videos (100 at most) and the
  /// token for the next page. The page token sits in a
  /// `continuationItemViewModel` here rather than the renderer the channel
  /// tabs use, which is why [listContinuation] reads both.
  Future<PlaylistPageData> playlistPage(String playlistId) async {
    final json = await _post({'browseId': 'VL$playlistId'});
    return PlaylistPageData(
      header: parsePlaylistHeader(json, playlistId),
      videos: _playlistRows(json),
      continuation: listContinuation(json),
    );
  }

  /// A further page of a playlist, from [PlaylistPageData.continuation].
  Future<({List<VideoBrief> videos, String? continuation})> playlistMore(
    String token,
  ) async {
    final json = await _post({'continuation': token});
    return (videos: _playlistRows(json), continuation: listContinuation(json));
  }

  /// Title, owner, counts, description and cover of a playlist page.
  ///
  /// `pageHeaderViewModel` again: the owner is an avatar stack reading
  /// "by Marques Brownlee" whose tap goes to the channel, and the second
  /// metadata row is `["Playlist", "11 videos", "737,170 views"]`. The cover
  /// is `heroImage`, falling back to the microformat thumbnail. Pure and
  /// public so it has a test.
  static PlaylistBrief parsePlaylistHeader(
    Map<String, dynamic> json,
    String playlistId,
  ) {
    final headers = <Map<String, dynamic>>[];
    _collect(json['header'] ?? json, 'pageHeaderViewModel', headers);
    String? title;
    String? author;
    String? authorId;
    String? views;
    int? count;
    String? description;
    String? cover;
    for (final h in headers) {
      title ??= _deepText(h['title'], 'content').nullIfEmpty;
      cover ??= _firstThumbnail(h['heroImage']);
      description ??= _deepText(h['description'], 'description').nullIfEmpty;
      final stacks = <Map<String, dynamic>>[];
      _collect(h['metadata'], 'avatarStackViewModel', stacks);
      for (final s in stacks) {
        final text = _text(s['text']).trim();
        if (text.isEmpty) continue;
        author ??= text.startsWith('by ') ? text.substring(3) : text;
        final ids = <String>[];
        _collectStrings(s, 'browseId', ids);
        authorId ??= ids.firstWhere((i) => i.startsWith('UC'), orElse: () => '')
            .nullIfEmpty;
      }
      for (final row in _metadataRowsOf(h['metadata'])) {
        for (final part in row) {
          final lower = part.toLowerCase();
          count ??= videoCountFromBadge(part);
          if (views == null && lower.contains('view')) views = part;
        }
      }
    }

    // The older header shape.
    final legacy = <Map<String, dynamic>>[];
    _collect(json['header'] ?? json, 'playlistHeaderRenderer', legacy);
    for (final h in legacy) {
      title ??= _text(h['title']).nullIfEmpty;
      author ??= _text(h['ownerText']).nullIfEmpty;
      count ??= videoCountFromBadge(_text(h['numVideosText']));
      views ??= _text(h['viewCountText']).nullIfEmpty;
      description ??= _text(h['descriptionText']).nullIfEmpty;
    }

    final micro = <Map<String, dynamic>>[];
    _collect(json['microformat'], 'microformatDataRenderer', micro);
    for (final m in micro) {
      title ??= _text(m['title']).nullIfEmpty;
      description ??= _text(m['description']).nullIfEmpty;
      cover ??= _firstThumbnail(m['thumbnail']);
    }

    return PlaylistBrief(
      id: playlistId,
      title: title ?? 'Playlist',
      videoCount: count,
      thumbnailUrl: cover,
      channelId: authorId,
      author: author,
      description: description,
      viewCountLabel: views,
    );
  }

  static List<VideoBrief> _playlistRows(Map<String, dynamic> json) {
    final lockups = <Map<String, dynamic>>[];
    _collect(json, 'lockupViewModel', lockups);

    final out = <VideoBrief>[];
    final seen = <String>{};
    for (final l in lockups) {
      if (l['contentType'] != 'LOCKUP_CONTENT_TYPE_VIDEO') continue;
      final id = l['contentId'];
      if (id is! String || id.isEmpty || !seen.add(id)) continue;

      // metadata reads as [title, channel, "715K views"].
      final parts = <String>[];
      _collectStrings(l['metadata'], 'content', parts);
      if (parts.isEmpty) continue;

      final views = parts.firstWhere(
        (p) => p.toLowerCase().contains('view'),
        orElse: () => '',
      );

      // The channel link, so a row's menu can go to its channel; a
      // playlist mixes uploaders, so the page's owner is not the answer.
      final browseIds = <String>[];
      _collectStrings(l['metadata'], 'browseId', browseIds);
      final age = parts.firstWhere(
        (p) => p.toLowerCase().contains('ago'),
        orElse: () => '',
      );

      out.add(VideoBrief(
        id: id,
        title: parts.first,
        author: parts.length > 1 && !parts[1].toLowerCase().contains('view')
            ? parts[1]
            : '',
        avatarUrl: lockupAvatar(l),
        channelId: browseIds.firstWhere(
          (b) => b.startsWith('UC'),
          orElse: () => '',
        ),
        duration: _durationFromBadge(l['contentImage']),
        viewCount: _parseCompact(views),
        uploadRaw: age.isEmpty ? null : age,
      ));
    }
    return out;
  }

  /// Playlists published by a channel.
  /// A channel's Shorts.
  ///
  /// The tab returns `shortsLockupViewModel`, which carries neither a duration
  /// nor an upload date — only a title and a view count — so the rows are
  /// thinner than the Videos tab's on purpose.
  Future<List<VideoBrief>> channelShorts(
    String channelId, {
    String channelTitle = '',
  }) async =>
      (await channelTab(
        channelId,
        tab: ChannelTab.shorts,
        channelTitle: channelTitle,
      )).videos;

  static List<VideoBrief> _shortsRows(
    Map<String, dynamic> json,
    String channelId,
    String title,
    String? avatar,
  ) {
    final lockups = <Map<String, dynamic>>[];
    _collect(json, 'shortsLockupViewModel', lockups);

    final out = <VideoBrief>[];
    final seen = <String>{};
    for (final l in lockups) {
      final id = _shortsId(l);
      if (id == null || !seen.add(id)) continue;

      final titles = <String>[];
      _collectStrings(l['overlayMetadata'], 'content', titles);
      if (titles.isEmpty) continue;

      final views = titles.length > 1 ? titles[1] : '';
      out.add(VideoBrief(
        id: id,
        title: titles.first,
        author: title,
        avatarUrl: avatar,
        channelId: channelId,
        viewCount: _parseCompact(views),
        isShort: true,
      ));
    }
    return out;
  }

  /// The video id sits on the tap command rather than a plain field.
  static String? _shortsId(Map<String, dynamic> lockup) {
    final ids = <String>[];
    _collectStrings(lockup['onTap'], 'videoId', ids);
    if (ids.isNotEmpty) return ids.first;
    final entity = lockup['entityId'];
    if (entity is String && entity.startsWith('shorts-shelf-item-')) {
      return entity.substring('shorts-shelf-item-'.length);
    }
    return null;
  }

  Future<List<PlaylistBrief>> channelPlaylists(String channelId) async {
    final json = await _post({
      'browseId': channelId,
      'params': _playlistsTab,
    });

    final out = <PlaylistBrief>[];
    final seen = <String>{};

    // The classic grid renderer.
    final grids = <Map<String, dynamic>>[];
    _collect(json, 'gridPlaylistRenderer', grids);
    for (final g in grids) {
      final id = g['playlistId'];
      if (id is! String) continue;
      if (!seen.add(id)) continue;
      out.add(PlaylistBrief(
        id: id,
        title: _text(g['title']),
        videoCount: _digits(_text(g['videoCountShortText'])) ??
            _digits(_text(g['videoCountText'])),
        thumbnailUrl: _firstThumbnail(g),
        channelId: channelId,
      ));
    }

    // The newer lockup shape, which is the only one a real channel returns
    // now: a channel measured in November 2026 gave 27 `lockupViewModel`s and
    // zero `gridPlaylistRenderer`s, so everything below is the live path and
    // the grid branch above is the fallback.
    final lockups = <Map<String, dynamic>>[];
    _collect(json, 'lockupViewModel', lockups);
    for (final l in lockups) {
      final id = l['contentId'];
      if (id is! String) continue;
      // Prefer what the lockup says it is. The id-prefix test is kept as a
      // fallback for a lockup with no contentType, but on its own it was both
      // too narrow and too broad — it missed album playlists (`OLAK5uy_…`) and
      // would have accepted anything else beginning "PL".
      final type = l['contentType'];
      final looksRight = type is String
          ? type == 'LOCKUP_CONTENT_TYPE_PLAYLIST' ||
              type == 'LOCKUP_CONTENT_TYPE_ALBUM'
          : id.startsWith('PL') || id.startsWith('UU') || id.startsWith('OLAK');
      if (!looksRight) continue;
      if (!seen.add(id)) continue;
      out.add(PlaylistBrief(
        id: id,
        title: _deepText(l, 'title'),
        videoCount: _lockupVideoCount(l),
        thumbnailUrl: _firstThumbnail(l),
        channelId: channelId,
      ));
    }

    return out;
  }

  /// Number of videos in a playlist lockup.
  ///
  /// This was returning null for every playlist, which is why the channel
  /// Playlists tab showed "Playlist" under each row where YouTube shows
  /// "9 videos" — the information was in the response the whole time.
  ///
  /// It lives in the thumbnail's overlay badge, not in the metadata rows:
  ///
  ///   contentImage.collectionThumbnailViewModel.primaryThumbnail
  ///     .thumbnailViewModel.overlays[].thumbnailOverlayBadgeViewModel
  ///     .thumbnailBadges[].thumbnailBadgeViewModel.text   -> "9 videos"
  ///
  /// The metadata rows beside it read "Playlist" and "View full playlist", so
  /// a general search for the first number anywhere in the lockup is not safe
  /// either — the badge is the only place the count appears. Addressed by
  /// collecting badge view models rather than by walking that whole path,
  /// because the path has changed shape before and the badge has not.
  static int? _lockupVideoCount(Map<String, dynamic> lockup) {
    final badges = <Map<String, dynamic>>[];
    _collect(lockup, 'thumbnailBadgeViewModel', badges);
    for (final badge in badges) {
      final count = videoCountFromBadge(_text(badge['text']));
      if (count != null) return count;
    }
    return null;
  }

  // ------------------------------------------------------------- helpers

  static void _collect(
    dynamic node,
    String key,
    List<Map<String, dynamic>> out,
  ) {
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

  /// Handles `simpleText`, `runs`, and the newer `content`/`text` view models.
  static String _text(dynamic node) {
    if (node == null) return '';
    if (node is String) return node;
    if (node is List) return node.map(_text).join();
    if (node is! Map) return '';

    final simple = node['simpleText'];
    if (simple is String) return simple;
    final content = node['content'];
    if (content is String) return content;

    final runs = node['runs'];
    if (runs is List) {
      final b = StringBuffer();
      for (final r in runs) {
        if (r is Map && r['text'] is String) b.write(r['text']);
      }
      return b.toString();
    }
    return '';
  }

  /// Finds the first non-empty string under [key] anywhere in [node].
  static String _deepText(dynamic node, String key) {
    if (node is Map) {
      final direct = _text(node[key]);
      if (direct.isNotEmpty) return direct;
      for (final v in node.values) {
        final found = _deepText(v, key);
        if (found.isNotEmpty) return found;
      }
    } else if (node is List) {
      for (final v in node) {
        final found = _deepText(v, key);
        if (found.isNotEmpty) return found;
      }
    }
    return '';
  }

  /// The channel avatar a lockup carries
  /// (`metadata.lockupMetadataViewModel.image` → decorated avatar), or null.
  ///
  /// Related rows were parsed without it, so every Up next row — and every
  /// co-watch pick on Home, half the feed — showed a letter where search
  /// results showed the channel's picture: reported as "channel images
  /// sometimes do not display".
  static String? lockupAvatar(Map<String, dynamic> lockup) {
    final meta = lockup['metadata'];
    final model = meta is Map ? meta['lockupMetadataViewModel'] : null;
    final image = model is Map ? model['image'] : null;
    return image == null ? null : _firstThumbnail(image);
  }

  static String? _firstThumbnail(dynamic node) {
    if (node is Map) {
      // `thumbnails` is the classic renderer shape; the newer view models call
      // the same thing `sources`. Both are lists ordered smallest to largest.
      final thumbs = node['thumbnails'] ?? node['sources'];
      if (thumbs is List && thumbs.isNotEmpty) {
        final url = (thumbs.last as Map?)?['url'];
        if (url is String && url.isNotEmpty) {
          return url.startsWith('//') ? 'https:$url' : url;
        }
      }
      for (final v in node.values) {
        final found = _firstThumbnail(v);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final v in node) {
        final found = _firstThumbnail(v);
        if (found != null) return found;
      }
    }
    return null;
  }

  static int? _digits(String label) {
    final d = label.replaceAll(RegExp(r'[^0-9]'), '');
    return d.isEmpty ? null : int.tryParse(d);
  }
}

extension on String {
  String? get nullIfEmpty => trim().isEmpty ? null : this;
}

/// Reads a playlist's video count out of a thumbnail badge's text.
///
/// Pure and public so each shape it has to survive gets a test, which is the
/// habit this codebase arrived at the hard way: the data-usage estimator read
/// `1080p60` as 108060 because it stripped every non-digit and assumed it had
/// seen all the shapes.
///
/// What arrives here, measured against a real channel:
///
///   * `"9 videos"` — the ordinary case.
///   * `"1 video"` — singular, so the pattern cannot require the "s".
///   * `"1,204 videos"` — grouped, and the separator is locale-dependent:
///     a German response says `"1.204 Videos"`. Both separators are stripped
///     rather than parsed, because a thousands separator never carries
///     meaning here and treating `.` as a decimal point would read 1.204 as
///     one video.
///   * `"Playlist"` — the sibling metadata row, which must yield null rather
///     than a number. This is why the word "video" has to be matched at all
///     instead of taking the first run of digits in the lockup.
///
/// Returns null when the text is not a count, so the caller can keep looking
/// at the other badges.
int? videoCountFromBadge(String text) {
  final match = RegExp(
    r'([\d][\d,.   ]*)\s*(video|videos|Video|Videos)\b',
  ).firstMatch(text);
  if (match == null) return null;
  final digits = match.group(1)!.replaceAll(RegExp(r'[^\d]'), '');
  if (digits.isEmpty) return null;
  return int.tryParse(digits);
}

/// The channel tabs that list videos.
enum ChannelTab {
  videos(YoutubeBrowseClient._videosTab),
  shorts(YoutubeBrowseClient._shortsTab),
  live(YoutubeBrowseClient._liveTab);

  const ChannelTab(this.params);

  /// The `params` that selects the tab on a plain browse request.
  final String params;
}

/// One page of a channel tab.
class ChannelTabPage {
  const ChannelTabPage({
    required this.videos,
    this.continuation,
    this.sorts = const [],
  });

  final List<VideoBrief> videos;

  /// Token for the next page, or null at the end.
  final String? continuation;

  /// Latest / Popular / Oldest, in YouTube's order and words; each token
  /// re-fetches the tab from the top in that order. Empty when the tab has
  /// no sort control (a channel with one video has none).
  final List<({String label, String token, bool selected})> sorts;
}

/// A remote playlist's first page.
class PlaylistPageData {
  const PlaylistPageData({
    required this.header,
    required this.videos,
    this.continuation,
  });

  final PlaylistBrief header;
  final List<VideoBrief> videos;
  final String? continuation;
}

/// One post on a channel's Posts tab.
class ChannelPost {
  const ChannelPost({
    required this.id,
    required this.author,
    required this.channelId,
    this.avatarUrl,
    required this.text,
    required this.published,
    required this.likes,
    this.comments,
    this.images = const [],
    this.video,
    this.poll = const [],
    this.pollVotes,
  });

  final String id;
  final String author;
  final String channelId;
  final String? avatarUrl;
  final String text;
  final String published;

  /// As YouTube prints it ("12K"), empty when hidden.
  final String likes;
  final String? comments;
  final List<String> images;
  final VideoBrief? video;

  /// A poll's choices, in order; empty when the post has none.
  final List<String> poll;
  final String? pollVotes;
}

class ChannelPostsPage {
  const ChannelPostsPage({required this.posts, this.continuation});
  final List<ChannelPost> posts;
  final String? continuation;
}

class BrowseException implements Exception {
  BrowseException(this.message);
  final String message;
  @override
  String toString() => message;
}
