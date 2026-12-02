import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_usage_service.dart';
import 'kids_guard.dart';
import 'sound_only_stream.dart';

/// How much data the app has used today, for the small figure on Home.
///
/// On Android this is **measured**: the system's per-app receive counter
/// (`TrafficStats.getUidRxBytes`, read by `MainActivity`), less what the
/// sound-only server handed the player over loopback, which that counter
/// also includes ([SoundOnlyStreams.loopbackBytesServed])
/// counts every byte the app moved - the feed, thumbnails, search, previews,
/// the player, the screen-off sound-only stream - which is what a carrier
/// bill counts too. The counter runs from boot and survives app restarts, so
/// the day's total is the sum of its increases since local midnight; a drop
/// means the phone rebooted and the counter started again from zero.
///
/// iOS has no per-app counter an app may read. There the figure is the
/// bytes AVPlayer reports in its access logs (`AppDelegate.playerBytes`,
/// every item: the player and the feed previews) plus what the sound-only
/// server fetched from googlevideo - real bytes for the video, which is
/// nearly all of it; the feed, search and thumbnails are not included. If
/// the access log reports nothing (it never has a reason to, but it is not
/// documented for progressive files) the stream estimate is shown instead,
/// with [exact] = false and a "≈" on the label.
class TodayUsage extends ChangeNotifier {
  // A private field cannot be a named parameter, and `estimate` reads better
  // at the call site than an initializing formal would allow.
  // ignore: prefer_initializing_formals
  TodayUsage({required DataUsageService estimate}) : _estimate = estimate;

  final DataUsageService _estimate;

  static const _channel = MethodChannel('ai.bit/traffic');
  static const _iosChannel = MethodChannel('ai.bit/remote_commands');
  static const _kDay = 'today_usage_day';
  static const _kBytes = 'today_usage_bytes';
  static const _kLast = 'today_usage_counter';

  /// Bytes used today.
  int get bytes => _bytes;
  int _bytes = 0;

  /// True when [bytes] was measured, false when it is the stream estimate.
  bool get exact => _exact;
  bool _exact = !kIsWeb && Platform.isAndroid;

  /// iOS only: whether the player's access log has ever reported a byte.
  bool _iosMeasured = false;

  Timer? _timer;
  SharedPreferences? _prefs;

  /// [SoundOnlyStreams.loopbackBytesServed] at the last sample. In memory
  /// only: it is a per-process count and starts from zero with the process.
  int _lastLoopback = 0;

  /// Every 15 s: cheap (one counter read), and often enough that the figure
  /// moves while a video plays. It keeps running in the background so a day
  /// of screen-off listening is counted on the day it happened.
  void start() {
    if (kIsWeb) return;
    unawaited(_sample());
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_sample());
    });
  }

  Future<void> _sample() async {
    try {
      final today = KidsGuard.daysSinceEpoch(DateTime.now());
      if (!kIsWeb && Platform.isIOS) {
        await _sampleIos(today);
        return;
      }
      if (!_exact) {
        final estimate = await _estimate.total(days: 1);
        _set(estimate);
        return;
      }
      final counter = await _channel.invokeMethod<int>('appBytes');
      if (counter == null || counter < 0) {
        // No counter on this device: fall back to the estimate for good.
        _exact = false;
        await _sample();
        return;
      }
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final day = prefs.getInt(_kDay);
      final last = prefs.getInt(_kLast);
      var total = day == today ? (prefs.getInt(_kBytes) ?? 0) : 0;
      final loopback = SoundOnlyStreams.loopbackBytesServed;
      final local = loopback - _lastLoopback;
      _lastLoopback = loopback;
      if (last != null) {
        // A smaller reading means the counter restarted (a reboot), so all of
        // it is new.
        final received = counter >= last ? counter - last : counter;
        // Netted over the day, not clamped per sample: the loopback count
        // and the system counter are read a moment apart, so a sample can
        // carry loopback bytes the counter only shows in the next one.
        // Checked on the emulator against `dumpsys netstats` for the app's
        // uid: 10.5 MB here, 10.9 MB there, over the same 90 s.
        total = math.max(0, total + received - local);
      }
      await prefs.setInt(_kDay, today);
      await prefs.setInt(_kBytes, total);
      await prefs.setInt(_kLast, counter);
      _set(total);
    } on MissingPluginException {
      _exact = false;
    } catch (e) {
      // Bookkeeping only; never worth an error on screen. Logged so it is not
      // a silently dead number.
      debugPrint('AI BIT: today usage not read — $e');
    }
  }

  /// The iOS counter: player bytes plus sound-only fetches, both counted
  /// from zero in this process, so a smaller reading than last time means
  /// the app was restarted and all of it is new.
  Future<void> _sampleIos(int today) async {
    final player = await _iosChannel.invokeMethod<int>('playerBytes') ?? 0;
    if (player > 0) _iosMeasured = true;
    if (!_iosMeasured) {
      _exact = false;
      _set(await _estimate.total(days: 1));
      return;
    }
    _exact = true;
    final counter = player + SoundOnlyStreams.networkBytesFetched;
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    final day = prefs.getInt(_kDay);
    final last = prefs.getInt(_kLast);
    var total = day == today ? (prefs.getInt(_kBytes) ?? 0) : 0;
    if (last != null) total += counter >= last ? counter - last : counter;
    await prefs.setInt(_kDay, today);
    await prefs.setInt(_kBytes, total);
    await prefs.setInt(_kLast, counter);
    _set(total);
  }

  void _set(int value) {
    if (value == _bytes) return;
    _bytes = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
