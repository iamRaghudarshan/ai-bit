import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'custom_feeds.dart';

/// What happens when a video ends.
enum PlaybackRepeat {
  /// Move on to the queue, or stop.
  off,

  /// Replay the same video forever.
  one,

  /// Loop the whole queue back to the start.
  all,
}

/// Persisted user preferences. Small enough that SharedPreferences beats
/// another SQLite table.
class SettingsService extends ChangeNotifier {
  SettingsService._(this._prefs);

  final SharedPreferences _prefs;

  static const _kTheme = 'theme_mode';
  static const _kQuality = 'preferred_quality';
  static const _kSpeed = 'playback_speed';
  static const _kAudioOnly = 'audio_only';
  static const _kAutoplay = 'autoplay_next';
  static const _kAmbient = 'ambient_mode';
  static const _kBackground = 'background_playback';
  static const _kLockedAudio = 'audio_only_when_locked';
  static const _kRepeat = 'repeat_mode';

  /// Sentinel for "let the player pick the highest available".
  static const autoQuality = 'Auto';

  static Future<SettingsService> load() async {
    final prefs = await SharedPreferences.getInstance();
    await resetLeftoverAudioOnly(prefs);
    await resetRemovedSwitches(prefs);
    return SettingsService._(prefs);
  }

  static const _kRemovedReset = 'removed_switches_reset_2342';

  /// Puts back the defaults of the switches 2.34.2 took off the Settings
  /// screen, once: "Drop video when the screen is off" (on), "Audio only on
  /// mobile data" (off - it played the same stream with the picture covered,
  /// so it saved nothing), "Track data usage" (on), "Learn from what you
  /// watch" (on) and the HD unlock (off). With the row gone, a value left
  /// off its default could never be changed back.
  static Future<void> resetRemovedSwitches(SharedPreferences prefs) async {
    if (prefs.getBool(_kRemovedReset) ?? false) return;
    for (final key in [
      _kLockedAudio,
      _kMobileAudioOnly,
      _kTrackDataUsage,
      _kAdaptiveRanking,
      _kHdUnlock,
    ]) {
      await prefs.remove(key);
    }
    await prefs.setBool(_kRemovedReset, true);
  }

  static const _kAudioOnlyReset = 'audio_only_reset_2334';

  /// Clears an "Audio only" left switched on by an older version, once.
  ///
  /// Up to 2.33.2 the switch on the watch page wrote this permanent setting,
  /// so a single tap meant every video opened as sound only from then on,
  /// with nothing on the player saying why. iPhones kept that through every
  /// TestFlight update — reported as "on iOS a video always opens as audio".
  /// The switch on the player is per-sitting now, so the leftover is cleared
  /// on the first launch of a build carrying this; turning it on again in
  /// Settings is a deliberate choice and is never undone.
  static Future<void> resetLeftoverAudioOnly(SharedPreferences prefs) async {
    if (prefs.getBool(_kAudioOnlyReset) ?? false) return;
    await prefs.setBool(_kAudioOnly, false);
    await prefs.setBool(_kAudioOnlyReset, true);
  }

  ThemeMode get themeMode =>
      ThemeMode.values[_prefs.getInt(_kTheme) ?? ThemeMode.dark.index];
  set themeMode(ThemeMode value) => _write(_kTheme, value.index);

  String get preferredQuality => _prefs.getString(_kQuality) ?? autoQuality;
  set preferredQuality(String value) => _write(_kQuality, value);

  double get playbackSpeed => _prefs.getDouble(_kSpeed) ?? 1.0;
  set playbackSpeed(double value) => _write(_kSpeed, value);

  /// Fetch only the audio track. Saves a lot of data when the app is mostly
  /// used with the screen off.
  bool get audioOnly => _prefs.getBool(_kAudioOnly) ?? false;
  set audioOnly(bool value) => _write(_kAudioOnly, value);

  bool get autoplayNext => _prefs.getBool(_kAutoplay) ?? true;
  set autoplayNext(bool value) => _write(_kAutoplay, value);

  /// YouTube's ambient mode: the video's colours glow around the player in
  /// dark theme. On by default, as there.
  bool get ambientMode => _prefs.getBool(_kAmbient) ?? true;
  set ambientMode(bool value) => _write(_kAmbient, value);

  static const _kKidsMode = 'kids_mode';

  /// Kids mode fills the home feed with kid-friendly content instead of the
  /// usual recommendations. Off by default — the app opens as normal.
  bool get kidsMode => _prefs.getBool(_kKidsMode) ?? false;
  set kidsMode(bool value) => _write(_kKidsMode, value);

  static const _kSponsorBlock = 'sponsorblock';

  /// Auto-skip sponsor and self-promo segments via the SponsorBlock community
  /// database. On by default — it is the natural extension of an ad-free app.
  bool get sponsorBlock => _prefs.getBool(_kSponsorBlock) ?? true;
  set sponsorBlock(bool value) => _write(_kSponsorBlock, value);

  static const _kAmoled = 'amoled_black';

  /// Pure-black backgrounds in dark mode, which switch OLED pixels fully off.
  bool get amoledBlack => _prefs.getBool(_kAmoled) ?? false;
  set amoledBlack(bool value) => _write(_kAmoled, value);

  static const _kAccent = 'accent_color';

  /// Brand accent as an ARGB int. Defaults to the YouTube-ish red.
  int get accentColor => _prefs.getInt(_kAccent) ?? 0xFFFF0033;
  set accentColor(int value) => _write(_kAccent, value);

  /// A new key, so every install moves to the new default once.
  static const _kHdUnlock = 'hd_unlock_v2';

  /// Ask YouTube's own bot check for the token that unlocks HD on every
  /// video (see `attestation_service.dart`).
  ///
  /// OFF by default since 2.34.2. Measured on 20 November 2026, the route
  /// mints its token and still gets no HD (the web clients answer with
  /// server-side streaming only), yet every launch paid for it: the warm-up
  /// downloads YouTube's ~3 MB player script, a solver and a hidden WebView
  /// page — about 3.3 MB measured on the emulator on 2 December 2026, on
  /// every start, for nothing. Reported as "uses more data than YouTube".
  /// The switch stays, so the route can be re-tested when YouTube moves.
  bool get hdUnlock => _prefs.getBool(_kHdUnlock) ?? false;
  set hdUnlock(bool value) => _write(_kHdUnlock, value);

  static const _kDataSaver = 'data_saver';

  /// Minimise data use: always stream the lowest-quality rendition a video
  /// offers, and default new downloads to the smallest size. Off by default.
  ///
  /// On videos that only offer the single 360p combined stream this can go no
  /// lower than 360p — YouTube no longer serves a combined stream beneath it —
  /// but on anything with a fuller ladder it drops to 144p/240p. For the
  /// absolute least data, pair it with Audio only.
  bool get dataSaver => _prefs.getBool(_kDataSaver) ?? false;
  set dataSaver(bool value) => _write(_kDataSaver, value);

  static const _kRememberSpeed = 'remember_speed_per_channel';

  /// Remember the playback speed chosen for each channel, and reapply it the
  /// next time one of that channel's videos plays.
  bool get rememberSpeedPerChannel =>
      _prefs.getBool(_kRememberSpeed) ?? false;
  set rememberSpeedPerChannel(bool value) => _write(_kRememberSpeed, value);

  /// Reads the remembered speed for [channelId], or null if none.
  double? speedForChannel(String channelId) {
    if (!rememberSpeedPerChannel || channelId.isEmpty) return null;
    return _prefs.getDouble('speed_ch_$channelId');
  }

  void setSpeedForChannel(String channelId, double speed) {
    if (channelId.isEmpty) return;
    _prefs.setDouble('speed_ch_$channelId', speed);
  }

  /// When false the player pauses as the app leaves the foreground, matching
  /// stock YouTube behaviour.
  bool get backgroundPlayback => _prefs.getBool(_kBackground) ?? true;
  set backgroundPlayback(bool value) => _write(_kBackground, value);

  /// Switch to the audio-only stream when the app leaves the foreground.
  ///
  /// **This is what makes background playback work at all on iOS**, not a data
  /// optimisation. `better_player_plus` has no background lifecycle handling —
  /// it never detaches the video layer — and iOS suspends an AVPlayer whose
  /// AVPlayerLayer is still attached the moment the app backgrounds. An
  /// audio-only asset has no video layer to suspend, so it keeps playing.
  ///
  /// It also cuts data roughly tenfold, which is a genuine bonus rather than
  /// the point.
  bool get audioOnlyWhenLocked => _prefs.getBool(_kLockedAudio) ?? true;

  set audioOnlyWhenLocked(bool value) => _write(_kLockedAudio, value);

  /// off / one / all.
  PlaybackRepeat get repeatMode =>
      PlaybackRepeat.values[_prefs.getInt(_kRepeat) ?? PlaybackRepeat.off.index];
  set repeatMode(PlaybackRepeat value) => _write(_kRepeat, value.index);

  static const _kAppLock = 'app_lock_enabled';
  static const _kAppLockPin = 'app_lock_pin_hash';
  static const _kAppLockBiometric = 'app_lock_biometric';

  /// Require a PIN or biometric before the app opens.
  bool get appLockEnabled => _prefs.getBool(_kAppLock) ?? false;
  set appLockEnabled(bool value) => _write(_kAppLock, value);

  /// sha256 hex of the unlock PIN; empty means no PIN has been set yet.
  ///
  /// Hashed rather than stored plainly because SharedPreferences is a
  /// world-readable XML file on a rooted device, and people reuse PINs.
  String get appLockPinHash => _prefs.getString(_kAppLockPin) ?? '';
  set appLockPinHash(String value) => _write(_kAppLockPin, value);

  /// Offer fingerprint / Face ID before falling back to the PIN.
  bool get appLockBiometric => _prefs.getBool(_kAppLockBiometric) ?? false;
  set appLockBiometric(bool value) => _write(_kAppLockBiometric, value);

  static const _kIncognito = 'incognito';

  /// Stop recording watch and search history for this session. Persisted so it
  /// survives a restart — leaving it on is a deliberate choice, and silently
  /// resuming recording on next launch would be the surprising behaviour.
  bool get incognito => _prefs.getBool(_kIncognito) ?? false;
  set incognito(bool value) => _write(_kIncognito, value);

  static const _kHistoryRetention = 'history_retention_days';

  /// Auto-delete history older than this many days. 0 means keep forever,
  /// which is the existing behaviour and stays the default.
  int get historyRetentionDays => _prefs.getInt(_kHistoryRetention) ?? 0;
  set historyRetentionDays(int value) => _write(_kHistoryRetention, value);

  static const _kKidsPin = 'kids_pin_hash';
  static const _kKidsLimit = 'kids_daily_limit_minutes';

  /// sha256 hex of the PIN that guards leaving Kids mode; empty means unset,
  /// in which case the toggle is free to flip as it always was.
  String get kidsPinHash => _prefs.getString(_kKidsPin) ?? '';
  set kidsPinHash(String value) => _write(_kKidsPin, value);

  /// Daily watch allowance in Kids mode. 0 means unlimited.
  int get kidsDailyLimitMinutes => _prefs.getInt(_kKidsLimit) ?? 0;
  set kidsDailyLimitMinutes(int value) => _write(_kKidsLimit, value);

  static const _kBatterySaver = 'battery_saver';

  /// Step down quality and drop the video track when the battery runs low.
  bool get batterySaver => _prefs.getBool(_kBatterySaver) ?? false;
  set batterySaver(bool value) => _write(_kBatterySaver, value);

  static const _kFeedPreviews = 'feed_previews';

  /// Play a muted preview of the card you pause on in the feed.
  ///
  /// On by default but gated hard at the call site: only when nothing else is
  /// playing, and only off mobile data unless [feedPreviewsOnMobile] is set.
  /// Unlike YouTube's, a preview here costs a full stream resolve - roughly a
  /// second or two - because there are no pre-generated preview clips to fetch.
  bool get feedPreviews => _prefs.getBool(_kFeedPreviews) ?? true;
  set feedPreviews(bool value) => _write(_kFeedPreviews, value);

  static const _kFeedPreviewsMobile = 'feed_previews_mobile';

  /// Allow those previews on a metered connection too. Off by default: a feed
  /// that quietly streams video while you scroll is an unpleasant way to find
  /// out where your data went.
  bool get feedPreviewsOnMobile =>
      _prefs.getBool(_kFeedPreviewsMobile) ?? false;
  set feedPreviewsOnMobile(bool value) => _write(_kFeedPreviewsMobile, value);

  static const _kAutoPip = 'auto_pip';

  /// iOS only: let the system move the video into Picture in Picture by itself
  /// when the app is left mid-video, instead of waiting for a tap.
  ///
  /// Off by default deliberately. Making this work needs a real AVPlayerLayer
  /// alive during inline playback (see PATCHES.md #17), and neither platform
  /// builds on the machine this was written on - so it ships opt-in until it
  /// has been tried on a device rather than risking the main playback path.
  bool get autoPip => _prefs.getBool(_kAutoPip) ?? false;
  set autoPip(bool value) => _write(_kAutoPip, value);

  static const _kMobileDataSaver = 'mobile_data_saver';
  static const _kMobileAudioOnly = 'mobile_audio_only';

  /// Apply the data saver only while on a metered connection, so Wi-Fi keeps
  /// full quality. Distinct from [dataSaver], which is unconditional.
  bool get mobileDataSaver => _prefs.getBool(_kMobileDataSaver) ?? false;
  set mobileDataSaver(bool value) => _write(_kMobileDataSaver, value);

  /// Play audio only while on mobile data — the cheapest setting there is.
  bool get mobileAudioOnly => _prefs.getBool(_kMobileAudioOnly) ?? false;
  set mobileAudioOnly(bool value) => _write(_kMobileAudioOnly, value);

  static const _kTrackDataUsage = 'track_data_usage';

  /// Record how many bytes each channel cost. On by default: the numbers are
  /// device-local and useless unless they have been collected all along.
  bool get trackDataUsage => _prefs.getBool(_kTrackDataUsage) ?? true;
  set trackDataUsage(bool value) => _write(_kTrackDataUsage, value);

  static const _kCustomFeeds = 'custom_feeds';

  /// Feeds the user described themselves, as JSON. See `custom_feeds.dart`.
  List<CustomFeed> get customFeeds => decodeCustomFeeds(customFeedsRaw);

  /// The stored JSON itself. A `String` compares by value, so a widget can
  /// `select` this and rebuild only when the feeds actually change — the
  /// decoded list is a fresh object on every read and would never compare
  /// equal.
  String get customFeedsRaw => _prefs.getString(_kCustomFeeds) ?? '';

  set customFeeds(List<CustomFeed> value) =>
      _write(_kCustomFeeds, encodeCustomFeeds(value));

  static const _kAskedInterests = 'asked_interests';

  /// Whether the first-run interest prompt has been shown.
  ///
  /// Separate from [interestTopics] being empty, because "I have not been
  /// asked" and "I was asked and chose nothing" are different states and only
  /// the first should produce a prompt. Conflating them would nag somebody who
  /// has already declined, every time they opened the app.
  bool get askedForInterests => _prefs.getBool(_kAskedInterests) ?? false;
  set askedForInterests(bool value) => _write(_kAskedInterests, value);

  static const _kInterests = 'interest_topics';
  static const _kFeedLanguages = 'feed_languages';

  /// Languages the feed should draw videos FROM, as language codes.
  ///
  /// Distinct from [contentLanguage], which is the one language the app asks
  /// YouTube to answer in. This is a list because a feed can legitimately
  /// contain several: Hindi and Tamil and English in one scroll is a normal
  /// thing to want in India, and one setting cannot say it.
  ///
  /// Empty means "whatever YouTube returns", which is the old behaviour.
  List<String> get feedLanguages =>
      _prefs.getStringList(_kFeedLanguages) ?? const [];

  set feedLanguages(List<String> value) {
    _prefs.setStringList(_kFeedLanguages, value);
    notifyListeners();
  }

  static const _kContentLanguage = 'content_language';
  static const _kContentRegion = 'content_region';

  /// Interest ids from `interests.dart`, chosen by the user.
  ///
  /// Empty by default, and empty means "no opinion" rather than "nothing":
  /// the feed falls back to the broad evergreen topics exactly as it did
  /// before. Requiring a choice before the app is usable would be a worse
  /// first launch than a generic feed.
  List<String> get interestTopics =>
      _prefs.getStringList(_kInterests) ?? const [];

  set interestTopics(List<String> value) {
    _prefs.setStringList(_kInterests, value);
    notifyListeners();
  }

  bool get hasInterests => interestTopics.isNotEmpty;

  /// `hl` — what language YouTube should answer in. Empty means the device's.
  ///
  /// Stored empty rather than resolved at write time so that changing the
  /// phone's language changes the feed, instead of pinning whatever it
  /// happened to be on the day the app was installed.
  String get contentLanguage => _prefs.getString(_kContentLanguage) ?? '';
  set contentLanguage(String value) => _write(_kContentLanguage, value);

  /// `gl` — which country's YouTube to ask. Empty means the device's.
  ///
  /// Deliberately separate from [contentLanguage]. They are different
  /// questions: `gl` decides what is popular and what is available, `hl`
  /// decides what the labels say. Somebody in India reading English wants
  /// IN and en, and one combined setting gets that person the wrong feed.
  String get contentRegion => _prefs.getString(_kContentRegion) ?? '';
  set contentRegion(String value) => _write(_kContentRegion, value);

  static const _kAdaptiveRanking = 'adaptive_ranking';
  static const _kRankerWeights = 'ranker_weights';
  static const _kRankerExamples = 'ranker_examples_seen';

  /// Let the recommendations learn from what you actually watch.
  ///
  /// On by default. The learned weights are blended with the hand-tuned ones
  /// and capped at half the decision (see `RankerWeights.blend`), so the worst
  /// case is a feed that is slightly differently wrong rather than one that
  /// has taught itself something absurd from a quiet week.
  bool get adaptiveRanking => _prefs.getBool(_kAdaptiveRanking) ?? true;
  set adaptiveRanking(bool value) => _write(_kAdaptiveRanking, value);

  /// The learned weights as JSON, or empty before anything has been learnt.
  ///
  /// SharedPreferences rather than a table: it is one small object read once
  /// per launch, which is exactly what this file is for, and keeping it out of
  /// the database means clearing history cannot silently reset the model
  /// halfway through a sentence about something else.
  String get rankerWeightsJson => _prefs.getString(_kRankerWeights) ?? '';
  set rankerWeightsJson(String value) => _write(_kRankerWeights, value);

  /// Lifetime count of training examples, which is what decides how far the
  /// learned weights are trusted.
  int get rankerExamplesSeen => _prefs.getInt(_kRankerExamples) ?? 0;
  set rankerExamplesSeen(int value) => _write(_kRankerExamples, value);

  void _write(String key, Object value) {
    switch (value) {
      case final int v:
        _prefs.setInt(key, v);
      case final double v:
        _prefs.setDouble(key, v);
      case final bool v:
        _prefs.setBool(key, v);
      case final String v:
        _prefs.setString(key, v);
    }
    notifyListeners();
  }
}
