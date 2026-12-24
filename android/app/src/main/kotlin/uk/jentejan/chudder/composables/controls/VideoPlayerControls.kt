package uk.jentejan.chudder.composables.controls

import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeContentPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.key
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import io.github.rabehx.iconsax.Iconsax
import io.github.rabehx.iconsax.filled.SliderVertical
import io.github.rabehx.iconsax.outline.AudioSquare
import io.github.rabehx.iconsax.outline.CloseSquare
import io.github.rabehx.iconsax.outline.Next
import io.github.rabehx.iconsax.outline.Previous
import io.github.rabehx.iconsax.outline.Refresh
import io.github.rabehx.iconsax.outline.Speedometer
import io.github.rabehx.iconsax.outline.Subtitle
import io.github.rabehx.iconsax.outline.Timer1
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.mutableFloatStateOf
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import uk.jentejan.chudder.objects.Localized
import uk.jentejan.chudder.objects.Translate
import kotlinx.coroutines.delay
import uk.jentejan.chudder.composables.dialogs.AudioPicker
import uk.jentejan.chudder.composables.dialogs.ChapterSelectionSheet
import uk.jentejan.chudder.composables.dialogs.PlaybackSpeedPicker
import uk.jentejan.chudder.composables.dialogs.SubtitlePicker
import uk.jentejan.chudder.composables.overlays.SyncPlayCommandOverlay
import PlaybackChangeSource
import uk.jentejan.chudder.objects.PlayerSettingsObject
import uk.jentejan.chudder.objects.VideoPlayerObject
import uk.jentejan.chudder.utility.ImmersiveSystemBars
import uk.jentejan.chudder.utility.defaultSelected
import uk.jentejan.chudder.utility.keyEvent
import uk.jentejan.chudder.utility.leanBackEnabled
import uk.jentejan.chudder.utility.visible
import kotlin.time.Duration.Companion.seconds


@OptIn(UnstableApi::class)
@Composable
fun CustomVideoControls(
    exoPlayer: ExoPlayer,
) {
    var showControls by remember { mutableStateOf(false) }
    val lastInteraction = remember { mutableLongStateOf(System.currentTimeMillis()) }

    val showAudioDialog = remember { mutableStateOf(false) }
    val showSubDialog = remember { mutableStateOf(false) }
    var showChapterDialog by remember { mutableStateOf(false) }
    var showSpeedDialog by remember { mutableStateOf(false) }

    val interactionSource = remember { MutableInteractionSource() }

    val isTVMode by VideoPlayerObject.implementation.isTVMode.collectAsState(false)

    val activity = LocalActivity.current

    val buffering by VideoPlayerObject.buffering.collectAsState(true)
    val playing by VideoPlayerObject.playing.collectAsState(false)
    val controlsPadding = 32.dp

    ImmersiveSystemBars(isImmersive = !showControls)

    val bottomControlFocusRequester = remember { FocusRequester() }

    fun hideControls() {
        showControls = false
        bottomControlFocusRequester.requestFocus()
    }

    BackHandler(
        enabled = true
    ) {
        if (showControls) {
            hideControls()
        } else {
            activity?.finish()
        }
    }

    // Restart the hide timer whenever `lastInteraction` changes.
    LaunchedEffect(lastInteraction.longValue) {
        delay(5.seconds)
        hideControls()
    }

    fun updateLastInteraction() {
        showControls = true
        lastInteraction.longValue = System.currentTimeMillis()
    }

    val forwardSpeed by PlayerSettingsObject.forwardSpeed.collectAsState(30.seconds)
    val backwardSpeed by PlayerSettingsObject.backwardSpeed.collectAsState(15.seconds)

    val position by VideoPlayerObject.position.collectAsState(0L)
    val player = VideoPlayerObject.implementation.player
    val lastSeekInteraction = remember { mutableLongStateOf(System.currentTimeMillis()) }

    var currentSkipTime by remember { mutableLongStateOf(0L) }

    // Restart the multiplier
    LaunchedEffect(lastSeekInteraction.longValue) {
        delay(1.seconds)
        if (currentSkipTime == 0L) return@LaunchedEffect
        // SyncPlay: user action is applied locally; Flutter infers from playback state stream and sends to server.
        VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.USER)
        player?.seekTo(position + currentSkipTime)
        currentSkipTime = 0L
    }

    fun updateSeekInteraction() {
        lastSeekInteraction.longValue = System.currentTimeMillis()
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .focusable(enabled = false)
            .onFocusChanged { focusState ->
                if (focusState.hasFocus) {
                    bottomControlFocusRequester.requestFocus()
                }
            }
            .keyEvent { keyEvent: KeyEvent ->
                when (keyEvent.key) {
                    Key.MediaStop, Key.X -> {
                        activity?.finish()
                        return@keyEvent true
                    }

                    Key.MediaPlay -> {
                        // Route through Flutter for SyncPlay support
                        VideoPlayerObject.videoPlayerControls?.onUserPlay {}
                        return@keyEvent true
                    }

                    Key.MediaPlayPause -> {
                        player?.let {
                            VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.USER)
                            // Also while it waits for film, or for the server to come back.
                            if (it.playWhenReady) {
                                it.pause()
                                updateLastInteraction()
                            } else {
                                it.play()
                            }
                        }
                        return@keyEvent true
                    }

                    Key.MediaPause, Key.P -> {
                        VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.USER)
                        player?.pause()
                        updateLastInteraction()
                        return@keyEvent true
                    }

                    Key.Back, Key.Escape, Key.ButtonB, Key.Backspace -> {
                        if (showControls) {
                            hideControls()
                            return@keyEvent true
                        } else {
                            activity?.finish()
                            return@keyEvent true
                        }
                    }
                }

                if (!showControls && !isTVMode) {
                    when (keyEvent.key) {
                        Key.DirectionLeft -> {
                            currentSkipTime -= backwardSpeed.inWholeMilliseconds
                            updateSeekInteraction()
                            return@keyEvent true
                        }

                        Key.DirectionRight -> {
                            currentSkipTime += forwardSpeed.inWholeMilliseconds
                            updateSeekInteraction()
                            return@keyEvent true
                        }
                    }
                    bottomControlFocusRequester.requestFocus()
                    updateLastInteraction()
                    return@keyEvent true
                } else {
                    updateLastInteraction()
                    return@keyEvent false
                }
            }
            .clickable(
                indication = null,
                interactionSource = interactionSource,
            ) {
                showControls = !showControls
                if (showControls) lastInteraction.longValue = System.currentTimeMillis()
            },
        contentAlignment = Alignment.BottomCenter
    ) {
        Box(
            modifier = Modifier.visible(
                visible = showControls,
            )
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.SpaceBetween,
                modifier = Modifier
                    .fillMaxWidth()
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .wrapContentHeight()
                        .background(
                            brush = Brush.linearGradient(
                                colors = listOf(
                                    Color.Black.copy(alpha = 0.90f),
                                    Color.Black.copy(alpha = 0f),
                                ),
                                start = Offset(0f, 0f),
                                end = Offset(0f, Float.POSITIVE_INFINITY)
                            ),
                        )
                        .safeContentPadding(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp, alignment = Alignment.Start)
                ) {
                    Column(
                        modifier = Modifier
                            .padding(controlsPadding)
                            .weight(1f),
                    ) {
                        Row(
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val state by VideoPlayerObject.implementation.playbackData.collectAsState(
                                null
                            )
                            state?.let {
                                ItemHeader(
                                    modifier = Modifier
                                        .weight(1f),
                                    it
                                )
                            }
                            if (!leanBackEnabled(LocalContext.current)) {
                                IconButton(
                                    {
                                        activity?.finish()
                                    }
                                ) {
                                    Icon(
                                        Iconsax.Outline.CloseSquare,
                                        modifier = Modifier
                                            .size(42.dp)
                                            .focusable(false),
                                        contentDescription = "Close icon",
                                        tint = Color.White,
                                    )
                                }
                            }
                        }
                    }
                }
                Spacer(modifier = Modifier.weight(1f))
                // Progress Bar
                Column(
                    modifier = Modifier
                        .background(
                            brush = Brush.linearGradient(
                                colors = listOf(
                                    Color.Black.copy(alpha = 0f),
                                    Color.Black.copy(alpha = 0.9f),
                                ),
                                start = Offset(0f, 0f),
                                end = Offset(0f, Float.POSITIVE_INFINITY)
                            ),
                        )
                        .padding(horizontal = controlsPadding)
                        .displayCutoutPadding()
                        .padding(top = 8.dp, bottom = controlsPadding)
                ) {
                    ProgressBar(
                        modifier = Modifier,
                        exoPlayer, bottomControlFocusRequester, ::updateLastInteraction
                    )
                    Row(
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                    ) {
                        LeftButtons(
                            exoPlayer,
                            showAudioDialog,
                            showSubDialog,
                            openPlaybackSpeedPicker = {
                                showSpeedDialog = true
                            }
                        )
                        PlaybackButtons(exoPlayer, bottomControlFocusRequester) {
                            updateLastInteraction()
                        }
                        RightButtons(
                            openChapterSelection = {
                                showChapterDialog = true
                            },
                        )
                    }
                }
            }
        }
        SegmentSkipOverlay()
        SeekOverlay(value = currentSkipTime)
        SyncPlayCommandOverlay()
        if (buffering && !playing) {
            CircularProgressIndicator(
                modifier = Modifier
                    .align(alignment = Alignment.Center)
                    .size(64.dp),
                strokeCap = StrokeCap.Round,
                strokeWidth = 10.dp
            )
        }
    }

    if (showAudioDialog.value) {
        AudioPicker(
            player = exoPlayer,
            onDismissRequest = {
                showAudioDialog.value = false
            }
        )
    }

    if (showSubDialog.value) {
        SubtitlePicker(
            player = exoPlayer,
            onDismissRequest = {
                showSubDialog.value = false
            }
        )
    }

    if (showChapterDialog) {
        ChapterSelectionSheet(
            onSelected = {
                VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.USER)
                exoPlayer.seekTo(it.time.toLong())
                showChapterDialog = false
            },
            onDismiss = {
                showChapterDialog = false
            }
        )
    }

    if (showSpeedDialog) {
        PlaybackSpeedPicker(
            player = exoPlayer,
            onDismissRequest = {
                showSpeedDialog = false
            }
        )
    }
}

// Control Buttons: previous, -10, play, +30, next, as in the app's player.
@Composable
fun PlaybackButtons(
    player: ExoPlayer,
    bottomControlFocusRequester: FocusRequester,
    onPause: () -> Unit,
) {
    val state by VideoPlayerObject.videoPlayerState.collectAsState(null)

    val forwardSpeed by PlayerSettingsObject.forwardSpeed.collectAsState(30.seconds)
    val backwardSpeed by PlayerSettingsObject.backwardSpeed.collectAsState(15.seconds)

    val playbackData by VideoPlayerObject.implementation.playbackData.collectAsState(null)
    val nextVideo = playbackData?.nextVideo
    val previousVideo = playbackData?.previousVideo

    // As its button acts: also while it waits for film.
    val isPlaying = state?.playWhenReady ?: false

    val isTVMode by VideoPlayerObject.implementation.isTVMode.collectAsState(false)

    Row(
        modifier = Modifier
            .padding(horizontal = 4.dp, vertical = 6.dp)
            .wrapContentWidth(),
        horizontalArrangement = Arrangement.spacedBy(
            16.dp,
            alignment = Alignment.CenterHorizontally
        ),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (!isTVMode) {
            PlayerIconButton(
                onClick = { VideoPlayerObject.videoPlayerControls?.loadPreviousVideo {} },
                enabled = previousVideo != null,
            ) {
                Icon(
                    Iconsax.Outline.Previous,
                    modifier = Modifier.size(30.dp),
                    contentDescription = previousVideo?.title,
                )
            }
            PlayerIconButton(
                onClick = {
                    VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.USER)
                    player.seekTo((player.currentPosition - backwardSpeed.inWholeMilliseconds).coerceAtLeast(0L))
                },
            ) {
                SkipGlyph("-${backwardSpeed.inWholeSeconds}", mirrored = false)
            }
        }
        PlayCircleButton(
            modifier = Modifier
                .focusRequester(bottomControlFocusRequester)
                .defaultSelected(true),
            playing = isPlaying,
            onClick = {
                VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.USER)
                if (player.playWhenReady) {
                    player.pause()
                    onPause()
                } else {
                    player.play()
                }
            },
        )
        if (!isTVMode) {
            PlayerIconButton(
                onClick = {
                    VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.USER)
                    player.seekTo(player.currentPosition + forwardSpeed.inWholeMilliseconds)
                },
            ) {
                SkipGlyph(forwardSpeed.inWholeSeconds.toString(), mirrored = true)
            }
            PlayerIconButton(
                onClick = { VideoPlayerObject.videoPlayerControls?.loadNextVideo {} },
                enabled = nextVideo != null,
            ) {
                Icon(
                    Iconsax.Outline.Next,
                    modifier = Modifier.size(30.dp),
                    contentDescription = nextVideo?.title,
                )
            }
        }
    }
}

/** A circling arrow with the seconds in it, mirrored for forward. */
@Composable
private fun SkipGlyph(label: String, mirrored: Boolean) {
    Box(
        modifier = Modifier.wrapContentSize(),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            Iconsax.Outline.Refresh,
            contentDescription = label,
            modifier = Modifier
                .size(40.dp)
                .scale(scaleX = if (mirrored) -1f else 1f, scaleY = 1f),
        )
        Text(label, style = MaterialTheme.typography.labelMedium)
    }
}

/** Subtitles, audio and speed, each with its current value. */
@OptIn(UnstableApi::class)
@Composable
internal fun RowScope.LeftButtons(
    player: ExoPlayer,
    showAudioDialog: MutableState<Boolean>,
    showSubDialog: MutableState<Boolean>,
    openPlaybackSpeedPicker: () -> Unit,
) {
    val hasSubtitles by VideoPlayerObject.hasSubtracks.collectAsState(false)
    val hasAudioTracks by VideoPlayerObject.hasAudioTracks.collectAsState(false)
    val isTVMode by VideoPlayerObject.implementation.isTVMode.collectAsState(false)

    val subtitleTracks by VideoPlayerObject.subtitleTracks.collectAsState(emptyList())
    val audioTracks by VideoPlayerObject.audioTracks.collectAsState(emptyList())
    val subIndex by VideoPlayerObject.currentSubtitleTrackIndex.collectAsState()
    val audioIndex by VideoPlayerObject.currentAudioTrackIndex.collectAsState()

    var speed by remember { mutableFloatStateOf(player.playbackParameters.speed) }
    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onPlaybackParametersChanged(playbackParameters: PlaybackParameters) {
                speed = playbackParameters.speed
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener) }
    }

    Row(
        modifier = Modifier.weight(1f),
        horizontalArrangement = Arrangement.spacedBy(8.dp, alignment = Alignment.Start),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (isTVMode) return@Row
        Translate({ Localized.off(it) }) { off ->
            val sub = subtitleTracks.firstOrNull { it.index.toInt() == subIndex }
            PlayerValueButton(
                icon = Iconsax.Outline.Subtitle,
                value = if (sub == null || subIndex < 0) off else languageName(sub.languageCode, sub.name),
                description = "Subtitles",
                enabled = hasSubtitles,
                onClick = { showSubDialog.value = true },
            )
        }
        val audio = audioTracks.firstOrNull { it.index.toInt() == audioIndex }
        PlayerValueButton(
            icon = Iconsax.Outline.AudioSquare,
            value = audio?.let { languageName(it.languageCode, it.name) },
            description = "Audio track",
            enabled = hasAudioTracks,
            onClick = { showAudioDialog.value = true },
        )
        PlayerValueButton(
            icon = Iconsax.Outline.Speedometer,
            value = speedLabel(speed),
            description = "Playback speed",
            onClick = openPlaybackSpeedPicker,
        )
    }
}

/** Chapters on the right; the guide when watching live television. */
@Composable
internal fun RowScope.RightButtons(
    openChapterSelection: () -> Unit,
) {
    val chapters by VideoPlayerObject.chapters.collectAsState(emptyList())
    val isTVMode by VideoPlayerObject.implementation.isTVMode.collectAsState(false)

    Row(
        modifier = Modifier.weight(1f),
        horizontalArrangement = Arrangement.spacedBy(8.dp, alignment = Alignment.End),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (isTVMode) {
            PlayerIconButton(
                onClick = {
                    VideoPlayerObject.toggleGuideVisibility()
                },
            ) {
                Icon(
                    Iconsax.Filled.SliderVertical,
                    modifier = Modifier.size(28.dp),
                    contentDescription = "TV Guide",
                )
            }
        } else if (chapters?.isNotEmpty() == true) {
            PlayerIconButton(onClick = openChapterSelection) {
                Icon(
                    Iconsax.Outline.Timer1,
                    modifier = Modifier.size(28.dp),
                    contentDescription = "Show chapters",
                )
            }
        }
    }
}
