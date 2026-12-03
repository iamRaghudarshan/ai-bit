// Does a YouTube-issued HLS master playlist carry a sound-only rendition the
// screen-off mode could switch to, and does it serve to the END?
//
// Screen-off sound-only works on the 360p progressive file by rewriting its
// moov. A video that plays from YouTube's HLS ladder has no such file in use,
// so it fell back to the lowest rung. This prints the master's audio groups
// and probes the last segment of the sound playlist.
//
//   dart run tool/check_hls_audio.dart [videoId ...]
import 'dart:io';

import 'package:ai_bit/src/data/player_client.dart';
import 'package:http/http.dart' as http;

const _videos = [
  'dQw4w9WgXcQ',
  'kJQP7kiw5Fk',
  'JGwWNGJdvx8',
  '9bZkp7q19f0',
  'fJ9rUzIMcZQ',
  'hT_nvWreIhg',
  'RgKAFK5djSk',
  'OPf0YbXqDm0',
  '60ItHLz5WEA',
  'CevxZvSJLk8',
  'YQHsXMglC9A',
  '2Vv-BfVoq4g',
];

Future<void> main(List<String> args) async {
  final ids = args.isEmpty ? _videos : args;
  final player = YoutubePlayerClient();
  final client = http.Client();
  var withHls = 0;
  for (final id in ids) {
    stdout.write('$id  ');
    final streams = await player.fetch(id);
    final hls = streams?.hlsUrl;
    if (hls == null) {
      stdout.writeln('no HLS');
      continue;
    }
    withHls++;
    final master = (await client.get(Uri.parse(hls))).body;
    final lines = master.split('\n');
    final media = lines.where((l) => l.startsWith('#EXT-X-MEDIA')).toList();
    final infs = lines.where((l) => l.startsWith('#EXT-X-STREAM-INF')).toList();
    stdout.writeln('HLS: ${infs.length} variants, ${media.length} EXT-X-MEDIA');
    for (final m in media.take(4)) {
      stdout.writeln('   $m');
    }
    for (final v in infs.take(3)) {
      stdout.writeln('   $v');
    }
    // A sound-only playlist: an AUDIO media URI, or a variant whose CODECS
    // has no video codec.
    String? audioUri;
    for (final m in media) {
      final uri = RegExp(r'URI="([^"]+)"').firstMatch(m)?.group(1);
      if (m.contains('TYPE=AUDIO') && uri != null) {
        audioUri = uri;
        break;
      }
    }
    if (audioUri == null) {
      for (var i = 0; i < lines.length - 1; i++) {
        final l = lines[i];
        if (l.startsWith('#EXT-X-STREAM-INF') &&
            !RegExp(r'avc1|vp09|av01|hvc1').hasMatch(l)) {
          audioUri = lines[i + 1].trim();
          stdout.writeln('   sound-only variant: $l');
          break;
        }
      }
    }
    if (audioUri == null) {
      stdout.writeln('   no sound-only rendition');
      continue;
    }
    final playlist = (await client.get(Uri.parse(audioUri))).body;
    final segs = playlist
        .split('\n')
        .where((l) => l.isNotEmpty && !l.startsWith('#'))
        .toList();
    final durs = RegExp(r'#EXTINF:([\d.]+)')
        .allMatches(playlist)
        .map((m) => double.parse(m.group(1)!))
        .fold<double>(0, (a, b) => a + b);
    stdout.writeln('   sound playlist: ${segs.length} segments, ${durs.toStringAsFixed(0)} s');
    if (segs.isEmpty) continue;
    final last = await client.get(Uri.parse(segs.last));
    final first = await client.get(Uri.parse(segs.first));
    stdout.writeln(
      '   first segment ${first.statusCode} ${first.bodyBytes.length} B, '
      'last ${last.statusCode} ${last.bodyBytes.length} B',
    );
  }
  stdout.writeln('\n$withHls of ${ids.length} had an HLS ladder');
  client.close();
}
