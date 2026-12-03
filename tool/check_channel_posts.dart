// Does a channel's Posts (community) tab answer an anonymous browse, and
// under which renderers?
//
//   dart run tool/check_channel_posts.dart [channelId]
import 'dart:convert';
import 'dart:io';

import 'package:ai_bit/src/data/browse_client.dart';
import 'package:http/http.dart' as http;

const _params = {
  'posts': 'EgVwb3N0c_IGBAoCSgA%3D',
  'community': 'Egljb21tdW5pdHnyBgQKAkoA',
};

Future<void> main(List<String> args) async {
  final channelId = args.isEmpty ? 'UCX6OQ3DkcsbYNE6H8uQQuVA' : args.first;
  final client = http.Client();
  for (final e in _params.entries) {
    final r = await client.post(
      Uri.parse('https://www.youtube.com/youtubei/v1/browse?prettyPrint=false'),
      headers: const {'content-type': 'application/json'},
      body: jsonEncode({
        'context': {
          'client': {
            'clientName': 'WEB',
            'clientVersion': '2.20251120.01.00',
            'hl': 'en',
            'gl': 'US',
          },
        },
        'browseId': channelId,
        'params': Uri.decodeComponent(e.value),
      }),
    );
    final body = r.body;
    int count(String k) => RegExp('"$k"').allMatches(body).length;
    stdout.writeln(
      '${e.key.padRight(10)} HTTP ${r.statusCode} ${(body.length / 1024).round()}KB '
      'backstagePostThread=${count('backstagePostThreadRenderer')} '
      'backstagePost=${count('backstagePostRenderer')} '
      'postRenderer=${count('postRenderer')} '
      'sharedPost=${count('sharedPostRenderer')} '
      'continuation=${count('continuationCommand')}',
    );
    if (e.key == 'posts') {
      final page = YoutubeBrowseClient.parseChannelPosts(
        jsonDecode(body) as Map<String, dynamic>,
      );
      stdout.writeln('  parsed ${page.posts.length} posts, more: ${page.continuation != null}');
      for (final p in page.posts.take(5)) {
        stdout.writeln(
          '   ${p.published} | ${p.likes} likes | ${p.comments} comments | '
          '${p.images.length} img | video ${p.video?.title} | poll ${p.poll} | '
          '${p.text.replaceAll('\n', ' ').substring(0, p.text.length.clamp(0, 60))}',
        );
      }
      File('${Directory.systemTemp.path}/posts.json').writeAsStringSync(body);
      stdout.writeln('  saved ${Directory.systemTemp.path}/posts.json');
    }
  }
  client.close();
  // The app shows the tab only when the channel header lists it.
  final info = await YoutubeBrowseClient().channel(channelId);
  stdout.writeln('header tabs: ${info.tabs}');
}
