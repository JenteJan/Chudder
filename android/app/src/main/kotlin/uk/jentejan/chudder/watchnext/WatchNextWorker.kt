package uk.jentejan.chudder.watchnext

import android.content.Context
import android.util.Log
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import org.json.JSONArray
import java.util.concurrent.TimeUnit

/**
 * Brings the launcher row up to date. Asked by the app with the items its own
 * Continue row shows (so the row matches the app's, hidden shows and all), and
 * every hour with the app closed, from the server's Resume and Next up -
 * which is how something watched on another device gets onto the row.
 *
 * A plain worker without Flutter: the hourly run is two small requests on a
 * television with little memory to spare, not a second Dart engine.
 */
class WatchNextWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    companion object {
        private const val TAG = "ChudderWatchNext"
        private const val PERIODIC = "uk.jentejan.chudder.watch_next.periodic"
        private const val NOW = "uk.jentejan.chudder.watch_next.now"
        private const val KEY_IDS = "ids"

        /** How many cards Chudder puts on the row at most. */
        const val LIMIT = 12

        private val network = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

        /** Publishes [ids] (the app's row) now, and keeps the hourly run going. */
        fun refresh(context: Context, ids: List<String>?) {
            val work = WorkManager.getInstance(context)
            work.enqueueUniqueWork(
                NOW,
                ExistingWorkPolicy.REPLACE,
                OneTimeWorkRequestBuilder<WatchNextWorker>()
                    .setConstraints(network)
                    .setInputData(workDataOf(KEY_IDS to ids?.take(LIMIT)?.toTypedArray()))
                    .build(),
            )
            work.enqueueUniquePeriodicWork(
                PERIODIC,
                ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<WatchNextWorker>(1, TimeUnit.HOURS)
                    // The app has just published; the hourly run is for
                    // when it is closed, not a second pass over the same row.
                    .setInitialDelay(1, TimeUnit.HOURS)
                    .setConstraints(network)
                    .setBackoffCriteria(BackoffPolicy.LINEAR, 10, TimeUnit.MINUTES)
                    .build(),
            )
        }

        /** Stops both runs; the row itself is cleared by [WatchNextPublisher.clear]. */
        fun cancel(context: Context) {
            val work = WorkManager.getInstance(context)
            work.cancelUniqueWork(NOW)
            work.cancelUniqueWork(PERIODIC)
        }
    }

    override fun doWork(): Result {
        val context = applicationContext
        if (!WatchNextPublisher.isAvailable(context)) return Result.success()
        // Signed out, incognito or locked since: nothing to publish, and
        // nothing of the last account's left behind.
        val config = WatchNextConfig.read(context) ?: run {
            WatchNextPublisher.clear(context)
            cancel(context)
            return Result.success()
        }
        return try {
            val server = WatchNextServer(config)
            val ids = inputData.getStringArray(KEY_IDS)?.toList()
            val items = if (ids != null) {
                WatchNextItem.listFrom(server.items(ids), LIMIT, config.hiddenSeries)
            } else {
                // Part-way first, then what comes next; one card per show.
                val resume = server.resume(LIMIT)
                val nextUp = server.nextUp(LIMIT)
                val both = JSONArray().apply {
                    for (i in 0 until resume.length()) put(resume.get(i))
                    for (i in 0 until nextUp.length()) put(nextUp.get(i))
                }
                WatchNextItem.listFrom(both, LIMIT, config.hiddenSeries)
            }
            // Signed out while the requests were out.
            if (WatchNextConfig.read(context) != config) return Result.success()
            WatchNextPublisher.publish(context, items)
            Result.success()
        } catch (e: WatchNextServer.Refused) {
            if (e.code != 401) {
                Log.w(TAG, "Row not updated: ${e.message}")
                return if (e.worthRetrying) Result.retry() else Result.failure()
            }
            // Signed out elsewhere: the row is the old sign-in's.
            WatchNextConfig.clear(context)
            WatchNextPublisher.clear(context)
            cancel(context)
            Result.success()
        } catch (e: Exception) {
            Log.w(TAG, "Row not updated: ${e.message}")
            Result.retry()
        }
    }
}
