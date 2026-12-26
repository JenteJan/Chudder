package uk.jentejan.chudder.player

import android.content.Context
import android.media.AudioManager
import android.util.Log
import android.view.KeyEvent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The volume keys, taken by the app while its player shows an HDR picture in a
 * layer of its own.
 *
 * Android's volume panel blurs what is under it, and the display hardware
 * cannot do that: for as long as the panel is up the system draws the whole
 * screen on the GPU instead, which shows a PQ layer much darker (Pixel 8,
 * Android 17). Changed without the panel the layer stays where it is, and the
 * player says what the volume is itself.
 */
class VolumeKeys(context: Context, messenger: BinaryMessenger) {
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val channel = MethodChannel(messenger, "uk.jentejan.chudder/volume_keys")

    /** Whether the player has asked for them. */
    private var taken = false

    /** The keys whose press was taken, whose release then is as well. */
    private val down = HashSet<Int>()

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> {
                    taken = call.arguments == true
                    result.success(null)
                }
                "step" -> {
                    step(up = call.arguments == true)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * One step of the media volume, as a press of a volume key: where the
     * sound goes out over HDMI the audio service sends it on over CEC.
     */
    private fun step(up: Boolean) {
        val direction = if (up) AudioManager.ADJUST_RAISE else AudioManager.ADJUST_LOWER
        try {
            audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, direction, AudioManager.FLAG_SHOW_UI)
        } catch (error: SecurityException) {
            // Do Not Disturb holds the volume where it is.
            Log.w("VolumeKeys", "volume not changed: $error")
        }
    }

    /** Whether [event] was a volume key and has been dealt with. */
    fun handle(event: KeyEvent): Boolean {
        val direction = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_UP -> AudioManager.ADJUST_RAISE
            KeyEvent.KEYCODE_VOLUME_DOWN -> AudioManager.ADJUST_LOWER
            else -> return false
        }
        if (event.action != KeyEvent.ACTION_DOWN) return down.remove(event.keyCode)
        // In a call the keys are the call's.
        if (!taken || audio.mode != AudioManager.MODE_NORMAL) return false
        down.add(event.keyCode)
        audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, direction, 0)
        val highest = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val volume = if (highest > 0) audio.getStreamVolume(AudioManager.STREAM_MUSIC) * 100.0 / highest else 0.0
        channel.invokeMethod("volume", volume)
        return true
    }
}
