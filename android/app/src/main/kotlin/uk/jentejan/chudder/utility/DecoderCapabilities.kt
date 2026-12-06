package uk.jentejan.chudder.utility

import android.content.Context
import android.content.pm.PackageManager
import android.media.MediaCodecInfo
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaCodecList
import android.os.Build
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * What this device's video decoders take, for the profile the app sends the
 * server (lib/profiles/decoder_capabilities.dart reads it): per codec, by
 * Jellyfin's name for it, every decoder with whether it is hardware, the
 * profiles it decodes with the highest level of each (in the numbers ffprobe
 * gives the server: H.264 4.1 is 41, HEVC 5.1 is 153, AV1 is its
 * seq_level_idx), the HDR formats it names, Dolby Vision profiles, and the
 * largest picture sizes it decodes with the frame rate it keeps up at them.
 *
 * Asking MediaCodecList takes a moment on a slow box, so the answer is kept
 * per app version and system build: a system update can bring new decoders.
 */
object DecoderCapabilities {
    private const val TAG = "DecoderCapabilities"
    private const val PREFS = "decoder_capabilities"
    private const val FORMAT = 1

    private val codecs = linkedMapOf(
        "video/avc" to "h264",
        "video/hevc" to "hevc",
        "video/av01" to "av1",
        "video/x-vnd.on2.vp9" to "vp9",
        "video/x-vnd.on2.vp8" to "vp8",
        "video/mpeg2" to "mpeg2video",
        "video/mp4v-es" to "mpeg4",
        "video/wvc1" to "vc1",
        "video/dolby-vision" to "dolbyvision",
    )

    /** Picture sizes asked about, largest first. */
    private val sizes = listOf(
        7680 to 4320,
        4096 to 2160,
        3840 to 2160,
        2560 to 1440,
        1920 to 1080,
        1280 to 720,
    )

    /** Frame rates asked about at each size, highest first. */
    private val rates = listOf(120.0, 60.0, 50.0, 30.0, 25.0, 24.0)

    /** The answer as JSON, from the cache when this build already asked. */
    fun read(context: Context): String {
        val key = cacheKey(context)
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val cached = prefs.getString(key, null)
        val json = cached ?: query().toString().also { prefs.edit().clear().putString(key, it).apply() }
        log(json, cached != null)
        return json
    }

    /**
     * Into logcat under [TAG] (`adb logcat -d -s DecoderCapabilities`), in
     * pieces, as logcat cuts a line at about 4 KB.
     */
    private fun log(json: String, cached: Boolean) {
        Log.i(TAG, "decoders (${if (cached) "cached" else "asked"}), ${json.length} chars:")
        json.chunked(3000).forEach { Log.i(TAG, it) }
    }

    private fun cacheKey(context: Context): String {
        val version = try {
            val info = context.packageManager.getPackageInfo(context.packageName, 0)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
        } catch (_: PackageManager.NameNotFoundException) {
            0L
        }
        return "$FORMAT|$version|${Build.FINGERPRINT}"
    }

    fun query(): JSONObject {
        val video = JSONObject()
        val infos = try {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder }
        } catch (error: RuntimeException) {
            Log.w(TAG, "no codec list: $error")
            emptyList()
        }
        for ((mime, codec) in codecs) {
            val decoders = JSONArray()
            for (info in infos) {
                if (info.supportedTypes.none { it.equals(mime, ignoreCase = true) }) continue
                val capabilities = try {
                    info.getCapabilitiesForType(mime)
                } catch (_: IllegalArgumentException) {
                    continue
                }
                decoders.put(describe(info, codec, capabilities))
            }
            if (decoders.length() > 0) video.put(codec, decoders)
        }
        return JSONObject()
            .put("format", FORMAT)
            .put("sdk", Build.VERSION.SDK_INT)
            .put("model", "${Build.MANUFACTURER} ${Build.MODEL}")
            .put("hardware", Build.HARDWARE)
            .put("video", video)
    }

    private fun describe(info: MediaCodecInfo, codec: String, capabilities: MediaCodecInfo.CodecCapabilities): JSONObject {
        val profiles = JSONObject()
        val hdr = sortedSetOf<String>()
        val dolbyVision = sortedSetOf<Int>()
        for (profileLevel in capabilities.profileLevels) {
            if (codec == "dolbyvision") {
                dvProfile(profileLevel.profile)?.let { dolbyVision.add(it) }
                continue
            }
            val names = profileNames(codec, profileLevel.profile, hdr)
            val level = level(codec, profileLevel.level)
            for (name in names) {
                profiles.put(name, maxOf(profiles.optInt(name, 0), level))
            }
        }

        val decoded = JSONArray()
        capabilities.videoCapabilities?.let { video ->
            for ((width, height) in sizes) {
                val fps = rates.firstOrNull { rate -> supports(video, width, height, rate) } ?: continue
                decoded.put(JSONObject().put("width", width).put("height", height).put("fps", fps.toInt()))
            }
        }

        return JSONObject()
            .put("name", info.name)
            .put("hardware", isHardware(info))
            .put("profiles", profiles)
            .put("hdr", JSONArray(hdr.toList()))
            .put("dolbyVision", JSONArray(dolbyVision.toList()))
            .put("sizes", decoded)
    }

    /**
     * Whether [width]x[height] decodes at [fps]: rounded up to the decoder's
     * alignment first, as 1080 is not a multiple of 16 and a decoder that
     * wants 16 would otherwise be taken to have no 1080p at all.
     */
    private fun supports(video: MediaCodecInfo.VideoCapabilities, width: Int, height: Int, fps: Double): Boolean {
        val w = alignUp(width, video.widthAlignment)
        val h = alignUp(height, video.heightAlignment)
        return try {
            video.areSizeAndRateSupported(w, h, fps)
        } catch (_: IllegalArgumentException) {
            false
        }
    }

    private fun alignUp(value: Int, alignment: Int): Int =
        if (alignment <= 1) value else (value + alignment - 1) / alignment * alignment

    /**
     * Hardware, as the system says from Android 10 on; before that by name:
     * Google's and AOSP's own decoders and anything marked software are not.
     */
    private fun isHardware(info: MediaCodecInfo): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return info.isHardwareAccelerated && !info.isSoftwareOnly
        }
        val name = info.name.lowercase()
        return !(name.startsWith("omx.google.") ||
            name.startsWith("c2.android.") ||
            name.startsWith("omx.ffmpeg.") ||
            name.startsWith("c2.ffmpeg.") ||
            name.contains(".sw.") ||
            name.endsWith(".sw") ||
            name.contains("software"))
    }

    /**
     * Jellyfin's (ffprobe's) names for an Android profile constant, and the
     * HDR formats it carries into [hdr].
     */
    private fun profileNames(codec: String, profile: Int, hdr: MutableSet<String>): List<String> = when (codec) {
        "h264" -> when (profile) {
            CodecProfileLevel.AVCProfileBaseline -> listOf("baseline")
            CodecProfileLevel.AVCProfileConstrainedBaseline -> listOf("constrained baseline")
            CodecProfileLevel.AVCProfileMain -> listOf("main")
            CodecProfileLevel.AVCProfileExtended -> listOf("extended")
            CodecProfileLevel.AVCProfileHigh, CodecProfileLevel.AVCProfileConstrainedHigh -> listOf("high")
            CodecProfileLevel.AVCProfileHigh10 -> listOf("high 10")
            CodecProfileLevel.AVCProfileHigh422 -> listOf("high 4:2:2")
            CodecProfileLevel.AVCProfileHigh444 -> listOf("high 4:4:4 predictive")
            else -> emptyList()
        }
        "hevc" -> when (profile) {
            CodecProfileLevel.HEVCProfileMain -> listOf("main")
            CodecProfileLevel.HEVCProfileMain10 -> listOf("main 10")
            CodecProfileLevel.HEVCProfileMainStill -> listOf("main still picture")
            CodecProfileLevel.HEVCProfileMain10HDR10 -> {
                hdr.add("hdr10")
                listOf("main 10")
            }
            HEVC_MAIN10_HDR10_PLUS -> {
                hdr.add("hdr10plus")
                listOf("main 10")
            }
            else -> emptyList()
        }
        "vp9" -> when (profile) {
            CodecProfileLevel.VP9Profile0 -> listOf("profile 0")
            CodecProfileLevel.VP9Profile1 -> listOf("profile 1")
            CodecProfileLevel.VP9Profile2 -> listOf("profile 2")
            CodecProfileLevel.VP9Profile3 -> listOf("profile 3")
            CodecProfileLevel.VP9Profile2HDR -> {
                hdr.add("hdr10")
                listOf("profile 2")
            }
            CodecProfileLevel.VP9Profile3HDR -> {
                hdr.add("hdr10")
                listOf("profile 3")
            }
            VP9_PROFILE2_HDR10_PLUS -> {
                hdr.add("hdr10plus")
                listOf("profile 2")
            }
            VP9_PROFILE3_HDR10_PLUS -> {
                hdr.add("hdr10plus")
                listOf("profile 3")
            }
            else -> emptyList()
        }
        // ffprobe names AV1's 8 and 10 bit alike "Main"; "main 10" here is
        // the 10-bit decoding the app turns into a bit depth condition.
        "av1" -> when (profile) {
            AV1_MAIN8 -> listOf("main")
            AV1_MAIN10 -> listOf("main 10")
            AV1_MAIN10_HDR10 -> {
                hdr.add("hdr10")
                listOf("main 10")
            }
            AV1_MAIN10_HDR10_PLUS -> {
                hdr.add("hdr10plus")
                listOf("main 10")
            }
            else -> emptyList()
        }
        "mpeg2video" -> when (profile) {
            CodecProfileLevel.MPEG2ProfileSimple -> listOf("simple")
            CodecProfileLevel.MPEG2ProfileMain -> listOf("main")
            CodecProfileLevel.MPEG2Profile422 -> listOf("4:2:2")
            CodecProfileLevel.MPEG2ProfileHigh -> listOf("high")
            else -> emptyList()
        }
        "mpeg4" -> when (profile) {
            CodecProfileLevel.MPEG4ProfileSimple -> listOf("simple profile")
            CodecProfileLevel.MPEG4ProfileAdvancedSimple -> listOf("advanced simple profile")
            else -> emptyList()
        }
        else -> emptyList()
    }

    /** A level in the numbers ffprobe gives the server; 0 where unknown. */
    private fun level(codec: String, level: Int): Int = when (codec) {
        "h264" -> avcLevels.entries.filter { level >= it.key }.maxOfOrNull { it.value } ?: 0
        "hevc" -> hevcLevels.entries.filter { level >= it.key }.maxOfOrNull { it.value } ?: 0
        // AV1Level2 is 1 << 0 ... AV1Level73 is 1 << 23: the bit is seq_level_idx.
        "av1" -> if (level > 0) 31 - Integer.numberOfLeadingZeros(level) else 0
        else -> 0
    }

    /** Dolby Vision profile number of a DolbyVisionProfile constant (1 << n is profile n). */
    private fun dvProfile(constant: Int): Int? =
        if (constant > 0 && constant and (constant - 1) == 0) 31 - Integer.numberOfLeadingZeros(constant) else null

    private val avcLevels = mapOf(
        CodecProfileLevel.AVCLevel1b to 9,
        CodecProfileLevel.AVCLevel1 to 10,
        CodecProfileLevel.AVCLevel11 to 11,
        CodecProfileLevel.AVCLevel12 to 12,
        CodecProfileLevel.AVCLevel13 to 13,
        CodecProfileLevel.AVCLevel2 to 20,
        CodecProfileLevel.AVCLevel21 to 21,
        CodecProfileLevel.AVCLevel22 to 22,
        CodecProfileLevel.AVCLevel3 to 30,
        CodecProfileLevel.AVCLevel31 to 31,
        CodecProfileLevel.AVCLevel32 to 32,
        CodecProfileLevel.AVCLevel4 to 40,
        CodecProfileLevel.AVCLevel41 to 41,
        CodecProfileLevel.AVCLevel42 to 42,
        CodecProfileLevel.AVCLevel5 to 50,
        CodecProfileLevel.AVCLevel51 to 51,
        CodecProfileLevel.AVCLevel52 to 52,
        AVC_LEVEL6 to 60,
        AVC_LEVEL61 to 61,
        AVC_LEVEL62 to 62,
    )

    // Main and high tier alike: a high tier level is the main tier's, shifted
    // one bit up, and ffprobe gives both the same number.
    private val hevcLevels: Map<Int, Int> = buildMap {
        val main = listOf(
            CodecProfileLevel.HEVCMainTierLevel1 to 30,
            CodecProfileLevel.HEVCMainTierLevel2 to 60,
            CodecProfileLevel.HEVCMainTierLevel21 to 63,
            CodecProfileLevel.HEVCMainTierLevel3 to 90,
            CodecProfileLevel.HEVCMainTierLevel31 to 93,
            CodecProfileLevel.HEVCMainTierLevel4 to 120,
            CodecProfileLevel.HEVCMainTierLevel41 to 123,
            CodecProfileLevel.HEVCMainTierLevel5 to 150,
            CodecProfileLevel.HEVCMainTierLevel51 to 153,
            CodecProfileLevel.HEVCMainTierLevel52 to 156,
            CodecProfileLevel.HEVCMainTierLevel6 to 180,
            CodecProfileLevel.HEVCMainTierLevel61 to 183,
            CodecProfileLevel.HEVCMainTierLevel62 to 186,
        )
        for ((constant, value) in main) {
            put(constant, value)
            put(constant shl 1, value)
        }
    }

    // Constants newer than some of the devices this runs on: their values,
    // as the platform defines them, so older systems that report them anyway
    // (Fire OS has AV1 before Android 10) are understood.
    private const val HEVC_MAIN10_HDR10_PLUS = 0x2000
    private const val VP9_PROFILE2_HDR10_PLUS = 0x4000
    private const val VP9_PROFILE3_HDR10_PLUS = 0x8000
    private const val AV1_MAIN8 = 0x1
    private const val AV1_MAIN10 = 0x2
    private const val AV1_MAIN10_HDR10 = 0x1000
    private const val AV1_MAIN10_HDR10_PLUS = 0x2000
    private const val AVC_LEVEL6 = 0x20000
    private const val AVC_LEVEL61 = 0x40000
    private const val AVC_LEVEL62 = 0x80000
}
