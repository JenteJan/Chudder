package uk.jentejan.chudder

import BatteryOptimizationPigeon
import FlutterError
import NativeVideoActivity
import PlayerSettingsPigeon
import StartResult
import TranslationsPigeon
import VideoPlayerApi
import VideoPlayerControlsCallback
import VideoPlayerListenerCallback
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.net.wifi.WifiManager
import android.os.Build
import android.os.PowerManager
import android.net.Uri
import android.util.Log
import android.provider.Settings
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import com.google.android.gms.cast.Cast
import com.google.android.gms.cast.CastDevice
import com.google.android.gms.cast.MediaError
import com.google.android.gms.cast.TextTrackStyle
import androidx.mediarouter.media.MediaRouter
import com.google.android.gms.cast.framework.CastContext
import com.google.android.gms.cast.framework.CastSession
import com.google.android.gms.cast.framework.SessionManagerListener
import com.google.android.gms.cast.framework.media.RemoteMediaClient
import com.ryanheise.audioservice.AudioServiceFragmentActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine
import uk.jentejan.chudder.player.VideoSurfaceHost
import uk.jentejan.chudder.player.VolumeKeys
import io.flutter.plugin.common.MethodChannel
import io.flutter.util.ViewUtils
import uk.jentejan.chudder.objects.PlayerSettingsObject
import uk.jentejan.chudder.objects.TranslationsMessenger
import uk.jentejan.chudder.objects.VideoPlayerObject
import uk.jentejan.chudder.utility.DecoderCapabilities
import uk.jentejan.chudder.utility.DisplayModeMatch
import uk.jentejan.chudder.utility.PassthroughFormats
import uk.jentejan.chudder.utility.AudioRoute
import uk.jentejan.chudder.utility.CaBundle
import uk.jentejan.chudder.utility.ProcessExitReasons
import uk.jentejan.chudder.utility.leanBackEnabled
import androidx.core.net.toUri
import uk.jentejan.chudder.wallpaper.WallpaperApi
import uk.jentejan.chudder.wallpaper.WallpaperApiUtility
import uk.jentejan.chudder.watchnext.WatchNextChannel
import java.io.File
import java.util.Objects
import java.util.concurrent.TimeUnit
import org.json.JSONObject

class WallpaperFileProvider : FileProvider()

class MainActivity : AudioServiceFragmentActivity(), NativeVideoActivity {
    private lateinit var videoPlayerLauncher: ActivityResultLauncher<Intent>
    private var videoPlayerCallback: ((Result<StartResult>) -> Unit)? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var castWifiLock: WifiManager.WifiLock? = null
    private var castChannel: MethodChannel? = null
    private var localNetworkPermissionResult: MethodChannel.Result? = null
    private var videoSurfaceHost: VideoSurfaceHost? = null
    private var volumeKeys: VolumeKeys? = null
    private var externalOpen: ExternalOpenChannel? = null

    /**
     * See-through, so a video surface under it can show (VideoSurfaceHost):
     * wherever the device can have it (VideoSurfaceHost.enabled) - the
     * window's kind cannot change while it is up.
     */
    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode =
        if (VideoSurfaceHost.enabled(this)) FlutterActivityLaunchConfigs.BackgroundMode.transparent
        else super.getBackgroundMode()

    /**
     * Flutter's own SurfaceView even when see-through: Flutter otherwise
     * switches to a TextureView then, an extra copy of every frame of the
     * whole app on a television's small GPU. See-through, its surface goes
     * on top of the window, the video's under it.
     */
    override fun getRenderMode(): io.flutter.embedding.android.RenderMode = io.flutter.embedding.android.RenderMode.surface

    // The pip plugin sets the window's PiP parameters again when it is
    // detached, and the audio service detaches it only when it tears its
    // engine down - after the app was left with back, when this activity is
    // gone. The system then throws, and the app crashed in the background on
    // its way out. Nothing is left to apply the parameters to.
    override fun setPictureInPictureParams(params: PictureInPictureParams) {
        try {
            super.setPictureInPictureParams(params)
        } catch (e: IllegalStateException) {
            Log.w("ChudderPip", "PiP parameters for an activity that is gone: ${e.message}")
        }
    }

    // PiP window controls. The pip plugin only manages aspect ratio and
    // auto-enter; the RemoteActions (play/pause, next episode) are layered on
    // here. Dart pushes {hasNext, playing} through the channel, taps come back
    // as "action" invocations.
    private var pipActionsChannel: MethodChannel? = null
    private var pipHasNext = false
    private var pipPlaying = false
    private var pipActionReceiver: BroadcastReceiver? = null

    private fun updatePipActions() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            // Mirrors the floating player's transport (play/pause, next,
            // close) with the app's own Material icons instead of the dated
            // holo ic_media_* set. Expand is the PiP window's built-in.
            val actions = mutableListOf<RemoteAction>()
            actions += pipRemoteAction(
                if (pipPlaying) R.drawable.ic_pip_pause else R.drawable.ic_pip_play,
                if (pipPlaying) "Pause" else "Play",
                PIP_ACTION_PLAY_PAUSE
            )
            if (pipHasNext) {
                actions += pipRemoteAction(R.drawable.ic_pip_next, "Next episode", PIP_ACTION_NEXT)
            }
            actions += pipRemoteAction(R.drawable.ic_pip_stop, "Stop", PIP_ACTION_STOP)
            // Builder fields left unset keep whatever the pip plugin already
            // applied (aspect ratio, auto-enter) — only the actions change.
            setPictureInPictureParams(PictureInPictureParams.Builder().setActions(actions).build())
        } catch (e: Exception) {
            Log.w("FladderPip", "failed to set PiP actions: ${e.message}")
        }
    }

    private fun pipRemoteAction(iconRes: Int, title: String, requestCode: Int): RemoteAction {
        val pendingIntent = PendingIntent.getBroadcast(
            this, requestCode,
            Intent(PIP_ACTION_INTENT).setPackage(packageName).putExtra(PIP_ACTION_EXTRA, requestCode),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return RemoteAction(Icon.createWithResource(this, iconRes), title, title, pendingIntent)
    }

    private fun registerPipActionReceiver() {
        if (pipActionReceiver != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                val action = when (intent?.getIntExtra(PIP_ACTION_EXTRA, -1)) {
                    PIP_ACTION_PLAY_PAUSE -> "playPause"
                    PIP_ACTION_NEXT -> "next"
                    PIP_ACTION_STOP -> "stop"
                    else -> return
                }
                runOnUiThread { pipActionsChannel?.invokeMethod("action", action) }
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, IntentFilter(PIP_ACTION_INTENT), Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(receiver, IntentFilter(PIP_ACTION_INTENT))
        }
        pipActionReceiver = receiver
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        // Told straight away: the pip plugin only finds out by polling, and
        // until it did the whole app was drawn into the little window.
        pipActionsChannel?.invokeMethod("pipMode", isInPictureInPictureMode)
        if (isInPictureInPictureMode) {
            registerPipActionReceiver()
            updatePipActions()
        } else {
            pipActionReceiver?.let {
                try {
                    unregisterReceiver(it)
                } catch (_: Exception) {
                }
            }
            pipActionReceiver = null
        }
    }

    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean =
        volumeKeys?.handle(event) == true || super.dispatchKeyEvent(event)

    // Home or the home gesture, just before the system shrinks the app into
    // the PiP window by itself (Android 12 and up). The app uses the moment
    // to put the video over everything, so that is what gets shrunk.
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            pipActionsChannel?.invokeMethod("userLeaving", null)
        }
    }

    // Granular Cast session lifecycle relay (mirrors the official jellyfin-android
    // ChromecastConnection): the SDK's callbacks are the single source of truth
    // for connection state on the Dart side. Registered once via
    // `startSessionMonitoring` (the CastContext must already be initialized by
    // flutter_chrome_cast before the session manager exists).
    private var castSessionListener: SessionManagerListener<CastSession>? = null

    // The custom namespace Dart asked for, so message callbacks can be
    // re-attached whenever the session (re)connects — a resumed session drops
    // previously registered callbacks (same pattern as ChromecastSession.setSession).
    private var castNamespace: String? = null

    private fun attachCastNamespace(session: CastSession) {
        val namespace = castNamespace ?: return
        try {
            session.setMessageReceivedCallbacks(
                namespace,
                Cast.MessageReceivedCallback { _, ns, message ->
                    Log.d("FladderCast", "received on $ns: $message")
                    runOnUiThread {
                        castChannel?.invokeMethod(
                            "onCastMessage",
                            mapOf("namespace" to ns, "message" to message)
                        )
                    }
                }
            )
            Log.d("FladderCast", "namespace $namespace attached to session")
        } catch (e: Exception) {
            Log.w("FladderCast", "failed to attach namespace: ${e.message}")
        }
    }

    // What Google's receiver says of the media it plays. flutter_chrome_cast
    // relays the status without what it is about, without the picture and
    // without errors, which are the three things that tell whether a file
    // plays: a codec the device lacks runs with sound and a black screen.
    private var castMediaClient: RemoteMediaClient? = null

    private val castMediaCallback = object : RemoteMediaClient.Callback() {
        override fun onStatusUpdated() = sendCastMediaStatus()

        override fun onMediaError(error: MediaError) {
            val event = mapOf(
                "error" to (error.detailedErrorCode ?: 0),
                "type" to error.type,
                "reason" to error.reason,
            )
            runOnUiThread { castChannel?.invokeMethod("onMediaStatus", event) }
        }
    }

    private val castMediaProgress = RemoteMediaClient.ProgressListener { _, _ -> sendCastMediaStatus() }

    private fun sendCastMediaStatus() {
        val client = castMediaClient ?: return
        val status = client.mediaStatus ?: return
        val volume = runCatching {
            CastContext.getSharedInstance()?.sessionManager?.currentCastSession?.let { if (it.isMute) 0.0 else it.volume }
        }.getOrNull()
        val event = mapOf(
            "volume" to volume,
            "contentId" to status.mediaInfo?.contentId,
            "playerState" to status.playerState,
            "idleReason" to status.idleReason,
            "position" to client.approximateStreamPosition,
            "duration" to client.streamDuration,
            "picture" to (status.videoInfo != null),
        )
        runOnUiThread { castChannel?.invokeMethod("onMediaStatus", event) }
    }

    private fun watchCastMedia(client: RemoteMediaClient?) {
        castMediaClient?.unregisterCallback(castMediaCallback)
        castMediaClient?.removeProgressListener(castMediaProgress)
        castMediaClient = client
        client?.registerCallback(castMediaCallback)
        client?.addProgressListener(castMediaProgress, 500)
    }

    private fun sendCastSessionEvent(event: String, detail: Any? = null) {
        Log.d("FladderCast", "session event: $event ($detail)")
        runOnUiThread {
            castChannel?.invokeMethod("onSessionEvent", mapOf("event" to event, "detail" to detail))
        }
    }

    /// A session that dropped or was refused, with what the SDK makes of its
    /// [error] number and where the device was, to see whether it still is.
    private fun sendCastSessionDrop(event: String, session: CastSession, error: Int) {
        val reason = runCatching {
            CastContext.getSharedInstance()?.getCastReasonCodeForCastStatusCode(error)
        }.getOrNull()
        val address = runCatching { session.castDevice?.inetAddress?.hostAddress }.getOrNull()
        Log.d("FladderCast", "session event: $event ($error, reason $reason)")
        runOnUiThread {
            castChannel?.invokeMethod(
                "onSessionEvent",
                mapOf("event" to event, "detail" to error, "reason" to reason, "address" to address),
            )
        }
    }

    private fun startCastSessionMonitoring() {
        if (castSessionListener != null) return
        val listener = object : SessionManagerListener<CastSession> {
            override fun onSessionStarting(session: CastSession) {}
            override fun onSessionStarted(session: CastSession, sessionId: String) {
                attachCastNamespace(session)
                sendCastSessionEvent("started")
            }

            override fun onSessionStartFailed(session: CastSession, error: Int) =
                sendCastSessionDrop("startFailed", session, error)

            override fun onSessionEnding(session: CastSession) {}
            override fun onSessionEnded(session: CastSession, error: Int) =
                sendCastSessionDrop("ended", session, error)

            override fun onSessionResuming(session: CastSession, sessionId: String) {}
            override fun onSessionResumed(session: CastSession, wasSuspended: Boolean) {
                attachCastNamespace(session)
                sendCastSessionEvent("resumed", wasSuspended)
            }

            override fun onSessionResumeFailed(session: CastSession, error: Int) =
                sendCastSessionDrop("resumeFailed", session, error)

            override fun onSessionSuspended(session: CastSession, reason: Int) =
                sendCastSessionEvent("suspended", reason)
        }
        CastContext.getSharedInstance(applicationContext).sessionManager
            .addSessionManagerListener(listener, CastSession::class.java)
        castSessionListener = listener
        Log.d("FladderCast", "session monitoring started")
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // audio_service makes the engine from the application context, and
        // Flutter reads the display's size only from an activity: the app had
        // the screen at -1 by -1 until it was first turned, and the video
        // layer was drawn at 2 by 2 pixels and stretched over the picture.
        ViewUtils.calculateMaximumDisplayMetrics(this, flutterEngine)

        volumeKeys = VolumeKeys(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        videoSurfaceHost = VideoSurfaceHost(
            this,
            flutterEngine.dartExecutor.binaryMessenger,
            active = getBackgroundMode() == FlutterActivityLaunchConfigs.BackgroundMode.transparent,
        )

        // Custom-namespace messaging over the active Cast session, so we can talk
        // to the Jellyfin Cast receiver (which uses its own protocol rather than
        // the default media receiver). Uses the same CastContext singleton that
        // flutter_chrome_cast manages, so `currentCastSession` is the live session.
        WatchNextChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)

        // A video another app opened with Chudder, at start and from then on.
        externalOpen = ExternalOpenChannel(this, flutterEngine.dartExecutor.binaryMessenger).also {
            it.take(intent)
        }

        castChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/cast")
        castChannel!!.setMethodCallHandler { call, result ->
            val session = try {
                CastContext.getSharedInstance(applicationContext).sessionManager.currentCastSession
            } catch (e: Exception) {
                null
            }
            when (call.method) {
                "sendMessage" -> {
                    val namespace = call.argument<String>("namespace")
                    val message = call.argument<String>("message")
                    if (session == null || namespace == null || message == null) {
                        Log.w("FladderCast", "sendMessage: no session (${session != null})")
                        result.error("NO_SESSION", "No active cast session", null)
                    } else {
                        session.sendMessage(namespace, message).setResultCallback { status ->
                            Log.d("FladderCast", "sendMessage success=${status.isSuccess} ${status.statusMessage ?: ""}")
                            if (status.isSuccess) result.success(true)
                            else result.error("SEND_FAILED", status.statusMessage, null)
                        }
                    }
                }
                "registerNamespace" -> {
                    val namespace = call.argument<String>("namespace")
                    if (session == null || namespace == null) {
                        Log.w("FladderCast", "registerNamespace: no session")
                        result.error("NO_SESSION", "No active cast session", null)
                    } else {
                        Log.d("FladderCast", "registerNamespace $namespace on session")
                        castNamespace = namespace
                        attachCastNamespace(session)
                        result.success(true)
                    }
                }
                "watchMedia" -> {
                    val on = call.argument<Boolean>("on") == true
                    val client = if (on) session?.remoteMediaClient else null
                    watchCastMedia(client)
                    result.success(client != null)
                }
                // The position in between is only counted on from the last thing
                // the receiver said, also while its picture stands still.
                "askMediaStatus" -> {
                    castMediaClient?.requestStatus()
                    result.success(null)
                }
                // Whether our own app still runs on the device and answers.
                // Someone else who takes the device ends the session, but a
                // phone that slept hears of that only once it asks.
                "receiverAnswers" -> {
                    val client = session?.remoteMediaClient
                    if (session == null || !session.isConnected || client == null) {
                        result.success(false)
                    } else {
                        val asked = session.sessionId
                        // What the device itself runs, told through the listener.
                        runCatching { session.requestStatus() }
                        client.requestStatus().setResultCallback({ answer ->
                            val now = runCatching {
                                CastContext.getSharedInstance(applicationContext).sessionManager.currentCastSession
                            }.getOrNull()
                            Log.d("FladderCast", "receiver answers: ${answer.status}")
                            result.success(answer.status.isSuccess && now?.isConnected == true && now.sessionId == asked)
                        }, 5, TimeUnit.SECONDS)
                    }
                }
                "setTextTrackStyle" -> {
                    val client = session?.remoteMediaClient
                    val style = call.argument<String>("style")
                    if (client == null || style == null) {
                        result.error("NO_SESSION", "No active cast session", null)
                    } else {
                        client.setTextTrackStyle(TextTrackStyle().apply { fromJson(JSONObject(style)) })
                            .setResultCallback { answer ->
                                if (answer.status.isSuccess) result.success(true)
                                else result.error("STYLE_FAILED", answer.status.statusMessage, null)
                            }
                    }
                }
                "startSessionMonitoring" -> {
                    try {
                        startCastSessionMonitoring()
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("MONITOR_FAILED", e.message, null)
                    }
                }
                "setReceiverAppId" -> {
                    val appId = call.argument<String>("appId")
                    if (appId.isNullOrBlank()) {
                        result.error("BAD_APP_ID", "No receiver app id", null)
                    } else {
                        ChudderCastOptionsProvider.storeReceiverAppId(applicationContext, appId)
                        // A CastContext that already exists keeps the id it was
                        // built with until told otherwise; one built later reads
                        // the stored id from the provider.
                        val applied = try {
                            CastContext.getSharedInstance(applicationContext).setReceiverApplicationId(appId)
                            true
                        } catch (e: Exception) {
                            Log.w("FladderCast", "setReceiverApplicationId failed: ${e.message}")
                            false
                        }
                        result.success(applied)
                    }
                }
                // A device stays the router's choice when connecting to it came
                // to nothing, and choosing the chosen one again does nothing:
                // every later try waited out its time. Let go of a choice that
                // has no session behind it.
                "clearStaleRoute" -> {
                    val router = MediaRouter.getInstance(applicationContext)
                    val stale = session == null && !router.selectedRoute.isDefault &&
                        CastDevice.getFromBundle(router.selectedRoute.extras) != null
                    if (stale) router.unselect(MediaRouter.UNSELECT_REASON_DISCONNECTED)
                    result.success(stale)
                }
                "currentSession" -> {
                    val device = session?.castDevice
                    if (session == null || device == null) {
                        result.success(null)
                    } else {
                        result.success(
                            mapOf(
                                "deviceId" to device.deviceId,
                                "deviceName" to device.friendlyName,
                                "connected" to session.isConnected,
                            )
                        )
                    }
                }
                "volumeHandling" -> {
                    // The Cast SDK publishes each device as a media route whose
                    // volume handling follows the receiver's volume control
                    // type: fixed for a TV whose sound the television (or an
                    // amplifier over CEC) owns. The plugin does not pass that on.
                    val deviceId = session?.castDevice?.deviceId
                    if (deviceId == null) {
                        result.success(null)
                    } else {
                        val route = try {
                            MediaRouter.getInstance(applicationContext).routes.firstOrNull { route ->
                                CastDevice.getFromBundle(route.extras)?.deviceId == deviceId
                            }
                        } catch (e: Exception) {
                            Log.w("FladderCast", "volumeHandling: ${e.message}")
                            null
                        }
                        result.success(
                            when (route?.volumeHandling) {
                                MediaRouter.RouteInfo.PLAYBACK_VOLUME_FIXED -> "fixed"
                                MediaRouter.RouteInfo.PLAYBACK_VOLUME_VARIABLE -> "variable"
                                else -> null
                            }
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }

        pipActionsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/pip_actions")
        pipActionsChannel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "updateState" -> {
                    pipHasNext = call.argument<Boolean>("hasNext") ?: false
                    pipPlaying = call.argument<Boolean>("playing") ?: false
                    // Applying before PiP is entered is fine — the params are
                    // remembered and used the moment the window appears.
                    updatePipActions()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // The screen at the film's refresh rate while it plays (see DisplayModeMatch).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/display_mode")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "match" -> result.success(DisplayModeMatch.apply(this, call.arguments as Double))
                    "hdrTypes" -> result.success(DisplayModeMatch.hdrTypes(this))
                    "clear" -> {
                        DisplayModeMatch.clear(this)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        // Which surround formats can go to the receiver as they are (see PassthroughFormats).
        val audioOutputChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/audio_output")
        // An output come or gone: the player looks again where the sound goes
        // (the audio delay is kept per output).
        AudioRoute.listen(applicationContext) { audioOutputChannel.invokeMethod("outputChanged", null) }
        audioOutputChannel
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "passthroughFormats" -> result.success(PassthroughFormats.read(this))
                    "currentOutput" -> result.success(AudioRoute.current(this))
                    "describe" -> result.success(PassthroughFormats.describe(this))
                    // Not audio, but mpv's too: its TLS needs the trusted authorities.
                    "caBundle" -> Thread { val path = CaBundle.path(this); runOnUiThread { result.success(path) } }.start()
                    else -> result.notImplemented()
                }
            }

        // What the video decoders take, for the profile sent to the server
        // (see DecoderCapabilities). The display's HDR formats are asked each
        // time: the box may have moved to another TV.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/decoders")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "capabilities" -> {
                        val displayHdr = DisplayModeMatch.hdrTypes(this)
                        Thread {
                            val report = try {
                                org.json.JSONObject(DecoderCapabilities.read(applicationContext))
                                    .put("displayHdr", org.json.JSONArray(displayHdr))
                                    .toString()
                            } catch (error: Exception) {
                                Log.w("DecoderCapabilities", "query failed: $error")
                                null
                            }
                            runOnUiThread { result.success(report) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        // Why the earlier runs ended, for the diagnostic log (see ProcessExitReasons).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/diagnostics")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "exitReasons" -> {
                        val since = (call.arguments as? Number)?.toLong() ?: 0L
                        Thread {
                            val report = ProcessExitReasons.read(applicationContext, since)
                            runOnUiThread { result.success(report) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        // Multicast lock so Chromecast (mDNS) discovery can receive responses over Wi-Fi.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/multicast")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> {
                        try {
                            if (multicastLock == null) {
                                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                                multicastLock = wifi.createMulticastLock("chudder-cast").apply {
                                    setReferenceCounted(false)
                                }
                            }
                            multicastLock?.acquire()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("MULTICAST_LOCK", e.message, null)
                        }
                    }
                    "release" -> {
                        try {
                            if (multicastLock?.isHeld == true) multicastLock?.release()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("MULTICAST_LOCK", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Keeps the Wi-Fi from dozing for as long as a television is fed
        // through this app (see CastPhoneHold).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/cast_hold")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "hold" -> {
                            val lock = castWifiLock ?: run {
                                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                                @Suppress("DEPRECATION")
                                wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "chudder:cast").apply {
                                    setReferenceCounted(false)
                                }
                            }.also { castWifiLock = it }
                            lock.acquire()
                            result.success(null)
                        }
                        "release" -> {
                            castWifiLock?.takeIf { it.isHeld }?.release()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("CAST_HOLD", e.message, null)
                }
            }

        // A film sent to this television while another app is on the screen
        // (see AppForeground).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/foreground")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "permitted" -> result.success(Settings.canDrawOverlays(this))
                        "openPermission" -> result.success(openOverlayPermission())
                        "bring" -> result.success(bringToFront())
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("FOREGROUND", e.message, null)
                }
            }

        // Local-network access gate. Android 17 (targetSdk 37+) puts raw
        // local-network sockets behind a runtime permission; until it's granted
        // both mDNS (Chromecast) and SSDP (DLNA) discovery come back empty
        // instead of throwing, so the app has to ask before scanning.
        // permission_handler has no binding for this permission yet, hence the
        // channel.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.jentejan.chudder/local_network")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "required" -> result.success(localNetworkPermissionRequired())
                    "granted" -> result.success(hasLocalNetworkPermission())
                    "request" -> requestLocalNetworkPermission(result)
                    else -> result.notImplemented()
                }
            }

        val videoPlayerHost = VideoPlayerObject
        NativeVideoActivity.setUp(
            flutterEngine.dartExecutor.binaryMessenger,
            this
        )
        WallpaperApi.setUp(
            flutterEngine.dartExecutor.binaryMessenger,
            WallpaperApiUtility(this, wallpaperLauncher)
        )
        VideoPlayerApi.setUp(
            flutterEngine.dartExecutor.binaryMessenger,
            videoPlayerHost.implementation
        )
        videoPlayerHost.videoPlayerListener =
            VideoPlayerListenerCallback(flutterEngine.dartExecutor.binaryMessenger)

        videoPlayerHost.videoPlayerControls =
            VideoPlayerControlsCallback(flutterEngine.dartExecutor.binaryMessenger)

        TranslationsMessenger.translation =
            TranslationsPigeon(flutterEngine.dartExecutor.binaryMessenger)

        PlayerSettingsPigeon.setUp(
            flutterEngine.dartExecutor.binaryMessenger,
            api = PlayerSettingsObject
        )

        BatteryOptimizationPigeon.setUp(
            flutterEngine.dartExecutor.binaryMessenger,
            api = object : BatteryOptimizationPigeon {
                override fun isIgnoringBatteryOptimizations(): Boolean {
                    val pm = getSystemService(POWER_SERVICE) as PowerManager
                    return pm.isIgnoringBatteryOptimizations(packageName)
                }

                override fun openBatteryOptimizationSettings() {
                    startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                }
            }
        )

        videoPlayerLauncher = registerForActivityResult(
            ActivityResultContracts.StartActivityForResult()
        ) { result ->
            val callback = videoPlayerCallback
            videoPlayerCallback = null

            val startResult = if (result.resultCode == RESULT_OK) {
                StartResult(resultValue = result.data?.getStringExtra("result") ?: "Finished")
            } else {
                StartResult(resultValue = "Cancelled")
            }

            VideoPlayerObject.implementation.stop()
            VideoPlayerObject.implementation.player?.release()
            callback?.invoke(Result.success(startResult))
        }
    }

    /** The system's page for "Display over other apps"; some televisions only have the list of all apps. */
    private fun openOverlayPermission(): Boolean {
        val action = Settings.ACTION_MANAGE_OVERLAY_PERMISSION
        for (intent in listOf(Intent(action, Uri.parse("package:$packageName")), Intent(action))) {
            try {
                startActivity(intent)
                return true
            } catch (e: android.content.ActivityNotFoundException) {
                Log.i("Chudder", "No page for $intent")
            }
        }
        return false
    }

    /** As the launcher does it, so what is open in the app stays as it was. */
    private fun bringToFront(): Boolean {
        if (!leanBackEnabled(this) || !Settings.canDrawOverlays(this)) return false
        val intent = packageManager.getLeanbackLaunchIntentForPackage(packageName) ?: return false
        // The screensaver, or a screen that just went off, makes way.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) setTurnScreenOn(true)
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return true
    }

    override fun onStop() {
        // Only for the once it was asked for.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) setTurnScreenOn(false)
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        // A video to open is no deep link: Flutter would push its address as
        // a route. It gets the intent without it.
        val forFlutter = if (externalOpen?.take(intent) == true) Intent(intent).setData(null) else intent
        super.onNewIntent(forFlutter)
        // Ensure the Activity's intent is updated so Flutter (and plugins / AutoRoute) receive runtime deep-links.
        setIntent(forFlutter)
    }

    /**
     * Started for a video another app opened with Chudder: the home page, not
     * the video's address as a deep link (Flutter reads the start intent's
     * data as the first route).
     */
    override fun getInitialRoute(): String? {
        val start = intent
        if (start != null && start.action == Intent.ACTION_VIEW &&
            (start.data?.scheme == "content" || start.data?.scheme == "file")
        ) return "/"
        return super.getInitialRoute()
    }

    private val wallpaperLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        // Handle the result of the wallpaper intent if needed
    }

    // Registered as a property initializer (like wallpaperLauncher) so it's in
    // place before the Activity reaches STARTED, which registerForActivityResult
    // requires.
    private val localNetworkPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        localNetworkPermissionResult?.success(granted)
        localNetworkPermissionResult = null
    }

    /** Whether this device+build actually enforces [ACCESS_LOCAL_NETWORK]. */
    private fun localNetworkPermissionRequired(): Boolean =
        Build.VERSION.SDK_INT >= LOCAL_NETWORK_SDK &&
            applicationInfo.targetSdkVersion >= LOCAL_NETWORK_SDK

    private fun hasLocalNetworkPermission(): Boolean =
        !localNetworkPermissionRequired() ||
            ContextCompat.checkSelfPermission(this, ACCESS_LOCAL_NETWORK) ==
            PackageManager.PERMISSION_GRANTED

    private fun requestLocalNetworkPermission(result: MethodChannel.Result) {
        if (hasLocalNetworkPermission()) {
            result.success(true)
            return
        }
        // A second request while the system dialog is still up would drop the
        // first Result without a reply and hang that Dart future.
        if (localNetworkPermissionResult != null) {
            result.error("IN_PROGRESS", "A local network permission request is already in flight", null)
            return
        }
        localNetworkPermissionResult = result
        localNetworkPermissionLauncher.launch(ACCESS_LOCAL_NETWORK)
    }

    private companion object {
        // Android 17. Not in Manifest.permission until compileSdk 37, so it's
        // spelled out rather than referenced.
        const val ACCESS_LOCAL_NETWORK = "android.permission.ACCESS_LOCAL_NETWORK"
        const val LOCAL_NETWORK_SDK = 37

        const val PIP_ACTION_INTENT = "uk.jentejan.chudder.PIP_ACTION"
        const val PIP_ACTION_EXTRA = "pip_action"
        const val PIP_ACTION_PLAY_PAUSE = 1
        const val PIP_ACTION_NEXT = 2
        const val PIP_ACTION_STOP = 3
    }

    override fun launchActivity(callback: (Result<StartResult>) -> Unit) {
        try {
            videoPlayerCallback = callback
            // Already in front, for what another device has it play next.
            // Launched over itself it is paused for a moment, and the player
            // pauses with it: the film stood still at its start.
            val open = VideoPlayerObject.currentActivity
            if (open != null && !open.isFinishing && open.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return
            val intent = Intent(this, VideoPlayerActivity::class.java)
            videoPlayerLauncher.launch(intent)
        } catch (e: Exception) {
            e.printStackTrace()
            callback(Result.failure(e))
        }
    }

    override fun disposeActivity() {
        VideoPlayerObject.implementation.stop()
        VideoPlayerObject.implementation.player?.release()
        VideoPlayerObject.currentActivity?.finish()
    }

    override fun isLeanBackEnabled(): Boolean = leanBackEnabled(applicationContext)
}
