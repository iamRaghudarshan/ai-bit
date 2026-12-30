# Local patches to better_player_plus 1.3.4

This is a vendored copy of the published package, not a fork with its own
history. It exists for one reason: the plugin hard-disables the notification and
lock-screen skip buttons on both platforms, and exposes no configuration for
them. `BetterPlayerNotificationConfiguration` carries only a title, author,
image and channel name.

On iOS this could be worked around from outside the plugin, because
`MPRemoteCommandCenter` is a process-wide singleton that the app's own
`AppDelegate` can claim back — see `ios/Runner/AppDelegate.swift`. Android has no
such seam: the notification and the media session are both private to the
plugin, so the source itself has to change.

Re-apply these when upgrading. Every patch is marked `PATCH:` in the source.

## Android — `android/src/main/kotlin/uz/shs/better_player_plus/BetterPlayer.kt`

1. `setUseNextAction(false)` / `setUsePreviousAction(false)` became `true`, plus
   the compact-view variants so the buttons survive the collapsed notification.
2. `setPlayer(ForwardingPlayer(exoPlayer))` became `SkipReportingPlayer`, a new
   private class at the end of the file. The plugin hands ExoPlayer a single
   media item, so it has no next or previous of its own and
   `PlayerNotificationManager` greys the buttons out however they are
   configured. `SkipReportingPlayer` claims both commands as available and
   forwards each tap to Flutter instead of trying to seek.
3. `setAudioAttributes(exoPlayer, true)` passed `handleAudioFocus = false`, so
   ExoPlayer ignored audio focus: an incoming call ducked the audio while the
   video played on underneath and ran past the end of the call. Now `false`, so
   focus is handled and playback pauses and resumes with the call.
4. The media session advertised only `ACTION_SEEK_TO`. It now advertises
   `ACTION_SKIP_TO_NEXT` and `ACTION_SKIP_TO_PREVIOUS` as well, via the new
   `MEDIA_SESSION_ACTIONS` constant — without this the lock screen omits the
   buttons even when the notification shows them.

14. `buildMediaSource` inferred the content type with
   `lastPathSegment.split(".")[1]`, which throws IndexOutOfBoundsException on
   any URL whose last path segment has no dot — and a googlevideo stream URL
   has no file extension. Every progressive (non-HLS) video failed to start on
   Android with "IndexOutOfBoundsException: Index: 1, Size: 1". It now takes the
   text after the final dot when there is one and an empty string otherwise,
   which infers CONTENT_TYPE_OTHER — the correct progressive source. This is
   the Android counterpart of the iOS out-of-band MIME patch.

15. `setupMediaSession` was only called when entering PiP, and the media
   session token was never handed to the PlayerNotificationManager. So during
   ordinary background playback no session existed and the notification was a
   plain, controls-less one — the lock screen showed no play/pause or skip at
   all. `setupPlayerNotification` now creates the session if it does not exist, so
   the refresh handler and event listener have a live session to push playback
   state and metadata into — which is what the system's lock-screen media
   widget binds to. (setMediaSessionToken is not used: media3's overload wants
   a token type MediaSessionCompat does not provide.)

16. The media session's metadata only ever carried the duration — no title,
   channel or artwork. The lock-screen media widget renders those from the
   session metadata, so it showed a bare card or, on some launchers, nothing at
   all. `updateMediaSessionMetadata` now fills in title, channel and duration
   when playback starts and on every state change, and adds the artwork once
   the async image load produces a bitmap. This is what makes the Android lock
   screen match what iOS already shows.

18. Nothing let the host app render this plugin's video anywhere but the
   Flutter texture, so AI BIT's Android floating window could only ever be a
   title and a close button — the one thing users asked it for, the picture,
   was the one thing it could not have. A second ExoPlayer was not an option:
   it would decode the same stream twice and fight the first for audio focus,
   and every stale-notification bug in this project came from assuming a player
   per video. So the video's *output* moves instead. A new public
   `BetterPlayerSurfaceBridge` object holds the current player and exposes
   `hasPlayer()` / `attach(Surface)` / `detach()` / `isAttached()`, backed by
   new `attachExternalSurface` / `detachExternalSurface` / `hasExternalSurface`
   members on `BetterPlayer`; `register(this)` is called from
   `setupVideoPlayer` and `play()`, `unregister(this)` from `dispose()` before
   the player is released.

   Three properties are load-bearing and must survive any edit:

   * The bridge speaks **only** `android.view.Surface` and `Boolean`.
     `BetterPlayer` is `internal` and media3 is `implementation`-scoped in this
     module, so neither is on the app module's compile classpath — exposing one
     would break the *app's* build, not this one's.
   * `attachExternalSurface` never touches the `surface` field. That field is
     Flutter's surface, assigned exactly once in `setupVideoPlayer`; the
     borrowed surface lives in a separate `externalSurface`. Detaching is
     therefore a re-set of something still held, not a reconstruction — which
     is the only reason the handoff is reversible at all.
   * The borrowed surface is **not** released by `dispose()`. It belongs to the
     overlay window, which has its own lifecycle.

   While a surface is attached the Flutter texture stops updating (it holds the
   last decoded frame). That is correct and unavoidable — one decoder, one
   output — and is exactly what system Picture-in-Picture does.

## Dart

5. `VideoEventType` gained `skipToNext` and `skipToPrevious`
   (`lib/src/video_player/video_player_platform_interface.dart`).
6. `method_channel_video_player.dart` parses the two new event names.
7. `video_player.dart` gained `onSkipToNext` / `onSkipToPrevious` callbacks.
   These are one-off signals rather than state, so they cannot ride on `value`
   the way every other event here does.
8. `better_player_event_type.dart` gained matching `BetterPlayerEventType`
   entries, and `better_player_controller.dart` re-posts the callbacks as
   ordinary player events so a host app can listen for them alongside play and
   pause.

11b. `stopOtherUpdateListener` skipped the current player's own time observer
   and then wiped the dictionary, losing the handle without removing it. Each
   observer rewrites the now-playing title and artwork it captured once a
   second, so every video left one running and pressing next changed the lock
   screen only for a stale observer to change it straight back.

## iOS — `ios/.../better_player_plus/Sources/better_player_plus/BetterPlayer.swift`

9. `AVURLAsset` was built with headers only. `AVURLAssetOutOfBandMIMETypeKey` is
   now supplied when the data source carries a `videoExtension`, via a new
   `mimeType(forExtension:)` helper. AVURLAsset otherwise works the format out
   from the path extension, and a googlevideo audio URL has none — so every
   audio-only track failed with "Failed to load video: unknown error" while the
   same URL served fine to any other client. This is what makes the screen-off
   audio swap possible on videos with no HLS ladder. Sources with an extension
   or a recognised type are unaffected.

10. `setDataSource` now refreshes the now-playing info. It was only refreshed
   on an explicit `play` call, and autoplaying the next video starts playback
   inside the plugin without one — so the lock screen kept the previous
   video's title and artwork for the whole of the next one.

11. Now-playing artwork was cached in a dictionary keyed by the player's texture
   id. A host app that keeps one long-lived player — which is how background
   audio survives leaving the watch page — never changes that id, so the first
   video's artwork was cached under it and every later video reused it: the
   lock screen showed the first thumbnail for the rest of the session. It is
   keyed by image URL now, which also means a repeated thumbnail is not
   re-downloaded.

12. `setupPlayerNotification` runs for every data source and built a fresh
   `PlayerNotificationManager`, event listener and one-second refresh handler
   each time while leaving the previous set alive. Their adapters capture the
   title and artwork of the video they were built for, so the old ones kept
   rewriting the notification with the previous video's details, and a handler
   leaked per video. It now disposes the previous set first.

17. PiP could only be started by an explicit call, so swiping home mid-video
   just stopped the picture — the floating window people expect from YouTube
   and Safari never appeared unless they first tapped a button. iOS has a flag
   for this, `canStartPictureInPictureAutomaticallyFromInline`, but it only
   affects a controller that already exists while the video plays inline, and
   this plugin built its `AVPlayerLayer` at the moment PiP was requested —
   after the fact — because Flutter renders video into a texture, not a layer.
   A new `setAutomaticPictureInPicture(_:frame:)` therefore creates the layer
   up front and inserts it BEHIND Flutter's view: iOS refuses automatic PiP for
   a hidden or offscreen layer, but the texture draws over it so nothing
   changes visually. Guarded to iOS 14.2+, torn down on dispose, and left
   opt-in from Dart because it cannot be verified without a real device.


19. Android's Picture in Picture params were built with an aspect ratio only, so
   `setAutoEnterEnabled` — the Android counterpart to iOS's
   `canStartPictureInPictureAutomaticallyFromInline` (#17) — was never set and
   swiping home stopped the picture instead of floating it. A new
   `setAutomaticPictureInPicture` method channel call arms it on the Activity.
   Android 12 (S) and up, where the flag exists; below that an explicit tap
   stays the only way in. Arming touches the Activity rather than entering PiP,
   so it is safe to call on every data source and whenever the setting changes.
   Together with #17 this makes one app-level setting mean the same thing on
   both platforms, through two entirely different mechanisms.


20. The iOS PiP button did nothing at all, for two independent reasons, both
   silent. First, the audio session's **category was never set**: the plugin
   only set `.playback` inside `setMixWithOthers`, which a host app that never
   asks to mix never calls, so everywhere else it merely called
   `setActive(true)` on a session still holding the default `.soloAmbient`.
   `AVPictureInPictureController` refuses to start on a non-`.playback`
   session and reports nothing. `setupPipController` and the plugin's
   `setRemoteCommandsNotificationActive` now set the category explicitly - and
   deliberately without `.mixWithOthers`, which PiP also refuses. Second,
   `usePlayerLayer` started PiP from a fixed `asyncAfter(0.2)`, but
   `startPictureInPicture()` is a silent no-op while
   `isPictureInPicturePossible` is false, and a just-created AVPlayerLayer is
   often not ready that fast. A new `startPictureInPictureWhenPossible` polls
   for up to ~2s and starts the moment iOS says it can. Polling rather than
   KVO on purpose: this plugin has already shipped bugs from observers never
   removed on a player that outlives many videos (#11, #12).


21. `enablePictureInPicture` returned `result(nil)` the instant it was called,
   before PiP had been attempted, so **every** native refusal reached Dart as a
   success and the host app had nothing to show the user. iOS refuses PiP for
   reasons an app cannot inspect - no video track, an audio session it does not
   accept, the user having switched PiP off in Settings - and the plugin's own
   Dart branches (unsupported device, null RenderBox, unsupported platform)
   likewise just logged and fell off the end returning nothing. The whole chain
   now carries a `String?`: nil on success, a short human-readable reason
   otherwise, from the Swift completion up through the platform interface to
   `BetterPlayerController.enablePictureInPicture`. A zero-sized frame is
   rejected immediately rather than after the two-second wait, because a player
   that is not on screen will never be accepted.


22. `usePlayerLayer` wrapped its whole body in an `if let` chain over
   `UIApplication.shared.connectedScenes.first` / `windows.first` with **no
   else**. Two things were wrong. `connectedScenes` is a Set, so `.first` is
   whichever the hash order yields, and `windows.first` is as likely to be a
   keyboard or alert window as the app's own - so the lookup could return the
   wrong root view controller or nil. And when it did fail, execution simply
   fell out of the block: no layer, no PiP, and (after #21) the Flutter result
   never sent, so the caller awaited forever. A dead button with no diagnostic,
   which is exactly how it was reported. The lookup now prefers the
   foreground-active scene and its key window with fallbacks, and every path
   through `usePlayerLayer` calls the completion. The Dart side additionally
   times the call out, so a native path that still forgets to answer degrades
   to a message rather than a hang.


23. The screen wakelock was armed in exactly ONE place - the transition into
   the plugin's fullscreen route, and only when `allowedScreenSleep` was false
   - and released **unconditionally** on the way out, plus again from
   `_BetterPlayerState.dispose()`. Three consequences, all of which reached the
   user as the same sentence, "the screen turns off while I am watching":

   * Inline playback and the Shorts tab never held it at all, because neither
     ever enters that route. Only fullscreen was ever protected.
   * Picture in Picture enters and leaves fullscreen *programmatically* -
     `enablePictureInPicture` calls `enterFullScreen()`, and the pipStop branch
     of `_handleVideoEvent` calls `exitFullScreen()` - so leaving PiP ran the
     unconditional release while the video carried on playing inline. AI BIT
     arms PiP automatically (#17, #19), so this happened with the user touching
     nothing.
   * Nothing ever re-armed it. Being a one-shot on a route change, once any of
     the above dropped it, it stayed dropped for the rest of the video. That is
     the "plays fine, then the screen goes off after a while" report exactly.

   A widget is the wrong owner for a process-wide lock in an app whose whole
   architecture is one player that outlives every widget rendering it. All four
   call sites are removed here and `wakelock_plus` is no longer imported by
   this file; `PlaybackController._syncWakelock` derives the lock from playback
   state instead - playing, with a picture, in the foreground - and re-asserts
   it from the position listener, so it is self-healing rather than one-shot.
   `allowedScreenSleep` is consequently inert in this copy.

24. `setDataSource` discarded the configured HTTP data source factory for any
   URI that was not itself `http`/`https`, replacing it with a bare
   `DefaultDataSource.Factory(context)`. That was correct while a non-HTTP URI
   could only mean a local media file.

   It stopped being correct when AI BIT started generating **DASH manifests**
   to reach anything above 360p. YouTube's player endpoint now returns
   `hlsManifestUrl` for roughly one video in eight (measured November 2026),
   and every other video's HD renditions exist only as separate video-only and
   audio-only tracks. `lib/src/data/dash_manifest.dart` builds a manifest from
   those, writes it to the cache directory, and hands the player a `file://`
   URL — so the **manifest** is local while every **segment** is remote.

   `DefaultDataSource` reaches HTTP through an internal factory of its own, so
   playback worked; but the host app's User-Agent and headers were dropped for
   precisely the requests that carry the video, which is the kind of thing that
   works until YouTube decides it should not. Passing the configured HTTP
   factory as the upstream keeps `file://` resolution — `DefaultDataSource`
   still handles that itself — and restores the headers for everything else.

   No behaviour change for local media playback or for ordinary network
   streams, both of which keep the factory they already had.

25. The ExoPlayer was built without a wake mode, so it held no CPU wake lock
   and no Wi-Fi lock while playing. Reported as "autoplay to the next video
   does not work while the screen is off": with the display dark, the audio
   HAL keeps the device alive only while audio is actually flowing, so the
   silence between one video ending and the next one's first buffered frame
   - a network resolve, a manifest, a few segments - is exactly where the SoC
   is allowed to sleep, and the request that would have started the next
   video never went out. `setWakeMode(C.WAKE_MODE_NETWORK)` is media3's own
   answer: a partial wake lock plus a Wi-Fi lock, held only while
   `playWhenReady` is true and the player is not idle or ended, so it costs
   nothing while paused. The host app already declares `WAKE_LOCK`. The Dart
   side pairs this with skipping the ten-second end-screen countdown when the
   app is backgrounded, because the countdown is a UI affordance and nothing
   holds the device awake across it.

26. `BetterPlayerAsmsUtils.getDataFromUrl` handed every manifest URL to
   `HttpClient`, including the `file://` DASH manifests AI BIT generates.
   `HttpClient` rejects those with an `ArgumentError`, which the method's
   `on Exception` does not catch, so every Short and every generated-HD video
   logged an unhandled exception from `_setupAsmsDataSource`. Found by running
   the release APK on an emulator and reading logcat. Non-HTTP URLs now
   return null up front; the host already knows the ladder it wrote
   (`PlaybackSources.ladder`), and the parser would have read a DASH document
   as HLS anyway.

27. `setupPlayerNotification` created a notification channel only when the
   host passed no channel name. AI BIT passes "AI BIT playback", so the
   `PlayerNotificationManager` posted to a channel id that had never been
   created, and Android 8+ rejected every post (`NotificationService: No
   Channel found ... channelId=AI BIT playback`) — the media notification,
   and with it the shade and lock-screen transport controls, never appeared.
   Background audio was unaffected because the foreground service posts its
   own notification on its own channel. Found on an emulator through logcat.
   The channel is now created, if missing, for whichever name is in use.

28. `BetterPlayerSubtitle` caught only `Exception`. YouTube's WebVTT starts
   with a `Kind:` / `Language:` header block that `_handle3LinesAndMore`
   indexes past the end of, raising a `RangeError` — an `Error` — which
   escaped every catch and lost the whole file: captions selected, none
   shown. The catches are widened so one bad block is skipped, not the
   file. The host also normalises YouTube's files before handing them over
   (`lib/src/core/captions.dart`), which is the actual fix; this is the
   guard behind it.

29. The fullscreen route was pushed with an empty `RouteSettings()`, so the
   host could not tell it from any of its own unnamed pages. AI BIT's
   now-playing bar has to hide over the player's fullscreen but show over a
   channel page opened from the watch page; the route is now named
   `better-player-fullscreen` (`lib/src/core/better_player.dart`).

30. With `autoDetectFullscreenDeviceOrientation` on, `BetterPlayerWithControls`
   sized the fullscreen box to the *video's* aspect ratio, so the picture was
   always letterboxed by the box itself: `BoxFit.cover` and `contain` filled
   the same box identically, and AI BIT's pinch-to-fill
   (`setOverriddenFit(BoxFit.cover)`) changed nothing on a 20:9 phone. The
   fullscreen box now takes the screen's shape and the fit decides — contain
   still letterboxes exactly as before, cover fills — and the host's controls
   span the whole screen as YouTube's do
   (`lib/src/core/better_player_with_controls.dart`). The orientation the
   route asks for is still chosen from the video's ratio in
   `better_player.dart`, unchanged.

31. Both iOS PiP paths (`enablePictureInPicture` and
   `setAutomaticPictureInPicture`) measured the player as
   `localToGlobal(Offset.zero)` plus the untransformed `renderBox.size`.
   AI BIT's player sheet draws the one player under a `Transform.scale` in
   the mini player, so PiP started from there sent a full-width 16:9 rect
   from the mini bar's top, and `usePlayerLayer` laid the video layer over
   the bar and off the bottom of the screen. Both now send
   `MatrixUtils.transformRect(getTransformTo(null), Offset.zero & size)`,
   the box as it really is on screen (`_pipSourceRect` in
   `lib/src/core/better_player_controller.dart`). Identical to the old
   arithmetic for an untransformed player.

32. `setDataSourcePlayerItem` sets `preferredForwardBufferDuration = 60` on
   every item. At the default of 0 AVPlayer chooses, and for a progressive
   MP4 it reads far ahead of the playhead, so on iPhones a video stopped
   early had already cost most of its file, and the screen-off sound-only
   switch (AI BIT `sound_only_stream.dart`) arrived after the picture had
   been downloaded. Reported as "on iPhone data is consuming more even when
   the screen is off". Sixty seconds is the Android `maxBufferMs`.

33. Android `BetterPlayer.kt`: the media session now handles headset, neckband
   and car buttons. Its callback only overrode `onSeekTo`, so `onPlay`,
   `onPause` and `onSkipTo*` were the base class's no-ops. The play and pause
   actions were also missing from `MEDIA_SESSION_ACTIONS`, so the compat key
   handler dropped the press before the callback saw it. A Bluetooth play/pause
   did nothing. Play on an ended video is reported as `skipToNext` and the app
   decides what that means. The session state reads PLAYING while the player
   wants to play but is buffering, so a press while the next video loads pauses
   it. Reported as "when I press play on the neckband it gets stuck".

34. Android: the next video is preloaded, as YouTube's player does.
   `BetterPlayer.preloadNext` wraps the next URL's source in media3's
   `PreloadMediaSource`, which uses this player's `LoadControl`, the bandwidth
   meter singleton, and its own `DefaultTrackSelector` carrying the player's
   parameters. A selector is `init`ed by one owner only, so it cannot be
   shared. The source buffers about 8 s (`PRELOAD_TARGET_US`).
   `setDataSource` adopts it when it is asked for the same URL with no cache,
   DRM or clipping; any other source releases it. Reached through the
   `preloadNext` method call and `VideoPlayerController.preloadNext` in
   `video_player.dart`. AI BIT calls it in the last 30 s of a video and when
   the end-screen countdown starts (`_preloadNext`).

   iOS (`BetterPlayer.swift`, `SwiftBetterPlayerPlugin.swift`): `preloadNext`
   puts the next URL's `AVPlayerItem` in a hidden, muted, paused `AVPlayer`
   with no external playback and `preferredForwardBufferDuration = 8`. That
   loads its playlists and first seconds under the current item's bitrate and
   resolution ceiling. `setDataSourceURL` takes the item out of the hidden
   player and adopts it when the URL matches, the cache is off and there is
   no DRM. An item can belong to only one player at a time.

   Also iOS, same report as #33: `togglePlayPauseCommand` sent "play" while
   playing and "pause" while paused, so a headset button did nothing. It is
   now the right way round. A play from a headset or the lock screen on a
   finished item reports `skipToNext` (`remotePlay`).

35. Android `BetterPlayerForegroundService.kt`: two ways this service could
   kill the app.
   - A `stop()` that landed before `onStartCommand` destroyed a service
     started with `startForegroundService` that had never called
     `startForeground`. Android kills the process for that. It happened when
     the last player was disposed just after a source was set. Such a stop is
     now remembered (`stopRequested`), and the service goes foreground and
     then stops itself.
   - `startForeground` itself is now in a try. On Android 12+ it can throw
     `ForegroundServiceStartNotAllowedException`. Refused, the service stops
     instead of crashing the app.

36. Android `BetterPlayerForegroundService.kt`: `acquireWakeLock` and
   `acquireWifiLock` release the lock they already hold first. They run once
   per video (`onStartCommand`), and each run used to make a new lock and
   lose the old one, which stayed held until its own timeout. The app's
   between-videos hold (`ai.bit/awake` in `MainActivity`) is separate.

## Housekeeping

13. `analysis_options.yaml` included `package:analysis_lints`, which is not a
   dependency of this app and failed `flutter analyze` on a missing include. It
   now includes `flutter_lints`. This is vendored source we do not lint
   ourselves.

`example/` was dropped from the copy; nothing here builds it.
