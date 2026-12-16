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

        fun key(image: WatchNextItem.Image) = "${image.itemId}/${image.imageType}"

        fun uri(context: Context, image: WatchNextItem.Image): Uri = Uri.Builder()
            .scheme("content")
            .authority(authority(context))
            .appendPath("image")
            .appendPath(image.itemId)
            .appendPath(image.imageType)
            .appendQueryParameter("tag", image.tag)
            .appendQueryParameter("w", (if (image.wide) MAX_WIDTH_WIDE else MAX_WIDTH_POSTER).toString())
            .build()

        private fun cacheDir(context: Context) = File(context.cacheDir, DIR)

        private fun cacheFile(context: Context, itemId: String, imageType: String, tag: String) =
            File(cacheDir(context), "${itemId}_${imageType}_$tag".replace(Regex("[^A-Za-z0-9_]"), "_"))

        /** Drops the kept pictures no card points at any more. */
        fun trimCache(context: Context) {
            val keep = WatchNextConfig.publishedImages(context)
                .map { it.replace('/', '_').replace(Regex("[^A-Za-z0-9_]"), "_") + "_" }
            cacheDir(context).listFiles()?.forEach { file ->
                if (keep.none { file.name.startsWith(it) }) file.delete()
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
        if ("$itemId/$imageType" !in WatchNextConfig.publishedImages(context)) {
            throw FileNotFoundException("Not on the row")
        }
        val tag = uri.getQueryParameter("tag").orEmpty()
        val width = uri.getQueryParameter("w")?.toIntOrNull()?.coerceIn(100, 1280) ?: MAX_WIDTH_WIDE

        val file = cacheFile(context, itemId, imageType, tag)
        if (!file.exists()) {
            val config = WatchNextConfig.read(context) ?: throw FileNotFoundException("Signed out")
            try {
                file.parentFile?.mkdirs()
                val partial = File(file.path + ".part")
                val (stream, _) = WatchNextServer(config).image(itemId, imageType, tag.ifEmpty { null }, width)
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
