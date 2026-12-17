package uk.jentejan.chudder.watchnext

import android.net.Uri
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.time.temporal.ChronoUnit

/**
 * The few server requests the launcher row needs, with the account's
 * authorization in a header - never in a URL the launcher could keep.
 */
class WatchNextServer(private val config: WatchNextConfig) {
    /** The server said no; 401 means the sign-in is gone. */
    class Refused(val code: Int) : IOException("Server answered $code") {
        /**
         * Whether asking again later may go differently: a server error, or
         * a request timed out or rate-limited. Any other 4xx answers the same
         * every time, so retrying it would only repeat forever.
         */
        val worthRetrying: Boolean get() = code >= 500 || code == 408 || code == 429
    }

    private companion object {
        const val TIMEOUT_MS = 15_000
        const val FIELDS = "Overview"
        const val IMAGE_TYPES = "Primary,Thumb,Backdrop"
    }

    /** The given items, in the order asked for. */
    fun items(ids: List<String>): JSONArray {
        if (ids.isEmpty()) return JSONArray()
        val items = getJson(
            "Users/${config.userId}/Items",
            "Ids" to ids.joinToString(","),
            "Fields" to FIELDS,
            "EnableImageTypes" to IMAGE_TYPES,
            "ImageTypeLimit" to "1",
            "EnableUserData" to "true",
        ).optJSONArray("Items") ?: JSONArray()
        val byId = (0 until items.length()).mapNotNull { items.optJSONObject(it) }.associateBy { it.optString("Id") }
        return JSONArray(ids.mapNotNull { byId[it] })
    }

    /** What is part-way watched, newest first; the route the app uses too. */
    fun resume(limit: Int): JSONArray = getJson(
        "UserItems/Resume",
        "UserId" to config.userId,
        "MediaTypes" to "Video",
        "Limit" to limit.toString(),
        "Fields" to FIELDS,
        "EnableImageTypes" to IMAGE_TYPES,
        "ImageTypeLimit" to "1",
        "EnableTotalRecordCount" to "false",
    ).optJSONArray("Items") ?: JSONArray()

    /** The next episode of each show being watched, as the dashboard asks for it. */
    fun nextUp(limit: Int): JSONArray = getJson(
        "Shows/NextUp",
        "UserId" to config.userId,
        "Limit" to limit.toString(),
        "Fields" to FIELDS,
        "EnableImageTypes" to IMAGE_TYPES,
        "ImageTypeLimit" to "1",
        "EnableResumable" to "true",
        "NextUpDateCutoff" to Instant.now().minus(config.nextUpCutoffDays.toLong(), ChronoUnit.DAYS).toString(),
    ).optJSONArray("Items") ?: JSONArray()

    /** An image's bytes and their type. The caller closes the stream. */
    fun image(itemId: String, imageType: String, tag: String?, maxWidth: Int): Pair<InputStream, String?> {
        val connection = open(
            "Items/$itemId/Images/$imageType",
            *listOfNotNull(tag?.let { "tag" to it }, "maxWidth" to maxWidth.toString(), "quality" to "90").toTypedArray(),
        )
        return connection.inputStream to connection.contentType
    }

    private fun getJson(path: String, vararg query: Pair<String, String>): JSONObject {
        val connection = open(path, *query)
        try {
            return JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
        } finally {
            connection.disconnect()
        }
    }

    private fun open(path: String, vararg query: Pair<String, String>): HttpURLConnection {
        val uri = Uri.parse("${config.serverUrl}/$path").buildUpon().apply {
            query.forEach { (key, value) -> appendQueryParameter(key, value) }
        }.build()
        val connection = URL(uri.toString()).openConnection() as HttpURLConnection
        connection.connectTimeout = TIMEOUT_MS
        connection.readTimeout = TIMEOUT_MS
        connection.setRequestProperty("Authorization", config.authorization)
        connection.setRequestProperty("Accept", "application/json, image/*")
        val code = connection.responseCode
        if (code !in 200..299) {
            connection.disconnect()
            throw Refused(code)
        }
        return connection
    }
}
