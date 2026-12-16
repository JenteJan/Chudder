package uk.jentejan.chudder.watchnext

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * The app's side of the launcher row (lib/providers/watch_next_provider.dart):
 * `available`, `update` with the account and the items of the app's Continue
 * row, and `clear`. The work itself runs off the main thread.
 */
object WatchNextChannel {
    private const val NAME = "uk.jentejan.chudder/watch_next"
    private val background = Executors.newSingleThreadExecutor()

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(WatchNextPublisher.isAvailable(app))
                "update" -> {
                    if (!WatchNextPublisher.isAvailable(app)) return@setMethodCallHandler result.success(false)
                    val config = WatchNextConfig(
                        serverUrl = call.argument<String>("server").orEmpty(),
                        userId = call.argument<String>("userId").orEmpty(),
                        authorization = call.argument<String>("authorization").orEmpty(),
                        nextUpCutoffDays = call.argument<Int>("nextUpCutoffDays") ?: 28,
                        hiddenSeries = call.argument<List<String>>("hiddenSeries").orEmpty().toSet(),
                    )
                    val ids = call.argument<List<String>>("ids").orEmpty()
                    background.execute {
                        // Another account than the one on the row: its cards go first.
                        val previous = WatchNextConfig.read(app)
                        if (previous != null && (previous.userId != config.userId || previous.serverUrl != config.serverUrl.trimEnd('/'))) {
                            WatchNextPublisher.clear(app)
                        }
                        WatchNextConfig.write(app, config)
                        WatchNextWorker.refresh(app, ids)
                    }
                    result.success(true)
                }
                "clear" -> {
                    background.execute {
                        WatchNextWorker.cancel(app)
                        WatchNextConfig.clear(app)
                        WatchNextPublisher.clear(app)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
