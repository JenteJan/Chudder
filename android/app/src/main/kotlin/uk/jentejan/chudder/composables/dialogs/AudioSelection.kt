package uk.jentejan.chudder.composables.dialogs

import androidx.annotation.OptIn
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import uk.jentejan.chudder.objects.Localized
import uk.jentejan.chudder.objects.Translate
import uk.jentejan.chudder.objects.VideoPlayerObject
import uk.jentejan.chudder.utility.pickAudio

@OptIn(UnstableApi::class)
@Composable
fun AudioPicker(
    player: ExoPlayer,
    onDismissRequest: () -> Unit,
) {
    val selectedIndex by VideoPlayerObject.currentAudioTrackIndex.collectAsState()
    val audioTracks by VideoPlayerObject.audioTracks.collectAsState(emptyList())

    if (audioTracks.isEmpty()) return

    // The server's list, "off" first: a conversion's stream has one track.
    val focusRequesters = remember(audioTracks) {
        audioTracks.associateWith { FocusRequester() }
    }

    val listState = rememberLazyListState()

    LaunchedEffect(selectedIndex, audioTracks) {
        val row = audioTracks.indexOfFirst { it.index == selectedIndex.toLong() }.coerceAtLeast(0)
        listState.scrollToItem(row)
        focusRequesters[audioTracks[row]]?.requestFocus()
    }

    CustomModalBottomSheet(
        onDismissRequest,
        maxWidth = 600.dp,
    ) {
        LazyColumn(
            state = listState,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 8.dp, vertical = 16.dp),
        ) {
            audioTracks.forEach { track ->
                item {
                    TrackButton(
                        modifier = Modifier
                            .fillMaxWidth()
                            .focusRequester(focusRequesters[track]!!),
                        onClick = { player.pickAudio(track.index) },
                        selected = track.index == selectedIndex.toLong(),
                    ) {
                        if (track.index < 0) {
                            Translate(Localized::off) {
                                Text(it)
                            }
                        } else {
                            Text(track.name)
                        }
                    }
                }
            }
        }
    }
}
