package uk.jentejan.chudder.utility

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper

/**
 * Where film sound goes now - the TV over HDMI, a Bluetooth headset, the
 * phone's speaker - for the audio delay saved per output: its kind (hdmi,
 * bluetooth, usb, headphones, speaker, other) and what the device calls
 * itself (a TV's name from HDMI, a headset's).
 */
object AudioRoute {
    private val movieAttributes: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
        .build()

    private fun kind(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC -> "hdmi"
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "bluetooth"
        AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_ACCESSORY -> "usb"
        AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "headphones"
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "speaker"
        else -> when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && type == AudioDeviceInfo.TYPE_HDMI_EARC -> "hdmi"
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                (type == AudioDeviceInfo.TYPE_BLE_HEADSET || type == AudioDeviceInfo.TYPE_BLE_SPEAKER) -> "bluetooth"
            else -> "other"
        }
    }

    /** Which kind wins when the system cannot say where the sound goes. */
    private val preference = listOf("bluetooth", "usb", "headphones", "hdmi", "speaker", "other")

    /** The output in use: `{kind, name}`; null before Android 6. */
    fun current(context: Context): Map<String, String>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val routed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            manager.getAudioDevicesForAttributes(movieAttributes).firstOrNull()
        } else {
            null
        }
        val device = routed ?: manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            .filter { it.type != AudioDeviceInfo.TYPE_TELEPHONY && it.type != AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }
            .minByOrNull { preference.indexOf(kind(it.type)) }
            ?: return null
        val kind = kind(device.type)
        // The built-in speaker carries the phone's model name, which says nothing.
        val name = if (kind == "speaker") "" else device.productName?.toString()?.trim().orEmpty()
        return mapOf("kind" to kind, "name" to name)
    }

    private var callback: AudioDeviceCallback? = null

    /**
     * Calls [onChange] whenever an output comes or goes, in place of the one
     * an earlier engine (an activity made again) asked for.
     */
    fun listen(context: Context, onChange: () -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        stop(context)
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val cb = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) = onChange()
            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) = onChange()
        }
        callback = cb
        manager.registerAudioDeviceCallback(cb, Handler(Looper.getMainLooper()))
    }

    fun stop(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val cb = callback ?: return
        (context.getSystemService(Context.AUDIO_SERVICE) as AudioManager).unregisterAudioDeviceCallback(cb)
        callback = null
    }
}
