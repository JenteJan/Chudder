package uk.jentejan.chudder.messengers

import PlaybackChangeSource
import PlaybackType
import PlayableData
import SubtitleSettings
import SyncPlayCommandType
import TVGuideModel
import VideoPlayerApi
import android.os.Handler
import android.os.Looper
import androidx.core.net.toUri
import androidx.core.os.postDelayed
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import uk.jentejan.chudder.objects.PlayerSettingsObject
import uk.jentejan.chudder.objects.VideoPlayerObject
import uk.jentejan.chudder.utility.clearAudioTrack
import uk.jentejan.chudder.utility.clearSubtitleTrack
import uk.jentejan.chudder.utility.isTV
import uk.jentejan.chudder.utility.playServerAudio
import uk.jentejan.chudder.utility.showServerSubtitle
import uk.jentejan.chudder.utility.subtitleFileId
import uk.jentejan.chudder.utility.subtitleFiles
import kotlin.time.Duration.Companion.seconds

class VideoPlayerImplementation(
) : VideoPlayerApi {
    var player: ExoPlayer? = null
    val playbackData: MutableStateFlow<PlayableData?> = MutableStateFlow(null)

    var subsInitialized = false

    /**
     * Whether a film is on its way into the player: that takes a second, and
     * the first one waits for the player's screen as well.
     */
    private var opening = false

    /** Where a skip in that time went, which is where the film then starts. */
    private var skippedTo: Long? = null

    /**
     * What the app last asked for, kept for the player of the next screen:
     * the app sets a film up before that screen, and the player in it, exist.
     */
    private var wantedPlay = true
    private var volume = 1f
    private var repeatMode = Player.REPEAT_MODE_OFF

    val isTVMode: Flow<Boolean> = playbackData.asStateFlow().map {
        it?.mediaInfo?.playbackType == PlaybackType.TV
    }

    override fun sendPlayableModel(
        playableData: PlayableData,
        callback: (Result<Boolean>) -> Unit
    ) {
        try {
            println("Send playable data")
            skippedTo = null
            playbackData.value = playableData
            callback(Result.success(true))
            return
        } catch (e: Exception) {
            println("Error loading data $e")
            callback(Result.success(false))
            return
        }
    }

    override fun sendTVGuideModel(guide: TVGuideModel, callback: (Result<Boolean>) -> Unit) {
        try {
            VideoPlayerObject.tvGuide.value = guide
            callback(Result.success(true))
        } catch (e: Exception) {
            println("Error sending TV guide model: $e")
            callback(Result.success(false))
        }
    }

    override fun setSubtitleSettings(settings: SubtitleSettings) {
        try {
            PlayerSettingsObject.subtitleSettings.value = settings
        } catch (e: Exception) {
            println("Error setting subtitle settings: $e")
        }
    }

    override fun open(url: String, play: Boolean, callback: (Result<Boolean>) -> Unit) {
        wantedPlay = play
        load(url, callback)
    }

    private fun load(url: String, callback: (Result<Boolean>) -> Unit) {
        opening = true
        Handler(Looper.getMainLooper()).postDelayed(delayInMillis = 1.seconds.inWholeMilliseconds) {
            try {
                playbackData.value?.let {
                    VideoPlayerObject.setAudioTrackIndex(it.defaultAudioTrack.toInt(), true)
                    VideoPlayerObject.setSubtitleTrackIndex(it.defaultSubtrack.toInt(), true)
                }

                val isHls = url.contains("streamMode=hls", ignoreCase = true) || url.endsWith(
                    ".m3u8",
                    ignoreCase = true
                )
                val mediaItemBuilder = MediaItem.Builder()
                    .setUri(url)
                    .setTag(playbackData.value?.currentItem?.title)
                    .setMediaId(playbackData.value?.currentItem?.id ?: "")
                    .setSubtitleConfigurations(
                        playbackData.value?.subtitleFiles().orEmpty().map { sub ->
                            MediaItem.SubtitleConfiguration.Builder(sub.url!!.toUri())
                                .setId(subtitleFileId(sub.index))
                                .setMimeType(guessSubtitleMimeType(sub.url))
                                .setLanguage(sub.languageCode)
                                .setLabel(sub.name)
                                .build()
                        }
                    )

                if (isHls) {
                    mediaItemBuilder.setMimeType(MimeTypes.APPLICATION_M3U8)
                }

                val mediaItem = mediaItemBuilder.build()

                player?.stop()
                player?.clearMediaItems()
                player?.setMediaItem(mediaItem)
                player?.prepare()

                val startPosition = skippedTo ?: playbackData.value?.startPosition ?: 0L
                if (startPosition > 0L) {
                    player?.seekTo(startPosition)
                }
                if (player != null) {
                    opening = false
                    skippedTo = null
                }
                player?.playWhenReady = wantedPlay
                callback(Result.success(true))
                subsInitialized = false
                return@postDelayed
            } catch (e: Exception) {
                println("Error playing video $e")
                callback(Result.success(false))
                return@postDelayed
            }
        }
    }


    override fun setLooping(looping: Boolean) {
        repeatMode = if (looping) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        player?.repeatMode = repeatMode
    }

    override fun setVolume(volume: Double) {
        this.volume = volume.toFloat()
        player?.volume = this.volume
    }

    override fun setPlaybackSpeed(speed: Double) {
        player?.setPlaybackSpeed(speed.toFloat())
    }

    override fun play() {
        VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.SYNCPLAY)
        wantedPlay = true
        player?.play()
    }

    override fun pause() {
        VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.SYNCPLAY)
        wantedPlay = false
        player?.pause()
    }

    /**
     * The player's screen left the front. It does so for a moment when it is
     * launched over itself too: a film still on its way in plays all the same.
     */
    fun pauseWithScreen() {
        VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.SYNCPLAY)
        player?.pause()
    }

    override fun seekTo(position: Long) {
        VideoPlayerObject.setPendingPlaybackChangeSource(PlaybackChangeSource.SYNCPLAY)
        if (opening) skippedTo = position
        player?.seekTo(position)
    }

    /** Holds the next try of a film that is opening (see OpeningTries). */
    val preparingAgain by lazy { Handler(Looper.getMainLooper()) }

    override fun stop() {
        preparingAgain.removeCallbacksAndMessages(null)
        player?.stop()
    }

    override fun setAudioTrack(index: Long) {
        val data = playbackData.value ?: return
        if (data.isTV || data.audioTracks.none { it.index == index }) return
        // Also for when the film's tracks are read, should that be to come.
        playbackData.value = data.copy(defaultAudioTrack = index)
        if (VideoPlayerObject.currentAudioTrackIndex.value.toLong() == index) return
        VideoPlayerObject.setAudioTrackIndex(index.toInt(), true)
        player?.playServerAudio(data, index)
    }

    override fun setSubtitleTrack(index: Long) {
        val data = playbackData.value ?: return
        if (data.isTV || data.subtitleTracks.none { it.index == index }) return
        playbackData.value = data.copy(defaultSubtrack = index)
        if (VideoPlayerObject.currentSubtitleTrackIndex.value.toLong() == index) return
        VideoPlayerObject.setSubtitleTrackIndex(index.toInt(), true)
        player?.let { if (!it.showServerSubtitle(data, index)) it.clearSubtitleTrack() }
    }

    override fun setSyncPlayCommandState(processing: Boolean, commandType: SyncPlayCommandType) {
        VideoPlayerObject.setSyncPlayCommandState(
            processing = processing,
            commandType = commandType
        )
    }

    fun init(exoPlayer: ExoPlayer?) {
        player = exoPlayer
        exoPlayer?.volume = volume
        exoPlayer?.repeatMode = repeatMode
        subsInitialized = false
        //exoPlayer initializes after the playbackData is set for the first load
        playbackData.value?.let { playData ->
            VideoPlayerObject.setAudioTrackIndex(playData.defaultAudioTrack.toInt(), true)
            VideoPlayerObject.setSubtitleTrackIndex(playData.defaultSubtrack.toInt(), true)
            load(playData.url, callback = {})
        }
    }
}

fun guessSubtitleMimeType(fileName: String): String = when {
    fileName.contains(".srt", ignoreCase = true) -> MimeTypes.APPLICATION_SUBRIP
    fileName.contains(".vtt", ignoreCase = true) -> MimeTypes.TEXT_VTT
    fileName.contains(".ass", ignoreCase = true) -> MimeTypes.TEXT_SSA
    fileName.contains(".ssa", ignoreCase = true) -> MimeTypes.TEXT_SSA
    else -> MimeTypes.APPLICATION_SUBRIP
}

fun ExoPlayer.properlySetSubAndAudioTracks(playableData: PlayableData) {
    if (playableData.isTV) {
        // In TV mode, do not set tracks here as they are handled differently
        return
    }
    try {
        if (!showServerSubtitle(playableData, playableData.defaultSubtrack)) clearSubtitleTrack()
        // A track the player does not have leaves it the one it chose itself.
        if (!playServerAudio(playableData, playableData.defaultAudioTrack)) clearAudioTrack(false)
    } catch (e: Exception) {
        e.printStackTrace()
    }
}
