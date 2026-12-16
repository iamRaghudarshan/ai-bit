package uz.shs.better_player_plus

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import uz.shs.better_player_plus.DataSourceUtils.getUserAgent
import uz.shs.better_player_plus.DataSourceUtils.isHTTP
import uz.shs.better_player_plus.DataSourceUtils.getDataSourceFactory
import io.flutter.plugin.common.EventChannel
import io.flutter.view.TextureRegistry.SurfaceTextureEntry
import io.flutter.plugin.common.MethodChannel
import androidx.media3.ui.PlayerNotificationManager
import androidx.work.WorkManager
import androidx.work.WorkInfo
import androidx.media3.ui.PlayerNotificationManager.MediaDescriptionAdapter
import androidx.media3.ui.PlayerNotificationManager.BitmapCallback
import androidx.work.OneTimeWorkRequest
import android.util.Log
import android.view.Surface
import androidx.annotation.OptIn
import androidx.lifecycle.Observer
import androidx.media3.extractor.DefaultExtractorsFactory
import io.flutter.plugin.common.EventChannel.EventSink
import androidx.work.Data
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.dash.DefaultDashChunkSource
import androidx.media3.exoplayer.drm.DefaultDrmSessionManager
import androidx.media3.exoplayer.drm.DrmSessionManager
import androidx.media3.exoplayer.drm.DrmSessionManagerProvider
import androidx.media3.exoplayer.drm.DummyExoMediaDrm
import androidx.media3.exoplayer.drm.FrameworkMediaDrm
import androidx.media3.exoplayer.drm.HttpMediaDrmCallback
import androidx.media3.exoplayer.drm.LocalMediaDrmCallback
import androidx.media3.exoplayer.drm.UnsupportedDrmException
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.smoothstreaming.DefaultSsChunkSource
import androidx.media3.exoplayer.smoothstreaming.SsMediaSource
import androidx.media3.exoplayer.source.ClippingMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.preload.PreloadException
import androidx.media3.exoplayer.source.preload.PreloadMediaSource
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import java.io.File
import java.lang.Exception
import java.lang.IllegalStateException
import java.util.*
import kotlin.math.max
import kotlin.math.min
import androidx.core.net.toUri

@UnstableApi
internal class BetterPlayer(
    context: Context,
    private val eventChannel: EventChannel,
    private val textureEntry: SurfaceTextureEntry,
    customDefaultLoadControl: CustomDefaultLoadControl?,
    result: MethodChannel.Result
) {
    private val exoPlayer: ExoPlayer?
    private val eventSink = QueuingEventSink()
    private val trackSelector: DefaultTrackSelector = DefaultTrackSelector(context)
    private val loadControl: LoadControl
    private var isInitialized = false
    private var surface: Surface? = null
    // PATCH 18: the surface an overlay window has lent us, or null when the
    // video is going to Flutter as usual. Kept SEPARATE from `surface` above on
    // purpose — `surface` is Flutter's, is assigned exactly once in
    // setupVideoPlayer, and is never overwritten by the handoff, which is what
    // makes detaching a guaranteed restore rather than a hope.
    private var externalSurface: Surface? = null
    private var key: String? = null
    private var playerNotificationManager: PlayerNotificationManager? = null
    private var refreshHandler: Handler? = null
    private var refreshRunnable: Runnable? = null
    private var exoPlayerEventListener: Player.Listener? = null
    private var bitmap: Bitmap? = null
    private var mediaSession: MediaSessionCompat? = null
    private var drmSessionManager: DrmSessionManager? = null
    private val workManager: WorkManager
    private val workerObserverMap: HashMap<UUID, Observer<WorkInfo?>>
    private val customDefaultLoadControl: CustomDefaultLoadControl =
        customDefaultLoadControl ?: CustomDefaultLoadControl()
    private var lastSendBufferedPosition = 0L

    init {
        val loadBuilder = DefaultLoadControl.Builder()
        loadBuilder.setBufferDurationsMs(
            this.customDefaultLoadControl.minBufferMs,
            this.customDefaultLoadControl.maxBufferMs,
            this.customDefaultLoadControl.bufferForPlaybackMs,
            this.customDefaultLoadControl.bufferForPlaybackAfterRebufferMs
        )
        loadControl = loadBuilder.build()
        exoPlayer = ExoPlayer.Builder(context)
            .setTrackSelector(trackSelector)
            .setLoadControl(loadControl)
            // PATCH: hold a CPU wake lock and a Wi-Fi lock while playing. With
            // the screen off nothing else keeps the device awake between the
            // audio HAL's bursts, and a stream that buffered or a video that
            // ended and was about to be followed by the next one simply
            // stopped - the next request never went out. WAKE_LOCK is already
            // in the host manifest. See PATCHES.md #25.
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
        workManager = WorkManager.getInstance(context)
        workerObserverMap = HashMap()
        setupVideoPlayer(eventChannel, textureEntry, result)
    }

    @OptIn(UnstableApi::class)
    fun setDataSource(
        context: Context,
        key: String?,
        dataSource: String?,
        formatHint: String?,
        result: MethodChannel.Result,
        headers: Map<String, String>?,
        useCache: Boolean,
        maxCacheSize: Long,
        maxCacheFileSize: Long,
        overriddenDuration: Long,
        licenseUrl: String?,
        drmHeaders: Map<String, String>?,
        cacheKey: String?,
        clearKey: String?
    ) {
        this.key = key
        isInitialized = false
        val uri = dataSource?.toUri()
        var dataSourceFactory: DataSource.Factory?
        val userAgent = getUserAgent(headers)
        if (!licenseUrl.isNullOrEmpty()) {
            val httpMediaDrmCallback =
                HttpMediaDrmCallback(licenseUrl, DefaultHttpDataSource.Factory())
            if (drmHeaders != null) {
                for ((drmKey, drmValue) in drmHeaders) {
                    httpMediaDrmCallback.setKeyRequestProperty(drmKey, drmValue)
                }
            }
            val drmSchemeUuid = Util.getDrmUuid("widevine")
            if (drmSchemeUuid != null) {
                drmSessionManager = DefaultDrmSessionManager.Builder()
                    .setUuidAndExoMediaDrmProvider(
                        drmSchemeUuid
                    ) { uuid: UUID? ->
                        try {
                            val mediaDrm = FrameworkMediaDrm.newInstance(uuid!!)
                            // Force L3.
                            mediaDrm.setPropertyString("securityLevel", "L3")
                            return@setUuidAndExoMediaDrmProvider mediaDrm
                        } catch (_: UnsupportedDrmException) {
                            return@setUuidAndExoMediaDrmProvider DummyExoMediaDrm()
                        }
                    }
                    .setMultiSession(false)
                    .build(httpMediaDrmCallback)
            }
        } else if (!clearKey.isNullOrEmpty()) {
            DefaultDrmSessionManager.Builder()
                .setUuidAndExoMediaDrmProvider(
                    C.CLEARKEY_UUID,
                    FrameworkMediaDrm.DEFAULT_PROVIDER
                ).build(LocalMediaDrmCallback(clearKey.toByteArray()))
        } else {
            drmSessionManager = null
        }
        if (isHTTP(uri)) {
            dataSourceFactory = getDataSourceFactory(userAgent, headers)
            if (useCache && maxCacheSize > 0 && maxCacheFileSize > 0) {
                dataSourceFactory = CacheDataSourceFactory(
                    context,
                    maxCacheSize,
                    maxCacheFileSize,
                    dataSourceFactory
                )
            }
        } else {
            // PATCH: wrap the HTTP factory instead of discarding it.
            //
            // The original built a bare DefaultDataSource.Factory here, which
            // was fine while a non-HTTP URI meant a local media file. It stops
            // being fine for a *manifest* on local disk whose segments are
            // remote, which is how AI BIT plays anything above 360p: it
            // generates a DASH manifest from YouTube's separate video and audio
            // tracks, writes it to the cache directory, and hands the player a
            // file:// URL (see lib/src/data/dash_manifest.dart). The manifest
            // loads from disk; every segment is fetched from googlevideo.
            //
            // DefaultDataSource does reach HTTP on its own, so playback worked
            // — but through its own internal factory, so the User-Agent and
            // headers the host app passed were silently dropped for exactly
            // the requests that carry the video. Passing the configured HTTP
            // factory as the upstream keeps file:// resolution (DefaultDataSource
            // still handles that itself) and restores the headers for the rest.
            dataSourceFactory = DefaultDataSource.Factory(
                context,
                getDataSourceFactory(userAgent, headers)
            )
        }
        // PATCH 34: the next video, already buffered while this one played.
        val ready = takePreload(dataSource)
        if (ready != null &&
            !useCache &&
            overriddenDuration == 0L &&
            licenseUrl.isNullOrEmpty() &&
            clearKey.isNullOrEmpty()
        ) {
            Log.d(TAG, "Starting from the preloaded source")
            exoPlayer?.setMediaSource(ready)
            exoPlayer?.prepare()
            result.success(null)
            return
        }
        ready?.releasePreloadMediaSource()
        val mediaSource = buildMediaSource(uri, dataSourceFactory, formatHint, cacheKey, context)
        if (overriddenDuration != 0L) {
            val clippingMediaSource = ClippingMediaSource.Builder(mediaSource)
                .setStartPositionMs(0)
                .setEndPositionMs(overriddenDuration * 1000)
                .build()
            exoPlayer?.setMediaSource(clippingMediaSource)
        } else {
            exoPlayer?.setMediaSource(mediaSource)
        }
        exoPlayer?.prepare()
        result.success(null)
    }

    // PATCH 34: buffer the opening of the next video while this one plays, as
    // YouTube's own player does, so autoplay and Next start without a spinner.
    //
    // A PreloadMediaSource prepares the source, selects tracks and loads its
    // first seconds with this player's load control and an identical track
    // selector; handed to setMediaSource, its period is adopted as it stands
    // instead of being fetched again. Only one is kept, and only for the URL
    // the app said comes next — any other source releases it.
    private var preloadedUri: String? = null
    private var preloaded: PreloadMediaSource? = null
    private var preloadSelector: DefaultTrackSelector? = null

    fun preloadNext(
        context: Context,
        dataSource: String,
        formatHint: String?,
        headers: Map<String, String>?
    ) {
        val player = exoPlayer ?: return
        if (dataSource == preloadedUri) return
        releasePreload()
        val uri = dataSource.toUri()
        if (!isHTTP(uri)) return
        try {
            val bandwidthMeter = DefaultBandwidthMeter.getSingletonInstance(context)
            // Its own selector, as media3's preload manager uses: init() binds a
            // selector to one owner, and the player already owns its own. It
            // carries the player's constraints (the chosen quality, audio mode's
            // smallest picture), so the tracks it buffers are the ones the
            // player will want and the preloaded period can be adopted whole.
            val selector = preloadSelector ?: DefaultTrackSelector(context).also {
                it.init({}, bandwidthMeter)
                preloadSelector = it
            }
            selector.setParameters(trackSelector.parameters)
            val capabilities = Array(player.rendererCount) { player.getRenderer(it).capabilities }
            val control = object : PreloadMediaSource.PreloadControl {
                override fun onSourcePrepared(source: PreloadMediaSource): Boolean = true

                override fun onTracksSelected(source: PreloadMediaSource): Boolean = true

                override fun onContinueLoadingRequested(
                    source: PreloadMediaSource,
                    bufferedPositionUs: Long
                ): Boolean = bufferedPositionUs < PRELOAD_TARGET_US

                override fun onUsedByPlayer(source: PreloadMediaSource) {}

                override fun onPreloadError(error: PreloadException, source: PreloadMediaSource) {
                    Log.w(TAG, "Preload failed: $error")
                    // Called on the playback thread; the fields are the main
                    // thread's. A failed preload is simply dropped, and the
                    // next video then loads the ordinary way.
                    Handler(Looper.getMainLooper()).post {
                        if (preloaded === source) releasePreload()
                    }
                }
            }
            val factory = getDataSourceFactory(getUserAgent(headers), headers)
            val inner = buildMediaSource(uri, factory, formatHint, null, context)
            val source = PreloadMediaSource.Factory(
                DefaultMediaSourceFactory(context),
                control,
                selector,
                bandwidthMeter,
                capabilities,
                loadControl,
                player.playbackLooper
            ).createMediaSource(inner)
            preloaded = source
            preloadedUri = dataSource
            source.preload(0)
            Log.d(TAG, "Preloading the next video")
        } catch (e: Exception) {
            Log.w(TAG, "Preload not started: $e")
            releasePreload()
        }
    }

    /** The preloaded source for [dataSource], handed over; null otherwise. */
    private fun takePreload(dataSource: String?): PreloadMediaSource? {
        val source = preloaded ?: return null
        if (dataSource == null || dataSource != preloadedUri) {
            releasePreload()
            return null
        }
        preloaded = null
        preloadedUri = null
        return source
    }

    fun releasePreload() {
        val source = preloaded
        preloaded = null
        preloadedUri = null
        try {
            source?.releasePreloadMediaSource()
        } catch (e: Exception) {
            Log.w(TAG, "Preload not released: $e")
        }
    }

    fun setupPlayerNotification(
        context: Context, title: String, author: String?,
        imageUrl: String?, notificationChannelName: String?,
        activityName: String
    ) {
        // PATCH: tear the previous notification down before building another.
        //
        // This runs for every data source, and each run built a fresh
        // PlayerNotificationManager, event listener and one-second refresh
        // handler while leaving the last set alive. Their adapters capture the
        // title and artwork of the video they were made for, so with one
        // long-lived player the old ones kept rewriting the notification with
        // the previous video's details — the same flicker seen on the iOS lock
        // screen, plus a handler leaked per video.
        disposeRemoteNotifications()

        BetterPlayerForegroundService.start(context, title, activityName)
        val mediaDescriptionAdapter: MediaDescriptionAdapter = object : MediaDescriptionAdapter {
            override fun getCurrentContentTitle(player: Player): String {
                return title
            }

            @SuppressLint("UnspecifiedImmutableFlag")
            override fun createCurrentContentIntent(player: Player): PendingIntent? {
                val packageName = context.applicationContext.packageName
                val notificationIntent = Intent()
                notificationIntent.setClassName(
                    packageName,
                    "$packageName.$activityName"
                )
                notificationIntent.flags = (Intent.FLAG_ACTIVITY_CLEAR_TOP
                        or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                return PendingIntent.getActivity(
                    context, 0,
                    notificationIntent,
                    PendingIntent.FLAG_IMMUTABLE
                )
            }

            override fun getCurrentContentText(player: Player): String? {
                return author
            }

            override fun getCurrentLargeIcon(
                player: Player,
                callback: BitmapCallback
            ): Bitmap? {
                if (imageUrl == null) {
                    return null
                }
                if (bitmap != null) {
                    return bitmap
                }
                val imageWorkRequest = OneTimeWorkRequest.Builder(ImageWorker::class.java)
                    .addTag(imageUrl)
                    .setInputData(
                        Data.Builder()
                            .putString(BetterPlayerPlugin.URL_PARAMETER, imageUrl)
                            .build()
                    )
                    .build()
                workManager.enqueue(imageWorkRequest)
                val workInfoObserver = Observer { workInfo: WorkInfo? ->
                    try {
                        if (workInfo != null) {
                            val state = workInfo.state
                            if (state == WorkInfo.State.SUCCEEDED) {
                                val outputData = workInfo.outputData
                                val filePath =
                                    outputData.getString(BetterPlayerPlugin.FILE_PATH_PARAMETER)
                                //Bitmap here is already processed and it's very small, so it won't
                                //break anything.
                                bitmap = BitmapFactory.decodeFile(filePath)
                                bitmap?.let { bitmap ->
                                    callback.onBitmap(bitmap)
                                    // PATCH: put the art on the media session too,
                                    // so the lock screen shows the thumbnail, not
                                    // just play/pause on a blank card.
                                    updateMediaSessionMetadata(title, author)
                                }
                            }
                            if (state == WorkInfo.State.SUCCEEDED || state == WorkInfo.State.CANCELLED || state == WorkInfo.State.FAILED) {
                                val uuid = imageWorkRequest.id
                                val observer = workerObserverMap.remove(uuid)
                                if (observer != null) {
                                    workManager.getWorkInfoByIdLiveData(uuid)
                                        .removeObserver(observer)
                                }
                            }
                        }
                    } catch (exception: Exception) {
                        Log.e(TAG, "Image select error: $exception")
                    }
                }
                val workerUuid = imageWorkRequest.id
                workManager.getWorkInfoByIdLiveData(workerUuid)
                    .observeForever(workInfoObserver)
                workerObserverMap[workerUuid] = workInfoObserver
                return null
            }
        }
        // PATCH: the channel is created whether or not the host named it. The
        // original only created the default one, so a host-supplied name was
        // used as the id of a channel that did not exist and Android 8+
        // dropped the media notification ("No Channel found") - no transport
        // controls in the shade or on the lock screen. See PATCHES.md #27.
        val playerNotificationChannelName =
            notificationChannelName ?: DEFAULT_NOTIFICATION_CHANNEL
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val notificationManager = context.getSystemService(
                NotificationManager::class.java
            )
            if (notificationManager.getNotificationChannel(playerNotificationChannelName) == null) {
                val channel = NotificationChannel(
                    playerNotificationChannelName,
                    playerNotificationChannelName,
                    NotificationManager.IMPORTANCE_LOW
                )
                channel.description = playerNotificationChannelName
                channel.setShowBadge(false)
                notificationManager.createNotificationChannel(channel)
            }
        }

        playerNotificationManager = PlayerNotificationManager.Builder(
            context, NOTIFICATION_ID,
            playerNotificationChannelName
        ).setMediaDescriptionAdapter(mediaDescriptionAdapter).build()

        playerNotificationManager?.apply {

            exoPlayer?.let {
                // PATCH: the skip buttons were hard-disabled here, so the
                // notification and lock screen could never show them and the
                // host app had no way to turn them on. ExoPlayer has a single
                // media item, so it would refuse to skip on its own; the
                // forwarding player below reports the taps instead and the app
                // decides what "next" means.
                setPlayer(SkipReportingPlayer(exoPlayer, eventSink))
                setUseNextAction(true)
                setUsePreviousAction(true)
                setUseNextActionInCompactView(true)
                setUsePreviousActionInCompactView(true)
                setUseStopAction(false)
            }
        }

        // PATCH: make sure an active media session exists during background
        // playback, so the lock screen shows transport controls.
        //
        // setupMediaSession was only ever called when entering PiP, so ordinary
        // background playback had no active MediaSession for the system to bind
        // its lock-screen media widget to — hence no play/pause or skip on the
        // lock screen at all. The refresh handler and event listener below
        // already push playback state and metadata into this session once it
        // exists; they were writing to nothing. (The notification manager's
        // own setMediaSessionToken is skipped: media3's overload wants a
        // different token type than MediaSessionCompat provides, and an active
        // session is what the lock screen actually binds to.)
        if (mediaSession == null) {
            setupMediaSession(context)
        }
        // Seed the lock-screen widget with title and channel immediately; the
        // artwork follows once the image has downloaded.
        updateMediaSessionMetadata(title, author)

        refreshHandler = Handler(Looper.getMainLooper())
        refreshRunnable = Runnable {
            // PATCH 33: "meant to be playing", not "frames moving". While the
            // next video buffers, isPlaying is false, so a headset press read
            // the session as paused and sent play — the press that should have
            // paused did nothing.
            val wantsToPlay = exoPlayer?.let {
                it.isPlaying || (it.playWhenReady &&
                    it.playbackState != Player.STATE_ENDED &&
                    it.playbackState != Player.STATE_IDLE)
            } ?: false
            val playbackState: PlaybackStateCompat = if (wantsToPlay) {
                PlaybackStateCompat.Builder()
                    .setActions(MEDIA_SESSION_ACTIONS)
                    .setState(PlaybackStateCompat.STATE_PLAYING, position, 1.0f)
                    .build()
            } else {
                PlaybackStateCompat.Builder()
                    .setActions(MEDIA_SESSION_ACTIONS)
                    .setState(PlaybackStateCompat.STATE_PAUSED, position, 1.0f)
                    .build()
            }
            mediaSession?.setPlaybackState(playbackState)
            refreshHandler?.postDelayed(refreshRunnable!!, 1000)
        }
        refreshHandler?.postDelayed(refreshRunnable!!, 0)
        exoPlayerEventListener = object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                // PATCH: full metadata, not just duration. The lock-screen media
                // widget renders the title, channel and artwork from the media
                // session's metadata, and this only ever set the duration — so
                // even with an active session the widget had nothing to show.
                updateMediaSessionMetadata(title, author)
            }
        }
        exoPlayerEventListener?.let { exoPlayerEventListener ->
            exoPlayer?.addListener(exoPlayerEventListener)
        }
        exoPlayer?.seekTo(0)
    }

    // PATCH: the lock-screen media widget reads what to show from the media
    // session's metadata. The plugin only ever put the duration there, so the
    // widget had no title, channel or artwork to display — which on some
    // launchers means it does not appear at all. This fills in all of it, and
    // adds the artwork once the async image load has produced a bitmap.
    private fun updateMediaSessionMetadata(title: String, author: String?) {
        val builder = MediaMetadataCompat.Builder()
            .putString(MediaMetadataCompat.METADATA_KEY_TITLE, title)
            .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, author ?: "")
            .putString(MediaMetadataCompat.METADATA_KEY_DISPLAY_TITLE, title)
            .putString(MediaMetadataCompat.METADATA_KEY_DISPLAY_SUBTITLE, author ?: "")
            .putLong(MediaMetadataCompat.METADATA_KEY_DURATION, getDuration())
        bitmap?.let {
            builder.putBitmap(MediaMetadataCompat.METADATA_KEY_ALBUM_ART, it)
            builder.putBitmap(MediaMetadataCompat.METADATA_KEY_DISPLAY_ICON, it)
        }
        mediaSession?.setMetadata(builder.build())
    }

    fun disposeRemoteNotifications() {
        exoPlayerEventListener?.let { exoPlayerEventListener ->
            exoPlayer?.removeListener(exoPlayerEventListener)
        }
        if (refreshHandler != null) {
            refreshHandler?.removeCallbacksAndMessages(null)
            refreshHandler = null
            refreshRunnable = null
        }
        if (playerNotificationManager != null) {
            playerNotificationManager?.setPlayer(null)
        }
        bitmap = null
    }

    private fun buildMediaSource(
        uri: Uri?,
        mediaDataSourceFactory: DataSource.Factory,
        formatHint: String?,
        cacheKey: String?,
        context: Context
    ): MediaSource {
        val type: Int
        if (formatHint == null) {
            // PATCH: the original did `lastPathSegment.split(".")[1]`, which
            // throws IndexOutOfBoundsException on any URL whose last segment has
            // no dot — and a googlevideo stream URL never has a file extension.
            // Every progressive (non-HLS) video therefore failed to start with
            // "IndexOutOfBoundsException: Index: 1, Size: 1", the Android twin of
            // the iOS no-extension problem. Take the text after the final dot
            // when there is one, otherwise none — inferContentTypeForExtension
            // returns CONTENT_TYPE_OTHER for an empty string, which is the
            // correct progressive source.
            val lastPathSegment = uri?.lastPathSegment ?: ""
            val dot = lastPathSegment.lastIndexOf('.')
            val extension = if (dot >= 0) lastPathSegment.substring(dot + 1) else ""
            type = Util.inferContentTypeForExtension(extension)
        } else {
            type = when (formatHint) {
                FORMAT_SS -> C.CONTENT_TYPE_SS
                FORMAT_DASH -> C.CONTENT_TYPE_DASH
                FORMAT_HLS -> C.CONTENT_TYPE_HLS
                FORMAT_OTHER -> C.CONTENT_TYPE_OTHER
                else -> -1
            }
        }
        val mediaItemBuilder = MediaItem.Builder()
        mediaItemBuilder.setUri(uri)
        if (!cacheKey.isNullOrEmpty()) {
            mediaItemBuilder.setCustomCacheKey(cacheKey)
        }
        val mediaItem = mediaItemBuilder.build()
        val drmSessionManagerProvider: DrmSessionManagerProvider? = drmSessionManager?.let { drmSessionManager ->
            DrmSessionManagerProvider { drmSessionManager }
        }

        return when (type) {
            C.CONTENT_TYPE_SS -> SsMediaSource.Factory(
                DefaultSsChunkSource.Factory(mediaDataSourceFactory),
                DefaultDataSource.Factory(context, mediaDataSourceFactory)
            ).apply {
                if (drmSessionManagerProvider != null) {
                    setDrmSessionManagerProvider(drmSessionManagerProvider)
                }
            }.createMediaSource(mediaItem)

            C.CONTENT_TYPE_DASH -> DashMediaSource.Factory(
                DefaultDashChunkSource.Factory(mediaDataSourceFactory),
                DefaultDataSource.Factory(context, mediaDataSourceFactory)
            ).apply {
                if (drmSessionManagerProvider != null) {
                    setDrmSessionManagerProvider(drmSessionManagerProvider)
                }
            }.createMediaSource(mediaItem)

            C.CONTENT_TYPE_HLS -> HlsMediaSource.Factory(mediaDataSourceFactory)
                .apply {
                    if (drmSessionManagerProvider != null) {
                        setDrmSessionManagerProvider(drmSessionManagerProvider)
                    }
                }.createMediaSource(mediaItem)

            C.CONTENT_TYPE_OTHER -> ProgressiveMediaSource.Factory(
                mediaDataSourceFactory,
                DefaultExtractorsFactory()
            ).apply {
                if (drmSessionManagerProvider != null) {
                    setDrmSessionManagerProvider(drmSessionManagerProvider)
                }
            }.createMediaSource(mediaItem)

            else -> {
                throw IllegalStateException("Unsupported type: $type")
            }
        }
    }

    private fun setupVideoPlayer(
        eventChannel: EventChannel, textureEntry: SurfaceTextureEntry, result: MethodChannel.Result
    ) {
        eventChannel.setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(o: Any?, sink: EventSink) {
                    eventSink.setDelegate(sink)
                }

                override fun onCancel(o: Any?) {
                    eventSink.setDelegate(null)
                }
            },
        )
        surface = Surface(textureEntry.surfaceTexture())
        exoPlayer?.setVideoSurface(surface)
        // PATCH 18: make this the player the surface bridge means by "current".
        // Registering at creation as well as in play() means a paused player
        // that has never been started can still be floated.
        BetterPlayerSurfaceBridge.register(this)
        // PATCH: was `true`, which passes handleAudioFocus = false and leaves
        // ExoPlayer ignoring audio focus entirely — an incoming call ducked the
        // audio while the video carried on playing underneath it, and kept
        // going past the end of the call. Handling focus makes ExoPlayer pause
        // for a call and resume afterwards, which is what every other player
        // does.
        setAudioAttributes(exoPlayer, false)
        exoPlayer?.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                when (playbackState) {
                    Player.STATE_BUFFERING -> {
                        sendBufferingUpdate(true)
                        val event: MutableMap<String, Any> = HashMap()
                        event["event"] = "bufferingStart"
                        eventSink.success(event)
                    }

                    Player.STATE_READY -> {
                        if (!isInitialized) {
                            isInitialized = true
                            sendInitialized()
                        }
                        val event: MutableMap<String, Any> = HashMap()
                        event["event"] = "bufferingEnd"
                        eventSink.success(event)
                    }

                    Player.STATE_ENDED -> {
                        val event: MutableMap<String, Any?> = HashMap()
                        event["event"] = "completed"
                        event["key"] = key
                        eventSink.success(event)
                    }

                    Player.STATE_IDLE -> {
                        //no-op
                    }
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                eventSink.error("VideoError", "Video player had error $error", "")
            }
        })
        val reply: MutableMap<String, Any> = HashMap()
        reply["textureId"] = textureEntry.id()
        result.success(reply)
    }

    fun sendBufferingUpdate(isFromBufferingStart: Boolean) {
        val bufferedPosition = exoPlayer?.bufferedPosition ?: 0L
        if (isFromBufferingStart || bufferedPosition != lastSendBufferedPosition) {
            val event: MutableMap<String, Any> = HashMap()
            event["event"] = "bufferingUpdate"
            val range: List<Number?> = listOf(0, bufferedPosition)
            // iOS supports a list of buffered ranges, so here is a list with a single range.
            event["values"] = listOf(range)
            eventSink.success(event)
            lastSendBufferedPosition = bufferedPosition
        }
    }

    @Suppress("DEPRECATION")
    private fun setAudioAttributes(exoPlayer: ExoPlayer?, mixWithOthers: Boolean) {
        exoPlayer?.setAudioAttributes(
            AudioAttributes.Builder()
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build(),
            !mixWithOthers
        )
    }

    fun play() {
        // PATCH 18: whichever player was last told to play is the one the
        // floating overlay should borrow video from. Cheap volatile write.
        BetterPlayerSurfaceBridge.register(this)
        exoPlayer?.playWhenReady = true
    }

    fun pause() {
        exoPlayer?.playWhenReady = false
    }

    fun setLooping(value: Boolean) {
        exoPlayer?.repeatMode = if (value) Player.REPEAT_MODE_ALL else Player.REPEAT_MODE_OFF
    }

    fun setVolume(value: Double) {
        val bracketedValue = max(0.0, min(1.0, value))
            .toFloat()
        exoPlayer?.volume = bracketedValue
    }

    fun setSpeed(value: Double) {
        val bracketedValue = value.toFloat()
        val playbackParameters = PlaybackParameters(bracketedValue)
        exoPlayer?.playbackParameters = playbackParameters
    }

    fun setTrackParameters(width: Int, height: Int, bitrate: Int) {
        val parametersBuilder = trackSelector.buildUponParameters()
        if (width != 0 && height != 0) {
            parametersBuilder.setMaxVideoSize(width, height)
        }
        if (bitrate != 0) {
            parametersBuilder.setMaxVideoBitrate(bitrate)
        }
        if (width == 0 && height == 0 && bitrate == 0) {
            parametersBuilder.clearVideoSizeConstraints()
            parametersBuilder.setMaxVideoBitrate(Int.MAX_VALUE)
        }
        trackSelector.setParameters(parametersBuilder)
    }

    fun seekTo(location: Int) {
        exoPlayer?.seekTo(location.toLong())
    }

    val position: Long
        get() = exoPlayer?.currentPosition ?: 0L

    val absolutePosition: Long
        get() {
            exoPlayer?.let { player ->
                val timeline = player.currentTimeline
                if (!timeline.isEmpty) {
                    val windowStartTimeMs =
                        timeline.getWindow(0, Timeline.Window()).windowStartTimeMs
                    val pos = player.currentPosition
                    return windowStartTimeMs + pos
                }
            }
            return exoPlayer?.currentPosition ?: 0L
        }

    private fun sendInitialized() {
        if (isInitialized) {
            val event: MutableMap<String, Any?> = HashMap()
            event["event"] = "initialized"
            event["key"] = key
            event["duration"] = getDuration()
            exoPlayer?.let { player ->
                player.videoFormat?.let { videoFormat ->
                    var width = videoFormat.width
                    var height = videoFormat.height
                    val rotationDegrees = videoFormat.rotationDegrees
                    // Switch the width/height if video was taken in portrait mode
                    if (rotationDegrees == 90 || rotationDegrees == 270) {
                        width = videoFormat.height
                        height = videoFormat.width
                    }
                    event["width"] = width
                    event["height"] = height
                }
            }
            eventSink.success(event)
        }
    }

    private fun getDuration(): Long = exoPlayer?.duration ?: 0L

    /**
     * Create media session which will be used in notifications, pip mode.
     *
     * @param context                - android context
     * @return - configured MediaSession instance
     */
    @SuppressLint("InlinedApi")
    fun setupMediaSession(context: Context?): MediaSessionCompat? {
        mediaSession?.release()
        context?.let {

            val mediaButtonIntent = Intent(Intent.ACTION_MEDIA_BUTTON)
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                0, mediaButtonIntent,
                PendingIntent.FLAG_IMMUTABLE
            )
            val mediaSession = MediaSessionCompat(context, TAG, null, pendingIntent)
            // PATCH 33: headset, neckband and car buttons. Android hands a
            // Bluetooth play/pause/next press to the active media session, and
            // this callback handled only seeking — the base class's onPlay,
            // onPause and onSkipTo* do nothing, so the buttons were dead (and
            // the actions were not even advertised, so the compat key handler
            // refused them before reaching the callback). A play on a finished
            // video is reported as "next": the app owns the queue and decides
            // whether that means autoplay or a replay.
            mediaSession.setCallback(object : MediaSessionCompat.Callback() {
                override fun onSeekTo(pos: Long) {
                    sendSeekToEvent(pos)
                    super.onSeekTo(pos)
                }

                override fun onPlay() {
                    if (exoPlayer?.playbackState == Player.STATE_ENDED) {
                        reportRemote("skipToNext")
                    } else {
                        play()
                    }
                }

                override fun onPause() {
                    pause()
                }

                override fun onStop() {
                    pause()
                }

                override fun onSkipToNext() {
                    reportRemote("skipToNext")
                }

                override fun onSkipToPrevious() {
                    reportRemote("skipToPrevious")
                }
            })
            mediaSession.isActive = true
//            val mediaSessionConnector = MediaSessionConnector(mediaSession)
//            mediaSessionConnector.setPlayer(exoPlayer)
            this.mediaSession = mediaSession
            return mediaSession
        }
        return null

    }

    private fun reportRemote(name: String) {
        val event: MutableMap<String, Any> = HashMap()
        event["event"] = name
        eventSink.success(event)
    }

    fun onPictureInPictureStatusChanged(inPip: Boolean) {
        val event: MutableMap<String, Any> = HashMap()
        event["event"] = if (inPip) "pipStart" else "pipStop"
        eventSink.success(event)
    }

    fun disposeMediaSession() {
        if (mediaSession != null) {
            mediaSession?.release()
        }
        mediaSession = null
    }

    fun setAudioTrack(name: String, index: Int) {
        try {
            val mappedTrackInfo = trackSelector.currentMappedTrackInfo
            if (mappedTrackInfo != null) {
                for (rendererIndex in 0 until mappedTrackInfo.rendererCount) {
                    if (mappedTrackInfo.getRendererType(rendererIndex) != C.TRACK_TYPE_AUDIO) {
                        continue
                    }
                    val trackGroupArray = mappedTrackInfo.getTrackGroups(rendererIndex)
                    var hasElementWithoutLabel = false
                    var hasStrangeAudioTrack = false
                    for (groupIndex in 0 until trackGroupArray.length) {
                        val group = trackGroupArray[groupIndex]
                        for (groupElementIndex in 0 until group.length) {
                            val format = group.getFormat(groupElementIndex)
                            if (format.label == null) {
                                hasElementWithoutLabel = true
                            }
                            if (format.id != null && format.id == "1/15") {
                                hasStrangeAudioTrack = true
                            }
                        }
                    }
                    for (groupIndex in 0 until trackGroupArray.length) {
                        val group = trackGroupArray[groupIndex]
                        for (groupElementIndex in 0 until group.length) {
                            val label = group.getFormat(groupElementIndex).label
                            // Exact match by label and provided group index
                            if (name == label && index == groupIndex) {
                                setAudioTrack(rendererIndex, groupIndex, groupElementIndex)
                                return
                            }

                            ///Fallback option
                            if (!hasStrangeAudioTrack && hasElementWithoutLabel && index == groupIndex) {
                                // When labels are missing, default to the first track within the group
                                val safeTrackIndex = if (group.length > 0) 0 else groupElementIndex
                                setAudioTrack(rendererIndex, groupIndex, safeTrackIndex)
                                return
                            }
                            ///Fallback option
                            if (hasStrangeAudioTrack && name == label) {
                                setAudioTrack(rendererIndex, groupIndex, groupElementIndex)
                                return
                            }
                        }
                    }
                }
            }
        } catch (exception: Exception) {
            Log.e(TAG, "setAudioTrack failed$exception")
        }
    }

    private fun setAudioTrack(rendererIndex: Int, groupIndex: Int, trackIndex: Int) {
        val mappedTrackInfo = trackSelector.currentMappedTrackInfo
        if (mappedTrackInfo != null) {
            val trackGroups = mappedTrackInfo.getTrackGroups(rendererIndex)
            if (groupIndex >= 0 && groupIndex < trackGroups.length) {
                val group = trackGroups.get(groupIndex)
                val safeTrackIndex = trackIndex.coerceIn(0, group.length - 1)

		val builder = trackSelector.parameters
    			.buildUpon()
    			.setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
    			.clearOverridesOfType(C.TRACK_TYPE_AUDIO)
    			.addOverride(
        			TrackSelectionOverride(group, safeTrackIndex)
    			)


                trackSelector.setParameters(builder)
            } else {
                Log.e(TAG, "setAudioTrack: groupIndex out of bounds: $groupIndex")
            }
        }
    }

    private fun sendSeekToEvent(positionMs: Long) {
        exoPlayer?.seekTo(positionMs)
        val event: MutableMap<String, Any> = HashMap()
        event["event"] = "seek"
        event["position"] = positionMs
        eventSink.success(event)
    }

    fun setMixWithOthers(mixWithOthers: Boolean) {
        setAudioAttributes(exoPlayer, mixWithOthers)
    }

    /**
     * PATCH 18: send the video to a surface owned by someone else — AI BIT's
     * floating overlay window. See BetterPlayerSurfaceBridge for why this is a
     * surface move rather than a second player.
     *
     * The Flutter texture goes blank (in practice it holds the last decoded
     * frame) for as long as this is attached. That is correct and is exactly
     * how system Picture-in-Picture behaves: there is one decoder and one
     * output, and the output is now somewhere else.
     */
    internal fun attachExternalSurface(external: Surface) {
        if (!external.isValid) {
            Log.w(TAG, "attachExternalSurface: surface already dead, ignoring")
            return
        }
        externalSurface = external
        exoPlayer?.setVideoSurface(external)
    }

    /**
     * PATCH 18: give the video back to Flutter.
     *
     * This is the path most likely to leave the app broken if it is wrong — a
     * missed restore means every video is black until the process restarts —
     * so it is deliberately blunt: idempotent, never assumes it was called from
     * the same place twice, and falls back to clearing the surface rather than
     * leaving ExoPlayer rendering into a destroyed one.
     */
    internal fun detachExternalSurface() {
        if (externalSurface == null) return
        externalSurface = null
        val flutterSurface = surface
        if (flutterSurface != null && flutterSurface.isValid) {
            exoPlayer?.setVideoSurface(flutterSurface)
        } else {
            // The engine tore the texture down while the overlay held the
            // video. Clearing beats leaving a dangling surface attached:
            // ExoPlayer keeps decoding audio and the next setDataSource
            // rebuilds the output.
            Log.w(TAG, "detachExternalSurface: Flutter surface is gone, clearing instead")
            exoPlayer?.setVideoSurface(null)
        }
    }

    /** PATCH 18: whether an overlay currently holds this player's video. */
    internal fun hasExternalSurface(): Boolean = externalSurface != null

    fun dispose() {
        // PATCH 18: unregister BEFORE the player is released, or a detach
        // racing in from the overlay service touches a dead ExoPlayer. The
        // borrowed surface belongs to the overlay window and is NOT released
        // here; that window owns its own lifecycle.
        BetterPlayerSurfaceBridge.unregister(this)
        externalSurface = null
        disposeMediaSession()
        disposeRemoteNotifications()
        releasePreload()
        preloadSelector?.release()
        preloadSelector = null
        if (isInitialized) {
            exoPlayer?.stop()
        }
        textureEntry.release()
        eventChannel.setStreamHandler(null)
        surface?.release()
        exoPlayer?.release()
    }

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other == null || javaClass != other.javaClass) return false
        val that = other as BetterPlayer
        if (if (exoPlayer != null) exoPlayer != that.exoPlayer else that.exoPlayer != null) return false
        return if (surface != null) surface == that.surface else that.surface == null
    }

    override fun hashCode(): Int {
        var result = exoPlayer?.hashCode() ?: 0
        result = 31 * result + (surface?.hashCode() ?: 0)
        return result
    }

    companion object {
        private const val TAG = "BetterPlayer"

        // PATCH 34: how far ahead the next video is buffered. Enough to start
        // and play on while the rest arrives (the player starts at 1 s); about
        // 1-2 MB at the qualities a phone streams, so a preload the viewer
        // never uses costs little.
        private const val PRELOAD_TARGET_US = 8_000_000L
        private const val FORMAT_SS = "ss"
        private const val FORMAT_DASH = "dash"
        private const val FORMAT_HLS = "hls"
        private const val FORMAT_OTHER = "other"
        private const val DEFAULT_NOTIFICATION_CHANNEL = "BETTER_PLAYER_NOTIFICATION"
        private const val NOTIFICATION_ID = 20772077

        // PATCH: skip has to be advertised here as well as on the
        // notification, or the lock screen leaves the buttons out even when
        // the notification shows them.
        private const val MEDIA_SESSION_ACTIONS =
            PlaybackStateCompat.ACTION_SEEK_TO or
                PlaybackStateCompat.ACTION_SKIP_TO_NEXT or
                PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS or
                // PATCH 33: without these the session's key handler drops a
                // headset's play/pause press before it reaches the callback.
                PlaybackStateCompat.ACTION_PLAY or
                PlaybackStateCompat.ACTION_PAUSE or
                PlaybackStateCompat.ACTION_PLAY_PAUSE or
                PlaybackStateCompat.ACTION_STOP

        //Clear cache without accessing BetterPlayerCache.
        fun clearCache(context: Context?, result: MethodChannel.Result) {
            try {
                context?.let {
                    val file = File(it.cacheDir, "betterPlayerCache")
                    deleteDirectory(file)
                }
                result.success(null)
            } catch (exception: Exception) {
                Log.e(TAG, exception.toString())
                result.error("", "", "")
            }
        }

        private fun deleteDirectory(file: File) {
            if (file.isDirectory) {
                val entries = file.listFiles()
                if (entries != null) {
                    for (entry in entries) {
                        deleteDirectory(entry)
                    }
                }
            }
            if (!file.delete()) {
                Log.e(TAG, "Failed to delete cache dir.")
            }
        }

        //Start pre cache of video. Invoke work manager job and start caching in background.
        fun preCache(
            context: Context?, dataSource: String?, preCacheSize: Long,
            maxCacheSize: Long, maxCacheFileSize: Long, headers: Map<String, String?>,
            cacheKey: String?, result: MethodChannel.Result
        ) {
            val dataBuilder = Data.Builder()
                .putString(BetterPlayerPlugin.URL_PARAMETER, dataSource)
                .putLong(BetterPlayerPlugin.PRE_CACHE_SIZE_PARAMETER, preCacheSize)
                .putLong(BetterPlayerPlugin.MAX_CACHE_SIZE_PARAMETER, maxCacheSize)
                .putLong(BetterPlayerPlugin.MAX_CACHE_FILE_SIZE_PARAMETER, maxCacheFileSize)
            if (cacheKey != null) {
                dataBuilder.putString(BetterPlayerPlugin.CACHE_KEY_PARAMETER, cacheKey)
            }
            for (headerKey in headers.keys) {
                dataBuilder.putString(
                    BetterPlayerPlugin.HEADER_PARAMETER + headerKey,
                    headers[headerKey]
                )
            }
            if (dataSource != null && context != null) {
                val cacheWorkRequest = OneTimeWorkRequest.Builder(CacheWorker::class.java)
                    .addTag(dataSource)
                    .setInputData(dataBuilder.build()).build()
                WorkManager.getInstance(context).enqueue(cacheWorkRequest)
            }
            result.success(null)
        }

        //Stop pre cache of video with given url. If there's no work manager job for given url, then
        //it will be ignored.
        fun stopPreCache(context: Context?, url: String?, result: MethodChannel.Result) {
            if (url != null && context != null) {
                WorkManager.getInstance(context).cancelAllWorkByTag(url)
            }
            result.success(null)
        }
    }

}

/// PATCH: reports skip taps to Flutter rather than asking ExoPlayer to handle
/// them.
///
/// The plugin gives ExoPlayer one media item at a time, so it has no next or
/// previous of its own and `PlayerNotificationManager` would grey the buttons
/// out however they were configured. Claiming the two commands as available
/// keeps them lit, and each tap is forwarded to the app, which owns the queue
/// and decides what to play.
@androidx.media3.common.util.UnstableApi
private class SkipReportingPlayer(
    player: Player,
    private val eventSink: QueuingEventSink,
) : ForwardingPlayer(player) {

    override fun getAvailableCommands(): Player.Commands {
        return super.getAvailableCommands()
            .buildUpon()
            .add(COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
            .add(COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
            .build()
    }

    override fun isCommandAvailable(command: Int): Boolean {
        if (command == COMMAND_SEEK_TO_NEXT_MEDIA_ITEM ||
            command == COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM
        ) {
            return true
        }
        return super.isCommandAvailable(command)
    }

    override fun seekToNext() = report("skipToNext")

    override fun seekToNextMediaItem() = report("skipToNext")

    override fun seekToPrevious() = report("skipToPrevious")

    override fun seekToPreviousMediaItem() = report("skipToPrevious")

    override fun hasNextMediaItem(): Boolean = true

    override fun hasPreviousMediaItem(): Boolean = true

    private fun report(event: String) {
        val payload: MutableMap<String, Any> = HashMap()
        payload["event"] = event
        eventSink.success(payload)
    }
}
