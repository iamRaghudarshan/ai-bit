package com.personal.aibit.ai_bit

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Date

/**
 * Hosts the Flutter engine and registers the channels this app implements
 * itself: the Android floating player, and incoming YouTube links.
 *
 * The channels are registered here rather than as plugins because there is
 * exactly one Activity and both need it — the overlay permission flow wants
 * an Activity context, and a link arrives *as* this Activity's Intent.
 */
class MainActivity : FlutterActivity() {

    private companion object {
        const val CHANNEL = "ai.bit/floating_player"
        const val INCOMING_CHANNEL = "ai.bit/incoming"
        const val TAG = "AiBitFloating"

        /** Dart-side method name for a failure that surfaced after `start`. */
        const val ON_FAILED = "onFailed"

        /** Dart-side method name for entering or leaving Picture in Picture. */
        const val ON_PIP_CHANGED = "onPictureInPictureChanged"

        /** Dart-side method name for a link that arrived while running. */
        const val ON_LINK = "onLink"

        /** App lock asks the window to hide itself from the task switcher. */
        const val WINDOW_CHANNEL = "ai.bit/window"

        const val CRASH_FILE = "last_crash.txt"

        /** Once per process; the Activity can be recreated. */
        var crashRecorderInstalled = false

        /** The between-videos hold; per process, like the player. */
        var awakeLock: android.os.PowerManager.WakeLock? = null
        var awakeWifi: android.net.wifi.WifiManager.WifiLock? = null
    }

    private fun holdAwake(ms: Long) {
        try {
            val power = applicationContext
                .getSystemService(POWER_SERVICE) as android.os.PowerManager
            val lock = awakeLock ?: power.newWakeLock(
                android.os.PowerManager.PARTIAL_WAKE_LOCK, "aibit:between_videos"
            ).also {
                it.setReferenceCounted(false)
                awakeLock = it
            }
            // Re-acquiring a non-counted lock just restarts its timeout.
            lock.acquire(ms)
        } catch (e: Exception) {
            Log.w(TAG, "wake lock not held", e)
        }
        try {
            val wifi = applicationContext
                .getSystemService(WIFI_SERVICE) as android.net.wifi.WifiManager
            val lock = awakeWifi ?: wifi.createWifiLock(
                android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF,
                "aibit:between_videos"
            ).also {
                it.setReferenceCounted(false)
                awakeWifi = it
            }
            if (!lock.isHeld) lock.acquire()
        } catch (e: Exception) {
            Log.w(TAG, "wifi lock not held", e)
        }
    }

    private fun releaseAwake() {
        try {
            awakeLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
            Log.w(TAG, "wake lock release", e)
        }
        try {
            awakeWifi?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
            Log.w(TAG, "wifi lock release", e)
        }
    }

    private var channel: MethodChannel? = null
    private var incoming: MethodChannel? = null

    /**
     * A link that arrived before Dart asked for it — the launch Intent, or one
     * delivered in the gap before the engine was configured. Handed over once.
     */
    private var pendingLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        installCrashRecorder()
        super.onCreate(savedInstanceState)
        // Only a genuinely new launch carries a link worth opening. Android
        // re-delivers the original Intent when the process is recreated or
        // the app is reopened from Recents, and replaying the share then would
        // push the video over whatever the user was doing.
        val fromHistory =
            intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !fromHistory) {
            pendingLink = linkFrom(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = linkFrom(intent) ?: return
        val target = incoming
        if (target == null) {
            pendingLink = link
            return
        }
        try {
            target.invokeMethod(ON_LINK, link)
        } catch (e: Exception) {
            Log.w(TAG, "could not deliver the incoming link", e)
            pendingLink = link
        }
    }

    /**
     * The YouTube reference an Intent carries: the URL of a tapped link, or
     * the text of a share. Anything else is not for us and yields null.
     */
    private fun linkFrom(intent: Intent?): String? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_VIEW -> intent.dataString
            Intent.ACTION_SEND -> intent.getStringExtra(Intent.EXTRA_TEXT)
            else -> null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val incomingChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, INCOMING_CHANNEL)
        incoming = incomingChannel
        incomingChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "initial" -> {
                    result.success(pendingLink)
                    pendingLink = null
                }

                else -> result.notImplemented()
            }
        }

        // App lock's privacy half. The task switcher captures its thumbnail
        // before Flutter can repaint a shield, so with the lock on the
        // switcher still showed whatever was on screen — watch history
        // included. FLAG_SECURE blanks that thumbnail on every Android
        // version (and blocks screenshots while the lock is on, which is the
        // same trade every banking app makes). On 13+ the thumbnail alone is
        // also switched off, the narrower tool, in case FLAG_SECURE is ever
        // relaxed here.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WINDOW_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        val secure = call.arguments == true
                        runOnUiThread {
                            if (secure) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                setRecentsScreenshotEnabled(!secure)
                            }
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }

        // Why the app last went away, for "AI BIT closed unexpectedly" and
        // Settings -> About -> Crash reports. Read once per launch by Dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ai.bit/crash")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "report" -> result.success(
                        try {
                            crashReport()
                        } catch (e: Exception) {
                            Log.w(TAG, "crash report not read", e)
                            null
                        }
                    )

                    else -> result.notImplemented()
                }
            }

        // Bytes this app has received since boot, for "data used today" on
        // Home (TodayUsage in Dart). The system's own per-app counter, so it
        // counts everything - feed, thumbnails, player - not an estimate.
        // Received only: what was sent is requests, a rounding error, and the
        // counter includes loopback, which Dart subtracts for the receive
        // side it can account for.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ai.bit/traffic")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "appBytes" -> {
                        val uid = android.os.Process.myUid()
                        // UNSUPPORTED (-1) on a device without the counter.
                        result.success(android.net.TrafficStats.getUidRxBytes(uid))
                    }

                    else -> result.notImplemented()
                }
            }

        // Keeps the CPU and Wi-Fi up across the gap between two videos while
        // the screen is off (KeepAwake in Dart). The player holds its own lock
        // only while playing and drops it the instant a video ends; the
        // foreground service's lock expires ten minutes after each video
        // starts. With both gone, a dark phone slept through "fetch the next
        // video's suggestions, resolve it, start it" - autoplay that stopped
        // "sometimes", mostly after long videos. Always time-limited, so a
        // missed release costs minutes, never a night's battery.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ai.bit/awake")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hold" -> {
                        val ms = (call.argument<Number>("ms")?.toLong() ?: 120_000L)
                            .coerceIn(1_000L, 600_000L)
                        holdAwake(ms)
                        result.success(null)
                    }

                    "release" -> {
                        releaseAwake()
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }

        val methodChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = methodChannel

        // The overlay service is started with startForegroundService, which
        // returns before anything can go wrong inside it — so the failures that
        // matter (Android 14 refusing the mediaPlayback service type, the
        // overlay permission revoked between the check and addView) happen with
        // no Result left to fail. This is how they get back to the user instead
        // of being a button that does nothing.
        FloatingPlayerService.onFailure = { message ->
            // The service already runs on the main thread, but the channel is
            // strict about it and a future caller may not be.
            runOnUiThread {
                try {
                    channel?.invokeMethod(ON_FAILED, message)
                } catch (e: Exception) {
                    // The engine can be detached between the failure and this
                    // post. Logged rather than crashed: the failure has already
                    // been logged natively, and there is nobody left to tell.
                    Log.w(TAG, "could not deliver the floating player failure", e)
                }
            }
        }

        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                // The Dart side already gates on the platform; this exists
                // so a future device check has somewhere to live.
                "isSupported" -> result.success(true)

                "hasPermission" -> result.success(canDrawOverlays())

                "requestPermission" -> {
                    openOverlaySettings()
                    // Reports the permission as it stands *now*, which is
                    // almost always false: the grant happens in the
                    // Settings app, in another task, with no result coming
                    // back to us. Dart re-checks when the user returns.
                    result.success(canDrawOverlays())
                }

                "isRunning" -> result.success(FloatingPlayerService.isRunning)

                "start" -> {
                    // Belt and braces with the Dart-side check. A foreground
                    // service typed mediaPlayback is only justified while media
                    // is actually playing, and Android 14 enforces that at
                    // runtime with InvalidForegroundServiceTypeException — so
                    // the one caller that knows the answer sends it, and this
                    // refuses rather than starting a service the OS will kill.
                    val playing = call.argument<Boolean>("playing") == true
                    when {
                        !playing -> {
                            Log.i(TAG, "refusing to float: nothing is playing")
                            result.success(false)
                        }

                        !canDrawOverlays() -> {
                            // Not an error: "you have not granted this yet" is
                            // an ordinary answer, and the Dart side turns it
                            // into the explanation dialog. A PlatformException
                            // here would just be a false alarm in the log.
                            result.success(false)
                        }

                        else -> {
                            startBubble(
                                call.argument<String>("title").orEmpty(),
                                call.argument<String>("subtitle").orEmpty()
                            )
                            result.success(true)
                        }
                    }
                }

                "stop" -> {
                    stopService(Intent(this, FloatingPlayerService::class.java))
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }
    }

    /**
     * Tells Dart when the Activity enters or leaves Picture in Picture.
     *
     * The player plugin only reports PiP it started itself; automatic PiP
     * (armed with setAutoEnterEnabled, entered by leaving the app) is a
     * system transition nobody else hears. A PiP Activity is only paused, so
     * Flutter's lifecycle says "inactive", which the wakelock logic ignores
     * — and from the docked mini player the screen was let sleep under the
     * floated video. PlaybackController.setInPictureInPicture is the reader.
     */
    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        try {
            channel?.invokeMethod(ON_PIP_CHANGED, isInPictureInPictureMode)
        } catch (e: Exception) {
            Log.w(TAG, "could not report the picture-in-picture change", e)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // The service holds this callback in a static field, so leaving it set
        // would pin a dead Activity and its engine for as long as the process
        // lives.
        FloatingPlayerService.onFailure = null
        channel?.setMethodCallHandler(null)
        channel = null
        incoming?.setMethodCallHandler(null)
        incoming = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * Writes the stack of any uncaught JVM exception to a file before the
     * process dies, then lets the usual handler kill it. The system's exit
     * record (below) says *that* it crashed; this says *where*.
     */
    private fun installCrashRecorder() {
        if (crashRecorderInstalled) return
        crashRecorderInstalled = true
        val file = File(applicationContext.filesDir, CRASH_FILE)
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                val trace = Log.getStackTraceString(error).take(16000)
                file.writeText("Time: ${Date()}\nThread: ${thread.name}\n$trace")
            } catch (_: Throwable) {
                // Nothing more can be done in a dying process.
            }
            previous?.uncaughtException(thread, error)
        }
    }

    /**
     * Everything new about how the app last ended: the recorded stack, and
     * Android's own exit records (crash, native crash, not responding, killed
     * for memory, or any death while on screen or playing). Null if there is
     * nothing new. Exit records are kept by Android across updates, so the
     * first launch of a build with this reports crashes from the one before.
     */
    private fun crashReport(): String? {
        val parts = mutableListOf<String>()
        val file = File(filesDir, CRASH_FILE)
        if (file.exists()) {
            parts += "== Crash ==\n" + file.readText()
            file.delete()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val prefs = getSharedPreferences("aibit_crash", MODE_PRIVATE)
            val seen = prefs.getLong("lastExit", 0L)
            var newest = seen
            val manager = getSystemService(ActivityManager::class.java)
            for (exit in manager.getHistoricalProcessExitReasons(packageName, 0, 15)) {
                if (exit.timestamp <= seen) continue
                newest = maxOf(newest, exit.timestamp)
                val visible =
                    exit.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE
                val reason = when (exit.reason) {
                    ApplicationExitInfo.REASON_CRASH -> "crash"
                    ApplicationExitInfo.REASON_CRASH_NATIVE -> "native crash"
                    ApplicationExitInfo.REASON_ANR -> "not responding (ANR)"
                    ApplicationExitInfo.REASON_LOW_MEMORY -> "killed: low memory"
                    ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "killed: resource use"
                    ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "failed to start"
                    ApplicationExitInfo.REASON_SIGNALED,
                    ApplicationExitInfo.REASON_OTHER,
                    ApplicationExitInfo.REASON_UNKNOWN ->
                        if (visible) "killed by the system (reason ${exit.reason})" else null
                    else -> null
                } ?: continue
                val entry = StringBuilder()
                entry.append("== $reason, ${Date(exit.timestamp)} ==\n")
                entry.append("description: ${exit.description}\n")
                entry.append("importance: ${exit.importance}, status: ${exit.status}, ")
                entry.append("pss: ${exit.pss / 1024} MB, rss: ${exit.rss / 1024} MB\n")
                // An ANR's trace is text (a native crash's is binary protobuf).
                if (exit.reason == ApplicationExitInfo.REASON_ANR) {
                    try {
                        exit.traceInputStream?.use { stream ->
                            val bytes = ByteArray(12000)
                            val n = stream.read(bytes)
                            if (n > 0) entry.append(String(bytes, 0, n))
                        }
                    } catch (e: Exception) {
                        entry.append("(trace unreadable: $e)\n")
                    }
                }
                parts += entry.toString()
            }
            if (newest > seen) prefs.edit().putLong("lastExit", newest).apply()
        }
        return if (parts.isEmpty()) null else parts.joinToString("\n\n")
    }

    private fun canDrawOverlays(): Boolean =
        // The permission did not exist before Android 6; on anything older the
        // overlay simply works.
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(this)

    private fun openOverlaySettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:$packageName")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        } catch (e: Exception) {
            // Some manufacturer builds (Xiaomi among them, which is the test
            // device) rename or hide this screen and throw
            // ActivityNotFoundException. Logged rather than crashed: the user
            // can still reach it through the app's own settings page, and a
            // dead-end permission is not worth taking the app down for.
            Log.w(TAG, "could not open the overlay permission screen", e)
        }
    }

    private fun startBubble(title: String, subtitle: String) {
        val intent = Intent(this, FloatingPlayerService::class.java)
            .putExtra(FloatingPlayerService.EXTRA_TITLE, title)
            .putExtra(FloatingPlayerService.EXTRA_SUBTITLE, subtitle)
        // Started while the Activity is in the foreground, which is what makes
        // this legal at all: from Android 12 an app in the background may not
        // start a foreground service. The user tapping the button is the
        // guarantee that we are in front.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }
}
