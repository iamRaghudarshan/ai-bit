// Does the sound-only loopback server build a correct file, and what does
// it really cost? The desktop half of the check; playback itself is checked
// on the emulator.
//
//   dart run tool/check_sound_only.dart [videoId ...]
//
// For each video: open the progressive 360p stream through
// `SoundOnlyStreams`, read the WHOLE virtual file back over loopback as a
// player would, and check
//   - its moov holds one sound track and no picture track,
//   - the sound chunks are byte-identical to the real file's, at the start,
//     the middle and the END (the end is where caps bite),
//   - how many bytes actually came from googlevideo, against the file's size,
//   - how fast it is served, against real time.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_bit/src/data/sound_only_stream.dart';
import 'package:http/http.dart' as http;

const _ua = 'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';

/// Read the virtual file at this many times real time, like a player that
/// has filled its buffer. 0 reads as fast as possible.
var _pace = 0.0;

Future<void> main(List<String> args) async {
  _pace = double.tryParse(
        args.firstWhere((a) => a.startsWith('--pace='), orElse: () => '=0')
            .split('=')
            .last,
      ) ??
      0;
  final rest = args.where((a) => !a.startsWith('--')).toList();
  final ids = rest.isEmpty ? ['kJQP7kiw5Fk', 'dQw4w9WgXcQ'] : rest;
  final c = http.Client();
  var failed = false;
  for (final id in ids) {
    stdout.writeln('\n=== $id ===');
    final streams = SoundOnlyStreams(
      headers: const {'User-Agent': _ua},
      log: (m) => stdout.writeln('  $m'),
    );
    try {
      final (url, seconds) = await _progressive(c, id);
      final sw = Stopwatch()..start();
      final local = await streams.open(url);
      if (local == null) {
        // Declined: not an error - the player keeps the full stream.
        stdout.writeln('  declined (keeps the full stream)');
        continue;
      }
      stdout.writeln('  opened in ${sw.elapsedMilliseconds} ms -> $local');
      sw.reset();
      final file = await _read(c, local, seconds);
      final secs = sw.elapsedMilliseconds / 1000;
      stdout.writeln('  read ${(file.length / 1e6).toStringAsFixed(1)} MB in '
          '${secs.toStringAsFixed(1)} s '
          '(${(seconds / secs).toStringAsFixed(0)}x real time)');

      // Find the moov and check its tracks.
      var pos = 0;
      Uint8List? moov;
      while (pos + 8 <= file.length) {
        final size = ByteData.sublistView(file, pos, pos + 4).getUint32(0);
        final type = String.fromCharCodes(file.sublist(pos + 4, pos + 8));
        if (type == 'moov') moov = file.sublist(pos, pos + size);
        if (size < 8) break;
        pos += size;
      }
      final kinds = <String>[];
      if (moov != null) {
        var p = 8;
        while (p + 8 <= moov.length) {
          final size = ByteData.sublistView(moov, p, p + 4).getUint32(0);
          kinds.add(String.fromCharCodes(moov.sublist(p + 4, p + 8)));
          p += size;
        }
      }
      final traks = kinds.where((k) => k == 'trak').length;
      stdout.writeln('  moov children: ${kinds.join(' ')}');
      if (traks != 1) {
        stdout.writeln('  FAIL: expected 1 trak, found $traks');
        failed = true;
      }

      // Sound chunks identical to the real file, start / middle / end.
      // The served moov has its picture trak renamed `free`; name it back
      // so the same parser can list the sound chunks.
      final original = Uint8List.fromList(moov!);
      var q = 8;
      while (q + 8 <= original.length) {
        final size = ByteData.sublistView(original, q, q + 4).getUint32(0);
        if (String.fromCharCodes(original.sublist(q + 4, q + 8)) == 'free') {
          original.setRange(q + 4, q + 8, 'trak'.codeUnits);
        }
        q += size;
      }
      final layout = soundOnlyMoov(original)!;
      final chunks = layout.soundChunks;
      for (final i in [0, chunks.length ~/ 2, chunks.length - 1]) {
        final ch = chunks[i];
        final real = (await c.get(
          Uri.parse(url),
          headers: {
            'Range': 'bytes=${ch.offset}-${ch.offset + ch.size - 1}',
            'User-Agent': _ua,
          },
        ))
            .bodyBytes;
        final served = file.sublist(ch.offset, ch.offset + ch.size);
        final same = _equal(real, served);
        stdout.writeln('  chunk $i/${chunks.length - 1} '
            '${same ? 'identical' : 'DIFFERENT'}');
        if (!same) failed = true;
      }
      stdout.writeln('  fetched from YouTube: '
          '${(streams.bytesFetched / 1e6).toStringAsFixed(2)} MB of '
          '${(file.length / 1e6).toStringAsFixed(2)} MB '
          '(${(100 * streams.bytesFetched / file.length).toStringAsFixed(1)}%)');
    } catch (e) {
      stdout.writeln('  FAIL: $e');
      failed = true;
    } finally {
      await streams.close();
    }
  }
  c.close();
  stdout.writeln(failed ? '\nFAILED' : '\nALL OK');
  exit(failed ? 1 : 0);
}

Future<Uint8List> _read(http.Client c, String url, double seconds) async {
  final res = await c.send(http.Request('GET', Uri.parse(url)));
  final total = res.contentLength ?? 1;
  final out = BytesBuilder(copy: false);
  final sw = Stopwatch()..start();
  await for (final part in res.stream) {
    out.add(part);
    if (_pace > 0) {
      // Where real playback at this pace would be by now, in bytes.
      final due = out.length / total * seconds / _pace * 1000;
      final wait = due - sw.elapsedMilliseconds;
      if (wait > 0) {
        await Future<void>.delayed(Duration(milliseconds: wait.round()));
      }
    }
  }
  return out.takeBytes();
}

bool _equal(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Future<(String, double)> _progressive(http.Client c, String id) async {
  final res = await c.post(
    Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
    headers: {'Content-Type': 'application/json', 'User-Agent': _ua},
    body: jsonEncode({
      'context': {
        'client': {
          'clientName': 'ANDROID',
          'clientVersion': '20.10.38',
          'osName': 'Android',
          'osVersion': '11',
          'androidSdkVersion': 30,
          'hl': 'en',
          'gl': 'US',
        },
      },
      'videoId': id,
      'contentCheckOk': true,
      'racyCheckOk': true,
    }),
  );
  final json = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  final f = (((json['streamingData'] as Map)['formats'] as List).cast<Map>())
      .firstWhere((f) => f['url'] is String);
  final ms = int.parse('${f['approxDurationMs'] ?? 0}');
  return (f['url'] as String, ms / 1000);
}
