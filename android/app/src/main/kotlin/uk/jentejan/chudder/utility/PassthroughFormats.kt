package uk.jentejan.chudder.utility

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build

/**
 * Which surround formats the sound is going to can take as they are, by
 * mpv's names for them (its `audio-spdif` list): ac3, eac3, dts, dts-hd,
 * truehd.
 *
 * Only what goes out over HDMI (a TV, a soundbar, a receiver over ARC/eARC):
 * a format sent to a Bluetooth headset or the box's own speaker as it is
 * would be silence. Empty when the sound goes anywhere else, null when the
 * system cannot say (mpv then falls back to decoding by itself if a format
 * is refused).
 */
object PassthroughFormats {
    private val hdmiTypes = buildSet {
        add(AudioDeviceInfo.TYPE_HDMI)
        add(AudioDeviceInfo.TYPE_HDMI_ARC)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) add(AudioDeviceInfo.TYPE_HDMI_EARC)
    }

    private val names: Map<Int, String> = buildMap {
        put(AudioFormat.ENCODING_AC3, "ac3")
        put(AudioFormat.ENCODING_E_AC3, "eac3")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) put(AudioFormat.ENCODING_E_AC3_JOC, "eac3")
        put(AudioFormat.ENCODING_DTS, "dts")
        put(AudioFormat.ENCODING_DTS_HD, "dts-hd")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            put(AudioFormat.ENCODING_DTS_HD_MA, "dts-hd")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) put(AudioFormat.ENCODING_DOLBY_TRUEHD, "truehd")
    }

    private val movieAttributes: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
        .build()

    fun read(context: Context): List<String>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager

        // Where film sound goes now, where the system can say (13+); before
        // that, a Bluetooth output that is there is taken to be the one used.
        val outputs = manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList()
        val routed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            manager.getAudioDevicesForAttributes(movieAttributes).takeIf { it.isNotEmpty() }
        } else {
            null
        }
        if (routed != null) {
            if (routed.none { it.type in hdmiTypes }) return emptyList()
        } else if (outputs.any { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP }) {
            return emptyList()
        }
        val hdmi = (routed ?: outputs).filter { it.type in hdmiTypes }
        if (hdmi.isEmpty()) return emptyList()

        val encodings = mutableSetOf<Int>()
        // What the receiver said it decodes, from HDMI's own description.
        hdmi.forEach { device -> encodings.addAll(device.encodings.toList()) }
        // What the system takes directly, asked for each format (10+), or
        // all at once (13+).
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            manager.getDirectProfilesForAttributes(movieAttributes).forEach { encodings.add(it.format) }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            for (encoding in names.keys) {
                val format = AudioFormat.Builder()
                    .setEncoding(encoding)
                    .setSampleRate(48000)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                    .build()
                if (AudioTrack.isDirectPlaybackSupported(format, movieAttributes)) encodings.add(encoding)
            }
        }
        val formats = encodings.mapNotNull { names[it] }.distinct()
        // And then whether the track mpv will really open can be: mpv packs
        // each format into IEC 61937 itself. On a Chromecast HD, an IEC track
        // the system could not take did not fail - it hung, and with it every
        // film after it. Without a way to ask (before Android 10), none.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return emptyList()
        return formats.filter { iecSupported(it) }
    }

    /** The IEC 61937 track mpv opens for [format]: its rate and width. */
    private fun iecSupported(format: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val (rate, mask) = when (format) {
            "ac3", "dts" -> 48000 to AudioFormat.CHANNEL_OUT_STEREO
            "eac3" -> 192000 to AudioFormat.CHANNEL_OUT_STEREO
            "truehd", "dts-hd" -> 192000 to AudioFormat.CHANNEL_OUT_7POINT1_SURROUND
            else -> return false
        }
        val iec = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_IEC61937)
            .setSampleRate(rate)
            .setChannelMask(mask)
            .build()
        return try {
            AudioTrack.isDirectPlaybackSupported(iec, movieAttributes)
        } catch (_: Exception) {
            false
        }
    }

    /** What [read] found, with the IEC answers, for the log. */
    fun describe(context: Context): String {
        val all = listOf("ac3", "eac3", "dts", "dts-hd", "truehd")
        return "passthrough: " + (read(context)?.joinToString(",") ?: "unknown") +
            " | IEC: " + all.joinToString(",") { "$it=${iecSupported(it)}" }
    }
}
