package uk.jentejan.chudder.utility

import android.content.Context
import java.io.File

/**
 * Android's trusted certificate authorities as one PEM file, for mpv.
 *
 * mpv's FFmpeg talks TLS through mbedtls, which knows no system store, and
 * FFmpeg 8 and later verify certificates by default: without this every
 * https stream failed with "not correctly signed by the trusted CA". The
 * system store is the one the app's own connections trust (Dart reads the
 * same certificates), so mpv trusts exactly what the rest of the app does.
 *
 * Android 14 serves the store from the updatable Conscrypt module; older
 * versions from /system. Rebuilt when the store's contents change.
 *
 * Not in the cache folder: mpv is given the path once and reads the file for
 * every stream, and Android empties that folder when space runs low. From then
 * on nothing played until the app was started again.
 */
object CaBundle {
    private val stores = listOf(
        File("/apex/com.android.conscrypt/cacerts"),
        File("/system/etc/security/cacerts"),
    )
    private val pem = Regex("-----BEGIN CERTIFICATE-----[\\s\\S]+?-----END CERTIFICATE-----")

    fun path(context: Context): String? {
        val store = stores.firstOrNull { it.isDirectory && !it.listFiles().isNullOrEmpty() } ?: return null
        val files = store.listFiles()!!.filter { it.isFile }.sortedBy { it.name }
        val stamp = "${store.path}|${files.size}|${files.sumOf { it.lastModified() }}"
        val folder = context.noBackupFilesDir
        val out = File(folder, "mpv-ca.pem")
        val stampFile = File(folder, "mpv-ca.stamp")
        // Where 0.17.0 and earlier kept them.
        File(context.cacheDir, out.name).delete()
        File(context.cacheDir, stampFile.name).delete()
        if (out.exists() && stampFile.exists() && stampFile.readText() == stamp) return out.path

        val bundle = StringBuilder()
        for (file in files) {
            // Each file holds the certificate in PEM followed by a text dump of it.
            try {
                pem.findAll(file.readText()).forEach { bundle.append(it.value).append('\n') }
            } catch (_: Exception) {
            }
        }
        if (bundle.isEmpty()) return null
        val tmp = File(folder, "mpv-ca.pem.tmp")
        tmp.writeText(bundle.toString())
        tmp.renameTo(out)
        stampFile.writeText(stamp)
        return out.path
    }
}
