// What does a frame of dragging the player down actually spend its time on?
//
// Run the app in profile mode on the emulator (or a phone), then:
//
//   flutter run --profile -d emulator-5554        # prints a ws:// VM service URI
//   dart run tool/check_sheet_drag.dart <ws-uri> [adb] [device]
//
// It switches on per-widget build, layout and paint timeline events, clears
// the timeline, drags the expanded player down to the mini player with adb,
// and prints the widgets/render objects with the most SELF time on the UI
// thread during the drag - which is the answer to "why is the drag not
// smooth" that frame totals alone cannot give. Open a video first.
//
// Measured on AIBitPhone, 4 December 2026: 22 ms of paint per drag frame,
// 14.6 ms of it the bottom navigation bar repainting as it slid; with it on
// its own layer, 2-5 ms, and the UI thread went from ~28 to ~11 ms a frame.

// vm_service arrives with flutter_test; a desktop-only probe does not need
// it as a direct dependency of the app.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: check_sheet_drag.dart <ws-uri> [adb] [device]');
    exit(64);
  }
  final adb = args.length > 1
      ? args[1]
      : 'C:/Users/Pro-TEAM/AppData/Local/Android/Sdk/platform-tools/adb.exe';
  final device = args.length > 2 ? args[2] : 'emulator-5554';
  final vm = await vmServiceConnectUri(args[0]);
  final isolate = (await vm.getVM()).isolates!.firstWhere(
    (i) => i.name?.contains('main') ?? false,
  );
  final id = isolate.id!;
  for (final ext in const [
    'ext.flutter.profileWidgetBuilds',
    'ext.flutter.profileRenderObjectLayouts',
    'ext.flutter.profileRenderObjectPaints',
  ]) {
    await vm.callServiceExtension(ext, isolateId: id, args: {'enabled': 'true'});
  }
  await vm.setVMTimelineFlags(['Dart', 'Embedder']);

  for (var run = 1; run <= 3; run++) {
    await vm.clearVMTimeline();
    await Process.run(adb, [
      '-s', device, 'shell', 'input', 'swipe', '540', '400', '540', '1900', '700',
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    final timeline = await vm.getVMTimeline();
    _summarise(run, timeline.traceEvents ?? const []);
    // Open it again for the next run: tap the mini player.
    await Process.run(adb, [
      '-s', device, 'shell', 'input', 'tap', '450', '1755',
    ]);
    await Future<void>.delayed(const Duration(seconds: 4));
  }
  await vm.dispose();
}

/// The LAYOUT and PAINT phases of one frame from the middle of the drag, as
/// a tree of render-object types with times, so the subtree that is being
/// re-laid-out or repainted every frame can be read off by its ancestry.
void _printFrameTree(Map<int, List<Map<String, dynamic>>> byThread) {
  // The UI thread is the one carrying LAYOUT events.
  final ui = byThread.values.firstWhere(
    (l) => l.any((j) => j['name'] == 'LAYOUT'),
    orElse: () => const [],
  );
  final phases = [
    for (var i = 0; i < ui.length; i++)
      if ((ui[i]['name'] == 'LAYOUT' || ui[i]['name'] == 'PAINT') &&
          ui[i]['ph'] == 'B')
        i,
  ];
  if (phases.length < 4) return;
  // Two consecutive phases (one LAYOUT, one PAINT) from the middle.
  final mid = phases.length ~/ 2;
  for (final start in [phases[mid], phases[mid + 1]]) {
    var depth = 0;
    final starts = <int>[];
    final lines = <(int, String, int)>[];
    final lineIndex = <int>[];
    for (var i = start; i < ui.length; i++) {
      final j = ui[i];
      if (j['ph'] == 'B') {
        starts.add(j['ts'] as int);
        lineIndex.add(lines.length);
        lines.add((depth, j['name'] as String, 0));
        depth++;
      } else if (j['ph'] == 'E') {
        depth--;
        final s = starts.removeLast();
        final li = lineIndex.removeLast();
        final l = lines[li];
        lines[li] = (l.$1, l.$2, (j['ts'] as int) - s);
        if (depth == 0) break;
      }
    }
    stdout.writeln('  frame tree:');
    for (final l in lines) {
      if (l.$3 < 300 || l.$1 > 16) continue; // >= 0.3 ms, top levels only
      stdout.writeln(
        '  ${(l.$3 / 1000).toStringAsFixed(1).padLeft(6)} ${'  ' * (l.$1 ~/ 2)}${l.$2}',
      );
    }
  }
}

void _summarise(int run, List<TimelineEvent> events) {
  // Per thread, pair B/E (and take X as complete) and compute self time.
  final self = <String, int>{};
  final total = <String, int>{};
  final count = <String, int>{};
  var frames = 0;
  final byThread = <int, List<Map<String, dynamic>>>{};
  for (final e in events) {
    final j = e.json!;
    if (j['ts'] is! int) continue; // metadata events carry no time
    final tid = j['tid'] as int? ?? 0;
    byThread.putIfAbsent(tid, () => []).add(j);
  }
  for (final list in byThread.values) {
    list.sort((a, b) => (a['ts'] as int).compareTo(b['ts'] as int));
    final stack = <({String name, int start, int child})>[];
    void close(int end) {
      final top = stack.removeLast();
      final dur = end - top.start;
      total[top.name] = (total[top.name] ?? 0) + dur;
      self[top.name] = (self[top.name] ?? 0) + dur - top.child;
      count[top.name] = (count[top.name] ?? 0) + 1;
      if (stack.isNotEmpty) {
        final p = stack.removeLast();
        stack.add((name: p.name, start: p.start, child: p.child + dur));
      }
    }

    for (final j in list) {
      final ph = j['ph'];
      final name = j['name'] as String? ?? '?';
      final ts = j['ts'] as int;
      if (name == 'Frame' || name == 'Animator::BeginFrame') {
        if (ph == 'B' || ph == 'X') frames++;
      }
      if (ph == 'B') {
        stack.add((name: name, start: ts, child: 0));
      } else if (ph == 'E') {
        if (stack.isNotEmpty) close(ts);
      } else if (ph == 'X') {
        final dur = j['dur'] as int? ?? 0;
        total[name] = (total[name] ?? 0) + dur;
        self[name] = (self[name] ?? 0) + dur;
        count[name] = (count[name] ?? 0) + 1;
      }
    }
  }
  _printFrameTree(byThread);
  final top = self.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  stdout.writeln('--- drag $run: ~$frames frames; top self time (ms) ---');
  for (final e in top.take(25)) {
    stdout.writeln(
      '${(e.value / 1000).toStringAsFixed(1).padLeft(8)}  '
      'total ${(total[e.key]! / 1000).toStringAsFixed(1).padLeft(7)}  '
      'x${count[e.key].toString().padLeft(4)}  ${e.key}',
    );
  }
}
