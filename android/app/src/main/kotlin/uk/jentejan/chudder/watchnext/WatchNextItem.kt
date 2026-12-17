package uk.jentejan.chudder.watchnext

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

/**
 * One card for the launcher's Continue watching (Watch Next) row, worked out
 * from the server's item. Plain data, so the choice of what goes on the row is
 * the same whether the app asked for it or the hourly job did, and can be
 * checked without a television.
 */
data class WatchNextItem(
    val id: String,
    val kind: Kind,
    val type: Type,
    val title: String,
    val episodeTitle: String?,
    val season: Int?,
    val episode: Int?,
    val description: String?,
    val positionMillis: Long,
    val durationMillis: Long,
    /** When it was last played, where the server knows; the launcher sorts by it. */
    val lastPlayedMillis: Long?,
    val image: Image?,
    val seriesId: String?,
) {
    enum class Kind { CONTINUE, NEXT }
    enum class Type { MOVIE, EPISODE, CLIP }

    /** A server image: which item's, of what kind, at which version, and its shape. */
    data class Image(val itemId: String, val imageType: String, val tag: String, val wide: Boolean)

    companion object {
        private const val TICKS_PER_MILLI = 10_000L

        /**
         * The card for [item], or null when it does not belong on the row:
         * played to the end, not a video, or a film never started (the row is
         * for things the viewer is part-way through or continuing with).
         */
        fun fromJson(item: JSONObject): WatchNextItem? {
            val id = item.optString("Id").ifEmpty { return null }
            val type = when (item.optString("Type")) {
                "Movie" -> Type.MOVIE
                "Episode" -> Type.EPISODE
                "Video", "MusicVideo" -> Type.CLIP
                else -> return null
            }
            val userData = item.optJSONObject("UserData")
            if (userData?.optBoolean("Played") == true && userData.optLong("PlaybackPositionTicks") <= 0) return null
            val position = (userData?.optLong("PlaybackPositionTicks") ?: 0L) / TICKS_PER_MILLI
            val kind = when {
                position > 0 -> Kind.CONTINUE
                type == Type.EPISODE -> Kind.NEXT
                else -> return null
            }
            val seriesName = item.optStringOrNull("SeriesName")
            val isEpisode = type == Type.EPISODE && seriesName != null
            return WatchNextItem(
                id = id,
                kind = kind,
                type = type,
                title = if (isEpisode) seriesName!! else item.optString("Name"),
                episodeTitle = if (isEpisode) item.optStringOrNull("Name") else null,
                season = if (isEpisode) item.optPositiveInt("ParentIndexNumber") else null,
                episode = if (isEpisode) item.optPositiveInt("IndexNumber") else null,
                description = item.optStringOrNull("Overview"),
                positionMillis = position,
                durationMillis = item.optLong("RunTimeTicks") / TICKS_PER_MILLI,
                lastPlayedMillis = userData?.optStringOrNull("LastPlayedDate")?.let(::parseInstant),
                image = imageOf(item, type),
                seriesId = item.optStringOrNull("SeriesId"),
            )
        }

        /**
         * The cards for a list of server items, in order: one per show (the
         * first one a show has), at most [limit].
         */
        fun listFrom(items: JSONArray?, limit: Int, hiddenSeries: Set<String> = emptySet()): List<WatchNextItem> {
            if (items == null) return emptyList()
            val seenShows = mutableSetOf<String>()
            val seenIds = mutableSetOf<String>()
            val result = mutableListOf<WatchNextItem>()
            for (index in 0 until items.length()) {
                if (result.size >= limit) break
                val card = items.optJSONObject(index)?.let(::fromJson) ?: continue
                if (card.seriesId != null && (card.seriesId in hiddenSeries || !seenShows.add(card.seriesId))) continue
                if (!seenIds.add(card.id)) continue
                result += card
            }
            return result
        }

        /**
         * A wide picture wherever there is one: Google TV's Continue watching
         * row draws every card 16:9, whatever the kind. A film: its thumb,
         * else its backdrop, its poster only when it has neither. An episode:
         * its own still, else the show's thumb, else the show's backdrop.
         */
        private fun imageOf(item: JSONObject, type: Type): Image? {
            val id = item.optString("Id")
            val tags = item.optJSONObject("ImageTags")
            val backdrops = item.optJSONArray("BackdropImageTags")
            if (type == Type.MOVIE) {
                tags?.optStringOrNull("Thumb")?.let { return Image(id, "Thumb", it, wide = true) }
                backdrops?.optStringOrNull(0)?.let { return Image(id, "Backdrop", it, wide = true) }
                tags?.optStringOrNull("Primary")?.let { return Image(id, "Primary", it, wide = false) }
                return null
            }
            tags?.optStringOrNull("Primary")?.let { return Image(id, "Primary", it, wide = true) }
            val thumbOwner = item.optStringOrNull("ParentThumbItemId")
            val thumbTag = item.optStringOrNull("ParentThumbImageTag")
            if (thumbOwner != null && thumbTag != null) return Image(thumbOwner, "Thumb", thumbTag, wide = true)
            val backdropOwner = item.optStringOrNull("ParentBackdropItemId")
            val backdropTag = item.optJSONArray("ParentBackdropImageTags")?.optStringOrNull(0)
            if (backdropOwner != null && backdropTag != null) return Image(backdropOwner, "Backdrop", backdropTag, wide = true)
            backdrops?.optStringOrNull(0)?.let { return Image(id, "Backdrop", it, wide = true) }
            return null
        }

        private fun parseInstant(value: String): Long? = try {
            Instant.parse(value).toEpochMilli()
        } catch (_: Exception) {
            null
        }

        private fun JSONObject.optStringOrNull(name: String): String? =
            if (isNull(name)) null else optString(name).ifEmpty { null }

        private fun JSONArray.optStringOrNull(index: Int): String? =
            if (index >= length() || isNull(index)) null else optString(index).ifEmpty { null }

        private fun JSONObject.optPositiveInt(name: String): Int? =
            if (isNull(name)) null else optInt(name, 0).takeIf { it > 0 }
    }
}
