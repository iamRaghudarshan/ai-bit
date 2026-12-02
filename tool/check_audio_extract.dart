// Can the app fetch ONLY the sound out of the full-length 360p file?
//
//   dart run tool/check_audio_extract.dart [videoId ...]
//
// With the screen off the YouTube app streams sound only, about a fifth of
// the bytes. AI BIT cannot: every sound-only stream YouTube hands a third-
// party client is cut off after ~80 seconds (check_stream_limits.dart), and
// the only full-length stream for ~7 videos in 8 is the 360p progressive MP4
// with picture and sound together.
//
// But an MP4 is not one blob. Its `moov` box holds a table, per track, of
// exactly where every chunk of samples sits in the file (stsc/stco/stsz). If
// the sound chunks can be fetched by byte range and the picture chunks
// skipped, screen-off playback needs only the sound's share of the file -
// from a stream that is not capped.
//
// This measures whether that is worth building, against live YouTube:
//   - where `moov` is, and the two tracks' chunk tables
//   - what share of the bytes is sound
//   - how many range requests it takes, with nearby chunks coalesced
//   - that googlevideo serves the LAST sound chunk (the cap check: test the
//     end, not the start)
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

const _ua = 'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';

Future<void> main(List<String> args) async {
  final ids = args.isEmpty
      ? ['aqz-KE-bpKQ', '08xvwdsVUaQ', 'dQw4w9WgXcQ', 'jNQXAC9IVRw']
      : args;
  final c = http.Client();
  for (final id in ids) {
    stdout.writeln('\n=== $id ===');
    try {
      await _one(c, id);
    } catch (e) {
      stdout.writeln('  FAILED: $e');
    }
  }
  c.close();
}

Future<void> _one(http.Client c, String id) async {
  final res = await c.post(
    Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
    headers: {
      'Content-Type': 'application/json',
      'User-Agent': _ua,
    },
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
  final formats = ((json['streamingData'] as Map?)?['formats'] as List?) ?? [];
  final f = formats.cast<Map>().firstWhere(
    (f) => f['url'] is String,
    orElse: () => {},
  );
  final url = f['url'] as String?;
  if (url == null) {
    stdout.writeln('  no progressive url '
        '(${(json['playabilityStatus'] as Map?)?['status']})');
    return;
  }
  final q = Uri.parse(url).queryParameters;
  // Some progressive URLs carry no clen; the Content-Range total answers it.
  var clen = int.tryParse(q['clen'] ?? '${f['contentLength']}') ?? -1;
  if (clen < 0) {
    final r = await c.get(
      Uri.parse(url),
      headers: {'Range': 'bytes=0-0', 'User-Agent': _ua},
    );
    clen = int.parse(r.headers['content-range']!.split('/').last);
  }
  final dur = double.parse(
    q['dur'] ?? '${int.parse('${f['approxDurationMs'] ?? 0}') / 1000}',
  );
  stdout.writeln('  itag ${f['itag']}  ${(clen / 1e6).toStringAsFixed(1)} MB'
      '  ${dur.toStringAsFixed(0)} s');

  // Find moov: walk top-level boxes by reading headers only.
  final sw = Stopwatch()..start();
  var pos = 0;
  Uint8List? moov;
  var moovAt = -1;
  var headerBytes = 0;
  while (pos < clen) {
    final h = await _range(c, url, pos, pos + 15);
    headerBytes += h.length;
    var size = _u32(h, 0);
    final type = String.fromCharCodes(h.sublist(4, 8));
    if (size == 1) size = _u64(h, 8);
    if (size == 0) size = clen - pos;
    if (type == 'moov') {
      moovAt = pos;
      moov = await _range(c, url, pos, pos + size - 1);
      headerBytes += moov.length;
      break;
    }
    pos += size;
  }
  if (moov == null) {
    stdout.writeln('  no moov found');
    return;
  }
  stdout.writeln('  moov at $moovAt, ${moov.length} bytes '
      '(${sw.elapsedMilliseconds} ms, $headerBytes bytes to find it)');

  final tracks = <String, List<(int, int)>>{};
  for (final trak in _children(moov, 8, moov.length, 'trak')) {
    final mdia = _child(moov, trak, 'mdia')!;
    final hdlr = _child(moov, mdia, 'hdlr')!;
    final kind = String.fromCharCodes(moov.sublist(hdlr.$1 + 16, hdlr.$1 + 20));
    final stbl = _child(moov, _child(moov, mdia, 'minf')!, 'stbl')!;
    tracks[kind] = _chunks(moov, stbl);
  }
  final audio = tracks['soun'];
  final video = tracks['vide'];
  if (audio == null || video == null) {
    stdout.writeln('  tracks: ${tracks.keys}');
    return;
  }
  int sum(List<(int, int)> l) => l.fold(0, (a, e) => a + e.$2);
  final aBytes = sum(audio), vBytes = sum(video);
  stdout.writeln('  sound: ${audio.length} chunks, '
      '${(aBytes / 1e6).toStringAsFixed(2)} MB '
      '(${(100 * aBytes / clen).toStringAsFixed(1)}% of file), '
      'avg chunk ${aBytes ~/ audio.length} B');
  stdout.writeln('  picture: ${video.length} chunks, '
      '${(vBytes / 1e6).toStringAsFixed(2)} MB');

  // Coalesce: merge sound chunks whose gap is under G, fetching the gap.
  for (final gap in [0, 16 * 1024, 64 * 1024]) {
    final merged = <(int, int)>[];
    for (final (o, s) in audio..sort((a, b) => a.$1.compareTo(b.$1))) {
      if (merged.isNotEmpty) {
        final (mo, ms) = merged.last;
        if (o - (mo + ms) <= gap) {
          merged[merged.length - 1] = (mo, o + s - mo);
          continue;
        }
      }
      merged.add((o, s));
    }
    final fetched = sum(merged);
    // ~700 B of request+response headers per range request.
    final total = fetched + merged.length * 700 + headerBytes;
    stdout.writeln('  gap<=${gap ~/ 1024}KB: ${merged.length} requests '
        '(${(merged.length / (dur > 0 ? dur / 60 : 1)).toStringAsFixed(0)}/min), '
        '${(total / 1e6).toStringAsFixed(2)} MB = '
        '${(100 * total / clen).toStringAsFixed(1)}% of the full file');
  }

  // The end check: the last sound chunk must be served, byte for byte.
  final (lo, ls) = audio.last;
  final last = await _range(c, url, lo, lo + ls - 1);
  stdout.writeln('  last sound chunk @${(100 * lo / clen).toStringAsFixed(1)}%'
      ' -> ${last.length == ls ? 'served in full' : 'SHORT ${last.length}/$ls'}');

  // How long does one small range take (the per-request cost)?
  sw.reset();
  const n = 10;
  for (var i = 0; i < n; i++) {
    final (o, s) = audio[audio.length * i ~/ n];
    await _range(c, url, o, o + s - 1);
  }
  stdout.writeln('  ${sw.elapsedMilliseconds ~/ n} ms per sound-chunk request');
}

/// (offset, size) of every chunk in a stbl.
List<(int, int)> _chunks(Uint8List b, (int, int) stbl) {
  final stsz = _child(b, stbl, 'stsz')!;
  final stsc = _child(b, stbl, 'stsc')!;
  final stco = _child(b, stbl, 'stco') ?? _child(b, stbl, 'co64')!;
  final co64 = String.fromCharCodes(b.sublist(stco.$1 + 4, stco.$1 + 8)) == 'co64';

  final fixed = _u32(b, stsz.$1 + 12);
  final nSamples = _u32(b, stsz.$1 + 16);
  int sampleSize(int i) => fixed != 0 ? fixed : _u32(b, stsz.$1 + 20 + 4 * i);

  final nChunks = _u32(b, stco.$1 + 12);
  final offsets = [
    for (var i = 0; i < nChunks; i++)
      co64 ? _u64(b, stco.$1 + 16 + 8 * i) : _u32(b, stco.$1 + 16 + 4 * i),
  ];

  final entries = _u32(b, stsc.$1 + 12);
  final runs = [
    for (var i = 0; i < entries; i++)
      (_u32(b, stsc.$1 + 16 + 12 * i), _u32(b, stsc.$1 + 20 + 12 * i)),
  ];
  final out = <(int, int)>[];
  var sample = 0;
  for (var ch = 0; ch < nChunks; ch++) {
    var per = runs.first.$2;
    for (final (first, n) in runs) {
      if (ch + 1 >= first) per = n;
    }
    var size = 0;
    for (var k = 0; k < per && sample < nSamples; k++) {
      size += sampleSize(sample++);
    }
    out.add((offsets[ch], size));
  }
  return out;
}

/// (start, end) of the first child box of [parent] with [type].
(int, int)? _child(Uint8List b, (int, int) parent, String type) {
  final l = _children(b, parent.$1 + 8, parent.$2, type);
  return l.isEmpty ? null : l.first;
}

List<(int, int)> _children(Uint8List b, int from, int to, String type) {
  final out = <(int, int)>[];
  var p = from;
  while (p + 8 <= to) {
    final size = _u32(b, p);
    if (size < 8) break;
    if (String.fromCharCodes(b.sublist(p + 4, p + 8)) == type) {
      out.add((p, p + size));
    }
    p += size;
  }
  return out;
}

int _u32(Uint8List b, int o) =>
    ByteData.sublistView(b, o, o + 4).getUint32(0);
int _u64(Uint8List b, int o) =>
    ByteData.sublistView(b, o, o + 8).getUint64(0);

Future<Uint8List> _range(http.Client c, String url, int from, int to) async {
  final r = await c.get(
    Uri.parse(url),
    headers: {'Range': 'bytes=$from-$to', 'User-Agent': _ua},
  );
  if (r.statusCode != 206 && r.statusCode != 200) {
    throw HttpException('HTTP ${r.statusCode} for $from-$to');
  }
  return r.bodyBytes;
}
