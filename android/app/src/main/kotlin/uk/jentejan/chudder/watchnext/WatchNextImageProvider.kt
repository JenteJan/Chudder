package uk.jentejan.chudder.watchnext

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.File
import java.io.FileNotFoundException
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap

/**
 * The pictures on the launcher's Continue watching cards. The launcher gets a
 * content:// address rather than the server's: no server address or token
 * lands in the launcher's database, a server behind a login works, and a
 * plain-http server at home is not the launcher's problem. Only the pictures
 * of cards on the row are handed out, and each is fetched once and kept.
 */
class WatchNextImageProvider : ContentProvider() {
    companion object {
        private const val TAG = "ChudderWatchNext"
        private const val DIR = "watch_next_images"
        private const val MAX_WIDTH_WIDE = 720
        private const val MAX_WIDTH_POSTER = 400

        fun authority(context: Context) = "${context.packageName}.watchnext"

        /** The width a picture of [image]'s shape is fetched at; nothing else is asked for. */
        fun width(image: WatchNextItem.Image) = if (image.wide) MAX_WIDTH_WIDE else MAX_WIDTH_POSTER

        /**
         * What a card's picture is known by: item, kind, version and width.
         * Only these keys are served, so no other app can make this one
         * fetch and keep pictures, versions or sizes the row never showed.
         */
        fun key(image: WatchNextItem.Image) = key(image.itemId, image.imageType, image.tag, width(image).toString())

        fun key(itemId: String, imageType: String, tag: String, width: String) = "$itemId/$imageType/$tag/$width"

        fun uri(context: Context, image: WatchNextItem.Image): Uri = Uri.Builder()
            .scheme("content")
            .authority(authority(context))
            .appendPath("image")
            .appendPath(image.itemId)
            .appendPath(image.imageType)
            .appendQueryParameter("tag", image.tag)
            .appendQueryParameter("w", width(image).toString())
            .build()

        /** Pictures already asked for since the app started: each is logged once. */
        private val asked = Collections.newSetFromMap(ConcurrentHashMap<String, Boolean>())

        private fun cacheDir(context: Context) = File(context.cacheDir, DIR)

        private fun fileName(key: String) = key.replace(Regex("[^A-Za-z0-9]"), "_")

        private fun cacheFile(context: Context, key: String) = File(cacheDir(context), fileName(key))

        /** Drops the kept pictures no card points at any more. */
        fun trimCache(context: Context) {
            val keep = WatchNextConfig.publishedImages(context).map(::fileName).toSet()
            cacheDir(context).listFiles()?.forEach { file ->
                // A picture being fetched right now is kept too.
                if (file.name.removeSuffix(".part") !in keep) file.delete()
            }
        }
    }

    override fun onCreate(): Boolean = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("Read only")
        val context = context ?: throw FileNotFoundException()
        val segments = uri.pathSegments
        if (segments.size != 3 || segments[0] != "image") throw FileNotFoundException("Unknown picture")
        val itemId = segments[1]
        val imageType = segments[2]
        val tag = uri.getQueryParameter("tag") ?: throw FileNotFoundException("No version")
        val width = uri.getQueryParameter("w")?.toIntOrNull() ?: throw FileNotFoundException("No width")
        // Exactly a picture on the row, at the version and width it was published with.
        val key = key(itemId, imageType, tag, width.toString())
        // Whether the launcher asks at all tells a card it dropped for what is
        // on it from an app whose cards it never looks at.
        if (asked.add(key)) Log.i(TAG, "Picture $key asked for by $callingPackage")
        if (key !in WatchNextConfig.publishedImages(context)) throw FileNotFoundException("Not on the row")

        val file = cacheFile(context, key)
        if (!file.exists()) {
            val config = WatchNextConfig.read(context) ?: throw FileNotFoundException("Signed out")
            try {
                file.parentFile?.mkdirs()
                val partial = File(file.path + ".part")
                val (stream, _) = WatchNextServer(config).image(itemId, imageType, tag, width)
                stream.use { input -> partial.outputStream().use { input.copyTo(it) } }
                if (!partial.renameTo(file)) partial.delete()
            } catch (e: Exception) {
                Log.w(TAG, "Picture for $itemId not fetched: ${e.message}")
                throw FileNotFoundException("Not fetched")
            }
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String = "image/*"

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0
}
