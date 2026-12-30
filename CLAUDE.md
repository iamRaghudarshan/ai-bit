# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A personal, ad-free YouTube client in Flutter, targeting iOS and Android. Stream
URLs are resolved directly from YouTube's player endpoint and handed to a native
player — the web player never loads, which is why there are no ads. Personal use
only; it violates YouTube's ToS and must not be published to a store.

## Commands

**Flutter is not on PATH on this machine.** Use the absolute path:

```bash
D:/flutter/bin/flutter.bat analyze          # must be clean before declaring done
D:/flutter/bin/flutter.bat test
D:/flutter/bin/dart.bat run tool/<script>.dart
```

Single test by name:

```bash
D:/flutter/bin/flutter.bat test test/unit_test.dart --plain-name "compactCount"
```

Tests are in two files. `test/unit_test.dart` is pure — no I/O, no device —
covering formatters, the
`VideoBrief` ⇄ SQLite round trip, the "did the video really end" rule, download
target sizing and the media-processor fallback contract, plus the pure helpers
the later waves added — `KidsGuard.daysSinceEpoch`, PIN hashing and its
constant-time compare, `DataUsageService.estimateStreamBytes` and the queue
shuffle's ordering, and the whole recommender. Anything whose answer is only
wrong once a day, or only wrong on a 60fps stream, belongs here: both of those
bugs shipped, and both are now pinned by a test.

`test/db_test.dart` runs the **real SQLite engine** through
`sqflite_common_ffi`, because the one part of this app that had never been
executed anywhere was its SQL — neither platform builds here, so a broken query
would first run on a user's phone. It found three real defects on its first
run, one of which was **an app that would not start**: upgrading from schema v1
created the `downloads` table from the current definition and then ALTERed it
with v7's columns, which threw "duplicate column name" inside `onUpgrade` and
failed the open. `_addColumnIfMissing` guards that shape now, and it should be
used for any future column added to a table an earlier migration may have
created whole. The suite covers every table, the VideoBrief round trip through
all three tables that store one, and a v1-to-current migration. It skips itself
with a reason if sqlite3 cannot be loaded, so a missing system package cannot
block a release.

**Android CAN now be built and run here; iOS cannot.** Corrected 20 November
2026 — an earlier version of this line said the Android SDK was missing. It is
at `C:\Users\Pro-TEAM\AppData\Local\Android\Sdk` (adb, emulator, an
`android-35` x86_64 image), and there is an emulator made for this app,
`AIBitPhone` (leave `SafeNestPhone` to SafeNest):

```bash
C:/Users/Pro-TEAM/AppData/Local/Android/Sdk/emulator/emulator.exe -avd AIBitPhone -no-snapshot -no-boot-anim -gpu swiftshader_indirect
D:/flutter/bin/flutter.bat build apk --release --target-platform android-x64 --build-name 2.33.1-local --build-number 9999
```

The first local build takes ~20 minutes, later ones 2–3. Local release builds
on this PC are signed with the **permanent release key** (below), so they
install over a CI build and vice versa; a machine without `android/key.properties`
falls back to its debug key and needs an uninstall. Release keeps `debugPrint`, so `adb logcat |
grep flutter` shows the app's own log lines. Drive it with `adb shell input`
and read `adb exec-out screencap`. **This is a real end-to-end test and it
found eight defects in one sitting that every unit test and every probe had
missed** — the media notification never posting, Shorts not looping, the
download picker offering capped tracks, a one-tap delete, among them. Run it
before a release. Do not start the emulator with `-no-audio`: the broken audio
HAL then stalls playback and looks like an app bug. iOS still needs Xcode on
macOS and first compiles in CI.

### Releasing

**The known-good stable version is 2.6.1**, marked by the tag `stable-2.6.1`
(iOS build 83; Android the per-ABI split). When the user asks for "stable",
build from that tag — not from `main` unless they ask for latest — and hand
back `app-arm64-v8a-release.apk` (~73MB) and the iOS build number.

**Latest Android build is 2.36.0, build 192; iOS 2.36.0 is build 193**: screen-off autoplay (keep-awake hold between videos, never-started net, sound-only stall -> full stream) and Up next never replaying a song in another version. Published on aibit.srpmshop.online (`065e5570…8468`, `min_supported_build` 192). Untested on a device. Before it: **Android 2.35.9, build 191**: the update check moved to `https://aibit.srpmshop.online/ai-bit-latest.json` (same `dist/` files, served through the `aitrack` tunnel; safenesthub.in still serves them for installs up to 190 — do not remove AI BIT from safenesthub.in until phones have moved). Published `76721e0a…bc1c4`, manifest `url` on the new host, `min_supported_build` 191; no iOS build. Before it: **Android 2.35.8, build 190**: headset buttons (PATCHES #33), next-video preload (#34), the foreground-service crash fix (#35), the stranded-finish watchdog, a 5 s countdown, and the crash recorder (Settings → About → Crash reports). Published `161a7f20…ed6ce` with `min_supported_build` 190. Untested on a device. iOS 2.35.8 is build 189. Its first attempt failed on "job was not acquired" (macOS runner capacity) and the second attempt passed, which was the first compile of the iOS #33/#34 Swift. The safenesthub.in origin was down (502) while publishing; with 0.5 GB of RAM free, the watchdog brought it back. Before it: **Android 2.35.7, build 187** (downloads via IOS_PRODUCER, ladder retry, 30 s resume rule, description timestamps; published `7394b809…919b`, `min_supported_build` 187; untested on a device). iOS 2.35.7 is build 188. Before it: **Android 2.35.6, build 185; iOS 2.35.6, build 186** (the IOS_PRODUCER playback fix, see "Stream resolution"; published `08b4e024…9c11`, `min_supported_build` 185; untested on a device). Before it: **Android 2.35.5, build 184** (same code as 2.35.4, released only to test the forced-update prompt; published `0d755c3b…dc43c`, `min_supported_build` 184; no iOS build). **Before it: Android 2.35.4, build 183; iOS 2.35.4, build 182.**
Published (`be902678…8901`, served copy hashed, `min_supported_build`
183). 2.35.4 is network recovery: time limits on every youtube_explode call
and on resolve(), `resetConnections()` on route change / long background,
and a watchdog that restarts a failed, stuck (30 s) or frozen (20 s)
video by itself. **Built untested at the user's request** — the emulator
could not boot (PC under 2 GB free RAM); the user is testing on the phone.
The live manifest was once found reverted to 2.35.2 / min 0 by something
other than this session; re-check it after publishing.

Previously 2.35.3, build 181; iOS 2.35.3, build 180.
Published (`6013f360…abee`, served copy hashed, `min_supported_build` 181).
2.35.3 is the `installedBuild()` fix — the first build that can be prompted
or forced; not checked on the emulator (it hung, adb daemon failing).
Previously 2.35.2, build 179; iOS 2.35.2, build 178.
Published to `safenesthub.in` (`3c19e596…1ea6`, served copy hashed; CI APK
installed over 2.35.1 on AIBitPhone, history kept, drag to mini player
works). 2.35.2 is drag smoothness (nav bar and player on their own layers,
glow pre-blurred; see `check_sheet_drag.dart`) — measured on the emulator,
not yet felt on a phone. 2.35.1 was Android 177, iOS 176. 2.35.0 (Android 175, iOS 174)
is the YouTube-parity wave below; 2.35.1 makes the ambient glow scroll away
with the page and fade into it (it hung over the list with a hard edge).
Still open from that gap list, deferred by the user: tappable timestamps
in comments/descriptions (easy), HD for most videos (needs SABR). Voice
search with real speech and every iOS path remain untested on a device.

Previously: Android 2.34.4, build 172; iOS 2.34.4, build 173.
Published to `safenesthub.in` (`6b242d4b…087c`, served copy hashed; CI APK
checked on the emulator over existing data). 2.34.4 makes the iPhone's
"today" real bytes: AVPlayer access-log `numberOfBytesTransferred` per item
(`AppDelegate.playerBytes`, loopback sound-only copy excluded) plus
`SoundOnlyStreams.networkBytesFetched`; feed/thumbnails not included; falls
back to the "≈" estimate if the log never reports a byte. Also bills an
unlabelled progressive stream as 360p, not Auto (2.5 Mbps), which had made
2 minutes read 19 MB on an iPhone. The Swift compiled in CI; unverified on
a device.

Previously: Android 2.34.3, build 171; iOS 2.34.3, build 170.
Published to `safenesthub.in` (`493be580…b834`, served copy hashed; CI APK
verified on the emulator over existing data: sound-only on and off, video
playing after unlock). 2.34.3 answers "on iPhone data is consuming more
even when the screen is off": AVPlayer capped at 60 s ahead (PATCHES #32),
sound-only billed as sound in the estimate, and Settings → Data usage shows
what the screen-off switch last did (the only way to see it on an iPhone).
iOS 170 failed once on "job was not acquired" (macOS runner capacity, not
code) and passed on `rerun-failed-jobs`. Unverified on an iPhone.

Previously: Android 2.34.2, build 168; iOS 2.34.2, build 169.
Published to `safenesthub.in` (`0518f316…f2e8`, served copy hashed; CI APK
verified on the emulator over existing data: screen-off sound-only on, BBB
2.1 → 1.6 MB/min in the first off minute, picture back on unlock after
~6-10 s of black on the emulator). 2.34.2 is data: screen-off sound-only
(Android and, untested, iOS), no HD warm-up on launch, 8 s preview buffer,
today's data on Home, Settings trimmed. iOS sound-only, AirPlay check and
background task are unverified on a device.

Previously: Android 2.34.1, build 166; iOS 2.34.1, build 167.
Published to `safenesthub.in` (`fd0b5a4f…7099`, served copy hashed; CI APK
verified on the emulator over existing data). iOS 167 passed on its second
attempt: attempt 1 hit a same-millisecond ordering tie in db_test, fixed on
`main` after the tag (`rowid` tiebreak), so the tag predates that fix. 2.34.1
is search: the response is parsed in a background isolate (results ~1.1s on
the emulator, was 5-6s), the desktop answer's Shorts shelves are merged into
one row after the 2nd result as the phone app lays it out
(`phoneSearchLayout`), and the box + chips hide on scroll down.

2.34.0, build 164 (tag `android-2.34.0`), was published
to `safenesthub.in` (`fd1f7883…0b5a`; served copy hashed; CI APK verified on
the emulator over existing data). **Latest iOS build is 2.34.0, build 165**
(tag `v2.34.0`). 2.34.0 is the YouTube-parity release: one continuous
draggable player sheet with a live mini player (nested content navigator),
YouTube-style search (mixed results, paging, chips, Jan-2026 filters), Home,
player controls, Shorts, Subscriptions/You/channel pages. Tested end to end on
AIBitPhone, which found and fixed: Home not scrolling (chip ensureVisible), a
129dp nav bar band, black feed previews, Shorts-only channels on an empty tab;
plus 18 findings from an adversarially verified code review. iOS-specific
paths (PiP rect, AirPlay) are untested on a device.

2.33.6 (Android 162, iOS 163), published
to `safenesthub.in` (`c7be3f03…09a5`). 2.33.6: the mini player's X now
supersedes the load, upgrade and countdown behind it (closing mid-load used to
play on with no bar); a load waits at most 15s behind another and an attach at
most 15s for ready; cards on screen resolve before the tap (`TapAhead`), the
queue head is warmed. **Built without device testing** — the AIBitPhone
emulator hung on every boot (QEMU hanging threads) from 22 November until the
PC is restarted; retest closing, minimising and many videos on it.

2.33.5 (Android 160, iOS 161), published
to `safenesthub.in` (`e20d5ae1…f8f1`). 2.33.5: a
permanent Audio only left on by the old watch-page switch is reset once
(`SettingsService.resetLeftoverAudioOnly`) — iPhones kept it through
TestFlight updates, so every video opened as sound only. Reproduced on the
emulator with the Settings switch on under 158, then 160 installed over it
opened videos with the picture.

2.33.4 (Android 158, iOS 159), published
to `safenesthub.in` (`868506fd…b17b`). 2.33.4: the
audio-only artwork moved beneath the player controls (its pause button had
been a picture over the Next control, so pausing skipped the video) and a
Show video button; pause, next and Show video retested on build 158 itself.

2.33.3 (Android 156, iOS 157), published
to `safenesthub.in` (`bf9fe477…fc70`). 2.33.3: feed
previews no longer take audio focus (videos that would not start until
minimised), faster start (parallel player requests, bounded probe, thumbnail
while loading), instant session-scoped Audio only, launch-time and forced
updates, and the **first release signed with the permanent key** — installs
before it must uninstall once; verified on the emulator that build 156
installs over a key-signed copy with history and subscriptions intact.

2.33.2 (Android 155, iOS 154): autoplay
follows the video that just ended, led by YouTube's own pick; Up next never
empty (both row shapes, then fallbacks); "Play next" queues; dates with the
relative age in brackets; channel pictures on related rows and in saved
lists (schema v13, upgrade verified on the emulator over real data).

2.33.1 (Android 152, iOS 153) is the first release
tested end to end on the `AIBitPhone` emulator before shipping; it carries
the fixes that testing found — player-filled autoplay queue, media
notification channel, Shorts looping, capped-download picker, app-lock
lockout, captions, menus under the mini player, non-English metadata,
Up next fidelity, preview scrolling — and each was retested on screen.

2.33.0 (Android 151, iOS 149) fixes mid-video starts, lost finishes, the
empty Up-next rail, autoplay (including with the screen off), the duplicate
activity from Share, mixes the home feed, and asks for the high refresh rate.
Android build 150 of the same version failed: `flutter_displaymode` pins
compileSdk 33 and the androidx libraries need 34 — `android/build.gradle.kts`
now raises any plugin below 34 to 36, so **a new plugin with an old
compileSdk is handled; one needing a newer AGP feature is not**. The tag was
moved onto the fix, iOS 149 was left as built.

2.32.0 (Android 148, iOS 147) plays at once and upgrades to HD behind the video, and
opens YouTube links from other apps on Android. 2.31.0 (Android 146, iOS 145)
introduced the HD-unlock route (the token from YouTube's bot check, see
"Stream resolution is the fragile core") and the now-playing bar's close fix,
and was reported within the hour as slow to start, which 2.32.0 answers.
**The HD route is still unverified on a device** — nothing in it can run on
this machine — and Settings → Playback → "Test HD unlock" on the phone is
what settles it; record the result here.

2.30.0 (Android 143, iOS 144) is the last release before the token route.

2.30.0 is the release that made playback *finish*. 2.28.3 had got HD playing
and 2.29.0 had fixed the feed, but both shipped a generated DASH manifest over
tracks YouTube serves for only 60 seconds, so HD died about a minute in — see
"Stream resolution is the fragile core". **Treat 2.28.3 and 2.29.0 as unsound
for playback** even though they are tagged green; the probes that passed under
them were all asking about the start of a stream.

2.28.0 through 2.28.2 are tagged and red or superseded; they exist only because
the toolchain broke under them, so **the version number skipped ahead without
three releases happening**. Check `git tag --sort=-creatordate` and the run
list rather than trusting these lines, which age.

It took two attempts, and the first failure is worth recognising rather than
debugging: the archive built and signed perfectly and then `altool` returned
`FORBIDDEN_ERROR.CONTRACT_NOT_VALID` — "You do not have required contracts to
perform an operation (403)". Nothing to do with the app. It means an **App
Store Connect agreement is awaiting acceptance** by the Account Holder
(Business → Agreements); Apple blocks every upload on the account until it is,
which takes SafeNest down with it. The fix is a minute in a browser, and the
build then passes unchanged.

So when iOS fails at the upload step, read the annotation before touching
code, and **do not re-tag to see what happens** — a macOS runner bills at ten
times the Linux rate and an account-level refusal fails identically every
time. Prefer `POST /actions/runs/<id>/rerun-failed-jobs` over a new tag once
the account side is fixed: it keeps the version name and the build number, so
the retry does not leave iOS one version ahead of Android for the same code.

**A deadline to plan for, not to react to:** every upload now warns that the
app is built with the iOS 26.5 SDK and that from **April 2027** Apple will
require a newer one. That is an SDK/Xcode bump in CI, and it will almost
certainly arrive bundled with the `material_ui` migration — treat the two as
one piece of work rather than discovering either mid-release.


**Android releases are signed with ONE permanent key, from 2.33.3.** Before
that, every CI APK carried the runner's freshly generated debug key, so no
build installed over the previous one ("App not installed") and every update
meant uninstalling — erasing the phone's library — which also made the forced
update screen a dead end. Now `android/app/build.gradle.kts` reads
`android/key.properties` (gitignored); CI writes it from the
`ANDROID_KEYSTORE_B64` / `ANDROID_KEYSTORE_PASSWORD` secrets, refuses to build
without them, and checks the APK's certificate SHA-256 is
`b607441a…7cd8add3` before uploading. The keystore is
`C:/Users/Pro-TEAM/.android/aibit-release.jks` (password in
`aibit-key.properties` beside it), backed up in `D:/AI BIT signing backup/`.
GitHub secrets cannot be read back, so **losing both local copies means every
phone must uninstall again**. Installs from before 2.33.3 have to uninstall
once to move onto this key.

Builds run on GitHub Actions and are triggered by a tag, never by a commit:

```bash
git tag v1.2.3 && git push origin v1.2.3              # iOS -> TestFlight
git tag android-1.2.3 && git push origin android-1.2.3 # APK artifact only
```

The version name comes from the tag with the prefix stripped; the build number
is the Actions run number. `pubspec.yaml` still reads `1.0.0+1` and is not the
source of truth — do not "fix" it. **Identify a build to the user by its build
number**, which is always unique, because several releases can share a version
name. **Never build without the user's explicit approval in that same message**
("build" / "ok build") — not "fix it" or "do it", and not carried over from an
earlier build in the session. **Publishing is a separate, manual step** —
`release.yml` has only an `ios` and an `android` job and no publish step, and
could not have one, because the download site is a tunnel-fronted machine that
CI cannot reach. An approved build therefore means: tag, wait for CI, download
the artifact, and then publish by hand as described below.

**The CI toolchain is PINNED, and a red build annotates its own reason.** Both
jobs asked for `channel: stable`, which floats to whatever Flutter has shipped
by the time a run starts — and on 18 November 2026 a new stable deprecated
`package:flutter/material.dart` in favour of `package:material_ui`, so every
file in the app emitted a `deprecated_member_use` info and `flutter analyze`,
which exits non-zero on infos, failed two releases that had analyzed clean
locally minutes earlier. `flutter-version: "3.47.4"` now matches the local SDK
in both jobs, so "clean locally" means "clean in CI". Bump it deliberately,
together with the local SDK, and treat the `material_ui` migration as its own
piece of work rather than something to discover mid-release.

Analyze, test and both builds run through `.github/scripts/report.sh`, which
repeats a failing command's output as a single workflow **annotation**. That is
not redundant with the log: reading a job log needs a token, annotations on a
public repo do not, so a red build otherwise says only "Process completed with
exit code 1" to anyone working without credentials. It found the deprecation
above on the first run. When you add a step that can fail, wrap it the same
way — and note `.gitattributes` pins `*.sh` to LF, because a CRLF shebang
fails on Linux as "bad interpreter: …^M", which names the shell rather than the
line endings.

Expect a transient APK-build failure now and again: build 139 failed in
`Build the APK` and build 140 of the identical tree passed. Re-tag rather than
hunting it.

That tag-derived version reaches the user in three places, all fed from the
same `--build-name`/`--build-number` CI passes: the Android **launcher label**
is `AI BIT <version>` via a `manifestPlaceholders["appName"]` in
`android/app/build.gradle.kts` (so `android:label="${appName}"` — a local build
with no `--build-name` shows the pubspec's placeholder 1.0.0, which is fine
since locals never ship), a **Version row in Settings → About**, and the
update dialog. `package_info_plus` is the source for both in-app readings.

The Android artifact is **split per ABI** (`--split-per-abi`); the arm64 slice
is `app-arm64-v8a-release.apk` (~73MB, nearly every real phone) and a copy is
also named `app-release.apk`. The artifact bundles all three slices, so its zip
is ~190MB and slow to pull to this PC — download it in the background and hand
the user the arm64 path.

**`gh` is NOT installed on this machine** (an earlier version of this note
said to use `gh run download`). The repo is public, so **run status and job
lists need no auth at all**:

```bash
curl -s "https://api.github.com/repos/iamRaghudarshan/ai-bit/actions/runs?per_page=1&branch=android-2.28.3"
curl -s "https://api.github.com/repos/iamRaghudarshan/ai-bit/actions/runs/<id>/jobs"
```

**Downloading the artifact does need a token**, and one is already configured —
git's credential helper (`credential.helper = store --file=…/.git-credentials-personal`)
holds the PAT that pushes use. Ask git for it through its own interface rather
than reading that file, and do not echo it:

```bash
TOKEN=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill | sed -n 's/^password=//p')
curl -sL -H "Authorization: Bearer $TOKEN" -o out.zip \
  "https://api.github.com/repos/iamRaghudarshan/ai-bit/actions/artifacts/<artifact-id>/zip"
```

**Job logs need that token too, and are 403 without it** — which is why the
workflow annotates its own failures; see below.

Testing on the user's device: their phone (a Xiaomi, Android 12, arm64) can be
driven over adb. There is no adb on PATH here — download standalone
platform-tools into the scratchpad, then `adb push` the APK (Xiaomi blocks
`adb install`) for a manual tap-install, and `adb logcat` to read crashes.
Release strips Dart `debugPrint`, but native (Kotlin/PlayerNotificationManager)
logs still show. Several device-only bugs (R8 launch crash, extensionless-URL
playback crash, lock-screen media session) were found exactly this way.

### Download website and in-app updates

> **22 December 2026: AI BIT is fully separate from SafeNest / safenesthub.in** (owner's
> instruction: "don't depend on safenesthub"). Its own server is `D:/AI BIT host/serve.py`
> (127.0.0.1:8095, serves only `ai-bit*`/`aibit*` from `D:/AI BIT host/files`, Range supported,
> started at logon by `aibit-host.vbs` in the Startup folder). Every AI BIT file was MOVED out of
> SafeNest's `dist/` into `D:/AI BIT host/archive`. **To publish now:** copy the APK and write
> `ai-bit-latest.json` into `D:/AI BIT host/files`; verify via `https://aibit.srpmshop.online`.
> That hostname has its **own tunnel, `aibit`** (id 679550cc…34a4, locally managed): config,
> credentials and the srpmshop.online origin cert are in `D:/AI BIT host/cloudflared/`, started at
> logon by `aibit-tunnel.vbs` in the Startup folder, log `cloudflared/tunnel.log`. Always pass
> `--config` and `--origincert` from that folder: without them cloudflared reads SafeNest's
> `~/.cloudflared/config.yml` and `route dns` points the name at SafeNest's tunnel (it did once).
> Installs at build 190 or below poll safenesthub.in and can no longer update by themselves —
> accepted by the owner; give them the APK by hand. The text below about `dist/` is history.

> **7 December 2026: `safenesthub.in` was SUSPENDED by its registrar** (lifted
> the same morning once the owner verified; if it recurs, this is the shape)
> (HostingRaja / OVI Hosting, "verification hold": the registrant email was
> never verified; name servers moved to `*.verification-hold.suspended-domain.com`
> at 6 Dec 17:00 UTC). While it lasts, no install can fetch the manifest or the
> APK — the update check fails as a network error. Only the owner can clear it.
> Check with `curl https://rdap.org/domain/safenesthub.in` (nameservers), **not**
> by curling the site from this PC, which resolves the domain to 127.0.0.1.
>
> **STATUS, 25 September 2026 — the move is done for new builds. Read this
> before touching updates.**
>
> The host is **`safenesthub.in`**, and it is **this machine**
> (`DESKTOP-6KK3ELO`) — check `$env:COMPUTERNAME` before assuming you need
> remote access, because an earlier note here claimed otherwise and sent two
> sessions looking for a machine they were already sitting at.
>
> It serves `/ai-bit-latest.json`, `/aibit-gate.js` and `/ai-bit-2.25.0.apk`,
> verified through the public domain. An earlier version of this note claimed
> the same thing while all three were in fact 404 — verify with `curl` against
> the real domain rather than trusting this paragraph.
>
> **The files live in `finmate-react/frontend/dist/`, served by the StaticFiles
> mount at `/` in `backend/app/main.py`.** There are NO explicit routes and no
> `finmate-react/aibit/` directory; a previous note described both and neither
> exists. Dropping a file in `dist/` publishes it with no restart, which is the
> whole mechanism — `packaging/build_exe.py` even has `FOREIGN_DIST_PREFIXES =
> ("ai-bit", "aibit")` to keep these files out of a customer's build, which is
> the clearest confirmation that staging them there is intended.
>
> **`npm run build` EMPTIES `dist/`.** That is what deleted the whole download
> site on 25 September, and from a phone it looks like a network fault rather
> than a missing file. After any web rebuild, re-publish the three AI BIT files.
>
> **Every install up to 2.24 still polls `safenest.raghudarshan.online`**,
> which is a genuinely different machine and is NOT reachable from here. It
> still advertises 2.23.0/build 127, so **no existing install can discover
> 2.25.0 on its own** — they need the APK by hand, or that host's manifest
> updated. 2.25.0 and later ask `safenesthub.in`, so this is the last release
> with the gap. Do not retire the old address until installs have moved; that
> is what stranded a SafeNest customer in August.
>
> **The hidden web download link does not exist on the new host.** The served
> storefront (`backend/storefront/index.html`) was redesigned and lost the
> `dl-trigger` dot and the `#aibit-gate` modal; the older `index-classic.html`,
> `index-dark.html` and `index-new.html` still carry both. `aibit-gate.js` is
> published and now reads its download URL from `ai-bit-latest.json` instead of
> hardcoding it — the deployed copy had drifted to three different versions in
> three places — but nothing on the page calls it. Re-adding the markup means
> editing SafeNest's live storefront, so **ask first**.
>
> **To publish a build:** tag → wait for CI → download the `aibit-android`
> artifact → copy the arm64 slice to `dist/ai-bit-<version>.apk` → write
> `dist/ai-bit-latest.json` (`version`, `build` = the Android CI run number,
> `url`, `notes`). No restart. Then verify through the public domain, not
> localhost.

The APK is distributed (no store) from the SafeNest storefront, a *separate*
project at **`D:\AI PRO`** (uvicorn on 127.0.0.1:8080, no `--reload`) behind a
Cloudflare tunnel. **Do not disturb SafeNest** — never restart that server or edit
its mobile app. Its own handover notes are in `D:\AI PRO\finmate-react\CLAUDE.md`
section 14.

Publishing is deliberately **restart-free**: the server mounts the built SPA
directory `finmate-react/frontend/dist/` as StaticFiles at `/`, and that dir is
served live (new files appear without a restart). So the AI BIT files live there:

- `dist/ai-bit-<version>.apk` — the build, served at `/ai-bit-<version>.apk`.
- `dist/ai-bit-latest.json` — `{version, build, url, notes}`; the update manifest.
- `dist/aibit-gate.js` — the download password gate (see below).

The download is reached through a **hidden password-gated link**, not a public
page (the "new website" idea was dropped). A faint dot in the SafeNest `/get`
footer (`backend/storefront/index.html`, read live per request, so editing it
needs no restart) has `class="dl-trigger"`; `aibit-gate.js` binds it to a
password modal. Correct password (**hardcoded `10001`**) triggers the APK
download. The gate is a **same-origin .js file**, not inline, because the
storefront sets CSP `script-src 'self'` — inline scripts and `onclick` are
blocked. Client-side only; not a security boundary.

**To publish a new build:** build (tag as usual) → download the arm64 APK →
`cp` it into `dist/ai-bit-<new>.apk` → bump `dist/ai-bit-latest.json`
(`version`, `build`, `url`). That is all: the gate fetches that same manifest
at page load for its download URL and the version line in the modal, so it
follows the JSON automatically. (Its hardcoded APK path is only a fallback —
worth bumping if editing the file anyway, and any edit to `aibit-gate.js`
also needs the `?v=` bumped on its script tag at the bottom of
`finmate-react/backend/storefront/index.html` (NOT `backend/storefront/`),
because Cloudflare edge-caches `.js` for 4 hours but not HTML.)
All live immediately, no restart. Verify **through the public domain**, not
just localhost. During the move that means BOTH hosts:
`curl https://safenesthub.in/ai-bit-latest.json` (the new one, which new builds
use) and `curl https://safenest.raghudarshan.online/ai-bit-latest.json` (the old
one, which every already-installed copy still polls)
and the new `/ai-bit-<new>.apk`.

**Launch-time update prompt and FORCED updates** (`update_prompt.dart`, from
2.33.3; Android only). Two seconds after launch the app reads the manifest: a
newer build shows a dialog once per build (Later is remembered), and a running
build **below `min_supported_build`** gets a full screen with no way past it
except Download (plus a "Back up my library first" button, since that screen
blocks Settings). **The user wants every Android release forced (4 December
2026): set `min_supported_build` to the new build's number on EVERY publish.**
A minimum above the manifest's own `build` forces nothing, by design.
**None of this worked on any CI build up to 179:** with `--split-per-abi` the
versionCode is `abi * 1000 + build` (arm64 phone 2179, x86_64 emulator 4179),
and the app compared that raw number, so every install thought it was newer
than every release — no prompt, no forced screen, "up to date" on the manual
check. `installedBuild()` in `update_service.dart` takes `% 1000` (tested).
Local tests never saw it because a non-split build's versionCode is the build
itself. So only installs of the first build carrying the fix can be prompted
or forced; everyone before it must be given that one APK by hand. **Installs older than 2.33.3 have none of
this code** and can never be forced; they only learn of updates through the
manual check. Test the screens locally with `--dart-define=AIBIT_UPDATE_URL=
http://127.0.0.1:8765/m.json` plus `adb reverse tcp:8765 tcp:8765` and a
throwaway manifest, never by editing the live one.

In-app: **Settings → About → Check for updates** (`update_service.dart`) fetches
`ai-bit-latest.json`, reads the running build from `package_info_plus`
(`buildNumber` = the CI run number, the real installed build), and offers the
newer one. Android's Download button opens the APK URL via `url_launcher`
(needs the `<queries>` https VIEW intent in the manifest, Android 11+); iOS is
told to update through TestFlight, since it cannot install an APK.

### Diagnostics — run these before debugging playback code

YouTube changes its player endpoints every few months, and that breaks the app
without any code change. These scripts hit live YouTube and isolate whether the
problem is upstream or ours:

```bash
D:/flutter/bin/dart.bat run tool/check_streams.dart [videoId]    # is extraction working?
D:/flutter/bin/dart.bat run tool/check_download.dart [videoId] [--audio]
D:/flutter/bin/dart.bat run tool/check_chunked.dart [videoId]    # does the ranged chunked download complete?
D:/flutter/bin/dart.bat run tool/check_dash.dart [videoId]       # can HD play? (ladder + manifest + real byte ranges)
D:/flutter/bin/dart.bat run tool/check_stream_limits.dart        # does a stream serve the WHOLE video, or just 60s?
D:/flutter/bin/dart.bat run tool/check_hls.dart [videoId] [--ffmpeg=<path>]  # the iOS ladder: sidx, playlists, real decode
D:/flutter/bin/dart.bat run tool/probe_clients.dart              # which API clients still return combined streams
D:/flutter/bin/dart.bat run tool/check_hd_unlock.dart            # the HTTP half of the token route; the rest is Settings → Test HD unlock
D:/flutter/bin/dart.bat run tool/check_related.dart [videoId ...] # is the Up-next rail empty upstream, or only the details scrape?
D:/flutter/bin/dart.bat run tool/check_signed_in.dart <cookies.txt> # does a signed-in session lift the cap? (measured: no)
D:/flutter/bin/dart.bat run tool/check_playback.dart         # what FRACTION of videos play, per platform?
D:/flutter/bin/dart.bat run tool/check_feed_recency.dart      # is the feed's candidate pool actually recent?
D:/flutter/bin/dart.bat run tool/check_home_feed.dart         # the whole ranked feed, by age and by source
D:/flutter/bin/dart.bat run tool/check_takeout.dart <playlists dir> # does the Takeout parser match a real export
D:/flutter/bin/dart.bat run tool/takeout_to_backup.dart <takeout dir> # Takeout -> one importable backup file
D:/flutter/bin/dart.bat run tool/check_sheet_drag.dart <ws-uri>   # what a player-drag frame spends its time on (profile build)
```

**"Not smooth" is measured, not guessed.** Install a profile APK with a
build number above the installed one (`flutter build apk --profile
--build-number 10000`; `flutter run` takes no build number), read the VM
service URL from logcat, `adb forward` its port, open a video, and run
`check_sheet_drag.dart`: it prints one drag frame's paint and layout trees
by render-object type. Frame totals alone (gfxinfo sees nothing — Flutter
draws its own surface — and SurfaceFlinger only counts frames) said "slow"
without saying what; the tree named the navigation bar. A local release
build with `--dart-define=AIBIT_FRAME_LOG=true` logs UI vs raster time per
second. The emulator's raster numbers are its software renderer, not the
app; compare UI-thread time only.

If `check_streams.dart` fails, the fix is usually
`flutter pub upgrade youtube_explode_dart`, not a code change.

**When the report is "it plays and then stops", run `check_stream_limits.dart`
first.** "Does a stream resolve" and "does a stream play to the end" are two
different questions, and for a long time only the first was being asked —
every probe fetched the start of a file, which is exactly the part YouTube
still serves when it has capped the rest. A green `check_streams`,
`check_dash` and `check_playback` were all compatible with a video that died
after sixty seconds.

### Running it

**iOS cannot be built on Windows** — it requires Xcode on macOS. Android needs
an SDK that is not installed here. The only runnable target on this machine is
the browser preview:

```bash
D:/flutter/bin/flutter.bat run -d chrome --web-port 5555
```

## What is built

**Audio only has two strengths.** The watch page's switch is a *session*
override (`PlaybackController.setAudioOnly`): it lasts until the app is left
and returned to — screen off and on, or another app and back — and then the
picture returns by itself. The Settings switch is the permanent default.
Both are instant: audio mode plays the same stream with the picture covered,
so `refreshAudioMode` is a track selection on a ladder and nothing at all on
a progressive stream. It used to call `reloadCurrent`, which blanked the
video for seconds and restarted it, and the watch page wrote the global
setting, so one tap meant sound-only forever — reported as "not switching
back to video when the screen turns on". Data saver uses the same path.

Playback: single long-lived player, background audio, PiP, speed, sleep timer,
captions, an audio-only mode that plays the video stream with the picture
covered, and a screen-off saving mode that steps down the ladder. The player's
settings sit behind a **"⋮ More" overflow** on the watch page — Quality, Speed
and Captions inline, the rest (Sleep, Audio only, Autoplay, Repeat, Queue, PiP,
Cast, Stats, Save, Share) in the sheet — rather than a sideways-scrolling chip
row.

Quality comes from whichever route can serve a whole video, and **both
platforms now reach the same ceiling**: YouTube's own HLS ladder to 2160p where
it still offers one (about one video in eight), a manifest the app builds
itself from the separate tracks where those tracks are not capped — DASH for
ExoPlayer, HLS for AVPlayer — and 360p otherwise. Settings offers the full
ladder as a saved default.

Read "Stream resolution is the fragile core" before touching any of it. That
is where the "HD never plays, it is always 360p" report was answered, and also
where the follow-up — a generated manifest that played for sixty seconds and
then died — is explained. The 360p floor is YouTube's serving cap, not a
missing feature, and offering HD that stops partway through is worse than not
offering it.

Browsing: home feed (ranked against local watch history, searches and
subscriptions — see "Recommendations are two-stage" below — or curated in Kids
mode), Shorts, channel pages (Videos, Shorts, Live, Playlists), comments with
replies, local playlists, subscriptions, queue. A channel's **Playlists tab is
a grid of cards** with the stacked-card edge and the video-count badge, as
YouTube draws it, rather than the row list it was: on a channel with 27
playlists a text list is a wall of near-identical lines where artwork is what
you actually recognise. The count had been null for every playlist — it lives
in the lockup's *thumbnail overlay badge*, not in the metadata rows beside it,
which read "Playlist" and "View full playlist", so a general search for a
number in the lockup would not do. `videoCountFromBadge` is pure and has a test
per shape ("9 videos", "1 video", "1,204 videos", "1.204 Videos", "Playlist").
Playlists are also matched on `contentType` now rather than on an id prefix,
which was both too narrow (it dropped `OLAK5uy_…` album playlists) and too
broad. **Search is not a tab** — it is
the top-bar magnifying glass on Home, opening a focused screen with recent
searches, live completions and combinable filters (YouTube's own layout). The
bottom nav is Home, Shorts, Subscriptions, You.

Watch history is **three tabs — Videos, Shorts, Kids** (`history_page.dart`).
`VideoBrief.isShort` / `isKids` tag each row; `isShort` is set by the Shorts
feed, `isKids` at play time from the current mode. Videos and Shorts exclude
Kids-mode content; the You-page recent shelf shows regular videos only.

Privacy is three settings that people conflate, so keep them distinct. **App
lock** holds a shield over the whole app until a PIN — or the device's
biometric — is accepted (`app_lock_service.dart`, `app_lock_page.dart`, and the
`_AppLockGate` in `main.dart`, which sits in `MaterialApp.builder` so it wraps
the Navigator and covers every pushed route). It raises the shield on `paused`,
not on the way back in, because the recents thumbnail is captured on the way
out and a lock that still lets the task switcher show your watch history is
theatre; the *prompt* then waits for `resumed`, since a biometric sheet raised
while backgrounded comes back as a failure the user never caused. **Incognito**
stops recording — and it skips the *search* history as well as the watch
history, which is not tidiness: recorded queries are what personalise the home
feed, so an incognito search would have surfaced in the recommendations
afterwards. It skips resume positions too, which is the deliberate price of the
mode. **History retention** auto-deletes rows older than N days, run once per
launch from a post-frame callback in `main.dart` so nothing on screen waits for
it; 0 means keep forever and is both the default and the old behaviour.

None of it is a security boundary, and the code says so out loud: the PIN is a
sha256 digest in SharedPreferences, which is a plain XML file that anyone with
root or an adb backup can read — and clear. It is hashed anyway because people
reuse PINs.

Kids mode: a pill toggle in the Home top bar (default off). On, the home feed
and Shorts draw only from curated kid-friendly topics (`_kidsTopics` /
`_kidsShortsTopics` in `yt_repository.dart`) and the category chips hide. It
still only *curates* the content — the app cannot apply YouTube's own age
gating — but the mode itself is now **enforceable**: an optional PIN is asked
for on the way out, and an optional daily allowance stops playback once it is
spent (`kids_guard.dart`, with a countdown bar and a time's-up panel on Home).

Turning Kids mode ON is free; only turning it OFF is guarded, because a child
switching it *on* is not the threat. That asymmetry is a `&&` short-circuit at
**one** write site — `home_page.dart`, inside `_ModeSwitch.onChanged` — and
`grep -rn "kidsMode = " lib/` outside `settings.dart` must keep returning
exactly that one line. A second path into the setter is a second way out of the
mode. All three Kids-PIN asks (leave the mode, remove the PIN, set or change
it) go through the same `AppLockPage.confirmKidsPin`, which returns true when
no PIN is set, so an unset guard blocks nothing.

The same reasoning is why `StorageService.clearAll` deliberately does **not**
clear preferences. Wiping every table and leaving the prefs looks like an
oversight and is not: prefs hold `kidsPinHash` and `appLockPinHash`, so
clearing them would turn "Clear all app data" into the escape hatch from Kids
mode for exactly the person the PIN was meant to stop. Content is device-local
and re-obtainable; the guards are the point.

Shorts smoothness: only the active page watches the player (siblings are a
static thumbnail behind a `RepaintBoundary`), and `YtRepository.prefetch` warms
the stream cache for the next two shorts so a swipe is a cache hit, not a fresh
resolve. True next-video buffering would need more than the one shared player.

Offline: serial download queue with a **per-download quality picker** (the full
144p–1080p AVC ladder with each size, plus 360p combined, audio, MP3),
pause/resume/reorder, ranged chunked transfers, and a storage screen that
measures and clears downloads, cache and history separately — plus a **"Clear
all app data"** full reset.

Added since the 2.6.1 baseline (all in later builds, on `main`): **SponsorBlock**
auto-skip, **backup & restore** of the library to a JSON file
(`backup_service.dart`), an **audio-track / dub-language picker**, a **Data
saver** setting (streams the lowest rendition; reuses the audio-only low-quality
path), per-channel remembered speed, an **A–B loop**, chapter ticks on the seek
bar, a Continue-watching shelf, AMOLED-black + accent-colour theming, and a
channel **Subscribe button + subscriber count** on the watch page. The old
360p *floor* on Data saver and the quality picker is gone with the ceiling —
a generated DASH manifest carries the whole 144p–2160p ladder, so on Android
both ends of the picker are real. On iOS the floor stands on any video YouTube
gives no HLS ladder for, since the 360p progressive stream is then the only
thing AVPlayer can be handed.

**Big screens get a multi-column feed** (2.17.0). `feedColumnsFor(width)` in
`lib/src/ui/widgets/responsive_feed.dart` is the single breakpoint rule — 2
columns from 600dp (Material's tablet boundary; an earlier 640 cutoff left
small portrait tablets on the stretched phone list), 3 from 1000, 4 from 1400 —
and `ResponsiveVideoFeed` wraps it, taking a *list* builder and a *grid*
builder because phone and tablet items are different widgets, not one widget
resized: Home shows `VideoCard`s and Subscriptions/channel tabs show compact
`VideoRow`s, but every surface converges on `VideoCard(inGrid: true)` in the
grid. `FeedSkeleton` follows the same rule so the loading state does not
announce a phone layout and then jump. Phones under 600dp keep the exact
single-column `ListView` they always had; a phone in landscape does cross the
threshold, which matches the real app. Used by Home, Subscriptions and the
channel Videos/Shorts/Live tabs; search results stay rows, as on YouTube.

Also in the later wave, each in the surface it belongs to: Home's category
chips gained a **Subscribed** feed built from the local `subscriptions` table
(newest first, and deliberately taking no refresh token — every other feed
rotates its topic window on pull-to-refresh because it is *assembling* a
selection, but this one has a single correct order, so shifting the window
would only hide the newest upload the user pulled down to find); a **Surprise
me** tile on the You page that opens a random *unwatched* video from those same
channels, random rather than newest so tapping twice is worth doing; **search
and bulk delete** in watch history, the search filtered in SQL per tab rather
than fetched wide and split in Dart; and a queue that can be **shuffled**
reversibly — the pre-shuffle order is kept, so the button is a toggle and not a
one-way door — or **saved as a playlist**.

Data usage (`data_usage_service.dart`, its own screen) bills bytes to the
channel that spent them, and every row is labelled `exact` or `estimated`
because the two are not the same kind of number. Downloads are exact: every
byte passes through our own download manager. Streams cannot be — the native
player opens the googlevideo URL itself, so no Dart code ever sees that
traffic, and what gets stored is watched-duration times an approximate bitrate
for the rendition. A 30% error either way is entirely possible, and
re-buffering, seeking and prefetch are invisible to it. Keep that distinction
on screen: presented as a carrier figure it would simply be wrong, and someone
would eventually reconcile it against a real bill.

Platform: lock-screen and notification transport controls including skip,
AirPlay via the system route picker, call and Bluetooth interruption handling.
Android's lock-screen widget needs the media session to carry title/channel/
artwork metadata, not just duration — see PATCHES.md #15/#16.

Casting is **DLNA/UPnP in pure Dart** (`dlna_client.dart`, `cast_sheet.dart`),
and it is what Chromecast turned into. The Cast SDK was ruled out because it
needs a registered receiver application id and a Google dependency; DLNA asks
nothing of us, since discovery is an SSDP M-SEARCH datagram and control is a
handful of SOAP posts, and nearly every smart TV of the last decade answers it.
The renderer is handed the resolved stream URL, so the same one-URL constraint
as the in-app player applies. **iOS 14+ gates the multicast that discovery
needs behind `com.apple.developer.networking.multicast`**, an entitlement Apple
grants only on request; without it the datagram is silently dropped and a scan
finds nothing. So "no devices found" on an iPhone is very likely the platform
rather than a bug in the client — reproduce on Android before debugging it.
That is also why the cast button does not offer the DLNA sheet on iOS at all:
AirPlay through the system route picker is the answer there.

**Playlists, subscriptions and watch history come in from a Google account
through Takeout, not a sign-in**
(`takeout_import.dart` + `takeout_service.dart`, Library top bar). Takeout is
the one route that reaches *private* playlists without authenticating, which
is why it was chosen over Google Sign-In - the objection to signing in was
never the code, it was putting a real account behind a ToS-violating client.
The parser is deliberately tolerant and pure: Takeout's layout is undocumented
and has shifted between exports, so it prefers the column a `Video ID` header
names and otherwise scans each row for something id-shaped, and a test pins
every shape seen so far (header row, BOM, CRLF, blank lines, no header). The
anchored 11-character id pattern exists to REJECT the timestamp column, which
is the trap. Importing is slow and serial by nature: Takeout stores ids and
nothing else, so every title and duration is its own lookup, and firing them
concurrently gets throttled - the same reason the download queue is serial.
Videos that are deleted, private or region-locked are counted and reported
("40 imported - 3 unavailable") rather than dropped silently. An import
**merges into a playlist of the same name** instead of creating a second one:
the app seeds a playlist called exactly "Watch later" and Takeout exports
`Watch later-videos.csv`, so a plain create would split those videos across two
identically named playlists. That was found by running
`tool/check_takeout.dart` over a real export, which is also the only way these
layouts have ever been confirmed rather than guessed.

**The easiest route is `tool/takeout_to_backup.dart`**, which converts a whole
export into ONE file in the app's own backup format, doing the playlist video
lookups on a desktop instead of on the phone. The user then moves one file and
uses Settings → Import & export → Import library. It sets `reserved: true` on a
playlist named "Watch later", which is what makes restore merge it into the
seeded one rather than creating a duplicate. The in-app Takeout importer still
exists for importing the raw export directly.

**Subscriptions and history need no network at all**, unlike playlists:
`subscriptions.csv` already carries the channel id and title, and
`watch-history.html` carries the video id, title, channel and timestamp - so
those two imports are instant while a playlist import of the same size takes
minutes. Three traps, all found only by running the parser over a real export:
the timestamp's space before AM/PM is U+202F, a NARROW no-break space, so
splitting on `' '` silently fails every row; channel titles carry commas, so a
naive `split(',')` tears them apart (hence `splitCsvLine`); and
`subscriptions.csv` was read as a *playlist* of four videos, because channel
names like "CodingPhase" and "Geekyranjit" are exactly eleven characters of the
same alphabet a video id uses — only the header can tell them apart, which is
what `_foreignHeaders` is for. History import reads a bounded 6 MB prefix and
keeps 500 rows: a real export was 28 MB and 28,000 entries, it is newest-first,
and the history table caps itself anyway, so reading it all would spend a
phone's memory producing rows that are trimmed away. It writes through
`AppDatabase.importWatch`, which takes the REAL watched time — `recordWatch`
stamps `now`, which would collapse years of history onto today.

**YouTube links from other apps open here, on Android** (`incoming_links.dart`,
`MainActivity.kt`, the intent-filters in the manifest). Reported as "some
videos open in the YouTube app": the app had never told Android it could
open a YouTube link, so every tap in WhatsApp or a browser went to YouTube.
Two things to know, both system rules rather than ours. On Android 12+ the
YouTube app's links are *verified*, so a tapped link still opens YouTube
directly until the user turns off its "Open by default" link handling —
AI BIT cannot verify youtube.com and only ever appears in the chooser.
**Share → AI BIT works regardless**, from any app including YouTube itself,
which is why the plain-text SEND filter is the one that matters. iOS cannot
claim another site's `https://` links at all (universal links need a file on
youtube.com), so the YouTube app keeps them there and the Share sheet is the
way in; a share extension is not built. `flutter_deeplinking_enabled` is set
to **false** on purpose: the engine's own handling would push the raw URL as a
named route, which this Navigator-based app cannot serve, so `MainActivity`
hands links over on `ai.bit/incoming` instead — the launch intent through
`initial`, later ones through `onLink`. `youtubeReferenceIn` is pure and
tested: shared text is usually a sentence around a link, and `vnd.youtube:`
carries a bare id. **The activity's `launchMode` is `singleTask`, not the
Flutter template's `singleTop`, and the filters are why.** A share chooser
starts its target without `FLAG_ACTIVITY_NEW_TASK`, so under `singleTop` a
"Share → AI BIT" while the app was already running created a *second*
`MainActivity` inside the sharing app's task — a second Flutter engine,
player, database handle and media session in one process, fighting the first
over audio and the lock screen, which 2.32.0 shipped and which reads as
"nothing works properly". `singleTask` sends every launch to the one instance
through `onNewIntent`. `onCreate` also ignores the launch intent when it is
being replayed from Recents or after process death, or the shared video would
reopen over whatever the user was doing.

**The YouTube-parity wave of 3 December 2026** (after 2.34.4), each probed
live before it was built:

- **Offline** (`widgets/offline_view.dart`): "You're offline / Check your
  connection", Retry and Go to downloads on an empty Home, Shorts,
  Subscriptions or search; a dark "No connection" strip above the bar that
  turns green "Back online"; empty pages reload on reconnect
  (`ReloadOnReconnect`). Driven by `NetworkService.isOnline`.
- **Hashtags** (`core/hashtags.dart`, `widgets/hashtag_text.dart`): blue and
  tappable in descriptions, comments and Shorts captions; open a search.
- **Playlist box on the watch page** (`widgets/playlist_panel.dart`): Next,
  "Playlist · 3/20", the list, Loop (playlist → video → off) and Shuffle.
  `WatchPage.openQueue(playlistTitle:)` carries a `PlaylistContext`; a video
  outside the list drops it. A looped playlist restarts at its first video.
- **Ambient mode** (dark theme, on by default, More sheet): a blurred copy
  of the *thumbnail* behind the player — the native texture's frames cannot
  be read, so not the live frames YouTube samples.
- **Screen-off sound only on YouTube's HLS ladder**: its master has
  separate `TYPE=AUDIO` playlists (48 kb/s HE-AAC, 128 kb/s) that serve to
  the end (`tool/check_hls_audio.dart`); `hlsSoundOnlyUri` picks the
  cheapest. Generated DASH/HLS still drops to its lowest rung.
- **Channel Posts tab** (`widgets/channel_posts.dart`): the browse endpoint
  answers anonymously (`tool/check_channel_posts.dart`); shown only when the
  header lists `posts`. About was already a sheet off the header — which is
  where YouTube's phone app has it — so an earlier "About returns nothing"
  line here was stale.
- **Live chat, read-only** (`data/live_chat_client.dart`,
  `widgets/live_chat.dart`): `next` → `liveChatRenderer` continuation →
  `live_chat/get_live_chat`, polled at YouTube's `timeoutMs`. Replaces the
  comments teaser on a live stream. `tool/check_live_chat.dart <liveId>`
  (find a live id from `youtube.com/@channel/live`'s canonical link).
- **Voice search** (`widgets/voice_search.dart`, `speech_to_text`): mic
  beside the search box. RECORD_AUDIO + the RecognitionService query on
  Android; NSMicrophone/NSSpeechRecognition purpose strings, checked by the
  release workflow.
- **New-upload notifications** (`data/upload_notifier.dart`): the bell on
  the Subscribed pill (All / Personalized default / None). WorkManager
  (Android) / BGTaskScheduler (iOS, `ai.bit.newUploads`, registered in
  `AppDelegate`) every 2 h reads each channel's public Atom feed
  (`feeds/videos.xml`, ~3.5 KB gzipped) and posts with the thumbnail; a tap
  opens the video through `_openIncomingLink`. Nothing is announced for a
  channel seen the first time. Needs core-library desugaring
  (`build.gradle.kts`).
- **Tested on AIBitPhone, 3 December 2026** (local build): offline page,
  bar and auto-reload; Shorts promoted from standby (first frame 322 ms
  after the swipe settled, one player started and one idle); ambient glow;
  bell sheet and permission prompt; voice sheet (Listening… / Didn't hear
  that — the emulator has no speech); live chat box and Top chat; HLS
  sound-only on Rick Astley (0.58 MB in a screen-off minute, picture back
  on unlock); Posts tab; playlist box with Loop and Shuffle; hashtag → search.
  New-upload notification **posted and tapped** (opens the video) by the
  real background task, via a local build with
  `--dart-define=AIBIT_BELL_TEST=true`, which rewinds the cursors two days
  and queues a one-off run (WorkManager will not force periodic work
  early). **Not seen:** real speech recognised; anything on iOS.
- **Shorts standby player**: the next Short is loaded paused in a second
  `BetterPlayerController` (no notification, volume 0) and promoted on the
  swipe (`prepareShortStandby`, the promotion branch in `_attach`). The
  one-player rule still holds for long-form; never give the standby a
  notification.

Deliberately absent, with reasons: Google Sign-In (declined; would put a real
account behind a ToS-violating client - see Takeout above for how playlists
arrive instead), the Google Cast SDK (needs a registered
receiver id — DLNA replaced it, above), sending live chat (needs an
account), and pasting non-YouTube links — Instagram
and the rest serve a login wall to anonymous clients, so there is nothing to
extract.

**Not publishable.** Guideline 5.2.2 forbids exactly this, and repeated
submissions risk the developer account. TestFlight internal testing and
sideloaded APKs are the distribution model. **Stable baseline is 2.6.1**, tag
`stable-2.6.1` — build from it when the user asks for "stable".

## Architecture

### Stream resolution is the fragile core

**11 December 2026: videos stopped playing, and IOS_PRODUCER is the fix.**
YouTube stopped returning the 360p progressive stream for most videos (only
evergreen ones like dQw4w9WgXcQ kept it), the IOS/ANDROID adaptive tracks
still stop at ~60 s, ANDROID 20.10.38 and ANDROID_VR began answering "Sign
in to confirm you're not a bot" — so `check_playback.dart` showed 4/6 videos
with nothing playable. `IOS_PRODUCER` 0.147.945 (yt-dlp added it 2026.11.23)
returns an `hlsManifestUrl` to 1080p for every video tried, and its last
segment is served with a plain User-Agent: it is first in
`player_client.dart`'s `_clients` so its ladder wins. IOS/ANDROID were bumped
to yt-dlp's 21.26.4 / 21.26.364. `tool/check_player_client.dart` runs the
app's own client and fetches each ladder's LAST segment — 8/8 on this PC.
YouTube also refuses single requests at random (the same client is OK on
the next try), so `_retryLadderClient` asks IOS_PRODUCER twice more when
nothing startable came back. Downloads go through youtube_explode with a
custom `_iosProducer` `YoutubeApiClient` first in `_clientChain`; with no
combined file, "360p" is the 360p AVC track joined to AAC
(`tool/check_download.dart` fetches whole files and checks exact sizes).
When playback breaks again, read yt-dlp's `INNERTUBE_CLIENTS`
(`yt_dlp/extractor/youtube/_base.py`) for the current client set.

`lib/src/data/yt_repository.dart` wraps `youtube_explode_dart`. The player
takes exactly **one URL**, so a *combined* video+audio stream is the only thing
it can be handed directly — and YouTube has retired all of those above the
legacy 360p MP4, which only the Android-family clients still return. Everything
above 360p therefore has to arrive as a **manifest**, and `resolve()` tries
them in this order:

1. **`hlsManifestUrl`** from the player endpoint (`player_client.dart`).
   Adaptive, already muxed, up to 2160p, the only thing that plays a live
   stream at all — and, crucially, the only route above 360p that serves a
   whole video. See the serving cap below.
2. **A manifest the app builds itself** from `adaptiveFormats` — DASH for
   ExoPlayer (`dash_manifest.dart`), HLS for AVPlayer (`hls_manifest.dart`) —
   but **only when those tracks are not capped**.
3. **The 360p progressive MP4.**
4. **Audio only**, flagged via `PlaybackSources.videoUnavailable` so the UI can
   say so. An earlier version returned audio on the first client that had it,
   which silently played every video as audio.

**Why (2) exists: `hlsManifestUrl` mostly stopped coming back.** Measured in
November 2026 across clients and video ages, the player endpoint returns it for
roughly **one video in eight** — it used to be every video. Everything else
fell straight through to 360p, which is exactly the "HD never plays, it is
always 360p" that was reported. The same responses still carry plain,
unciphered `adaptiveFormats` URLs up to 2160p; they are just video-only and
audio-only tracks rather than one stream.

**An earlier version of this file said getting HD "would require a different
engine (`media_kit`/libmpv) that cannot do native iOS PiP". That was wrong.**
ExoPlayer plays separate tracks together natively given a DASH manifest, and
the vendored plugin already wires `DashMediaSource` to the `dash` format hint —
so this needed no new engine and no new native code. `dash_manifest.dart`
builds the XML from `adaptiveFormats`, `_writeDashManifest` drops it in the
cache directory, and the player is handed a `file://` URL: the manifest is
local, every segment is fetched from googlevideo. Verify with
`dart run tool/check_dash.dart`, which checks the ladder, the XML, and that
googlevideo really honours the byte ranges the manifest claims — the last of
those cannot be established by reading the code.

Things in there worth not undoing:

- **Every `&` in a stream URL is escaped.** A googlevideo URL is twenty-odd
  query parameters joined by `&`; one raw ampersand makes the document
  malformed, and the video then does not play *at all*, which looks nothing
  like an escaping bug from the outside.
- **AV1 is excluded.** It is the codec most likely to fall to a software
  decoder on a mid-range phone, where 4K does not decode in real time and
  playback stutters rather than looking better — and ExoPlayer would pick it.
  VP9 is hardware-decoded essentially everywhere and still reaches 2160p. Same
  "playable beats bigger" rule as `_downloadableVideos` preferring AVC.
- **One AdaptationSet per codec family.** A set is the unit ExoPlayer adapts
  within and it can only switch between renditions one decoder handles.
- **Null rather than a half-manifest** when there is not both a video and an
  audio track. A silent HD video is worse than the 360p it replaced.
- **The ladder comes from `PlaybackSources.ladder`, not from the player.**
  `better_player`'s ASMS `parse` hands *every* manifest to its HLS parser
  whatever the format, so a DASH source populates no track list. It does not
  need to: the app wrote the manifest and therefore knows the ladder. Quality
  switching still works because `setTrack` is only `setMaxVideoSize` on
  ExoPlayer's track selector and never looks at the manifest.

**A generated manifest is only ever handed to the player when the tracks
behind it serve the WHOLE video, and that check is the most important thing in
`resolve()`.**

YouTube serves a byte-range `adaptiveFormats` URL for only the **first ~60
seconds** unless the request carries a proof-of-origin token. Past that offset
every range comes back `403`. Measured with `tool/check_stream_limits.dart` on
19 November 2026: the cut lands at 60s of media on a 5-minute video, 60s on a
10-minute one and 62s on a 16-minute one — so it is keyed to **playback
position**, not to bytes, not to elapsed time, and not to this machine's
address. It applies to the `IOS` and `ANDROID` clients alike and to the URLs
`youtube_explode_dart` produces after deciphering. The progressive 360p stream
is **not** capped, and neither are the segments of a YouTube-issued HLS ladder
(verified on the same machine in the same minute, which is what rules out IP
reputation as the cause).

This is the defect behind "no videos are playing properly", and it is worth
understanding because of how thoroughly it hid. A generated manifest made the
whole ladder available and playback *looked* fixed: everything cheap to check —
the manifest, the ladder, the init range, the index range — lives in the first
few kilobytes of the file and is served perfectly. `check_dash` passed.
`check_playback` passed. The video then stops about a minute in, which on a
phone reads as a buffering fault or a bad connection rather than as a
resolution bug. **The HD route was strictly worse than the 360p one it
replaced**, because 360p plays to the end.

So `_adaptiveTracksPlayThroughout` asks for **two bytes from the end of the
file** before choosing a generated manifest, and anything it cannot establish —
no `clen`, a timeout, a network error — counts as capped. Measured rather than
hardcoded on purpose: a constant would have to be revisited every time YouTube
moves, whereas this keeps HD working for the videos that genuinely serve in
full, and starts using the full ladder again the moment a token exists or the
policy changes. A clip under 40 seconds skips the probe, since it cannot reach
the cap — which is what keeps HD on Shorts, where it is both safe and most
worth having.

**iOS now generates HLS, and the old note here was too pessimistic.** It said
that generating HLS "would mean parsing each track's `sidx` box to emit
byte-range segment lists — possible, not done". It is done:
`hls_manifest.dart` parses the `sidx` and writes the fragment offsets out as
`#EXT-X-BYTERANGE` segments, which AVPlayer has played since iOS 10. So the
ceiling on iOS is no longer a platform fact; it is the same serving cap Android
faces. Three things about that file:

- **AVC and AAC only**, which is narrower than the DASH manifest on purpose.
  ExoPlayer decodes VP9 in hardware essentially everywhere; AVPlayer decodes it
  nowhere, so a VP9 variant in an iOS playlist is not a lower rung but a broken
  one. YouTube offers `avc1` to 1080p, so that is the iOS ceiling.
- **The `sidx` anchor is the one thing that cannot fail loudly.** Offsets are
  relative to the byte *after* the box, so the absolute position is
  `indexStart + box length + first_offset`. Get it wrong and the ranges are
  still valid HTTP requests — googlevideo answers `206` with bytes that simply
  are not a fragment, and the only symptom is a video that will not start.
  `tool/check_hls.dart` pins it by arithmetic rather than by eye: every URL
  carries `clen`, so the last fragment must end *exactly* there.
- **Playlists are served over loopback** (`hls_server.dart`), not from a
  `file://` URL. ExoPlayer reads a local DASH manifest happily; AVPlayer's
  handling of a local `.m3u8` is inconsistent across iOS versions, and an
  in-app HTTP server is what apps doing this settle on. No media passes through
  it — the playlists name googlevideo directly, so AVPlayer fetches every byte
  itself. A VOD playlist is read once at open, so the server is not in the path
  of background playback.

**`PlaybackSources.fallbackUrl` is the safety net under both generated
manifests.** Re-resolving is the wrong recovery for a manifest this app wrote:
it would rebuild the same document from the same tracks and fail identically.
`fallbackUrl` carries the progressive stream from the same response — a
genuinely different route, and one the cap does not apply to — so a manifest
that turns out to be unplayable on a device costs the viewer some resolution
instead of the rest of the video.

**What this means for quality, plainly.** Above 360p now requires either a
YouTube-issued HLS ladder (about one video in eight) or a clip short enough to
sit inside the cap. Everything else plays at 360p, full length, on both
platforms.

**Every account-less way around it has been measured and none works.** This is
worth writing down because each one looks promising from the outside:

- **Other clients.** ANDROID_VR is the client yt-dlp falls back to precisely
  because it has not needed a token, and it refuses this app: "Sign in to
  confirm you're not a bot". So do ANDROID_MUSIC, IOS_MUSIC, IOS_UNPLUGGED,
  ANDROID_UNPLUGGED and VISIONOS. TVHTML5, WEB and MWEB answer "The page needs
  to be reloaded", which is the token demand wearing a friendlier sentence.
- **Sending a `visitorData`.** The obvious reading of LOGIN_REQUIRED is that
  the request is missing a session id, and it is not: with a real 452-character
  visitorData from youtube.com's own page config, every one of the above still
  refuses. It made TVHTML5 *worse* — from LOGIN_REQUIRED to the token demand —
  which says the id was accepted and the token was then found missing.
  `tool/check_visitor_clients.dart` is that experiment, kept so the question
  can be re-asked in one command rather than re-reasoned.
- **The `youtube_explode_dart` chain**, whose URLs are capped identically after
  deciphering.

- **A signed-in session.** Measured on 19 November 2026 with a real
  browser session (`tool/check_signed_in.dart`, which takes a Netscape
  `cookies.txt` and prints cookie *names* only). The account is accepted and
  the token is then demanded anyway: WEB goes from refused to OK but answers
  with **server-side ABR** — 40 formats and not one URL — so using it would
  mean implementing YouTube's streaming session protocol rather than fetching
  byte ranges; IOS and ANDROID ignore the cookies outright (identical capped
  result with and without them) and 400 the auth header; TVHTML5, the client
  yt-dlp pairs with cookies, moves from LOGIN_REQUIRED to "The page needs to
  be reloaded", which is the token demand wearing a different sentence. A
  login screen would therefore cost a Google account and buy no HD, which is
  why there is no sign-in feature despite it having been asked for.

So the only route left is a **proof-of-origin token**, and it is built:
`lib/src/data/attestation/`. It is the route NewPipe and yt-dlp use. A hidden
WebView (`web_runtime.dart`, never on screen, loaded with youtube.com as its
base URL) runs Google's BotGuard — `Waa/Create`, the interpreter it names, a
snapshot, `Waa/GenerateIT`, then the minter the VM exposes, bound to an
anonymous `visitorData` — which is `runtime_page.dart`. Only *web*-client
tokens can be minted that way, so the same page also runs yt-dlp's `ejs`
solver (pinned by hash, the release `youtube_explode_dart` carries) for the
web client's `signatureCipher` and `n` challenges, since `youtube_explode_dart`
can only run that solver through Deno on a desktop. `web_formats.dart` is the
pure part — which challenges a response needs, assembling the URL, stamping
`pot` — and is unit-tested; `attestation_service.dart` mints, caches the
session for the integrity token's lifetime (six hours at most, in memory and
in prefs), and keeps a human-readable `status`.

`resolve()` tries it **only after the ordinary tracks prove capped, and
never before playback starts.** The first version ran it inline and was
reported within the hour as "videos take more time to load": a bot check, a
player request and a challenge solve are seconds, and every capped video sat
on a spinner for them. Now the progressive stream plays at once and the route
runs behind it as `PlaybackSources.upgrade`, a *function* the controller
(`_followUpgrade`) calls and waits on — a function and not a future, because
`prefetch` resolves the next two Shorts ahead of a swipe and an eager future
had every one of them minting and probing for a video nobody had opened; one
call shares the attempt, and a failed attempt is forgotten so the next open
can retry once the pause lapses rather than being pinned to 360p for the
stream cache's two hours. When it completes with HD sources that have been
proved to play to the end, the player is rebuilt at the current position —
the same rebuild an audio-only toggle does — and only if the viewer is still
on that video, not offline, not in audio mode, nothing has replaced the
sources meanwhile, **and the video is not in its last thirty seconds or
already on the end screen** (`upgradeWorthwhile`, tested). That last guard
came from 2.32.0 being reported as "videos end by themselves and autoplay
does not work": an upgrade landing near the end rebuilt the player, which
cancelled the autoplay countdown, and the real finish that followed was then
suppressed as the rebuild's teardown noise — so the video sat on its last
frame with nothing after it. The rebuild (`reloadCurrent`) also no longer
nulls `_current` while it runs: with the current video gone for the length of
a load, the watch page's "is the player on my video" checks failed and an
up-next list that finished loading in that window was never handed to the
queue. It passes `rebuild: true` instead, which skips the "same video, just
resume" shortcut and records nothing; a finish that landed inside the guard
window is recovered when the guard lifts, and the saved quality is re-applied
to the new source, which the guard had also been suppressing. YouTube itself
starts low and steps up. The route walks
WEB → MWEB → TVHTML5 (a client answering with server-side ABR and no URLs is
skipped, not failed) and puts the result through **the same
`_adaptiveTracksPlayThroughout` probe** before building a manifest from it.
The token is supposed to lift the cap; "supposed to" is not a reason to skip
the measurement, and this is the one assertion that cannot pass for the wrong
reason. Three bounds keep a broken route cheap: the token, solver and player
build are warmed at launch (`warmUpHd`, four seconds after the first frame,
so the first video pays one player request rather than a bot check); a
failure that is not about one video — no token, or every web client refusing
the token — **pauses the route for ten minutes** rather than letting every
capped video rediscover it; and an upgrade has a sixty-second budget, after
which the viewer simply stays at 360p. Everything about it is optional — no
session, no WebView, the switch off, any failure — and resolution then stops
where it did before.

**OFF BY DEFAULT since 2.34.2** (`hd_unlock_v2`): it yields no HD (below)
but its launch warm-up cost ~3.3 MB on every start (player script + solver +
WebView), measured 2 December 2026 when "uses more data than YouTube" was
reported. Audio-only adaptive tracks are capped too (~75-85s, added to
`check_stream_limits.dart`), so screen-off playback cannot switch to audio
the way YouTube's app does: the 360p progressive file is the only
full-length stream for ~7 videos in 8. Feed previews buffer 8s, not 60s.

**Screen-off sound-only, from 2.34.2 (Android)** (`sound_only_stream.dart`):
8 s after the app goes to the background while playing a progressive video
(and at once for an autoplayed one), the player is switched to a loopback
copy of the same 360p MP4 whose `moov` has the picture `trak` renamed
`free` (same size, so no offset moves); only the sound chunks are fetched by
byte range, the rest is zeros made locally. Screen on swaps the real URL
back at the same position. Measured: sound is 7-59% of the file
(`tool/check_audio_extract.dart`); on the emulator Big Buck Bunny went
2.1 → ~1 MB/min. Three traps, each measured: googlevideo 401s a burst of
small ranges (requests are spaced 125 ms; `check_sound_only.dart --pace`);
it answers HTTP/1.1 ranges with `Connection: close`, so each ~6 KB chunk paid
a ~6 KB TLS handshake — fetches go through Cronet (HTTP/2, `cronet_http`,
Play Services) and fall back to dart:io; and ExoPlayer's first (prepare)
connection was left streaming, fetching sound for nobody — a newer request
supersedes older responses. A playback failure on the copy marks the video
refused and recovery plays the full stream. **iOS is wired too, untested
on a device**: NSURLSession via `cupertino_http` for HTTP/2, no request
superseding (AVPlayer reads several ranges at once), a UIKit background task
held across the switch (`beginBackgroundTask` on `ai.bit/remote_commands`)
so iOS does not suspend the app while the sound is paused, and no switch
while AirPlay is the route or auto-PiP is on. Either platform declines a
video where sound + per-request overhead exceeds 70% of the file (a talk
with a still picture over HTTP/1.1 would cost more than the file).

**RESULT, measured on the emulator on 20 November 2026: the browser half
works and the route still yields no HD.** The hidden WebView mints a token in
about four seconds and the solver loads, but with that accepted token WEB and
MWEB answer with **server-side streaming only — formats and no URLs** — and
TVHTML5 with "The page needs to be reloaded". With no URL there is nothing to
probe or build a manifest from. The route now pauses for six hours when every
client answers that way, rather than spending three player requests on each
video. HD from here means implementing YouTube's server-side streaming
protocol (SABR/UMP), which is a separate project, not a fix. Every step logs
as `AI BIT HD:` / `AI BIT runtime:` in logcat, so re-checking takes one video.

The original note, kept for the method: The HTTP half can run on this machine:
`tool/check_hd_unlock.dart` checks the player-build discovery, the visitor
id, that the web clients accept the request *shape* (expected answer: a token
demand, not a 400), and the solver modules' hashes. The rest is verified on
the phone through **Settings → Playback → "Test HD unlock"**, which mints a
fresh token, runs the chain on a ten-minute video and prints each step —
including the end-of-file probe — so a failure names its step. A failure in
the desktop probe means the player endpoint moved; a failure only on the
phone means the attestation did. Two traps already met: a token that is not
valid base64 is answered **HTTP 400 INVALID_ARGUMENT** (it is a protobuf
bytes field), which looks like "the route is dead" and is not; and
`iframe_api` names different player builds on consecutive requests, which is
normal.

Expect it to break every few months, as it does for every client that uses
it. Re-run `tool/check_hd_unlock.dart`, then the phone test, before touching
code; and re-run `check_stream_limits.dart`, `check_visitor_clients.dart` and
`check_signed_in.dart` before concluding any cheaper route has opened.

`_clientChain` is ordered by which clients actually yield combined streams. Do
not reorder it from first principles; re-measure with `probe_clients.dart`.

**The player clients return different things, so `fetch()` MERGES them rather
than picking one** (`PlayerStreams.merge`). Measured on one ordinary video, the
same day:

```
ios      formats=0  adaptive=19     <- no progressive stream at all
android  formats=1  adaptive=26     <- has the 360p progressive
```

This is where the DASH work broke iOS, and it is worth understanding because
the shape recurs. `hasVideo` had to start counting adaptive tracks — they are
what DASH is built from. The moment it did, the `ios` response satisfied
`hasVideo` on adaptive tracks alone, won the single `partial` slot, and the
`android` response carrying **the only stream an iPhone can play** was thrown
away. Android never noticed, because it rebuilds the picture from those
adaptive tracks. On iOS it left nothing, and every video with no HLS — about
seven in eight — became "Could not find a playable stream". It shipped in
2.28.3 and was reported as "no videos are playing properly".

Two lessons, both general: a platform that silently has fewer options will fail
on a change that looks universal, and `tool/check_playback.dart` exists now to
answer "what fraction of videos play, **per platform**" — a question neither
`check_streams` nor `check_dash` asked, which is why both stayed green.
`adaptiveFormats` is the one field taken whole from a single response rather
than merged, because a DASH manifest has to describe one coherent set of
tracks.

**YouTube writes ages two ways and reading only one is invisible.** The browse
endpoint spells it out — "3 days ago" — but the `next` endpoint's related
lists abbreviate: `17y ago`, `9mo ago`, `5d ago`. The parser only understood
the spelled-out form, so every related video returned null, the ranker read
null as "age unknown" and scored it at the deliberately generous 0.5 midpoint,
and **the strongest candidate source in the app was entirely exempt from
freshness** — a seventeen-year-old music video scored fresher than a
two-month-old one. `parseRelativeAgeSeconds` now reads both, `mo` is tested
before `m` (or nine months becomes nine minutes), and the abbreviated form
requires a following "ago" so an ISO timestamp still returns null. There is one
implementation now; `YtRepository.uploadAgeSeconds` delegates to it instead of
keeping the second copy that a comment claimed was identical.

**The outgoing player's ticks were being saved under the incoming video's
id.** Reported as "some videos start from in between" and, for a shorter next
video, "it ends by itself". `_play` moves `_current` to the new video and then
awaits the resolve — a network round-trip plus the eight-second end-of-file
probe — before `_attach` swaps the native source. For those seconds the old
player is still playing and its listener is still attached, so
`_onValueChanged` kept writing *its* position, and `_persistPosition` read
`_current` — the new video — and saved it there. `recordWatch` had just
created the row, so the update landed, `resumePosition` returned the old
video's offset, and the new one opened at it; shorter than the offset, it
opened at its end and finished at once. `_awaitingSource` is true from the
moment `_current` moves until the listener is re-attached to the new source,
and the listener drops every tick while it is. Not new to 2.32.0 — the
window simply grew with the probe until it was hit routinely — and the same
ticks were charging the old video's watch time and data to the new one.

**The Up-next rail is fetched independently of the details scrape.**
`videoDetails` is `youtube_explode_dart`'s `videos.get`, which scrapes the
HTML watch page; a bot-check or consent interstitial on the phone's address
breaks it outright. The watch page used to await it *before* asking for
related videos, and swallowed the failure with a bare `catch (_)`, so one
refused HTML page showed "No suggestions available" while the `next`
endpoint the rail actually needs was answering twenty rows — and since the
autoplay queue is filled from the rail, autoplay died with it. The two
requests now run together and fail separately, the personalisation step has
its own try so a ranking or database fault costs the ordering rather than the
rows, and every swallowed error is logged. `tool/check_related.dart` runs
both steps and names the one that failed.

**The player fills its own autoplay queue.** It used to be filled only by
the watch page once its up-next list loaded, and a page left before that —
minimised to the mini player, home, the phone locked — dropped the result
with the widget, so the queue stayed empty and the video just ended. 2.33.0
was reported for exactly that. `_fillQueueIfEmpty` fetches the video's own
related list after every load (not for Shorts, not over a queue a playlist
supplied), ranks it as the page does (raw in Kids mode), and is retried once
at the finish if the queue is still empty. The watch page still replaces it
with its own list when open.

**Autoplay picks each next video from the video that just ended.** Reported
after 2.33.1 as "with the screen off the next video is fully different":
`playNext` carried the rest of the queue over, so every later video came from
the *first* video's suggestions and the chain drifted — with the screen on the
watch page masked it by replacing the queue per video. A *suggested* queue
(`_queueIsSuggested`) is now rebuilt from each new video's own suggestions,
falling back to the old list only if that fetch fails; a playlist or a queue
the user built is followed in order, and the watch page no longer overwrites
one with suggestions. Each suggestion list is led by **YouTube's own autoplay
pick** (`playerOverlayAutoplayRenderer` in the same `next` response), which is
chosen separately from the related rows and stays on subject — after a TED
talk it is another TED talk, where the first related row can be anything
popular. `tool/check_autoplay_chain.dart` walks six hops to show it.
"Play next" now queues after the current video instead of playing at once.

**Up next never repeats a song in another upload** (`titleCore` /
`sameTitle` / `isVariantTitle` in `recommender.dart`, tested).
`check_autoplay_chain.dart` showed YouTube's anonymous autoplay walking
Official Video → 7-minute version → Extended Mix of one song, because only
ids were compared. The same song as the one playing sinks 8 places, one from
earlier in the sitting 5; a remix/extended/compilation after an original 1.5;
a 20-minute-plus video after a short song 1. The probe prints whether the app
agrees with YouTube's own pick (`autoplayPickFor`) at each hop.

**Between two videos with the screen off, the app holds the phone awake
itself** (`keep_awake.dart`, `ai.bit/awake` in `MainActivity` and
`AppDelegate`). The player's lock drops at the end of a video and the media
service's expired ten minutes into each video, so after long videos a dark
phone slept through the next video's fetch — "autoplay sometimes stops". The
hold starts in the last 30 s of a backgrounded video (which also fills an
empty queue then), is time-limited natively (3 min), and is released once the
next video is playing; a finish with nothing queued retries three times
under it. PATCHES #36 stops the service leaking a lock per video.
Two nets after the switch: a screen-off autoplay start that sits PAUSED
near 0 s for 10 s gets play() once, then a restart
(`backgroundStartAction`, tested) — the old watchdog only knew loading and
buffering; and an automatic restart while the sound-only copy is active
marks the video refused, so the retry plays the full stream instead of
stalling on the same copy.

**Autoplay with the screen off needs the player to hold the device awake.**
The vendored ExoPlayer was built with no wake mode, so between one video
ending and the next one's first buffered frame — a resolve, a manifest, a few
segments of silence — a phone with its display dark was free to sleep, and
the next request never went out. PATCHES.md #25 sets `WAKE_MODE_NETWORK`
(partial wake lock plus Wi-Fi lock, held only while playing). The ten-second
end-screen countdown is also skipped while the app is backgrounded: it is a
UI affordance, and nothing held the device awake across it.

**Smoothness, the cheap half.** `main()` asks for the panel's highest refresh
rate (`flutter_displaymode`): Xiaomi and other skins keep a Flutter app at
60Hz on a 90/120Hz screen unless it asks, and YouTube asks. The player sheet's
drag moves prebuilt children through one `AnimationController` instead of
`setState` on the whole page per pointer move, and nothing fades the video
texture with an `Opacity` (a saveLayer per frame) — only the page and the mini
bar beside it fade, each through its own `FadeTransition`. Home `select`s the two
settings it reads instead of watching every setter; the audio-mode blur is
its own layer on a small source; the Shorts source swap waits 250ms so it
lands after the page snap. The remaining gap — YouTube pre-buffers the next
Short in a second player — is architectural and not attempted.

**The home feed caps any one source at half of every prefix.** The
subscription prior, channel affinity and the watched-channel source all
reward the same known channels, so `check_home_feed.dart` showed 17 of the
top 20 as subscription uploads in one block with co-watch discovery after it.
`_maxSourceShare` (tested) keeps the mix — measured after: 10 subscription, 9
co-watch, 1 interest, interleaved — and yields when other sources run dry.

**Start time: nothing slow sits in front of the first frame.** `resolve()`
used to make three round trips in a row before the player got a URL — the ios
player request, the android one, then the end-of-file probe — and the probe
alone had an 8 s timeout, so on a weak signal a tap could wait that long
("sometimes takes long to start"). The player clients are now asked together
(`_fetchParallel`; once one answers with something startable the other gets
1.5 s more), and when a progressive stream exists the probe gets 1.5 s
(`_inlineProbeBudget`) — unanswered, the video starts at 360p and the upgrade
settles the question behind playback, switching to HD if it was a yes.
`tool/check_start_time.dart` measures it (on this PC 500 → 230 ms; a phone's
round trips are several times longer). The watch page shows the thumbnail
under the spinner while loading and keeps the surface up during an in-place
rebuild (`isRebuilding`), so an HD switch no longer blanks the video.

**A failed stream retries itself once.** "Sometimes a video just fails" had no
pattern because it has several causes with one cure: a googlevideo URL carries
an expiry stamp, can be refused after a network change, and the generated DASH
manifest it points at lives in a cache directory the OS may reclaim at any
moment. All of them arrive as one opaque platform exception.
`PlaybackController._recoverFromFailure` re-resolves with `force: true`
(skipping the stream cache, since handing back the same dead URL is the one
certain way to fail twice) and resumes at the saved position. Once per video —
`_recoveredVideoId` — so a genuinely broken stream reports instead of looping,
and a deliberate reopen earns a fresh attempt. Offline files are excluded: a
download that fails is really broken, and re-resolving cannot mend it.

### One player for the whole app

`lib/src/player/playback_controller.dart` owns a single long-lived
`BetterPlayerController`. Screens attach a render surface to it; they never own
it. This is what lets audio survive leaving the watch page.

Background playback needs three things aligned, and removing any one breaks it:

1. `ios/Runner/Info.plist` declares `UIBackgroundModes: [audio]` — without it
   iOS suspends AVPlayer on background and PiP refuses to start.
2. The player config sets `handleLifecycle: false`, `autoDispose: false`, and a
   no-op `playerVisibilityChangedBehavior`.
3. The data source sets `showNotification: true`. In `better_player` a visible
   notification means "the host app manages playback", which disables its
   remaining automatic pause paths.

`autoDispose: false` matters specifically because `BetterPlayer`'s widget
`dispose()` calls `controller.dispose()` unconditionally; the flag makes that a
no-op so popping the watch page does not tear down the native player.

Playback always prefers a completed download over the network — see
`_offlineFile()`.

### Floating the video out of the app

"Keep playing while I use another app" is one sentence with two completely
different implementations, and `lib/src/player/floating_player.dart` holds both
behind `FloatingPlayer.isSupported`.

**Android** gets a real overlay window: `SYSTEM_ALERT_WINDOW` plus a foreground
service holding a view in the `WindowManager` at `TYPE_APPLICATION_OVERLAY`,
driven over the `ai.bit/floating_player` channel. Until the latest wave that
window could only ever be a title and a close button, because nothing let the
host app render the plugin's video anywhere but the Flutter texture. It now
shows the real picture, and it does so by **moving the one ExoPlayer's output
surface** — not by starting a second player. A second decoder would decode the
same stream twice and fight the first for audio focus, and every stale
notification bug in this project came from assuming a player per video.
`BetterPlayerSurfaceBridge` (PATCHES.md #18) is the seam, and it speaks **only**
`android.view.Surface` and `Boolean` on purpose: `BetterPlayer` is `internal`
and media3 is `implementation`-scoped in the plugin module, so putting either
type in the signature would break the *app's* build, not the plugin's.

The handoff is reversible for exactly one reason, and it is the property to
preserve through any edit here: `attachExternalSurface` never writes to the
`surface` field. That field is Flutter's, assigned once in `setupVideoPlayer`;
the borrowed surface lives in a separate `externalSurface`. Detaching is
therefore a re-set of a field still held, not a reconstruction. Restore fires
from three independent places — `surfaceDestroyed`, the first line of
`onDestroy`, and a Dart-side lifecycle observer that stops the overlay on
`resumed` — because a user who comes back through the launcher instead of
tapping the bubble must still get the picture back.

The in-app surface goes blank while the overlay is up. One decoder has one
output; system PiP behaves identically and the audio never stops. That is the
intended behaviour, not the bug to fix.

The foreground service can be *refused* rather than merely fail: Android 14
requires a `foregroundServiceType`, and a `mediaPlayback` service is only
allowed to start while something is actually playing. So both Dart and Kotlin
gate on playback being active, `startInForeground` returns a boolean, and a
failure reports over the channel and then calls `stopSelf()`. That `stopSelf`
is not tidying up — it is what cancels the `ForegroundServiceDidNotStartInTime`
watchdog `startForegroundService` armed, so a soft refusal does not become a
crash five seconds later.

**iOS cannot have an app-drawn overlay at all, and it is not worth
re-attempting.** A third-party app has no window level above another app's —
`UIWindowLevel` is per-application and the sandbox simply has no such thing —
and an app that found a way would be rejected for it. Picture-in-Picture is
Apple's deliberate answer to the same need, so `isSupported` is false on iOS
and the pop-out button falls back to
`PlaybackController.enterPictureInPicture()` rather than pretending there is an
overlay to ask for.

New in this wave and **opt-in**: iOS can now enter PiP *automatically* when the
app is left mid-video, which is what people expect from YouTube and Safari.
`canStartPictureInPictureAutomaticallyFromInline` only affects a controller
that already exists while the video plays inline, and the plugin built its
`AVPlayerLayer` at the moment PiP was requested — after the fact — because
Flutter renders video into a texture, not a layer. PATCHES.md #17 therefore
creates the layer up front and inserts it *behind* Flutter's view: iOS refuses
automatic PiP for a hidden or offscreen layer, but the texture draws over it so
nothing changes on screen. Guarded to iOS 14.2+ and left off by default,
because it touches the main playback path and cannot be verified here.

### The services `main.dart` hangs off the tree

Everything below is constructed once in `main.dart` and handed down by
provider, each taking its dependencies by injection the way `DownloadManager`
and `PlaybackController` always have — so there is still exactly one
`AppDatabase` and one `SettingsService` for the whole app, and a test can hand
any of them a throwaway database.

- `app_lock_service.dart` — hashes and verifies the PIN, and raises the
  biometric prompt. Every biometric unhappy path (cancelled, no sensor, nothing
  enrolled, plugin missing on the web target) collapses to `false` rather than
  an exception, because the caller's only sensible reaction to all of them is
  the same one — fall back to the PIN — and collapsing keeps that decision in
  one place instead of spreading platform error codes through the UI. It is
  logged, not silently swallowed.
- `kids_guard.dart` — today's Kids-mode watch seconds and whether the allowance
  is spent, upserting one `kids_usage` row per day. A session that crosses
  midnight re-reads the new day's row mid-flight, so a child watching at
  11:58pm is not still blocked the next morning.
- `data_usage_service.dart` — the per-channel byte accounting described above.
- `network_service.dart` — whether the active transport is cellular, so "mobile
  data saver" and "audio only on mobile data" can tell Wi-Fi from a metered
  connection. Not inferable from Dart alone, which is why `connectivity_plus`
  is a dependency.
- `battery_service.dart` — charge level, so battery saver can step quality down
  before the phone dies rather than after. `isLow` excludes charging on
  purpose: a phone on a charger at 15% is filling up, and degrading playback
  there is pure annoyance.
- `dlna_client.dart` — casting, above.

`NetworkService` and `BatteryService` both subscribe in `start()` and **must**
cancel in `dispose()`, or the stream and poll timer outlive the notifier and
keep firing into a disposed object.

**`KidsGuard.daysSinceEpoch` keys on the LOCAL calendar day, and both new
tables bucket through it.** It re-reads the local y/m/d as a UTC instant before
dividing by a day. Dividing the raw local timestamp instead — the obvious
version — rolls the day over at local midnight *minus the UTC offset*, so in
IST (+5:30) a child's allowance would reset at 5:30am and every evening would
be charged to the following day. `DataUsageService` borrows the same function
rather than reimplementing it, because the two tables must bucket identically
and a trap that is invisible until midnight is worth solving exactly once.

### better_player_plus is vendored, not a pub dependency

`third_party/better_player_plus` is a patched copy of 1.3.4, wired in through a
path dependency. The published plugin hard-disables the notification and
lock-screen skip buttons on both platforms and offers no setting for them.

iOS is fixed from outside the plugin — `ios/Runner/AppDelegate.swift` reclaims
`MPRemoteCommandCenter`, which is a process-wide singleton, and re-arms the
commands after every video because the plugin resets them on each
`setupDataSource`. Android has no equivalent seam, so the plugin source itself
carries the change.

`third_party/better_player_plus/PATCHES.md` lists every edit, and each one is
marked `PATCH:` in the source. Re-apply them when upgrading; `flutter pub
upgrade` will not.

### Downloads

`lib/src/data/download_manager.dart` runs a **serial** queue; YouTube throttles
concurrent downloads from a single manifest. A failed or cancelled transfer
deletes its partial file rather than leaving a truncated video that half-plays.
Anything caught mid-transfer at startup is marked failed by `restore()` so it is
retried deliberately. Downloads can be **paused/resumed/reordered** (pause ends
the active transfer through a private `_PauseSignal` so the catch path keeps the
partial file instead of failing it; resume re-fetches from the start).

**Transfers are pulled in bounded ranged chunks, not one open request** —
`YtRepository._rangedDownload` requests ~8 MB at a time with a per-chunk timeout
and retry-from-where-it-stopped. A single sustained googlevideo request gets
throttled to nothing after the first burst, which surfaced on-device as
"download stalled — no data received" and a dead transfer; the chunking keeps
each request short enough to run at full speed. Verify with
`tool/check_chunked.dart`. The manager's stall watchdog is 120s so it only fires
when the transfer is genuinely dead, not mid-retry.

### HD downloads need two files joined

`lib/src/data/media_processor.dart` defines `MediaProcessor` — an interface, so
the ~70-100 MB FFmpeg dependency stays replaceable. `FfmpegMediaProcessor` is
the real one, `UnavailableMediaProcessor` declines everything, and
`DownloadManager` takes one by injection and never names FFmpeg itself.
Implementations must not throw: a transfer that already completed is worth
keeping even when post-processing fails. YouTube retired combined streams
above 360p, so anything HD is a video-only track plus a separate audio track:
`downloadTarget(hd: true)` returns both, the manager fetches them in turn, and
the muxer copies them into one MP4 without re-encoding. A failed join keeps the
video-only file rather than discarding a finished transfer.

**HD downloads prefer H.264/AVC** (`_downloadableVideos`): YouTube serves 1440p
and 2160p ONLY as AV1, which Apple's Photos and AVPlayer reject on most iPhones
— a 4K download saved and then failed with `GalException NOT_SUPPORTED_FORMAT`
and would not play. Preferring AVC caps HD at a universally compatible 1080p
(AV1 only when a video offers nothing else). Same "playable beats bigger" rule
as `_bestPlayableAudio` uses for Opus. The picker offers the full 144p–1080p
AVC ladder plus the 360p combined stream. Per-height codecs re-checked live with
a throwaway probe; `avc1` exists up to 1080p, `av01` only above.

MP3 is the one real re-encode — YouTube serves AAC, so the conversion is a
genuine quality loss and exists only for players that refuse `.m4a`. Both are
off by default; both are no-ops where the native library is unavailable, and
downloads fall back to the 360p combined file.

### Recommendations are two-stage, like the real thing

`lib/src/data/recommender.dart` is a local reimplementation of the shape
described in Covington, Adams & Sargin, *Deep Neural Networks for YouTube
Recommendations* (RecSys '16): **candidate generation** pulls a few hundred
plausible videos from every source the app can reach, then **ranking** scores
that much smaller set. `YtRepository.homeFeed` does the first stage;
`recommender.dart` is the second and is **pure** — no I/O, no network, `now` is
always passed in — so every rule in it is pinned by a test.

Before this, the feed had no ranking at all. Sources were round-robined by
`_interleave` and shown in the order they were assembled, so a video's position
was decided by *which source fetched it*, nothing more. Four specific
consequences, each of which the ranker addresses:

- **Opening a video was the entire signal.** A video abandoned after ten
  seconds counted exactly as much as one watched to the end. `TasteProfile`
  weights every watch by its **completion ratio**, which is this app's version
  of the paper's central finding — rank on expected watch time, not on clicks,
  because optimising for clicks promotes clickbait. `position_ms / duration_ms`
  was already in the `history` table and was simply never read.
- **Nothing decayed.** A profile built over months behaved as though every
  month were now. Interest now halves every 14 days, searches every 7.
- **Already-watched videos came back to the top.** They now sink.
- **Refreshing shifted a window modulo the list length**, which cycles back to
  the same rows. The paper lists *number of previous impressions* among its
  most important features, for exactly this reason: a video shown repeatedly
  and never opened should stop being shown. The `feed_impressions` table (v9)
  is that feature, decayed and forgotten after a fortnight.

The strongest candidate source is **`_browse.related()` on recently watched
videos** — YouTube's own co-watch list, built from what everyone else watched
next. It existed already but was fetched only on the watch page and never used
to build the feed. `feedSeeds().videoIds` was likewise already returned and
never consumed; it feeds this now.

Sources carry a **prior, not a quota** (`CandidateSource.prior`), so a strong
search result can outrank a weak subscription upload — which the old fixed-slot
interleave could not express. Diversity is a greedy pass in `rankFeed`: each
additional video from a channel already emitted costs `_channelRepeatCost`, so
the channel the profile likes most leads the feed without owning it. Greedy
rather than a sort because the penalty is not knowable until the earlier picks
are made.

**"Up next" is ranked too** (`rankUpNext`, via
`YtRepository.personalisedUpNext`). YouTube's related order is kept as a strong
positional prior — it is the co-watch signal and throwing it away to re-derive
something from local history alone would discard the only view of what everyone
else does — and the viewer is layered on top: watched videos sink, followed and
well-watched channels rise, and **the channel already on screen is damped**, so
autoplay stops walking down one uploader's back catalogue. The same ordering
feeds the visible list and the queue, so autoplay plays what the list promised.

**It is scored in places of YouTube's list, and every personal term is
bounded in places** — a loved channel climbs about one, something watched
sinks about three, and freshness, popularity and the long-run topic profile
are not used at all. It used to be the home-feed score plus a position bonus
worth at most one point, while freshness alone was worth 0.9, so under a 2009
music video anything uploaded yesterday — a cricket highlight, an office
cartoon — led the rail, and 18th-placed evergreen hits jumped to the top.
`tool/check_up_next.dart` measured 2.3 of YouTube's top five kept and rows
moving 4.4 places; it is 5/5 and 0.0 for a viewer whose history is unrelated
to the video now. Re-run it after touching `rankUpNext`.

Two things deliberately do **not** go through it. **Kids mode** ranks nothing —
it curates from a fixed topic list and consults no personal signal, and ranking
it against a profile built from the adult's viewing is precisely what must not
happen; `watchSignals()` excludes `is_kids` rows for the same reason. And a
**cold-start profile** falls back to the round-robin, because with every
personal term at zero the order would collapse onto source prior and
popularity, which is not a mix.

**An impression means "was on screen", not "was fetched"** — and getting that
wrong is easy. The first cut recorded every video in the loaded feed, about a
hundred and twenty rows of which a scrolling user sees ten, which penalised
good videos for never having been reached: the ranker would have learnt to bury
whatever it ranked highly enough to fetch. `FeedImpressionRecorder`
(`widgets/feed_impressions.dart`) counts from the feed's visibility detector
instead, at half the card on screen, deduplicated so scrolling up and down is
one impression, and batched so a fling does not wait on SQLite.
`FeedPreviewSlot` deliberately serves both previews and impressions from **one**
`VisibilityDetector` rather than nesting two per card.

Never counted in incognito or Kids mode, and only on the personalised feed — a
topic chip, Trending and Subscribed are not recommendations, so nothing in them
should be demoted for appearing. The table exists solely to shape
recommendations, so a mode that promises not to record what you watched must
not quietly record what you were shown. `clearHistory()` clears it alongside
history for the same reason.

### The second pass: satisfaction, bias, dismissals, diversity, exploration

The ranker above reproduces the 2016 candidate-generation/ranking paper. The
2019 successor — Zhao et al., *Recommending What Video to Watch Next: A
Multitask Ranking System* — is where the rest of it comes from, plus YouTube's
own published list of signals. Five additions, each fixing something the first
pass got wrong:

**1. Engagement and satisfaction are predicted separately.** The 2019 paper's
central point is that a system trained on engagement alone learns to promote
whatever gets clicked, which is the definition of clickbait; it therefore
predicts two families of objective and combines them. Here `channelAffinity`
is the engagement half and `channelSatisfaction` — recency-weighted mean
completion per channel — is the satisfaction half. The case this exists for:
a channel opened nine times and abandoned after a tenth of each video
accumulates *exactly the same affinity* as one opened once and watched through,
because affinity is completion × recency summed. A test pins that equality
first, so the test below it is genuinely testing satisfaction and not affinity
wearing its clothes.

Satisfaction is applied as a **multiplier** (`satisfactionGate`, 0.45–1.25),
not a summand. Added, a large enough engagement score simply drowns it and the
clickbait channel still wins — which is the failure being designed against.
Channels with thin evidence are shrunk towards a neutral prior, so one
abandoned video does not condemn a channel and one finished video does not
crown it. Note the deliberate limit, which has its own test: a much-watched
unsatisfying channel is **demoted, not banished** — opening something nine
times is still engagement, and the app cannot tell sampling from regret.
Banishing is what the explicit control is for.

**2. Impressions are discounted by position.** The 2019 paper trains a
*shallow tower* on the position a video was shown at, so the main model can
have that bias subtracted — a video shown at the top and skipped is real
evidence of disinterest, one glimpsed at the bottom of a fling is almost none.
`attentionAtRank` is the local stand-in: a fixed attention curve rather than a
learned scalar, accumulated into `feed_impressions.attention` at record time.
Same intent, much simpler mechanism, and no training loop to feed it — worth
being plain about rather than calling it the same thing.

**3. Explicit dismissals.** *Not interested* and *Don't recommend channel* are
on the video menu and in the `not_interested` table. YouTube names both as
first-class signals, and they are the only ones here the user states outright
rather than having inferred — so they are **absolute**: a match is dropped from
the candidate pool, not demoted. A dismissed video's title words generalise
weakly (capped) so the dismissal means slightly more than one id. The snackbar
offers Undo, and that is not politeness: a channel dismissal is a permanent
hard exclusion, so a mis-tap would otherwise remove a channel from the feed for
good with nothing in the UI to reverse it. `onDismissed` is deliberately
separate from the menu's `onRemove`, which means "take it out of this
playlist" — firing that would delete the video.

**4. Topic diversity, not just channel diversity.** Four *different* channels
covering the same phone launch crowd the feed exactly as effectively as one
channel posting four times, and the user experiences both as "it keeps showing
me the same thing". `rankFeed` now does Maximal Marginal Relevance over title
tokens alongside the channel-repeat cost — relevance minus similarity to what
is already picked.

**5. Exploration.** A purely greedy ranker is a trap: with no training loop to
correct it, it can never discover that the user has taken up something new, and
the feed narrows until it is the same channels for ever. Two defences — a
reserved share of slots for channels the profile has never seen, and softmax
(Plackett–Luce) sampling over a short head instead of a strict argmax, so
near-ties resolve differently between refreshes. That is also why the feed no
longer looks identical every time the app opens. `seed` comes from the refresh
token; `explore: false` turns both off and makes ranking deterministic, which
is what the tests assert against.

**Up next is a different surface from the home feed, and now says so.**
YouTube's wording is the design brief: the home feed "primarily relies on your
watch history", while for suggested videos "our system uses the video you're
currently watching as the main signal". So `score` takes `contextTokens`, the
current video's words, as its **own term** — folded into the topic term it
could never be worth more than the topic weight and would lose to a strong
channel affinity every time, which is exactly the bug the test
"what is playing now beats what the profile says overall" caught. While
something is playing, the long-run topic preference is damped to 0.4 and
`upNextContextWeight` puts the current video above any single other term.
`PlaybackController.playedThisSession` is kept separate from `_playHistory`
(which `playPrevious` *consumes*) so autoplay can avoid circling back through
the same videos and channels.

### The third pass: it learns, and it has a collaborative signal

The two passes above reproduce YouTube's published *architecture* with
hand-tuned constants. This closes the two things that were still missing.

**The weights are learned now** (`ranker_trainer.dart` + `RankerWeights`).
Every constant in the ranker was chosen by hand, which was the largest
remaining difference from a real recommender: a fixed set of constants cannot
notice it is wrong about somebody. There is now a real training loop —
**weighted logistic regression with watch time as the positive weight**, which
is the objective from the 2016 paper and is chosen for the same reason, that
training on clicks alone promotes whatever gets clicked. A card that was seen
and ignored is a negative of weight 1; one that was opened is a positive
weighted by how much was watched.

Three guards, and they are why this ships on by default:

- **Blended, never replacing.** `RankerWeights.blend` caps the learned share at
  half, growing with evidence, so the priors always hold at least half the
  decision. They encode things a single user's data cannot easily show — that
  popularity is a tiebreak, that a subscription is intent — and a model free to
  discard them would, given one quiet week.
- **Every weight clamped**, so one strange session cannot drive a feature to
  dominate or invert. A test throws 5000 lopsided examples at it and asserts
  the bounds hold.
- **Nothing applied below 40 observations.** A linear model fitted to four data
  points is worse than an honest guess.

Feature vectors are captured **at ranking time** (`featuresOut`), not
recomputed when the user acts — by then the profile has moved and the numbers
would describe a different world from the one they reacted to.
`markExampleOpened` only ever updates a row that already exists, so a video
reached from search or a channel page is never trained on as though the ranker
had suggested it. Settings → Recommendations shows the learned share and can
reset it, because a switch that might or might not be doing something is the
kind of feature this codebase keeps rediscovering was broken for months.

**The `covisit` table is a local item-to-item graph**, and it is the one
genuinely collaborative signal an account-less app can build. YouTube's
candidate generator is trained on what millions of people watched next; that
data is unreachable here — but every related list the app fetches is a *sample*
of it, because that is how YouTube builds those lists. Accumulating them turns
a series of one-off lookups into something queryable that **transfers**: a
video found by a plain topic search still gets credit for being strongly
co-visited with three things watched last night. Edges from a related list are
position-weighted; an edge from the user's own A→B transition is weighted four
times higher, because a related list is what YouTube believes about everybody
while that is what this person actually did. It is borrowed collaborative
filtering rather than computed, and it only covers videos the app has happened
to see — both worth saying out loud.

**Two more satisfaction signals, and one negative.** Saving to a playlist or
downloading now floors a channel's satisfaction: those are the local stand-in
for YouTube's likes and shares, and arguably stronger, since spending storage
on something is not the reflex a thumb tap is. And opening a video then leaving
within 8% of it (`WatchSignal.bailedOut`) now contributes **nothing** to
affinity rather than the small positive its completion implies — a four-second
visit is the user saying the title lied, and counting it as weak engagement is
exactly how clickbait accumulates.

**The Shorts feed is ranked** like everything else. It was the last surface
still ordered by `shuffle()`, which meant the one people scroll fastest made
the least use of what the app knew. Exploration and the rotating seed keep it
different on every visit — the only thing shuffling was buying.

Candidate generation was widened from three co-watch seeds to five. Worth
remembering why that matters more than it looks: **ranking can only ever order
what candidate generation found**, so the size of the net is the ceiling on the
whole system, and it is the cheapest thing to raise.

### Why the feed was full of six-year-old videos

Reported as "recommendations are coming 6 year back", and it is the clearest
example in this codebase of **ranking can only ever order what candidate
generation found**. The ranker had a freshness term the whole time, so the
obvious reading was that the weighting was wrong. It was not the main cause.
There were three, and fixing any one alone would have left the feed stale.

**1. The queries asked for all-time hits.** Every topic-ish source — declared
interests, cold-start filler, past searches, Kids, Trending — called
`search(q, sortByViews: true)`, which is sort-by-view-count with no date
window: *the most-viewed video about this topic ever*. `tool/check_feed_recency.dart`
measures it against live YouTube, and the numbers are the whole argument —
mean result age **2.7 years** across five queries, and for "flutter tutorial"
**5.0 years** with a seven-year-old video at the top. There was nothing recent
in the pool for the ranker to promote. `_recentTopicSearch` now windows these
queries (`uploadDate` in the `sp` protobuf, rotating month/year/week with the
refresh token so the feed mixes "biggest this week" with "biggest this year"),
and the same measurement comes back at **17 days**. It widens to the year and
then to all-time only when a window returns *empty*, because a narrow
interest genuinely may have nothing from last week and a strict window would
contribute nothing at all; only empty widens, so the common case stays one
request. The search *screen* is untouched — there, all-time relevance is
correct, and it passes its own `params`.

Note the trade this makes: sorting by views inside a one-month window pulls in
some loosely-matched results (a quilting video came back for "flutter
tutorial"). That is the ranker's topic term's job, and it does it. A window
tight enough to be fresh is necessarily looser about relevance.

**2. Popularity was a total, so it was partly a measure of age.** `_popularityScore`
read `viewCount` directly. A view count only ever accumulates, so a six-year-old
video has had six years to collect them — the term rewarded being old while
pretending to measure appeal. It is **views per day** now. The old blockbuster
with 50M views over six years is 23k/day; a three-day-old video with 200k is
67k/day, and the right one wins. Age is floored at a day so an hour-old video
is not credited with 24× its rate, and an unknown age divides by a nominal
month so undated rows stay on one scale instead of all being crowned.

**3. Freshness saturated, so "old" was a flat plain.** A single ten-day
half-life is worth nothing past about two months, so a three-month-old video
and a six-year-old one scored *identically* on the only term that knows about
age — and the tiebreak then fell to accumulated views, which the older one
wins. The curve is two components now: the ten-day half-life still dominates
(65%), plus a one-year half-life underneath it so months and years stay
distinguishable. The prior weight went 0.6 → 0.9, still below `topic` and
`affinity` on purpose — the right recent video from a loved channel must still
beat an irrelevant one posted this morning, and there is a test for exactly
that.

Each of the three has its own test in the "recommendations are from six years
back" group, and they assert the *causes* separately rather than the symptom,
because a single end-to-end assertion would pass with one of three bugs still
live. Subscriptions also went from six channels per load to eight: with thirty
subscriptions, thirty-six candidates in a pool of several hundred is a thin
showing for the one signal the user stated outright.

`trending()` was the worst case and is worth calling out: most-viewed-of-all-time
across three *fixed* evergreen topics is a list that cannot trend. It asks for
the week now, falling back to the month.

**What is still not YouTube, and cannot be from here.** No corpus access, so
candidates come from a few hundred fetched videos rather than billions. No
cross-user data, so the collaborative signal is borrowed rather than computed.
No satisfaction surveys. The learning loop is one user's linear model, not a
network retrained continuously and validated by live experiment. Say so plainly
rather than implying parity.

### The user gets to say, not only to be inferred from

Everything above watches behaviour and draws conclusions. `interests.dart` is
the other half, and it earns its place on the one occasion inference cannot
help at all: **cold start**. A fresh install has no behaviour to infer from, so
the feed fell back to a fixed list of evergreen topics — music, gaming,
cooking, football — that describe nobody in particular, and stayed generic
until enough history accumulated to displace it. Asking takes ten seconds.

**Settings → Recommendations → Your interests** is a chip picker over a
catalogue of about twenty topics (Technology, AI, News, Programming, Cricket,
Devotional, …). Chosen interests do two things:

- They become a **candidate source** with its own prior
  (`CandidateSource.interest`, between subscriptions and searches: weaker than
  subscribing, because ticking a box is broad rather than a commitment to
  anyone in particular; stronger than a one-off search, because it was
  deliberate and it persists). They keep a real share of the feed rather than a
  single filler slot — somebody who ticked "AI" did not mean "until you have
  watched enough for me to stop asking".
- They **seed `topicWeights`** in the taste profile, at the weight of a strong
  search. Seeded rather than kept as a separate override, and that is the whole
  design: a declared interest then behaves exactly as though the user had
  already searched for it, so the feed is relevant on the first launch and real
  behaviour is weighed *alongside* it rather than behind it. A test pins both
  ends — a matching video leads a profile that knows nothing, and a month of
  watching something else moves past the declaration.

Empty is the default and means "no opinion", not "nothing": the feed behaves
exactly as it did before. Requiring a choice before the app is usable would be
a worse first launch than a generic feed. Kids mode never consults it, for the
same reason it never consults history.

**Language and region were hardcoded to `hl=en, gl=US`** in all four
youtubei clients, which quietly decided a great deal — `gl` governs what is
popular and what is even *available*, `hl` governs what comes back as text. An
app used in India was asking America what was worth watching and then asking
for it in English. **Settings → Language & region** sets both, and they are two
settings on purpose: somebody in India who reads English wants IN and en, and
one combined "locale" gets that person the wrong feed.

Both default to **empty, meaning "match my device"**, resolved against the
platform locale at read time rather than at write time — so changing the
phone's language changes the feed instead of pinning whatever it was on the day
of install. `_LocaleBinding` in `main.dart` is a `ProxyProvider` rather than a
one-shot call at startup, so switching region takes effect on the next
pull-to-refresh rather than the next launch. `YtRepository.setLocale` fans out
to all four clients in one call because they must agree: a search answered in
Hindi beside a browse answered in English is a feed that looks like two
different apps stitched together.

### Following YouTube's 2026 redesign, selectively

Checked against what YouTube actually shipped in 2026, and the headline change
was **not** copied: they removed the Subscriptions tab from the bottom bar in
October and the reaction was close to universally negative — harder to reach
subscribed content, and the Unwatched/Today/Live filters gone with it. AI BIT
keeps its Subscriptions tab. Copying a change because it is new, when the
people using it said it was worse, is not an improvement.

Two things from that release were worth having.

**Shorts no longer shape the long-form feed.** YouTube formally separated its
Shorts and long-form recommendation systems in 2026, and the arithmetic behind
that applies here exactly: a Short is twenty seconds long, so watching one
through scores a completion of 1.0 — the same as finishing a forty-minute
documentary and vastly easier to earn. Mixed into one profile, an evening of
Shorts drowns out months of real viewing and the home feed fills with whatever
the Shorts tab happened to serve. `watchSignals` and `tasteProfile` now take
`shorts`, defaulting to **false** so every existing caller gets the long-form
profile; the Shorts tab passes true on both its load paths.

**Custom feeds** (`custom_feeds.dart`) are the good idea in that release: a
`+` on the chip row, a name and some topics, and the result is a chip you can
switch to and long-press to edit. It answers what the fixed chip row never
could — the categories are whatever we chose, and "Technology" is not the same
request as "self-hosting homelab tutorials".

They go through `rankFeed` like everything else: the words decide what is
*fetched*, not how it is *ordered*, so a custom feed still sinks what has been
watched and spreads channels out. Without that it would be a search results
page wearing a chip's clothes. Stored as JSON in preferences rather than as a
delimited string, because the name is user-typed and users type separators —
a feed called "Cars, bikes" has a test. Commas split a query into several
searches while spaces do not, since "machine learning tutorial" is one search
and chopping it into three returns nothing like what was asked for.

Already present before this, and worth not re-adding: the Live, Music and
Movies categories YouTube promoted to its new top bar have been chips here
since the feed was written.

### The screen is kept awake by the player, not by a widget

`PlaybackController._syncWakelock` owns the screen wakelock. `better_player`
used to, and got it wrong in a way that took a while to see: it armed the lock
in exactly **one** place — the transition *into* its fullscreen route — and
released it **unconditionally** on the way out and from widget teardown. Three
things followed, all reported as the same sentence, "the screen turns off while
I am watching":

- Inline playback and the Shorts tab never held it at all. Only fullscreen was
  ever protected.
- Picture-in-Picture enters and leaves fullscreen *programmatically* — the
  plugin calls `enterFullScreen()` when PiP starts and `exitFullScreen()` when
  it stops — so leaving PiP ran the unconditional release while the video
  carried on playing inline. This app arms PiP automatically (PATCHES #17,
  #19), so it happened with the user touching nothing.
- Nothing ever re-armed it. Being a one-shot on a route change, once anything
  dropped it, it stayed dropped for the rest of the video.

A widget is the wrong owner for a process-wide lock in an app whose whole
architecture is one player outliving every widget that renders it. All four
call sites are removed from the vendored copy (PATCHES.md #23) and the
controller derives the lock from playback state instead: **playing, with a
picture, in the foreground**. Audio-only and a dropped video track are excluded
on purpose rather than by oversight — that mode exists to listen with the
screen off, and holding the screen on there burns the battery it was meant to
save.

It is re-asserted from the position listener rather than only on transitions,
which is what makes it **self-healing**: it costs a bool comparison when
nothing has moved, and anything that drops the lock behind its back is
corrected within a tick instead of lasting the rest of the video.
`allowedScreenSleep` is now inert and is left in the config only to say so.

### Persistence

`lib/src/data/db.dart` — SQLite at schema **version 13**. Bumping the version
means extending BOTH `onCreate` (new installs) and `onUpgrade` (existing ones),
or the change is missing on one path: `downloads` (v2), `searches` (v3),
`subscriptions` (v4) added whole tables; `history.is_short` (v5) and
`history.is_kids` (v6) added columns via `ALTER TABLE` so existing history
survives; `downloads`/`playlist_items` got `is_short`/`is_kids` (v7);
`data_usage` and `kids_usage` arrived as whole tables in v8, and
`feed_impressions` in v9; v10 added `not_interested` and gave
`feed_impressions` its positional `attention` column; v11 added `covisit` and
`ranking_examples`; v12 the `video_cache`; v13 an `avatar_url` column on every table that stores a video (history, downloads, playlist_items, video_cache), so saved lists show channel pictures — added only to tables that exist.
`data_usage` and `kids_usage` are keyed by a *day
index*, not a timestamp — one row per day, so the tables stay tiny and
yesterday's total can never leak into today's allowance — and that index comes
from `KidsGuard.daysSinceEpoch`, for the local-calendar reason given above.
`feed_impressions` keeps a real timestamp instead, because the ranker asks
"how long ago" rather than "which day" and forgets a row entirely once it is
a fortnight old.

**A row is persisted through `VideoBrief.toMap()`, which is shared across the
`history`, `downloads` and `playlist_items` tables** — so a column added to
`VideoBrief` must be added to ALL THREE tables, not just the one you had in
mind. v7 existed because `is_short`/`is_kids` were added to history's table but
not the other two, and every `saveDownload`/`addToPlaylist` then threw "table
downloads has no column named is_short" and failed silently as a failed
download. When you extend `VideoBrief`, grep for `...video.toMap()`. Playlist id 1 is reserved for Watch Later and is seeded at creation.
Everything is device-local: there is no account, no sync, and the YouTube Data
API cannot supply watch history even if sign-in were added.

Per-download quality is persisted as the record's `quality` spec (`360p`,
`1080p`, `Audio`, `MP3`), so a retry or a restore after restart re-fetches the
same rendition without a schema change.

**Installing a new APK over an old one never touched user data** — the database
and prefs survive an update by themselves. *Uninstalling* is what wipes them,
and that is what Android Auto Backup is for. It was nominally enabled but had
no rules, so it tried to include the downloaded videos, blew Google's ~25 MB
backup quota, and Android then **silently skipped the whole backup** — a
reinstall came back empty with nothing to show why. `android/app/src/main/res/
xml/backup_rules.xml` (Android 11 and below) and `data_extraction_rules.xml`
(12+) now exclude `downloads/` from cloud backup and device transfer, leaving
the database and settings — far under quota — to restore. Both files are
needed; they are the same intent in two formats Android picked at different
versions. Videos are re-downloadable, the library is not. Note the rules only
help a reinstall that happens *after* a build carrying them, and only with
Google backup switched on, so Settings → Backup & restore
(`backup_service.dart`) stays the reliable manual path.

### Web is a preview target, not a platform

A cross-cutting `kIsWeb` concern threads through several files. In a browser:

- `youtube_explode_dart` fails under dart2js (`NoSuchMethodError: 'getT'`) and
  browsers block youtube.com, so `YtRepository.isPreview` serves hardcoded rows
  from `lib/src/data/preview_data.dart`.
- `PlaybackController.play()` returns early — there is no native player plugin.
- `PlayerSheet`'s video surface (`_PlayerSurface` in `player_sheet.dart`)
  renders a placeholder instead of `BetterPlayer`.
- `main.dart` wraps the app in a 390×844 iPhone frame with overridden
  `MediaQuery` insets, so layout matches a real phone instead of stretching.
- `AppDatabase.open()` swaps in `databaseFactoryFfiWeb`.

When touching these paths, keep the iOS/Android behaviour the source of truth
and the web branch clearly subordinate.

### Navigation

**One continuous player, like YouTube's Android app** (`player_sheet.dart`,
`player_sheet_controller.dart`, `root_shell.dart`). The watch page is not a
route. `RootShell`'s body is three layers: a **content `Navigator`**
(`contentNavigatorKey`) whose first route is the four tabs in an
`IndexedStack`; the `NavigationBar`, which slides out as the player expands;
and the `PlayerSheet` on top. `PlayerSheetController.animation` runs 0 (mini
player docked above the bar) to 1 (watch page); a drag moves it 1:1, release
is a spring, and `settlesExpanded`, `miniDismisses`, `sheetVideoRect` and
`sheetBackAction` are the pure, tested rules.

- **`BetterPlayer(key: playerKey)` is mounted exactly once**, in the sheet,
  and only scaled and moved between the two ends — the mini player shows the
  live video, not a thumbnail. Never mount it anywhere else; the Shorts page's
  copy is mounted only while `onShortsSurface`, the one condition the sheet's
  copy is not, so the two cannot coexist.
- `WatchPage.open/openQueue/reopen` keep their signatures: they start playback
  and expand the sheet (`open` completes on the next collapse, which is when
  callers refresh). The sheet mounts one `WatchPage` body per video id, so
  autoplay and skips arrive as a fresh page.
- **Pages open UNDER the player.** `Navigator.of(context)` inside a tab is the
  content navigator; anything that can run from the sheet or a root sheet
  (`ChannelPage.open`, `PlaylistPage.open`, `SearchPage.open`, `ShortsRoute`)
  goes through `pushContent`, which also collapses the sheet.
- **Everything that must cover the player goes on the ROOT navigator**:
  dialogs (default), every `showModalBottomSheet` (`useRootNavigator: true` —
  keep it on new ones, or the sheet opens under the mini player and the bar),
  the plugin's fullscreen route, the PIN pads, the update screen. Snackbars
  show on RootShell's root Scaffold above an invisible spacer as tall as the
  bar plus mini player.
- Back: fullscreen → collapse the sheet → pop the content page → system.
- Hidden on the Shorts tab and while `ShortsRoute` (now a content page, named
  `AppRoutes.shorts`) is on top; `ContentRouteObserver` reports both.
- The screen wakelock is not held while docked (`setMinimised`); the video
  controls draw nothing while `PlayerSheetController.compact`.

Because every tab is built once at startup, anything that should happen "on
arrival" must be driven from `_onTabSelected` via a `GlobalKey` —
`LibraryPage.reload()` and `ShortsPageState.onTabOpened()` work this way. Do not
use `initState` for it. Tapping a tab while a page is pushed pops to the tabs
first.

The old design — a pushed non-opaque watch route plus a `NowPlayingOverlay`
bar painted from `MaterialApp.builder` and a `RouteStackObserver` — is gone;
it existed only because pages covered the shell's bar, which the content
navigator makes impossible. The app lock still wraps the root navigator, so
it covers the sheet too.

### Settings that override each other say so

`lib/src/core/settings_rules.dart` holds one pure function per case where a
setting quietly makes another inert — Data saver beating the quality picker,
Audio only beating anything with a picture, a battery saver stopping feed
previews, a PIN-less app lock locking nothing, a Kids time limit with no Kids
PIN behind it. The screen used to show all of these as equally live switches,
and flipping one to watch nothing happen is indistinguishable from a bug: that
is exactly how feed previews were reported broken when the real answer was
"you are on mobile data". Each rule returns null or a sentence to show under
the row, and each has a test, because this is the kind of logic that rots
silently the next time a setting is added beside it.

## Working on this codebase

Things learned the hard way here, most of them more than once:

**Check the end, not just the start.** The costliest bug in this project's
history was invisible to every probe because they all fetched the *beginning*
of a stream — the manifest, the init range, the index range, the first
fragment. YouTube serves those perfectly for a video it has capped at sixty
seconds, so "resolves correctly" and "plays to the end" came apart completely,
and three green probes shipped a build where HD died after a minute. When a
resource is addressed in pieces, test the **last** piece, and prefer a check
whose arithmetic closes: every googlevideo URL carries `clen`, so the final
byte range either ends exactly at the declared length or the whole index is
wrong. That assertion cannot pass for the wrong reason.

**Probe before building.** `youtube_explode_dart` has failed in at least seven
distinct ways — search, suggestions, channel uploads, channel playlists — and
each was found by hitting the live API from a `tool/` script rather than by
reading code. When something returns nothing, write a probe first. Every
`tool/check_*.dart` exists because a guess was wrong.

**A silent catch hides a dead feature.** Search suggestions were empty for
months because a broken package call was caught and turned into an empty list.
If a `catch` returns a neutral value, say why in a comment or log it.

**Native changes can be verified from the built APK — do that instead of
shrugging.** Nothing Android compiles here, and "CI went green" only proves it
built, not that a manifest placeholder resolved or a resource was included. The
downloaded artifact answers both. `unzip` it, then decode `AndroidManifest.xml`
as UTF-16LE and substring-search for the value you expect (this is how
`AI BIT 2.18.0` was confirmed as the launcher label). For resources, note that
AAPT2 **renames files in release builds** — `res/xml/backup_rules.xml` ships as
something like `res/Qq.xml` — so search the compiled XML by *content*
(`full-backup-content`, `downloads/`) rather than by path, or conclude wrongly
that the file was dropped. Cheap, and it converts "reasoned" into "verified".

**The player is one long-lived instance.** Several plugin bugs come from
assuming a player per video: the lock-screen artwork cache was keyed by player
id, and its periodic now-playing observer was never removed for the current
player. Both showed the first video's details forever. When something in the
notification or lock screen is stale, look for per-player caching.

**Never rebuild the data source on a lifecycle change.** `inactive` fires for a
notification banner or the app switcher, not just for backgrounding. Swapping
the source there stopped playback and lost the position. Quality changes are
track selections where a ladder exists; only a progressive source needs
`setResolution`, and that is a full rebuild which also makes the outgoing
player report that it ended.

**Release Android builds run with R8 off.** The release build crashed on
launch on-device with `NoSuchMethodException: WorkDatabase_Impl.<init>` — R8
stripped a constructor WorkManager (pulled in by the vendored player for its
cache/image workers) creates by reflection. `isMinifyEnabled = false` in
`android/app/build.gradle.kts` fixes it; do not re-enable shrinking on a
sideloaded app. iOS is unaffected because R8 is Android-only, which is the
general shape here: an Android-only crash with iOS fine points at the Android
build config or a plugin's native side, not shared Dart.

**Apple scans the linked binary, not your code.** Upload has been rejected
twice with error 90683 for purpose strings the app never needed: `gal` links
photo-library reads, FFmpeg links AVFoundation capture. Adding a dependency
means checking what it links, and the release workflow's purpose-string step
should gain a line for it — a rejection costs a build number and a round trip.
`local_auth` is the third instance and the worst of them: it links
LocalAuthentication, so the scanner demands `NSFaceIDUsageDescription`, and a
missing one does not merely fail the upload — iOS kills the app the instant the
prompt is raised on a Face ID device. (Touch ID uses the system's own text and
needs no key, but one binary covers both, so the key is unconditional. There is
no `NSBiometricUsageDescription`; that string is the whole of it.) The workflow
now checks all three before it builds.

**Parse the label you actually get, not the one you pictured.** The data-usage
estimator read a rendition's height by stripping every non-digit from the
quality spec and parsing what was left. `1080p` works, so it looked correct.
But `youtube_explode` reports any 60fps stream as `1080p60`, which became
**108060**, and an HLS track label is `1280x720`, which became 1280720 — both
then snapped to the nearest ladder rung, 2160p, charging a 1080p60 stream 4x
and a 720p track 7x what they really cost. The fix reads the two real shapes
explicitly: `WIDTHxHEIGHT` first, because a "first run of digits" rule would
return the width, then a leading digit run with any suffix ignored. The lesson
is not about resolutions. A string coming out of someone else's API has more
shapes than the one in front of you, and "strip everything that isn't a digit"
quietly assumes you have seen them all. Write the shapes down, then write a
test per shape — this one is now pinned by a test asserting `1080p60` costs the
same as `1080p` and *not* the same as `2160p`.

**Check both platforms.** iOS and Android needed entirely different fixes for
the same symptom every time: lock-screen skip, call interruptions, notification
staleness. One working says nothing about the other.

**The app cannot be run here.** Anything about gestures, calls, Bluetooth, the
lock screen or smoothness is reasoned from the source, not observed. Say which
it is when reporting.

## Other agent configs

An OpenAI Codex config exists at `~/.codex/config.toml`. Reply `/import` to scan
and list what is importable, then `/import --yes=<digest>` to apply it.
