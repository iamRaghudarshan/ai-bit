package uz.shs.better_player_plus

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat

/**
 * Foreground service that keeps the app alive during background playback.
 * This prevents Android 16's stricter Doze mode from killing network connections
 * when playing HLS live streams in the background.
 */
class BetterPlayerForegroundService : Service() {

    companion object {
        private const val TAG = "BPForegroundService"
        private const val NOTIFICATION_ID = 20772078
        private const val CHANNEL_ID = "better_player_channel"
        private const val CHANNEL_NAME = "Better Player Background Playback"
        private const val WIFI_LOCK_TAG = "better_player_plus:wifi_lock"
        private const val WAKE_LOCK_TAG = "better_player_plus:wake_lock"

        private const val EXTRA_TITLE = "title"
        private const val EXTRA_ACTIVITY_NAME = "activityName"

        // PATCH 35: a start and a stop in quick succession crashed the app.
        // startForegroundService obliges the service to call startForeground
        // within seconds of being created; stopService landing before
        // onStartCommand destroys it without that call, and Android kills the
        // whole process ("did not then call Service.startForeground"). That
        // happened whenever the last player was disposed right after a source
        // was set - closing the mini player while a video loaded. Now a stop
        // that arrives before the service is foreground is only remembered;
        // onStartCommand goes foreground (meeting the obligation) and then
        // stops itself. All of this runs on the main thread.
        private var pendingStart = false
        private var stopRequested = false

        fun start(context: Context, title: String?, activityName: String?) {
            stopRequested = false
            try {
                val intent = Intent(context, BetterPlayerForegroundService::class.java).apply {
                    putExtra(EXTRA_TITLE, title ?: "Playing media")
                    putExtra(EXTRA_ACTIVITY_NAME, activityName ?: "MainActivity")
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                pendingStart = true
            } catch (e: Exception) {
                Log.e(TAG, "Failed to start foreground service", e)
            }
        }

        fun stop(context: Context) {
            if (pendingStart) {
                // Not foreground yet: stopping now is the crash. Let
                // onStartCommand go foreground and stop itself.
                stopRequested = true
                return
            }
            try {
                val intent = Intent(context, BetterPlayerForegroundService::class.java)
                context.stopService(intent)
            } catch (e: Exception) {
                Log.e(TAG, "Failed to stop foreground service", e)
            }
        }
    }

    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Playing media"
        val activityName = intent?.getStringExtra(EXTRA_ACTIVITY_NAME) ?: "MainActivity"

        pendingStart = false
        // PATCH 35: guarded. Android 12+ can refuse startForeground for an
        // app it no longer counts as in use (ForegroundServiceStartNotAllowed),
        // and unguarded that exception took the whole app down. Refused, the
        // service just goes away; playback carries on as it would have
        // without it.
        try {
            createNotificationChannel()
            val notification = buildNotification(title, activityName)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Could not go foreground", e)
            stopSelf()
            return START_NOT_STICKY
        }
        if (stopRequested) {
            stopRequested = false
            stopSelf()
            return START_NOT_STICKY
        }

        acquireWifiLock()
        acquireWakeLock()

        return START_NOT_STICKY
    }

    override fun onDestroy() {
        releaseWifiLock()
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        try {
            val notificationManager =
                getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            notificationManager.cancel(NOTIFICATION_ID)
        } catch (e: Exception) {
            Log.e(TAG, "Error removing notification", e)
        } finally {
            stopSelf()
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps media playing in the background"
                setShowBadge(false)
            }
            val notificationManager = getSystemService(NotificationManager::class.java)
            notificationManager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(title: String, activityName: String): Notification {
        val packageName = applicationContext.packageName
        val notificationIntent = Intent().apply {
            setClassName(packageName, "$packageName.$activityName")
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this, 0, notificationIntent, PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText("Playing in background")
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .setContentIntent(pendingIntent)
            .apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    setCategory(Notification.CATEGORY_SERVICE)
                }
            }
            .build()
    }

    private fun acquireWifiLock() {
        releaseWifiLock() // PATCH 36: same leak as the wake lock.
        try {
            val wifiManager =
                applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            wifiLock = wifiManager?.createWifiLock(
                WifiManager.WIFI_MODE_FULL_HIGH_PERF,
                WIFI_LOCK_TAG
            )?.apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to acquire WiFi lock", e)
        }
    }

    private fun releaseWifiLock() {
        try {
            wifiLock?.let {
                if (it.isHeld) {
                    it.release()
                }
            }
            wifiLock = null
        } catch (e: Exception) {
            Log.e(TAG, "Failed to release WiFi lock", e)
        }
    }

    private fun acquireWakeLock() {
        // PATCH 36: onStartCommand runs once per video, and each run made a
        // new lock and dropped the field's reference to the old one, which
        // then stayed held until its own ten-minute timeout. Release first.
        releaseWakeLock()
        try {
            val powerManager =
                applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
            wakeLock = powerManager?.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                WAKE_LOCK_TAG
            )?.apply {
                setReferenceCounted(false)
                acquire(10 * 60 * 1000L) // 10 minutes timeout
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to acquire wake lock", e)
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let {
                if (it.isHeld) {
                    it.release()
                }
            }
            wakeLock = null
        } catch (e: Exception) {
            Log.e(TAG, "Failed to release wake lock", e)
        }
    }
}
