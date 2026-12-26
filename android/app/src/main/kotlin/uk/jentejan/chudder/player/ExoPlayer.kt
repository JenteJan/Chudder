package uk.jentejan.chudder.player

import PlaybackState
import android.app.ActivityManager
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.view.WindowManager
import androidx.activity.compose.LocalActivity
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.getSystemService
import androidx.core.os.postDelayed
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.ts.TsExtractor
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.PlayerView
import io.github.peerless2012.ass.media.AssHandler
import io.github.peerless2012.ass.media.kt.withAssMkvSupport
import io.github.peerless2012.ass.media.kt.withAssSupport
import io.github.peerless2012.ass.media.parser.AssSubtitleParserFactory
import io.github.peerless2012.ass.media.type.AssRenderType
import kotlinx.coroutines.delay

import uk.jentejan.chudder.composables.overlays.guide.GuideOverlay
import uk.jentejan.chudder.composables.overlays.NextUpOverlay
import uk.jentejan.chudder.messengers.properlySetSubAndAudioTracks
import uk.jentejan.chudder.objects.PlayerSettingsObject
import uk.jentejan.chudder.objects.VideoPlayerObject
import uk.jentejan.chudder.utility.AllowedOrientations
import uk.jentejan.chudder.utility.DisplayModeMatch
import uk.jentejan.chudder.utility.conditional
import uk.jentejan.chudder.utility.getAudioTracks
import uk.jentejan.chudder.utility.getSubtitleTracks
import uk.jentejan.chudder.utility.toPlayerError
import kotlin.time.Duration.Companion.seconds

val LocalPlayer = compositionLocalOf<ExoPlayer?> { null }

@OptIn(UnstableApi::class)
@Composable
internal fun ExoPlayer(
    controls: @Composable (
        player: ExoPlayer,
    ) -> Unit,
) {
    val videoHost = VideoPlayerObject
    val context = LocalContext.current

    val extractorsFactory = DefaultExtractorsFactory().apply {
        val isLowRamDevice = context.getSystemService<ActivityManager>()?.isLowRamDevice == true
        setTsExtractorTimestampSearchBytes(
            when (isLowRamDevice) {
                true -> TsExtractor.TS_PACKET_SIZE * 1800
                false -> TsExtractor.DEFAULT_TIMESTAMP_SEARCH_BYTES
            }
        )
        setConstantBitrateSeekingEnabled(true)
        setConstantBitrateSeekingAlwaysEnabled(true)
    }

    val dataSourceFactory = remember {
        DefaultDataSource.Factory(context, EarlySoundDataSource.Factory(DefaultHttpDataSource.Factory()))
    }

    val audioAttributes = AudioAttributes.Builder()
        .setUsage(C.USAGE_MEDIA)
        .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
        .build()

    val renderersFactory = DefaultRenderersFactory(context)
        .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
        .setEnableDecoderFallback(true)

    val trackSelector = DefaultTrackSelector(context).apply {
        setParameters(buildUponParameters().apply {
            setAudioOffloadPreferences(
                TrackSelectionParameters.AudioOffloadPreferences.DEFAULT.buildUpon().apply {
                    setAudioOffloadMode(TrackSelectionParameters.AudioOffloadPreferences.AUDIO_OFFLOAD_MODE_ENABLED)
                }.build()
            )
            setTunnelingEnabled(PlayerSettingsObject.settings.value?.enableTunneling ?: false)
            setAllowInvalidateSelectionsOnRendererCapabilitiesChange(true)
        })
    }

    val openingTries = remember { OpeningTries() }

    val exoPlayer = remember {
        // What ass-media's buildWithAssSupport does, which takes no policy for
        // failed loads. ASS reaches the screen as bitmap cues in the
        // PlayerView's own subtitle view.
        val ass = AssHandler(AssRenderType.CUES)
        val assParsers = AssSubtitleParserFactory(ass)
        val mediaSources = DefaultMediaSourceFactory(
            dataSourceFactory,
            extractorsFactory.withAssMkvSupport(assParsers, ass),
        )
            .setSubtitleParserFactory(assParsers)
            .setLoadErrorHandlingPolicy(LostPlacePolicy(openingTries))

        ExoPlayer.Builder(context, renderersFactory.withAssSupport(ass))
            .setMediaSourceFactory(mediaSources)
            .setTrackSelector(trackSelector)
            .setLoadControl(lowMemoryLoadControl(context))
            .setAudioAttributes(audioAttributes, true)
            .setHandleAudioBecomingNoisy(true)
            .setPauseAtEndOfMediaItems(true)
            .setVideoScalingMode(C.VIDEO_SCALING_MODE_SCALE_TO_FIT)
            .build()
            .also(ass::init)
    }

    fun updatePlaybackState() {
        videoHost.setPlaybackState(
            PlaybackState(
                position = exoPlayer.currentPosition,
                buffered = exoPlayer.bufferedPosition,
                duration = exoPlayer.duration,
                playing = exoPlayer.isPlaying,
                buffering = exoPlayer.playbackState == Player.STATE_BUFFERING,
                completed = exoPlayer.playbackState == Player.STATE_ENDED,
                failed = exoPlayer.playbackState == Player.STATE_IDLE,
                playWhenReady = exoPlayer.playWhenReady,
                changeSource = videoHost.getAndClearPendingPlaybackChangeSource()
            )
        )
    }

    LaunchedEffect(exoPlayer) {
        while (true) {
            updatePlaybackState()
            delay(1.seconds)
        }
    }

    val activity = LocalActivity.current

    DisposableEffect(exoPlayer) {
        var matchedFps = 0f
        val preparingAgain = VideoPlayerObject.implementation.preparingAgain
        val listener = object : Player.Listener {
            /**
             * The screen at the film's own refresh rate, as the mpv player
             * does: ExoPlayer's own frame-rate hint only switches when the
             * switch is seamless, which a television's never is.
             */
            fun matchFrameRate(tracks: Tracks) {
                val window = activity ?: return
                if (PlayerSettingsObject.settings.value?.matchRefreshRate != true) return
                val group = tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_VIDEO && it.isSelected } ?: return
                val index = (0 until group.length).firstOrNull { group.isTrackSelected(it) } ?: return
                val fps = group.getTrackFormat(index).frameRate
                if (fps <= 0f || fps == matchedFps) return
                matchedFps = fps
                DisplayModeMatch.apply(window, fps.toDouble())
            }

            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                if (reason != Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED) return
                preparingAgain.removeCallbacksAndMessages(null)
                openingTries.opens()
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (isPlaying) openingTries.plays()
                activity?.window?.let {
                    if (isPlaying) {
                        it.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        it.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }
                super.onIsPlayingChanged(isPlaying)
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                videoHost.setPlaybackState(
                    PlaybackState(
                        position = exoPlayer.currentPosition,
                        buffered = exoPlayer.bufferedPosition,
                        duration = exoPlayer.duration,
                        playing = exoPlayer.isPlaying,
                        buffering = playbackState == Player.STATE_BUFFERING,
                        completed = playbackState == Player.STATE_ENDED,
                        failed = playbackState == Player.STATE_IDLE,
                        playWhenReady = exoPlayer.playWhenReady,
                        changeSource = videoHost.getAndClearPendingPlaybackChangeSource()
                    )
                )
            }

            /**
             * The app hears of it by its code, to play on through the
             * server's stream when that can help; it loads that stream here
             * with open(), as a track switch does.
             */
            override fun onPlayerError(error: PlaybackException) {
                super.onPlayerError(error)
                openingTries.delayMsAfterError()?.let { delayMs ->
                    preparingAgain.postDelayed(delayInMillis = delayMs) {
                        if (exoPlayer.playbackState == Player.STATE_IDLE) exoPlayer.prepare()
                    }
                    return
                }
                videoHost.reportPlayerError(error.toPlayerError(exoPlayer))
            }

            override fun onEvents(player: Player, events: Player.Events) {
                super.onEvents(player, events)
                updatePlaybackState()
            }

            override fun onTracksChanged(tracks: Tracks) {
                super.onTracksChanged(tracks)
                matchFrameRate(tracks)
                val subTracks = exoPlayer.getSubtitleTracks()
                val audioTracks = exoPlayer.getAudioTracks()

                val subsInitialized = VideoPlayerObject.implementation.subsInitialized

                if (subTracks.isEmpty() && audioTracks.isEmpty()) return

                if (!subsInitialized) {
                    VideoPlayerObject.implementation.subsInitialized = true
                    Handler(Looper.getMainLooper()).postDelayed(delayInMillis = 1.seconds.inWholeMilliseconds) {
                        // As it is by then: a track may be picked meanwhile.
                        VideoPlayerObject.implementation.playbackData.value?.let {
                            exoPlayer.properlySetSubAndAudioTracks(it)
                        }
                        VideoPlayerObject.exoSubTracks.value = subTracks
                        VideoPlayerObject.exoAudioTracks.value = audioTracks
                    }
                }

            }
        }
        exoPlayer.addListener(listener)
        onDispose {
            exoPlayer.removeListener(listener)
            preparingAgain.removeCallbacksAndMessages(null)
            if (matchedFps > 0f) activity?.let { DisplayModeMatch.clear(it) }
        }
    }

    DisposableEffect(Unit) {
        VideoPlayerObject.implementation.init(exoPlayer)
        onDispose {
            videoHost.videoPlayerControls?.onStop(callback = {})
            VideoPlayerObject.implementation.playbackData.value = null
            VideoPlayerObject.tvGuide.value = null
            VideoPlayerObject.implementation.init(null)
            exoPlayer.release()
        }
    }

    val acceptedOrientations by PlayerSettingsObject.acceptedOrientations.collectAsState(emptyList())
    val cameraArea by PlayerSettingsObject.cameraArea.collectAsState(false)
    val videoFit by PlayerSettingsObject.videoFit.collectAsState(AspectRatioFrameLayout.RESIZE_MODE_FIT)

    val isTVPlayback by VideoPlayerObject.implementation.isTVMode.collectAsState(false)
    val nativeSubtitleSettings by PlayerSettingsObject.subtitleSettings.collectAsState(null)

    @Composable
    fun createPlayer(showControls: Boolean) {
        AndroidView(
            modifier = Modifier
                .fillMaxSize()
                .background(color = Color.Black)
                .conditional(!cameraArea) {
                    displayCutoutPadding()
                },
            factory = {
                PlayerView(it).apply {
                    player = exoPlayer
                    useController = false
                    resizeMode = videoFit
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    )
                    keepScreenOn = false
                    subtitleView?.apply {
                        setStyle(
                            CaptionStyleCompat(
                                android.graphics.Color.WHITE,
                                android.graphics.Color.TRANSPARENT,
                                android.graphics.Color.TRANSPARENT,
                                CaptionStyleCompat.EDGE_TYPE_OUTLINE,
                                android.graphics.Color.BLACK,
                                null
                            )
                        )
                    }
                }
            },
            update = { view ->
                view.resizeMode = videoFit
                nativeSubtitleSettings?.let { subtitleSettings ->
                    view.subtitleView?.apply {
                        setApplyEmbeddedFontSizes(false)

                        val frac =
                            (subtitleSettings.fontSize / 1080.0).toFloat().coerceIn(0.01f, 1f)
                        setFractionalTextSize(frac)

                        // Up to where three lines still fit under the top.
                        setBottomPaddingFraction(
                            subtitleSettings.verticalOffset.toFloat()
                                .coerceIn(0f, (1f - 4f * frac).coerceAtLeast(0.5f))
                        )

                        // One edge is all there is room for: the shadow where
                        // the outline is off.
                        val outlined = android.graphics.Color.alpha(subtitleSettings.outlineColor.toInt()) > 0
                        val shadowed = !outlined && subtitleSettings.shadow > 0.01
                        setStyle(
                            CaptionStyleCompat(
                                subtitleSettings.color.toInt(),
                                subtitleSettings.backgroundColor.toInt(),
                                android.graphics.Color.TRANSPARENT,
                                if (shadowed) CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW else CaptionStyleCompat.EDGE_TYPE_OUTLINE,
                                if (shadowed) android.graphics.Color.argb((subtitleSettings.shadow * 255).toInt(), 0, 0, 0)
                                else subtitleSettings.outlineColor.toInt(),
                                subtitleTypeface(subtitleSettings.fontWeight.toInt())
                            )
                        )
                    }
                }
            },
        )
        if (showControls)
            CompositionLocalProvider(LocalPlayer provides exoPlayer) {
                controls(exoPlayer)
            }
    }

    AllowedOrientations(
        acceptedOrientations
    ) {
        when (isTVPlayback) {
            true -> GuideOverlay(
                modifier = Modifier.fillMaxSize(),
                overlay = {
                    createPlayer(showControls = it)
                }
            )

            false -> NextUpOverlay(
                modifier = Modifier
                    .fillMaxSize(),
                overlay = {
                    createPlayer(showControls = it)
                },
            )
        }
    }
}

private fun subtitleTypeface(weight: Int): android.graphics.Typeface = when {
    weight >= 700 -> android.graphics.Typeface.DEFAULT_BOLD
    weight < 400 && android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.P ->
        android.graphics.Typeface.create(android.graphics.Typeface.DEFAULT, weight, false)
    else -> android.graphics.Typeface.DEFAULT
}

/**
 * How much of the film is held in memory ahead of the picture: a fortieth of
 * the device's memory, between 24 and 128 MB.
 *
 * Media3's own cap is about 131 MB of video, and up to 50 seconds - all of it
 * on a remux. On a 1.4 GB television box, with the app's own pages still
 * alive behind the player, that pushed the box into swap until it stopped
 * answering the remote. The app's own player keeps 32 MB by default.
 */
private fun lowMemoryLoadControl(context: android.content.Context): DefaultLoadControl {
    val total = (context.getSystemService(android.content.Context.ACTIVITY_SERVICE) as ActivityManager)
        .let { manager -> ActivityManager.MemoryInfo().also(manager::getMemoryInfo).totalMem }
    val bytes = (total / 40).coerceIn(24L shl 20, 128L shl 20).toInt()
    return DefaultLoadControl.Builder()
        .setTargetBufferBytes(bytes)
        .setPrioritizeTimeOverSizeThresholds(false)
        .build()
}
