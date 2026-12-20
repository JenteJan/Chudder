package uk.jentejan.chudder

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * "uk.jentejan.chudder/external_open": videos another app opens with Chudder
 * (a file manager, the downloads, a messaging app), through the `ACTION_VIEW`
 * video filter on OpenVideoActivity, which hands them to MainActivity.
 *
 * Each file goes to Dart as a path where one can be read (a video in the
 * device's own storage, with the video permission granted): such a file is
 * kept in Local files and resumes next time. Otherwise as the content address
 * with its name, which this launch may read and mpv plays (media_kit's
 * AndroidContentUriProvider opens it).
 *
 * Methods (Dart to host):
 *   ready               -> the files opened before Dart listened; `open` after
 *   openDefaultApps     -> bool: the system's default apps page
 *   defaultPlayerStatus -> {} (Android says nothing about it)
 * Host to Dart:
 *   open(List)          strings (paths) or maps {location, name}
 */
class ExternalOpenChannel(private val activity: Activity, private val messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "uk.jentejan.chudder/external_open")

    // Whether Dart listens belongs to the engine, not this activity: the
    // engine is cached and outlives a recreated MainActivity, and Dart says
    // `ready` once per isolate.
    private val ready get() = readyMessenger === messenger

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    readyMessenger = messenger
                    result.success(pending.toList())
                    pending.clear()
                }
                "openDefaultApps" -> result.success(openDefaultApps())
                "defaultPlayerStatus" -> result.success(emptyMap<String, Any>())
                else -> result.notImplemented()
            }
        }
    }

    /** Takes the video [intent] carries, once; false when it carries none. */
    fun take(intent: Intent?): Boolean {
        if (intent == null || !isVideoView(intent)) return false
        // Opened again from the recent apps, Android hands the activity the
        // intent it was first started with: that file has been played.
        if (intent.getBooleanExtra(TAKEN, false) ||
            (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        ) return true
        intent.putExtra(TAKEN, true)
        val uri = intent.data ?: return true
        val file = describe(uri) ?: return true
        if (ready) channel.invokeMethod("open", listOf(file)) else pending.add(file)
        return true
    }

    private fun describe(uri: Uri): Any? = when (uri.scheme) {
        ContentResolver.SCHEME_FILE -> uri.path
        ContentResolver.SCHEME_CONTENT -> readablePath(uri)
            ?: mapOf("location" to uri.toString(), "name" to displayName(uri))
        else -> null
    }

    /** The file behind a media-store address, where the app may read it. */
    private fun readablePath(uri: Uri): String? {
        if (uri.authority != MediaStore.AUTHORITY) return null
        return try {
            activity.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) return null
                cursor.getString(0)?.takeIf { File(it).canRead() }
            }
        } catch (error: Exception) {
            null
        }
    }

    private fun displayName(uri: Uri): String? = try {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }
    } catch (error: Exception) {
        null
    } ?: uri.lastPathSegment

    private fun openDefaultApps(): Boolean {
        for (action in listOf(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS, Settings.ACTION_SETTINGS)) {
            try {
                activity.startActivity(Intent(action))
                return true
            } catch (error: ActivityNotFoundException) {
                Log.i(TAG, "No $action here")
            }
        }
        return false
    }

    /**
     * A video another app asked Chudder to open. The type is the provider's
     * when the sender gave none: the system matched the filter on it.
     */
    fun isVideoView(intent: Intent): Boolean {
        if (intent.action != Intent.ACTION_VIEW) return false
        val scheme = intent.data?.scheme
        if (scheme != ContentResolver.SCHEME_CONTENT && scheme != ContentResolver.SCHEME_FILE) return false
        val type = intent.type ?: try {
            intent.resolveType(activity)
        } catch (error: Exception) {
            null
        }
        return type?.startsWith("video/") == true
    }

    companion object {
        /** The engine whose Dart side has said `ready`, and what waits for one. */
        private var readyMessenger: BinaryMessenger? = null
        private val pending = mutableListOf<Any>()

        private const val TAG = "ExternalOpen"
        private const val TAKEN = "uk.jentejan.chudder.externalOpenTaken"
    }
}
