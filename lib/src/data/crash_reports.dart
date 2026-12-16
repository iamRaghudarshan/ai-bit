import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Why the app last closed when nobody closed it, on Android.
///
/// "The app is crashing sometimes" could not be debugged: there is no adb on
/// the phone and no logs to read. `MainActivity` records the stack of any
/// uncaught JVM exception and reads Android's own exit records (crashes,
/// native crashes, "not responding", memory kills). On the next launch the
/// user is told it happened and can share the report in one tap. Reports are
/// also kept in a file, capped, for Settings -> About -> Crash reports.
class CrashReports {
  static const _channel = MethodChannel('ai.bit/crash');
  static const _maxKept = 60000;

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/crash_reports.txt');
  }

  /// Anything new since the last launch, saved and returned; null if none.
  static Future<String?> collect() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final report = await _channel.invokeMethod<String>('report');
      if (report == null || report.trim().isEmpty) return null;
      final file = await _file();
      final old = await file.exists() ? await file.readAsString() : '';
      var all = '$report\n\n$old';
      if (all.length > _maxKept) all = all.substring(0, _maxKept);
      await file.writeAsString(all);
      return report;
    } catch (e) {
      debugPrint('AI BIT: crash report not collected - $e');
      return null;
    }
  }

  /// Every kept report, newest first; empty if none.
  static Future<String> saved() async {
    try {
      final file = await _file();
      return await file.exists() ? await file.readAsString() : '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> clear() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Nothing to clear.
    }
  }

  static Future<void> share(String report) => SharePlus.instance.share(
        ShareParams(text: 'AI BIT crash report\n\n$report'),
      );

  /// After launch: says so if the app went down last time, with Share.
  static Future<void> checkOnLaunch(BuildContext Function() context) async {
    final report = await collect();
    if (report == null) return;
    final ctx = context();
    if (!ctx.mounted) return;
    await showDialog<void>(
      context: ctx,
      builder: (dialog) => AlertDialog(
        title: const Text('AI BIT closed unexpectedly'),
        content: const Text(
          'A report of what happened was saved. Send it so the cause can be '
          'fixed. It holds only technical details, no history or account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialog);
              share(report);
            },
            child: const Text('Share report'),
          ),
        ],
      ),
    );
  }
}
