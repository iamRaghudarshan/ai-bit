import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:workmanager/workmanager.dart';

/// YouTube's per-channel bell.
enum BellLevel { all, personalized, none }

/// One upload in a channel's feed.
class FeedEntry {
  const FeedEntry({
    required this.videoId,
    required this.title,
    required this.published,
    this.isShort = false,
  });
  final String videoId;
  final String title;
  final DateTime published;
  final bool isShort;
}

/// The entries of a channel's public Atom feed
/// (`youtube.com/feeds/videos.xml?channel_id=...`), newest first. About
/// 3.5 KB gzipped for fifteen uploads, which is what makes checking every
/// subscription in the background affordable.
List<FeedEntry> parseChannelFeed(String xml) {
  final out = <FeedEntry>[];
  for (final m in RegExp(r'<entry>([\s\S]*?)</entry>').allMatches(xml)) {
    final e = m.group(1)!;
    final id = RegExp(r'<yt:videoId>([^<]+)</yt:videoId>').firstMatch(e)?.group(1);
    final title = RegExp(r'<title>([^<]*)</title>').firstMatch(e)?.group(1);
    final when = RegExp(r'<published>([^<]+)</published>').firstMatch(e)?.group(1);
    final link = RegExp(r'<link rel="alternate" href="([^"]+)"').firstMatch(e)?.group(1);
    final at = when == null ? null : DateTime.tryParse(when);
    if (id == null || at == null) continue;
    out.add(FeedEntry(
      videoId: id,
      title: _unescape(title ?? ''),
      published: at,
      isShort: link?.contains('/shorts/') ?? false,
    ));
  }
  out.sort((a, b) => b.published.compareTo(a.published));
  return out;
}

String _unescape(String s) => s
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&');

/// Which of [entries] to announce for a channel whose newest announced
/// upload was at [since]. Nothing the first time a channel is seen (null
/// [since]) - a new subscription is not a new upload. All: every new
/// upload, at most three. Personalized: only the newest long video, and not
/// within twelve hours of the last one, which is the "occasional" YouTube
/// describes.
List<FeedEntry> uploadsToAnnounce(
  List<FeedEntry> entries, {
  required BellLevel level,
  required DateTime? since,
  DateTime? lastAnnounced,
  required DateTime now,
}) {
  if (level == BellLevel.none || since == null) return const [];
  // A video posted days before the check is old news, whatever the cursor.
  final fresh = [
    for (final e in entries)
      if (e.published.isAfter(since) &&
          now.difference(e.published) < const Duration(days: 2))
        e,
  ];
  if (level == BellLevel.all) return fresh.take(3).toList();
  if (lastAnnounced != null &&
      now.difference(lastAnnounced) < const Duration(hours: 12)) {
    return const [];
  }
  final long = fresh.where((e) => !e.isShort);
  return long.isEmpty ? const [] : [long.first];
}

/// The bell per channel, the feed cursor, and the background check that
/// posts "Channel uploaded: title" notifications.
class UploadNotifier {
  static const _kLevels = 'bell_levels_v1';
  static const _kSince = 'bell_since_v1';
  static const _kAnnounced = 'bell_announced_v1';
  static const task = 'ai.bit.newUploads';
  static const _channelId = 'new_uploads';

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _pluginReady = false;

  /// A notification tapped: the video id. The app listens and opens it.
  static final tapped = ValueNotifier<String?>(null);

  static Future<Map<String, String>> _map(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final raw = prefs.getString(key);
    if (raw == null) return {};
    try {
      return Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> _save(String key, Map<String, String> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(map));
  }

  /// Personalized unless chosen otherwise, as on YouTube.
  static Future<BellLevel> level(String channelId) async {
    final name = (await _map(_kLevels))[channelId];
    return BellLevel.values.firstWhere(
      (l) => l.name == name,
      orElse: () => BellLevel.personalized,
    );
  }

  static Future<void> setLevel(String channelId, BellLevel level) async {
    final map = await _map(_kLevels);
    map[channelId] = level.name;
    await _save(_kLevels, map);
    // Asked for behind the change, not before it: the pill shows the new
    // bell at once, as YouTube's does, while the system prompt is up.
    if (level != BellLevel.none) unawaited(requestPermission());
  }

  // ------------------------------------------------------------ plumbing

  static Future<void> _initPlugin({bool foreground = false}) async {
    if (_pluginReady) return;
    await _plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: foreground
          ? (r) {
              final id = r.payload;
              debugPrint('AI BIT bell: notification tapped ($id)');
              if (id != null && id.isNotEmpty) tapped.value = id;
            }
          : null,
    );
    _pluginReady = true;
  }

  /// Called once at launch: the notification plugin, a tap that launched the
  /// app, and the periodic background check.
  static Future<void> start() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      await _initPlugin(foreground: true);
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final id = launch?.notificationResponse?.payload;
      if ((launch?.didNotificationLaunchApp ?? false) && id != null) {
        tapped.value = id;
      }
      await Workmanager().initialize(backgroundCheck);
      await Workmanager().registerPeriodicTask(
        task,
        task,
        frequency: const Duration(hours: 2),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
      if (_bellTest) await _queueTestRun();
    } catch (e) {
      debugPrint('AI BIT bell: start failed — $e');
    }
  }

  /// Local test builds only (`--dart-define=AIBIT_BELL_TEST=true`): rewinds
  /// every cursor two days and queues a one-off run of the real background
  /// task, so a notification can be seen without waiting for an upload and
  /// the two-hour period. Compiled out of every CI build.
  static const _bellTest = bool.fromEnvironment('AIBIT_BELL_TEST');

  static Future<void> _queueTestRun() async {
    final subs = await _subscriptions();
    final since = await _map(_kSince);
    final back = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: 2))
        .toIso8601String();
    for (final s in subs) {
      since[s.id] = back;
    }
    await _save(_kSince, since);
    await _save(_kAnnounced, {});
    await Workmanager().registerOneOffTask('$task.test', task);
    debugPrint('AI BIT bell: test run queued for ${subs.length} channels');
  }

  /// Asks for notification permission (Android 13+, iOS) the first time a
  /// bell is turned on, as YouTube does.
  static Future<void> requestPermission() async {
    try {
      await _initPlugin(foreground: true);
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    } catch (e) {
      debugPrint('AI BIT bell: permission request failed — $e');
    }
  }

  /// One pass over every subscription. Runs in the background task, and is
  /// safe to call from the app too.
  static Future<int> checkNow() async {
    await _initPlugin();
    final subs = await _subscriptions();
    if (subs.isEmpty) return 0;
    final levels = await _map(_kLevels);
    final since = await _map(_kSince);
    final announced = await _map(_kAnnounced);
    final client = http.Client();
    final now = DateTime.now().toUtc();
    var posted = 0;
    try {
      for (final sub in subs) {
        final level = BellLevel.values.firstWhere(
          (l) => l.name == levels[sub.id],
          orElse: () => BellLevel.personalized,
        );
        if (level == BellLevel.none) continue;
        List<FeedEntry> entries;
        try {
          final r = await client
              .get(Uri.parse(
                'https://www.youtube.com/feeds/videos.xml?channel_id=${sub.id}',
              ))
              .timeout(const Duration(seconds: 15));
          if (r.statusCode != 200) continue;
          entries = parseChannelFeed(utf8.decode(r.bodyBytes));
        } catch (e) {
          debugPrint('AI BIT bell: feed for ${sub.id} failed — $e');
          continue;
        }
        if (entries.isEmpty) continue;
        final cursor = DateTime.tryParse(since[sub.id] ?? '');
        final last = DateTime.tryParse(announced[sub.id] ?? '');
        final pick = uploadsToAnnounce(
          entries,
          level: level,
          since: cursor,
          lastAnnounced: last,
          now: now,
        );
        since[sub.id] = entries.first.published.toIso8601String();
        for (final e in pick) {
          await _post(sub, e, client);
          posted++;
        }
        if (pick.isNotEmpty) announced[sub.id] = now.toIso8601String();
      }
    } finally {
      client.close();
      await _save(_kSince, since);
      await _save(_kAnnounced, announced);
    }
    return posted;
  }

  static Future<void> _post(
    ({String id, String title, String? avatar}) sub,
    FeedEntry e,
    http.Client client,
  ) async {
    String? thumb;
    String? avatar;
    try {
      final dir = await getTemporaryDirectory();
      final t = await client
          .get(Uri.parse('https://i.ytimg.com/vi/${e.videoId}/mqdefault.jpg'))
          .timeout(const Duration(seconds: 10));
      if (t.statusCode == 200) {
        thumb = '${dir.path}/bell_${e.videoId}.jpg';
        await File(thumb).writeAsBytes(t.bodyBytes);
      }
      if (sub.avatar != null) {
        final a = await client
            .get(Uri.parse(sub.avatar!))
            .timeout(const Duration(seconds: 10));
        if (a.statusCode == 200) {
          avatar = '${dir.path}/bell_avatar_${sub.id}.jpg';
          await File(avatar).writeAsBytes(a.bodyBytes);
        }
      }
    } catch (_) {
      // A notification without pictures still says what was uploaded.
    }
    final text = '${sub.title} uploaded: ${e.title}';
    await _plugin.show(
      e.videoId.hashCode & 0x7fffffff,
      sub.title,
      text,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          'New uploads',
          channelDescription:
              'New videos from channels whose bell is on',
          importance: Importance.defaultImportance,
          icon: 'ic_stat_bell',
          // Its own bundle: without a group Android folds uploads in with
          // the "now playing" notifications, which YouTube keeps apart.
          groupKey: 'ai.bit.new_uploads',
          largeIcon: avatar == null ? null : FilePathAndroidBitmap(avatar),
          styleInformation: thumb == null
              ? BigTextStyleInformation(text)
              : BigPictureStyleInformation(
                  FilePathAndroidBitmap(thumb),
                  contentTitle: sub.title,
                  summaryText: e.title,
                  hideExpandedLargeIcon: true,
                ),
        ),
        iOS: DarwinNotificationDetails(
          attachments: thumb == null
              ? null
              : [DarwinNotificationAttachment(thumb)],
        ),
      ),
      payload: e.videoId,
    );
  }

  /// Subscriptions straight from the app's database, read-only - the
  /// background task has no app around it to ask.
  static Future<List<({String id, String title, String? avatar})>>
  _subscriptions() async {
    try {
      final path = '${await getDatabasesPath()}/ai_bit.db';
      if (!await File(path).exists()) return const [];
      final db = await openDatabase(path, readOnly: true, singleInstance: false);
      try {
        final rows = await db.query(
          'subscriptions',
          columns: ['channel_id', 'title', 'avatar_url'],
        );
        return [
          for (final r in rows)
            (
              id: r['channel_id'] as String,
              title: r['title'] as String,
              avatar: r['avatar_url'] as String?,
            ),
        ];
      } finally {
        await db.close();
      }
    } catch (e) {
      debugPrint('AI BIT bell: subscriptions unreadable — $e');
      return const [];
    }
  }
}

/// The background entry point. Top level and kept from tree shaking, as
/// WorkManager and BGTaskScheduler require.
@pragma('vm:entry-point')
void backgroundCheck() {
  Workmanager().executeTask((name, _) async {
    try {
      final posted = await UploadNotifier.checkNow();
      debugPrint('AI BIT bell: background check posted $posted');
    } catch (e) {
      debugPrint('AI BIT bell: background check failed — $e');
    }
    return true;
  });
}
