// Verifies that YouTube will actually stream bytes for offline download,
// mirroring the rendition choice in YtRepository.downloadTarget.
//
//   dart run tool/check_download.dart [videoId] [--audio]
//
// Downloads to a temp file, reports throughput, then deletes it.
import 'dart:io';

import 'package:youtube_explode_dart/youtube_explode_dart.dart';

// Same as YtRepository._iosProducer: since December 2026 the only client
// whose separate tracks serve to the end.
const _producerUa =
    'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
const _iosProducer = YoutubeApiClient({
  'context': {
    'client': {
      'clientName': 'IOS_PRODUCER',
      'clientVersion': '0.147.945',
      'deviceMake': 'Apple',
      'deviceModel': 'iPhone16,2',
      'userAgent': _producerUa,
      'hl': 'en',
      'gl': 'US',
      'osName': 'iPhone',
      'osVersion': '18.3.2.22D82',
      'timeZone': 'UTC',
      'utcOffsetMinutes': 0,
    },
  },
}, 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
    headers: {'User-Agent': _producerUa});

final _clients = <YoutubeApiClient>[
  _iosProducer,
  YoutubeApiClient.androidVr,
  YoutubeApiClient.androidSdkless,
  // ignore: deprecated_member_use
  YoutubeApiClient.android,
  YoutubeApiClient.ios,
];

Future<void> main(List<String> args) async {
  final audioOnly = args.contains('--audio');
  final positional = args.where((a) => !a.startsWith('--')).toList();
  // "Me at the zoo" — 19 seconds, so a full download stays quick.
  final id = VideoId.parseVideoId(positional.isEmpty ? 'jNQXAC9IVRw' : positional.first) ??
      positional.first;

  final yt = YoutubeExplode();
  stdout.writeln('Downloading $id (${audioOnly ? 'audio only' : 'video'})\n');

  StreamInfo? chosen;
  StreamInfo? joinedAudio;
  for (final client in _clients) {
    try {
      final manifest =
          await yt.videos.streamsClient.getManifest(id, ytClients: [client]);
      if (audioOnly) {
        if (manifest.audioOnly.isEmpty) continue;
        // Mirrors YtRepository._bestPlayableAudio: AAC-in-MP4 over the
        // higher-bitrate Opus track, because iOS decodes neither WebM nor
        // Opus. Using withHighestBitrate() here made this tool report a WebM
        // download while the app correctly fetched AAC.
        final aac = manifest.audioOnly
            .where(
              (t) =>
                  t.container.name.toLowerCase().contains('mp4') ||
                  t.codec.subtype.toLowerCase().contains('mp4'),
            )
            .toList();
        final pool = aac.isNotEmpty ? aac : manifest.audioOnly.toList();
        chosen = pool.reduce(
          (a, b) => a.bitrate.compareTo(b.bitrate) >= 0 ? a : b,
        );
      } else {
        final muxed = manifest.muxed.toList()
          ..sort((a, b) =>
              b.videoResolution.height.compareTo(a.videoResolution.height));
        if (muxed.isNotEmpty) {
          chosen = muxed.first;
        } else {
          // No combined file (most videos since December 2026): the app
          // joins the 360p AVC track to the AAC sound, so fetch both.
          final avc = manifest.videoOnly
              .where((v) =>
                  v.container.name == 'mp4' &&
                  v.videoCodec.toLowerCase().startsWith('avc'))
              .toList()
            ..sort((a, b) => (a.videoResolution.height - 360)
                .abs()
                .compareTo((b.videoResolution.height - 360).abs()));
          final aac = manifest.audioOnly
              .where((t) => t.container.name.toLowerCase().contains('mp4'))
              .toList();
          if (avc.isEmpty || aac.isEmpty) continue;
          chosen = avc.first;
          joinedAudio = aac.reduce(
            (a, b) => a.bitrate.compareTo(b.bitrate) >= 0 ? a : b,
          );
          stdout.writeln('no combined file - 360p track + sound, joined');
        }
      }
      break;
    } catch (e) {
      stdout.writeln('  client failed: $e');
    }
  }

  if (chosen == null) {
    stdout.writeln('FAIL: no downloadable rendition found.');
    yt.close();
    exitCode = 1;
    return;
  }

  var failed = false;
  for (final part in [chosen, ?joinedAudio]) {
    if (!await _fetch(yt, id, part)) failed = true;
  }
  yt.close();
  stdout.writeln(failed ? 'RESULT: downloads are broken.' : 'RESULT: downloads work.');
  if (failed) exitCode = 1;
}

Future<bool> _fetch(YoutubeExplode yt, String id, StreamInfo chosen) async {
  stdout.writeln('rendition  ${chosen.qualityLabel}  '
      '${chosen.container.name}  ${chosen.size.totalMegaBytes.toStringAsFixed(2)} MB');
  final file = File(
    '${Directory.systemTemp.path}/aibit_${id}_${chosen.tag}.${chosen.container.name}',
  );
  final sink = file.openWrite();
  final started = DateTime.now();
  var received = 0;
  try {
    await for (final chunk in yt.videos.streamsClient.get(chosen)) {
      sink.add(chunk);
      received += chunk.length;
      stdout.write('\rreceived   ${(received / 1048576).toStringAsFixed(2)} MB');
    }
    await sink.flush();
    await sink.close();
    final seconds = DateTime.now().difference(started).inMilliseconds / 1000;
    final onDisk = await file.length();
    stdout.writeln('\nwrote      $onDisk bytes in ${seconds.toStringAsFixed(1)}s');
    if (onDisk != chosen.size.totalBytes) {
      stdout.writeln('FAIL: expected ${chosen.size.totalBytes} bytes - stopped partway');
      return false;
    }
    return true;
  } catch (e) {
    await sink.close();
    stdout.writeln('\nFAIL: $e');
    return false;
  } finally {
    if (await file.exists()) await file.delete();
  }
}
