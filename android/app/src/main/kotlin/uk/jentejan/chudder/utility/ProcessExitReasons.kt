package uk.jentejan.chudder.utility

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import androidx.annotation.RequiresApi

/**
 * Why the app's earlier runs ended, as the system kept it
 * (`ActivityManager.getHistoricalProcessExitReasons`, Android 11 and later),
 * and how often the device has booted, so a start can tell a crash, an ANR,
 * a low-memory kill or a restart of the whole device from a normal exit.
 * Nothing the app writes itself survives those.
 *
 * Read off the main thread: a trace is a file the system hands over.
 */
object ProcessExitReasons {
    private const val MAX_RECORDS = 8
    private const val TRACE_LINES = 200
    private const val TRACE_LINE_CHARS = 300
    private const val TRACE_MAX_BYTES = 512 * 1024

    /** The runs that ended after [since] (ms since the epoch), boot count and uptime. */
    fun read(context: Context, since: Long): Map<String, Any?> = mapOf(
        "bootCount" to bootCount(context),
        "uptimeMs" to SystemClock.elapsedRealtime(),
        "exits" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) exitsSince(context, since) else null,
    )

    private fun bootCount(context: Context): Int? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return null
        return try {
            Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT)
        } catch (_: Exception) {
            null
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun exitsSince(context: Context, since: Long): List<Map<String, Any?>> {
        val manager = context.getSystemService(ActivityManager::class.java) ?: return emptyList()
        val infos = try {
            manager.getHistoricalProcessExitReasons(null, 0, MAX_RECORDS)
        } catch (_: Exception) {
            return emptyList()
        }
        return infos.filter { it.timestamp > since }.map { info ->
            mapOf(
                "reason" to info.reason,
                "status" to info.status,
                "importance" to info.importance,
                "timestamp" to info.timestamp,
                "description" to info.description,
                "pid" to info.pid,
                "processName" to info.processName,
                "pssKb" to info.pss,
                "rssKb" to info.rss,
                "trace" to trace(info),
            )
        }
    }

    /**
     * For an ANR the start of the system's thread dump; for a native crash
     * the readable strings of the tombstone (a protobuf from Android 12 on),
     * which hold the signal, the abort message and the backtrace's symbols.
     */
    @RequiresApi(Build.VERSION_CODES.R)
    private fun trace(info: ApplicationExitInfo): String? {
        val anr = info.reason == ApplicationExitInfo.REASON_ANR
        if (!anr && info.reason != ApplicationExitInfo.REASON_CRASH_NATIVE) return null
        return try {
            info.traceInputStream?.use { stream ->
                val bytes = readUpTo(stream, TRACE_MAX_BYTES)
                val lines = if (anr) String(bytes, Charsets.UTF_8).lineSequence() else printableStrings(bytes)
                lines.filter { it.isNotBlank() }
                    .take(TRACE_LINES)
                    .joinToString("\n") { it.take(TRACE_LINE_CHARS) }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun readUpTo(stream: java.io.InputStream, limit: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (out.size() < limit) {
            val read = stream.read(buffer, 0, minOf(buffer.size, limit - out.size()))
            if (read <= 0) break
            out.write(buffer, 0, read)
        }
        return out.toByteArray()
    }

    /** Runs of at least four printable ASCII characters, as `strings` finds them. */
    private fun printableStrings(bytes: ByteArray): Sequence<String> = sequence {
        val run = StringBuilder()
        for (byte in bytes) {
            val c = byte.toInt() and 0xff
            if (c in 0x20..0x7e || c == 0x09) {
                run.append(c.toChar())
            } else {
                if (run.length >= 4) yield(run.toString())
                run.setLength(0)
            }
        }
        if (run.length >= 4) yield(run.toString())
    }
}
