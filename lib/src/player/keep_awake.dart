import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the phone running across the gap between two videos while the
/// screen is off — the native half is `ai.bit/awake` in `MainActivity`
/// (a time-limited partial wake lock plus a Wi-Fi lock) and in `AppDelegate`
/// (a background task).
///
/// Reported as "sometimes it stops playing the next video while the screen
/// is off". The player holds the device awake only while it is playing and
/// lets go the moment a video ends; Android's media service held its own
/// lock for only ten minutes from each video's start, and iOS may suspend an
/// app whose sound has stopped. So after a long video, the phone was free to
/// sleep exactly when the app had to fetch the next video's suggestions,
/// resolve its stream and start it — and it often did.
///
/// Every hold is time-limited natively, so a release that never comes costs
/// minutes of battery, not a night's.
class KeepAwake {
  KeepAwake({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('ai.bit/awake');

  final MethodChannel _channel;
  bool _held = false;

  static bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Whether a hold is in place, as far as this side knows.
  bool get isHeld => _held;

  /// Holds for up to [duration]; calling again while held renews it.
  Future<void> hold([Duration duration = const Duration(minutes: 3)]) async {
    if (!_supported) return;
    _held = true;
    try {
      await _channel.invokeMethod<void>('hold', {'ms': duration.inMilliseconds});
    } on PlatformException catch (e) {
      debugPrint('AI BIT: keep-awake hold refused - $e');
    } on MissingPluginException {
      // An older native half; autoplay runs as it did before.
    }
  }

  Future<void> release() async {
    if (!_supported || !_held) return;
    _held = false;
    try {
      await _channel.invokeMethod<void>('release');
    } on PlatformException catch (e) {
      debugPrint('AI BIT: keep-awake release refused - $e');
    } on MissingPluginException {
      // Same.
    }
  }
}
