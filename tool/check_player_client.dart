// ignore_for_file: avoid_print
// Runs the app's own YoutubePlayerClient over a set of videos and asks the
// question that matters: does what it picks play to the END?
//
// For an HLS ladder it fetches the last segment of the lowest and highest
// variant with a plain User-Agent (ExoPlayer/AVPlayer do not send the
// client's), so a ladder that only serves its first minute shows as FAIL.
//
//   dart run tool/check_player_client.dart [videoId ...]
//
// Written in December 2026 when the 360p progressive stream vanished for most
// videos and IOS_PRODUCER's ladder became the route that plays.
import 'dart:io';

import 'package:ai_bit/src/data/player_client.dart';

Future<int> _lastSegment(HttpClient h, String playlist) async {
  final pl = await (await (await h.getUrl(Uri.parse(playlist))).close())
      .transform(const SystemEncoding().decoder)
      .join();
  final segs = pl.split('\n').where((l) => l.startsWith('http')).toList();
  if (segs.isEmpty) return -1;
  final res = await (await h.getUrl(Uri.parse(segs.last))).close();
  await res.drain<void>();
  return res.statusCode;
}

Future<void> main(List<String> args) async {
  final ids = args.isNotEmpty
      ? args
      : [
          'dQw4w9WgXcQ', 'kJQP7kiw5Fk', '9bZkp7q19f0', 'aqz-KE-bpKQ',
          '08xvwdsVUaQ', 'jNQXAC9IVRw', 'JGwWNGJdvx8', 'fJ9rUzIMcZQ',
        ];
  final client = YoutubePlayerClient();
  final h = HttpClient()..userAgent = 'ExoPlayerLib/2.19.1';
  var ok = 0;
  for (final id in ids) {
    final sw = Stopwatch()..start();
    try {
      final s = await client.fetch(id);
      final t = sw.elapsedMilliseconds;
      if (s?.hlsUrl != null) {
        final master = await (await (await h.getUrl(Uri.parse(s!.hlsUrl!))).close())
            .transform(const SystemEncoding().decoder)
            .join();
        final variants =
            master.split('\n').where((l) => l.startsWith('http')).toList();
        final a = await _lastSegment(h, variants.first);
        final b = await _lastSegment(h, variants.last);
        final good = a == 200 && b == 200;
        if (good) ok++;
        print('$id  HLS  ${t}ms  variants=${variants.length}  '
            'last-seg low=$a high=$b  ${good ? 'PLAYS TO END' : 'FAIL'}');
      } else if (s?.muxedUrl != null) {
        ok++;
        print('$id  360p progressive  ${t}ms');
      } else {
        print('$id  NOTHING PLAYABLE  ${t}ms');
      }
    } catch (e) {
      print('$id  ERROR $e');
    }
  }
  client.close();
  h.close();
  print('\n$ok/${ids.length} play to the end');
  exit(ok == ids.length ? 0 : 1);
}
