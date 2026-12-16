package uk.jentejan.chudder.watchnext

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import org.json.JSONArray

/**
 * What the launcher row is built for, as the app last said: the server, the
 * account and its authorization, and which shows to leave out. The hourly job
 * reads it with the app closed. Cleared on logout, incognito, a locked
 * account or a switch to another one - nothing is published without it.
 */
data class WatchNextConfig(
    val serverUrl: String,
    val userId: String,
    val authorization: String,
    val nextUpCutoffDays: Int,
    val hiddenSeries: Set<String>,
) {
    companion object {
        private const val PREFS = "chudder_watch_next"
        private const val KEY_SERVER = "server"
        private const val KEY_USER = "user"
        private const val KEY_AUTH = "authorization"
        private const val KEY_CUTOFF = "nextUpCutoffDays"
        private const val KEY_HIDDEN = "hiddenSeries"
        private const val KEY_IMAGES = "publishedImages"
        private const val KEY_DISMISSED = "dismissed"

        fun prefs(context: Context): SharedPreferences =
            context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        fun read(context: Context): WatchNextConfig? {
            val prefs = prefs(context)
            val server = prefs.getString(KEY_SERVER, null)?.takeIf { it.isNotBlank() } ?: return null
            val user = prefs.getString(KEY_USER, null)?.takeIf { it.isNotBlank() } ?: return null
            val auth = prefs.getString(KEY_AUTH, null)?.takeIf { it.isNotBlank() } ?: return null
            return WatchNextConfig(
                serverUrl = server.trimEnd('/'),
                userId = user,
                authorization = auth,
                nextUpCutoffDays = prefs.getInt(KEY_CUTOFF, 28),
                hiddenSeries = prefs.getStringSet(KEY_HIDDEN, emptySet()) ?: emptySet(),
            )
        }

        fun write(context: Context, config: WatchNextConfig) = prefs(context).edit {
            putString(KEY_SERVER, config.serverUrl.trimEnd('/'))
            putString(KEY_USER, config.userId)
            putString(KEY_AUTH, config.authorization)
            putInt(KEY_CUTOFF, config.nextUpCutoffDays)
            putStringSet(KEY_HIDDEN, config.hiddenSeries)
        }

        fun clear(context: Context) = prefs(context).edit { clear() }

        /**
         * The images the row's cards point at, as "itemId/type" - the only
         * ones the image provider hands out, whoever asks.
         */
        fun publishedImages(context: Context): Set<String> =
            prefs(context).getStringSet(KEY_IMAGES, emptySet()) ?: emptySet()

        fun setPublishedImages(context: Context, keys: Set<String>) =
            prefs(context).edit { putStringSet(KEY_IMAGES, keys) }

        /**
         * Cards the viewer took off the row themselves, with the position
         * they had then: they stay off until the viewer gets further in.
         */
        fun dismissed(context: Context): Map<String, Long> {
            val raw = prefs(context).getString(KEY_DISMISSED, null) ?: return emptyMap()
            return try {
                val array = JSONArray(raw)
                (0 until array.length()).associate { index ->
                    val entry = array.getJSONArray(index)
                    entry.getString(0) to entry.getLong(1)
                }
            } catch (_: Exception) {
                emptyMap()
            }
        }

        fun setDismissed(context: Context, dismissed: Map<String, Long>) = prefs(context).edit {
            putString(KEY_DISMISSED, JSONArray(dismissed.map { (id, position) -> JSONArray().put(id).put(position) }).toString())
        }
    }
}
