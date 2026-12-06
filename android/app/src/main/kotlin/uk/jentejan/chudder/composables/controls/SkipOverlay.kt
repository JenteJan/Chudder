package uk.jentejan.chudder.composables.controls

import MediaSegment
import MediaSegmentType
import SegmentSkip
import SegmentType
import android.os.Build
import PlaybackChangeSource
import uk.jentejan.chudder.objects.VideoPlayerObject
import androidx.annotation.RequiresApi
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeContentPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import uk.jentejan.chudder.objects.Localized
import uk.jentejan.chudder.objects.PlayerSettingsObject
import uk.jentejan.chudder.objects.Translate
import uk.jentejan.chudder.utility.defaultSelected
import uk.jentejan.chudder.utility.leanBackEnabled

@Composable
internal fun BoxScope.SegmentSkipOverlay(
    modifier: Modifier = Modifier,
) {
    val isAndroidTV = leanBackEnabled(LocalContext.current)
    val focusRequester = remember { FocusRequester() }

    val state by VideoPlayerObject.implementation.playbackData.collectAsState()
    val position by VideoPlayerObject.position.collectAsState(0L)

    val segments = state?.segments ?: emptyList()
    val player = VideoPlayerObject.implementation.player
    val skipMap by PlayerSettingsObject.skipMap.collectAsState(mapOf())
    val skippedSegments = remember { mutableStateListOf<String>() }

    LaunchedEffect(segments, skipMap) { }

    if (segments.isEmpty() || player == null) return

    // Up to, not including, the end: a skip lands on the end, and with it
    // counted in, the segment just skipped was still the active one there.
    val activeSegment = segments.firstOrNull { it.start <= position && position < it.end }

    val segmentType = activeSegment?.type?.toSegment
    val skip = skipMap[segmentType]
    val currentSegmentId = activeSegment?.let { "${it.type}-${it.start}-${it.end}" }

    fun skipSegment(segment: MediaSegment, segmentId: String) {
        VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.USER)
        VideoPlayerObject.implementation.player?.seekTo(segment.end)
        skippedSegments.add(segmentId)
    }

    LaunchedEffect(activeSegment, position, skipMap) {
        if (skipMap.isEmpty()) return@LaunchedEffect
        if (activeSegment != null && currentSegmentId != null) {
            if (skip == SegmentSkip.SKIP || (skip == SegmentSkip.SKIP_ONCE && !skippedSegments.contains(
                    currentSegmentId
                ))
            ) {
                skipSegment(activeSegment, currentSegmentId)
            }
        }
    }

    LaunchedEffect(activeSegment) {
        if (activeSegment != null) {
            focusRequester.captureFocus()
        }
    }

    RoundedCornerShape(8.dp)

    AnimatedVisibility(
        activeSegment != null && skip == SegmentSkip.ASK,
        modifier = Modifier
            .align(alignment = Alignment.CenterEnd)
            .padding(16.dp)
            .safeContentPadding()
    ) {
        CustomButton(
            modifier = modifier
                .focusRequester(focusRequester)
                .defaultSelected(true),
            backgroundColor = Color.Black.copy(alpha = 0.5f),
            enableScaledFocus = true,
            onClick = {
                activeSegment?.let {
                    VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.USER)
                    VideoPlayerObject.implementation.player?.seekTo(it.end.toLong())
                }
            }
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (isAndroidTV) {
                    Box(
                        modifier = Modifier
                            .size(24.dp)
                            .background(
                                color = Color.Black.copy(alpha = 0.15f),
                                shape = CircleShape,
                            )
                            .border(
                                width = 1.5.dp,
                                color = Color.Black.copy(alpha = 0.15f),
                                shape = CircleShape,
                            )
                    ) {
                        Box(
                            modifier = Modifier
                                .padding(7.dp)
                                .fillMaxSize()
                                .background(
                                    color = Color.White,
                                    shape = CircleShape,
                                )
                        ) {

                        }
                    }
                }
                activeSegment?.let { segment ->
                    Translate({ cb ->
                        Localized.skip(
                            segment.name.lowercase(),
                            cb
                        )
                    }) { translation ->
                        Text(
                            translation,
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold)
                        )
                    }
                }
            }
        }
    }
}

private val MediaSegmentType.toSegment: SegmentType
    get() = when (this) {
        MediaSegmentType.COMMERCIAL -> SegmentType.COMMERCIAL
        MediaSegmentType.PREVIEW -> SegmentType.PREVIEW
        MediaSegmentType.RECAP -> SegmentType.RECAP
        MediaSegmentType.INTRO -> SegmentType.INTRO
        MediaSegmentType.OUTRO -> SegmentType.OUTRO
    }
