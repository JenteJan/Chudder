package uk.jentejan.chudder

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Where another app's "open this video" lands (the video filter in the
 * manifest): it hands the video to Chudder's own window and is gone.
 *
 * Started straight, MainActivity would open as a second copy inside the
 * other app's task, on the one Flutter engine the audio service keeps. This
 * brings the running one forward instead (its player, if the native one was
 * open, makes way), or starts it, and passes the read permission for the
 * video on with it.
 */
class OpenVideoActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val source = intent
        val uri = source?.data
        if (uri != null) {
            val type = source.type ?: try {
                source.resolveType(this)
            } catch (error: Exception) {
                null
            }
            startActivity(
                Intent(this, MainActivity::class.java)
                    .setAction(Intent.ACTION_VIEW)
                    .setDataAndType(uri, type ?: "video/*")
                    .addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_GRANT_READ_URI_PERMISSION
                    )
            )
        }
        finish()
    }
}
