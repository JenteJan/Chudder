package uk.jentejan.chudder.watchnext

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.TvContractCompat.WatchNextPrograms
import androidx.tvprovider.media.tv.WatchNextProgram
import uk.jentejan.chudder.MainActivity

/**
 * Keeps the launcher's Continue watching row (TvContract's Watch Next) the
 * same as a list of [WatchNextItem]s. Cards already there are updated in
 * place, so the launcher keeps their place; cards no longer wanted go; a card
 * the viewer removed stays away until they get further into it.
 */
@SuppressLint("RestrictedApi")
object WatchNextPublisher {
    private const val TAG = "ChudderWatchNext"

    /** A television with the provider the launcher reads. Phones and tablets have none. */
    fun isAvailable(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) &&
            context.packageManager.resolveContentProvider(TvContractCompat.AUTHORITY, 0) != null

    /**
     * One at a time: the app's own update and the hourly one can finish
     * together, and two passes over the same row each added the same cards.
     */
    @Synchronized
    fun publish(context: Context, items: List<WatchNextItem>) {
        if (!isAvailable(context)) return
        val resolver = context.contentResolver
        val current = currentPrograms(context)
        val wanted = items.associateBy { it.id }

        // What the viewer removed from the row: remembered with the position
        // it had, and left off until they watch further.
        val dismissed = WatchNextConfig.dismissed(context).toMutableMap()
        current.filter { !it.isBrowsable }.forEach { program ->
            program.internalProviderId?.let { dismissed[it] = program.lastPlaybackPositionMillis.toLong() }
        }
        dismissed.keys.retainAll(wanted.keys)

        // One card per item: a second one for the same item goes too.
        val kept = mutableMapOf<String, WatchNextProgram>()
        for (program in current) {
            val id = program.internalProviderId
            val keep = id != null && id in wanted && program.isBrowsable && id !in kept
            if (keep) {
                kept[id!!] = program
            } else {
                resolver.delete(TvContractCompat.buildWatchNextProgramUri(program.id), null, null)
            }
        }

        // Before the cards: the launcher asks for a card's picture as soon as
        // the card is there.
        WatchNextConfig.setPublishedImages(context, items.mapNotNull { it.image?.let(WatchNextImageProvider::key) }.toSet())

        var added = 0
        var updated = 0
        var described = false
        for (item in items) {
            val dismissedAt = dismissed[item.id]
            if (dismissedAt != null) {
                if (item.positionMillis <= dismissedAt) continue
                dismissed.remove(item.id)
            }
            val existing = kept[item.id]
            val engagement = item.lastPlayedMillis
                ?: existing?.lastEngagementTimeUtcMillis?.takeIf { it > 0 }
                ?: System.currentTimeMillis()
            val program = program(context, item, engagement)
            if (!described) {
                describe(program)
                described = true
            }
            val values = program.toContentValues()
            try {
                if (existing != null) {
                    resolver.update(TvContractCompat.buildWatchNextProgramUri(existing.id), values, null, null)
                    updated++
                } else {
                    resolver.insert(WatchNextPrograms.CONTENT_URI, values)
                    added++
                }
            } catch (e: Exception) {
                // One card the launcher will not take is no reason to lose the rest.
                Log.w(TAG, "Could not publish ${item.id}: ${e.message}")
            }
        }

        WatchNextConfig.setDismissed(context, dismissed)
        WatchNextImageProvider.trimCache(context)
        Log.i(
            TAG,
            "Row: $added added, $updated updated, ${current.size - kept.size} removed, ${dismissed.size} kept off" +
                " (installed by ${installer(context)})",
        )
    }

    /** Takes every card of this app off the row, and forgets their pictures. */
    @Synchronized
    fun clear(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isAvailable(context)) {
            try {
                context.contentResolver.delete(WatchNextPrograms.CONTENT_URI, null, null)
            } catch (e: Exception) {
                Log.w(TAG, "Could not clear the row: ${e.message}")
            }
        }
        WatchNextConfig.setPublishedImages(context, emptySet())
        WatchNextImageProvider.trimCache(context)
    }

    private fun currentPrograms(context: Context): List<WatchNextProgram> {
        val programs = mutableListOf<WatchNextProgram>()
        context.contentResolver.query(WatchNextPrograms.CONTENT_URI, WatchNextProgram.PROJECTION, null, null, null)
            ?.use { cursor -> while (cursor.moveToNext()) programs += WatchNextProgram.fromCursor(cursor) }
        return programs
    }

    private fun program(context: Context, item: WatchNextItem, engagement: Long): WatchNextProgram =
        WatchNextProgram.Builder().apply {
            setInternalProviderId(item.id)
            setWatchNextType(
                when (item.kind) {
                    WatchNextItem.Kind.CONTINUE -> WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE
                    WatchNextItem.Kind.NEXT -> WatchNextPrograms.WATCH_NEXT_TYPE_NEXT
                }
            )
            setType(
                when (item.type) {
                    WatchNextItem.Type.MOVIE -> WatchNextPrograms.TYPE_MOVIE
                    WatchNextItem.Type.EPISODE -> WatchNextPrograms.TYPE_TV_EPISODE
                    WatchNextItem.Type.CLIP -> WatchNextPrograms.TYPE_CLIP
                }
            )
            setTitle(item.title)
            item.episodeTitle?.let { setEpisodeTitle(it) }
            item.season?.let { setSeasonNumber(it) }
            item.episode?.let { setEpisodeNumber(it) }
            item.description?.let { setDescription(it) }
            setLastEngagementTimeUtcMillis(engagement)
            if (item.durationMillis > 0) setDurationMillis(item.durationMillis.coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
            if (item.kind == WatchNextItem.Kind.CONTINUE) {
                // Never past the end: Google TV checks the position against the length.
                val end = if (item.durationMillis > 0) item.durationMillis else Long.MAX_VALUE
                setLastPlaybackPositionMillis(item.positionMillis.coerceAtMost(end).coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
            }
            item.image?.let { image ->
                setPosterArtUri(WatchNextImageProvider.uri(context, image))
                setPosterArtAspectRatio(
                    if (image.wide) WatchNextPrograms.ASPECT_RATIO_16_9 else WatchNextPrograms.ASPECT_RATIO_MOVIE_POSTER
                )
            }
            setIntent(openIntent(context, item.id))
        }.build()

    /**
     * What the launcher goes by on a card, for the TV log: whether Google TV
     * drops a card for its content or for the app it comes from can only be
     * told from the television.
     */
    private fun describe(program: WatchNextProgram) {
        Log.i(
            TAG,
            "First card: ${program.internalProviderId} type=${program.type} watchNextType=${program.watchNextType}" +
                " engaged=${program.lastEngagementTimeUtcMillis} position=${program.lastPlaybackPositionMillis}/${program.durationMillis}" +
                " poster=${program.posterArtUri} aspect=${program.posterArtAspectRatio}" +
                " intent=${program.intentUri}",
        )
    }

    /** Who installed the app: Google TV may only show the cards of apps from the Play Store. */
    private fun installer(context: Context): String? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            context.packageManager.getInstallSourceInfo(context.packageName).installingPackageName
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getInstallerPackageName(context.packageName)
        }
    } catch (_: Exception) {
        null
    }

    /**
     * Opens the item's page through the app's own deep link (the one
     * notifications use), so it goes past the login and lock screens the
     * same way.
     */
    fun openIntent(context: Context, itemId: String): Intent =
        Intent(Intent.ACTION_VIEW, Uri.parse("chudder:///details?id=${Uri.encode(itemId)}"))
            .setClass(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
}
