/// Plays only the SOUND of a progressive MP4, fetching none of its picture.
///
/// Why this exists: with the screen off the YouTube app streams sound only,
/// a fraction of the bytes. AI BIT cannot ask YouTube for that, because every
/// sound-only stream it hands a third-party client stops serving after ~80
/// seconds (`tool/check_stream_limits.dart`). For ~7 videos in 8 the only
/// full-length stream is the 360p progressive MP4, picture and sound together.
///
/// But an MP4 is not one blob. Its `moov` box holds, for every track, a table
/// of exactly where each chunk of samples sits in the file. So this serves the
/// player a *virtual* copy of that file over loopback:
///
/// * the `moov` is real, except the picture track's `trak` box is renamed
///   `free` - same size, so no offset in the file moves, and the player sees
///   a file with one sound track;
/// * every sound chunk is fetched from googlevideo by byte range, a few ahead
///   of where the player is reading;
/// * everything else - the picture chunks - is served as zeros, made here,
///   costing no data. No track refers to those bytes any more, so the player
///   never decodes them.
///
/// Measured with `tool/check_audio_extract.dart` on 2 December 2026: the sound
/// is 7-59% of the file (a music video 9%, a lecture with slides 59% because
/// its picture is nearly static), and googlevideo serves the LAST sound chunk
/// in full, so this route is not capped. Anything unexpected - no `moov`, a
/// fragmented file, no sound track - makes [open] return null and the caller
/// keeps the ordinary stream.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// (offset, size) of one chunk of samples in the file.
typedef Mp4Chunk = ({int offset, int size});

/// The `moov` with the picture removed, and where the sound lives.
class SoundOnlyMoov {
  const SoundOnlyMoov(this.moov, this.soundChunks);

  /// The rewritten box, byte-for-byte the same length as the original.
  final Uint8List moov;

  /// Every sound chunk in the file, in file order.
  final List<Mp4Chunk> soundChunks;
}

/// Rewrites [moov] (a whole `moov` box, header included) so only its sound
/// track remains. Pure. Null when there is not exactly the shape this needs:
/// at least one sound track and at least one picture track.
SoundOnlyMoov? soundOnlyMoov(Uint8List moov) {
  try {
    if (moov.length < 8 || _type(moov, 0) != 'moov') return null;
    final out = Uint8List.fromList(moov);
    final sound = <Mp4Chunk>[];
    var pictures = 0;
    for (final trak in _boxes(moov, 8, moov.length, 'trak')) {
      final mdia = _first(moov, trak, 'mdia');
      final hdlr = mdia == null ? null : _first(moov, mdia, 'hdlr');
      if (hdlr == null) continue;
      final kind = String.fromCharCodes(moov.sublist(hdlr.$1 + 16, hdlr.$1 + 20));
      if (kind == 'vide') {
        // Same size, new name: the player skips a `free` box unread.
        out.setRange(trak.$1 + 4, trak.$1 + 8, 'free'.codeUnits);
        pictures++;
      } else if (kind == 'soun' && sound.isEmpty) {
        final minf = _first(moov, mdia!, 'minf');
        final stbl = minf == null ? null : _first(moov, minf, 'stbl');
        if (stbl == null) return null;
        sound.addAll(_chunks(moov, stbl));
      }
    }
    if (pictures == 0 || sound.isEmpty) return null;
    sound.sort((a, b) => a.offset.compareTo(b.offset));
    return SoundOnlyMoov(out, sound);
  } catch (_) {
    // A malformed table is a reason to keep the ordinary stream, not to fail.
    return null;
  }
}

List<Mp4Chunk> _chunks(Uint8List b, (int, int) stbl) {
  final stsz = _first(b, stbl, 'stsz')!;
  final stsc = _first(b, stbl, 'stsc')!;
  final co64 = _first(b, stbl, 'co64');
  final stco = _first(b, stbl, 'stco') ?? co64!;
  final wide = co64 != null && stco == co64;

  final fixed = _u32(b, stsz.$1 + 12);
  final samples = _u32(b, stsz.$1 + 16);
  int sampleSize(int i) => fixed != 0 ? fixed : _u32(b, stsz.$1 + 20 + 4 * i);

  final count = _u32(b, stco.$1 + 12);
  final runs = [
    for (var i = 0; i < _u32(b, stsc.$1 + 12); i++)
      (_u32(b, stsc.$1 + 16 + 12 * i), _u32(b, stsc.$1 + 20 + 12 * i)),
  ];
  final out = <Mp4Chunk>[];
  var sample = 0;
  var run = 0;
  for (var chunk = 0; chunk < count; chunk++) {
    // stsc's first_chunk is 1-based.
    while (run + 1 < runs.length && chunk + 1 >= runs[run + 1].$1) {
      run++;
    }
    var size = 0;
    for (var k = 0; k < runs[run].$2 && sample < samples; k++) {
      size += sampleSize(sample++);
    }
    final offset =
        wide ? _u64(b, stco.$1 + 16 + 8 * chunk) : _u32(b, stco.$1 + 16 + 4 * chunk);
    if (size > 0) out.add((offset: offset, size: size));
  }
  return out;
}

(int, int)? _first(Uint8List b, (int, int) parent, String type) {
  final l = _boxes(b, parent.$1 + 8, parent.$2, type);
  return l.isEmpty ? null : l.first;
}

List<(int, int)> _boxes(Uint8List b, int from, int to, String type) {
  final out = <(int, int)>[];
  var p = from;
  while (p + 8 <= to) {
    final size = _u32(b, p);
    if (size < 8 || p + size > to) break;
    if (_type(b, p) == type) out.add((p, p + size));
    p += size;
  }
  return out;
}

String _type(Uint8List b, int at) => String.fromCharCodes(b.sublist(at + 4, at + 8));
int _u32(Uint8List b, int o) => ByteData.sublistView(b, o, o + 4).getUint32(0);
int _u64(Uint8List b, int o) => ByteData.sublistView(b, o, o + 8).getUint64(0);

/// What one virtual file is made of.
class _Session {
  _Session(this.url, this.length, this.known, this.sound);

  final String url;
  final int length;

  /// Real bytes held here: every top-level box except `mdat`'s payload, with
  /// the rewritten `moov`. (start, bytes), sorted.
  final List<(int, Uint8List)> known;

  /// Sound chunks to fetch, in file order.
  final List<Mp4Chunk> sound;

  final Map<int, Future<Uint8List>> fetched = {};

  /// Bumped by every request the player makes. A progressive player reads
  /// through one connection at a time, so a response whose number is no
  /// longer current has been abandoned - and must stop fetching sound for
  /// nobody, which an unclosed first connection was measured doing, at the
  /// full request rate.
  int generation = 0;
}

/// The loopback server. One per app; sessions are cheap and few.
class SoundOnlyStreams {
  SoundOnlyStreams({
    http.Client Function()? client,
    this.headers = const {},
    void Function(String)? log,
    this.supersedeOlderRequests = true,
    int Function()? perRequestOverhead,
  }) : _makeClient = client ?? http.Client.new,
       _overhead = perRequestOverhead ?? (() => 6500),
       _log = log ?? ((_) {});

  /// The last thing this server reported - "ready, 1.7 of 23.4 MB to
  /// fetch", "not worth it here", why it was not available - for the status
  /// line on the Data usage screen. Only [open]'s outcome, never the
  /// per-request chatter that follows it.
  String lastNote = '';

  /// Whether a new request from the player abandons the older ones. Right for
  /// ExoPlayer, which reads a progressive file through one connection at a
  /// time and was measured leaving its first one open. WRONG for AVPlayer,
  /// which reads several byte ranges of the same file at once - superseding
  /// there would cut off reads it is still waiting for.
  final bool supersedeOlderRequests;

  /// Bytes each sound-chunk request costs beyond the chunk itself: ~6.5 KB
  /// over HTTP/1.1, where googlevideo closes the connection and every request
  /// pays a full TLS handshake (measured); a few hundred over HTTP/2.
  final int Function() _overhead;

  /// Below this share of the full file it is worth switching at all. A talk
  /// with a near-still picture is ~50% sound, and with handshakes on top the
  /// "saving" could cost more than the file; a switch also interrupts the
  /// sound for a moment, which needs a real saving to be worth it.
  static const _worthItShare = 0.7;

  /// Made on first use, not at app start. On Android the app hands in a
  /// Cronet client: googlevideo answers every HTTP/1.1 range request with
  /// `Connection: close`, so each ~6 KB sound chunk cost a fresh TLS
  /// handshake of about the same size again - measured as twice the data
  /// on the emulator. Over HTTP/2 every chunk shares one connection.
  final http.Client Function() _makeClient;
  late final http.Client _client = _makeClient();

  /// `debugPrint` in the app; a plain print in the desktop probe, which cannot
  /// import Flutter.
  final void Function(String) _log;

  /// Bytes fetched from googlevideo, for the probe to measure.
  int bytesFetched = 0;

  /// Every byte this process has handed the player over loopback, ever.
  ///
  /// Android's per-app traffic counter includes the loopback interface, so
  /// the player reading this server's file - a whole video's length of local
  /// zeros per song - was booked as data used: "today" read 44.7 MB where
  /// the network had carried 14.8 MB (emulator, 2 December 2026).
  /// `TodayUsage` subtracts this. Static because there is one per process.
  static int loopbackBytesServed = 0;

  /// Every byte any instance has fetched from googlevideo in this process.
  /// On iOS this is the real cost of screen-off listening, which the player's
  /// own access log cannot see (it reads the loopback copy).
  static int networkBytesFetched = 0;

  final Map<String, String> headers;

  HttpServer? _server;
  Future<HttpServer>? _starting;
  final Map<String, _Session> _sessions = {};
  var _next = 0;

  /// How many sound chunks are fetched ahead of the one being read. A chunk
  /// is ~0.5 s of sound, and a request takes 15-850 ms measured, so six in
  /// flight keeps well ahead of real time on a slow connection.
  static const _ahead = 6;

  /// Largest non-`mdat` top-level box worth holding in memory. A 16-minute
  /// video's `moov` measured 300 KB.
  static const _maxBox = 4 * 1024 * 1024;

  /// Returns a loopback URL that plays only the sound of [url], or null when
  /// the file is not a shape this can serve. Never throws.
  Future<String?> open(String url) async {
    try {
      final session = await _prepare(url);
      if (session == null) {
        lastNote = 'this video file is not a kind it can split.';
        return null;
      }
      final server = await _bind();
      final id = 's${_next++}';
      _sessions[id] = session;
      // Keep the current and the previous; older ones are finished with.
      while (_sessions.length > 2) {
        _sessions.remove(_sessions.keys.first);
      }
      final sound = session.sound.fold<int>(0, (a, c) => a + c.size);
      final cost = sound + session.sound.length * _overhead();
      if (cost > session.length * _worthItShare) {
        lastNote = 'not worth it on this video (sound-only would cost '
            '${(cost / 1e6).toStringAsFixed(1)} of its '
            '${(session.length / 1e6).toStringAsFixed(1)} MB).';
        _log('AI BIT sound-only: $lastNote');
        return null;
      }
      lastNote = 'fetching ${(sound / 1e6).toStringAsFixed(1)} MB of sound '
          'instead of the ${(session.length / 1e6).toStringAsFixed(1)} MB '
          'video.';
      _log('AI BIT sound-only: ready, $lastNote');
      return 'http://127.0.0.1:${server.port}/$id.mp4';
    } catch (e) {
      lastNote = 'could not read the video file ($e).';
      _log('AI BIT sound-only: not available — $e');
      return null;
    }
  }

  Future<_Session?> _prepare(String url) async {
    final q = Uri.parse(url).queryParameters;
    var length = int.tryParse(q['clen'] ?? '') ?? -1;

    // The file's top-level boxes are read through one growing window, so the
    // usual layout - ftyp, then moov, then mdat - costs two requests: the
    // first 64 KB, then the rest of the moov plus the mdat header. Fetching
    // each box header separately took ~5 s on the emulator between songs.
    var windowAt = 0;
    var window = Uint8List(0);
    Future<Uint8List> read(int from, int to) async {
      final end = windowAt + window.length;
      if (from < windowAt || from > end) {
        windowAt = from;
        window = Uint8List(0);
      }
      if (to >= windowAt + window.length) {
        final start = windowAt + window.length;
        final want = math.max(to, start + 65535);
        final got = await _range(url, start, want, exact: false);
        if (length < 0) length = got.total;
        window = Uint8List.fromList([...window, ...got.bytes]);
      }
      final lo = from - windowAt;
      final hi = math.min(to - windowAt + 1, window.length);
      return Uint8List.sublistView(window, lo, math.max(lo, hi));
    }

    final known = <(int, Uint8List)>[];
    SoundOnlyMoov? sound;
    var pos = 0;
    for (var boxes = 0; boxes < 16; boxes++) {
      if (length >= 0 && pos >= length) break;
      final b = await read(pos, pos + 15);
      if (b.length < 8) return null;
      var size = _u32(b, 0);
      final type = _type(b, 0);
      var header = 8;
      if (size == 1) {
        if (b.length < 16) return null;
        size = _u64(b, 8);
        header = 16;
      }
      if (size == 0) size = length - pos;
      if (size < header) return null;
      if (type == 'moof') return null; // fragmented: no single chunk table
      if (type == 'mdat') {
        known.add((pos, Uint8List.fromList(b.sublist(0, header))));
      } else {
        if (size > _maxBox) return null;
        // Plus the next box's header, which is almost always wanted next.
        final whole = Uint8List.fromList(
          (await read(pos, pos + size + 15)).sublist(0, size),
        );
        if (whole.length != size) return null;
        if (type == 'moov') {
          sound = soundOnlyMoov(whole);
          if (sound == null) return null;
          known.add((pos, sound.moov));
        } else {
          known.add((pos, whole));
        }
      }
      pos += size;
    }
    if (sound == null || length <= 0) return null;
    return _Session(url, length, known, sound.soundChunks);
  }

  Future<HttpServer> _bind() {
    final server = _server;
    if (server != null) return Future.value(server);
    return _starting ??= HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        .then((s) {
      _server = s;
      s.listen(_handle, onError: (Object e) {
        _log('AI BIT sound-only: server error — $e');
      });
      return s;
    });
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final id = req.uri.pathSegments.isEmpty
          ? ''
          : req.uri.pathSegments.last.replaceAll('.mp4', '');
      final s = _sessions[id];
      if (s == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      var from = 0;
      var to = s.length - 1;
      final range = RegExp(r'bytes=(\d*)-(\d*)')
          .firstMatch(req.headers.value(HttpHeaders.rangeHeader) ?? '');
      final ranged = range != null;
      if (range != null) {
        if (range.group(1)!.isNotEmpty) from = int.parse(range.group(1)!);
        if (range.group(2)!.isNotEmpty) {
          to = math.min(to, int.parse(range.group(2)!));
        }
      }
      if (from > to || from >= s.length) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${s.length}');
        await res.close();
        return;
      }
      res.statusCode = ranged ? HttpStatus.partialContent : HttpStatus.ok;
      res.headers
        ..contentType = ContentType('video', 'mp4')
        ..contentLength = to - from + 1
        ..set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (ranged) {
        res.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $from-$to/${s.length}',
        );
      }
      _log('AI BIT sound-only: player asks ${req.method} '
          '${req.headers.value(HttpHeaders.rangeHeader) ?? 'whole file'}');
      if (req.method == 'HEAD') {
        await res.close();
        return;
      }
      await _write(
        s,
        res,
        from,
        to,
        supersedeOlderRequests ? ++s.generation : s.generation,
      );
      await res.close();
      _log('AI BIT sound-only: served $from-$to, '
          '${(bytesFetched / 1024).round()} KB fetched in all');
    } catch (e) {
      // The player hanging up mid-response is normal (a seek, a new source):
      // it simply asks again. Only log it.
      _log('AI BIT sound-only: response ended — $e');
      try {
        await res.close();
      } catch (_) {
        // Already closed by the other end; nothing left to tidy.
      }
    }
  }

  static final Uint8List _zeros = Uint8List(64 * 1024);

  /// Writes bytes [from]..[to] of the virtual file, in file order.
  Future<void> _write(
    _Session s,
    HttpResponse res,
    int from,
    int to,
    int generation,
  ) async {
    var at = from;
    // First sound chunk that ends after `at`.
    var i = _firstChunkEndingAfter(s.sound, at);
    while (at <= to) {
      if (s.generation != generation) {
        throw StateError('superseded by a newer request at ${s.generation}');
      }
      // Real bytes held here (box headers, the moov)?
      final held = _heldAt(s.known, at);
      if (held != null) {
        final (start, bytes) = held;
        final end = math.min(start + bytes.length - 1, to);
        res.add(Uint8List.sublistView(bytes, at - start, end - start + 1));
        await res.flush();
        loopbackBytesServed += end - at + 1;
        at = end + 1;
        continue;
      }
      while (i < s.sound.length &&
          s.sound[i].offset + s.sound[i].size <= at) {
        i++;
      }
      if (i < s.sound.length && s.sound[i].offset <= at) {
        final c = s.sound[i];
        _prefetch(s, i);
        final bytes = await s.fetched[i]!;
        final end = math.min(c.offset + c.size - 1, to);
        res.add(Uint8List.sublistView(bytes, at - c.offset, end - c.offset + 1));
        await res.flush();
        loopbackBytesServed += end - at + 1;
        _evictBefore(s, i - 8);
        at = end + 1;
        continue;
      }
      // Picture bytes nobody will decode: zeros, up to the next real byte.
      var stop = to + 1;
      if (i < s.sound.length) stop = math.min(stop, s.sound[i].offset);
      final nextHeld = _nextHeldStart(s.known, at);
      if (nextHeld != null) stop = math.min(stop, nextHeld);
      // Start fetching the sound that comes after this gap now, not when the
      // player reaches it.
      if (i < s.sound.length) _prefetch(s, i);
      while (at < stop) {
        final n = math.min(stop - at, _zeros.length);
        res.add(Uint8List.sublistView(_zeros, 0, n));
        await res.flush();
        loopbackBytesServed += n;
        at += n;
      }
    }
  }

  void _prefetch(_Session s, int i) {
    for (var k = i; k < math.min(i + _ahead, s.sound.length); k++) {
      s.fetched[k] ??= _fetchChunk(s, k);
    }
  }

  void _evictBefore(_Session s, int i) {
    s.fetched.removeWhere((k, _) => k < i);
  }

  /// Earliest moment the next sound-chunk request may start.
  ///
  /// googlevideo answers HTTP 401 to a burst of small ranges: reading a file
  /// at ~60 requests a second failed a third of the way in, every time, while
  /// the same file read at 4x real time came through whole
  /// (tool/check_sound_only.dart --pace=4, 2 December 2026). The player fills
  /// a 60 s buffer as fast as it can, which is exactly such a burst, so
  /// requests are spaced here: 8 a second is ~4 s of sound per second.
  DateTime _nextSlot = DateTime.fromMillisecondsSinceEpoch(0);
  static const _spacing = Duration(milliseconds: 125);

  Future<void> _waitForSlot() async {
    final now = DateTime.now();
    final slot = _nextSlot.isAfter(now) ? _nextSlot : now;
    _nextSlot = slot.add(_spacing);
    final wait = slot.difference(now);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
  }

  Future<Uint8List> _fetchChunk(_Session s, int k) async {
    final c = s.sound[k];
    Object? last;
    for (var attempt = 0; attempt < 3; attempt++) {
      await _waitForSlot();
      try {
        return (await _range(s.url, c.offset, c.offset + c.size - 1)).bytes;
      } catch (e) {
        last = e;
      }
    }
    // Forget it so a later read retries instead of reusing the failure.
    s.fetched.remove(k);
    throw last ?? StateError('sound chunk $k failed');
  }

  Future<({Uint8List bytes, int total})> _range(
    String url,
    int from,
    int to, {
    bool exact = true,
  }) async {
    final r = await _client
        .get(Uri.parse(url), headers: {...headers, 'Range': 'bytes=$from-$to'})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 206 && r.statusCode != 200) {
      throw HttpException('HTTP ${r.statusCode} for bytes $from-$to');
    }
    final bytes = r.statusCode == 200
        ? Uint8List.sublistView(
            r.bodyBytes,
            math.min(from, r.bodyBytes.length),
            math.min(to + 1, r.bodyBytes.length),
          )
        : r.bodyBytes;
    final before = bytesFetched;
    bytesFetched += r.bodyBytes.length;
    networkBytesFetched += r.bodyBytes.length;
    if (bytesFetched ~/ (1 << 20) != before ~/ (1 << 20)) {
      _log('AI BIT sound-only: ${bytesFetched >> 20} MB fetched in all '
          '(last: HTTP ${r.statusCode}, ${r.bodyBytes.length} B '
          'for ${to - from + 1})');
    }
    if (exact && bytes.length != to - from + 1) {
      throw HttpException('short read ${bytes.length}/${to - from + 1}');
    }
    final total = int.tryParse(
          (r.headers['content-range'] ?? '').split('/').last,
        ) ??
        r.bodyBytes.length;
    return (bytes: bytes, total: total);
  }

  static int _firstChunkEndingAfter(List<Mp4Chunk> chunks, int at) {
    var lo = 0, hi = chunks.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (chunks[mid].offset + chunks[mid].size <= at) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  static (int, Uint8List)? _heldAt(List<(int, Uint8List)> known, int at) {
    for (final k in known) {
      if (at >= k.$1 && at < k.$1 + k.$2.length) return k;
    }
    return null;
  }

  static int? _nextHeldStart(List<(int, Uint8List)> known, int at) {
    int? best;
    for (final k in known) {
      if (k.$1 > at && (best == null || k.$1 < best)) best = k.$1;
    }
    return best;
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    _starting = null;
    _sessions.clear();
  }
}

/// The sound-only playlist in a YouTube-issued HLS master, or null.
///
/// YouTube's ladder carries its sound as separate `TYPE=AUDIO` renditions
/// (a 48 kb/s HE-AAC group and a 128 kb/s AAC one, measured with
/// `tool/check_hls_audio.dart`), each a media playlist that serves to the
/// end. The group the cheapest picture variant uses is the cheapest sound,
/// which is what playing with the screen off should cost.
String? hlsSoundOnlyUri(String master) {
  final lines = master.split(RegExp(r'\r?\n'));
  final groups = <String, String>{};
  for (final line in lines) {
    if (!line.startsWith('#EXT-X-MEDIA:') || !line.contains('TYPE=AUDIO')) {
      continue;
    }
    final uri = RegExp(r'URI="([^"]+)"').firstMatch(line)?.group(1);
    final group = RegExp(r'GROUP-ID="([^"]+)"').firstMatch(line)?.group(1);
    if (uri == null || group == null) continue;
    groups.putIfAbsent(group, () => uri);
  }
  if (groups.isEmpty) return null;
  String? best;
  var bestBandwidth = 1 << 62;
  for (final line in lines) {
    if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
    final group = RegExp(r'AUDIO="([^"]+)"').firstMatch(line)?.group(1);
    final bw = int.tryParse(
      RegExp(r'[:,]BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ?? '',
    );
    if (group == null || bw == null || !groups.containsKey(group)) continue;
    if (bw < bestBandwidth) {
      bestBandwidth = bw;
      best = groups[group];
    }
  }
  return best ?? groups.values.first;
}
