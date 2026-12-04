package uk.jentejan.chudder.player

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.util.Log
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.lang.reflect.Method

/**
 * A SurfaceView under the (see-through) Flutter view for mpv to decode into.
 *
 * Through Flutter's own texture the picture is an image the engine samples
 * on its next frame: the frame's timing is lost (on a Chromecast HD a 24 fps
 * film broke its 2-3 pulldown every other frame, where ExoPlayer's
 * SurfaceView did not once) and so is its colour space - HDR arrived as SDR
 * and the TV never switched. A SurfaceView is a layer of its own that the
 * system composes straight to the screen, as ExoPlayer's is.
 *
 * Dart asks for it with `attach`, gets the surface back as `surfaceCreated`
 * with the handle mpv takes as `wid`, positions it with `layout`, and lets go
 * with `detach`. While the surface goes away Dart is told first
 * (`surfaceDestroyed`), and waited for, so mpv is never left drawing into a
 * surface that no longer exists.
 */
class VideoSurfaceHost(
    private val activity: Activity,
    messenger: BinaryMessenger,
    /** Whether the Flutter view is see-through now, so a surface under it shows. */
    private val active: Boolean,
) {
    private val channel = MethodChannel(messenger, "uk.jentejan.chudder/video_surface")
    private var view: SurfaceView? = null
    private var ref: Long = 0

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                // Whether video can go under the app now.
                "active" -> result.success(active)
                "enabled" -> result.success(enabled(activity))
                // Asked for from the next start on.
                "setEnabled" -> {
                    activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                        .putBoolean(KEY, call.arguments as Boolean).apply()
                    result.success(true)
                }
                "attach" -> {
                    attach()
                    result.success(true)
                }
                "layout" -> {
                    val args = call.arguments as List<*>
                    layout(
                        (args[0] as Number).toInt(),
                        (args[1] as Number).toInt(),
                        (args[2] as Number).toInt(),
                        (args[3] as Number).toInt(),
                    )
                    result.success(true)
                }
                "detach" -> {
                    detach()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private val callback = object : SurfaceHolder.Callback {
        override fun surfaceCreated(holder: SurfaceHolder) {
            release()
            ref = newGlobalRef(holder.surface)
            val frame = holder.surfaceFrame
            channel.invokeMethod("surfaceCreated", listOf(ref, frame.width(), frame.height()))
        }

        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            channel.invokeMethod("surfaceChanged", listOf(ref, width, height))
        }

        override fun surfaceDestroyed(holder: SurfaceHolder) {
            // Dart takes mpv off the surface (vo=null, wid=0); the handle mpv
            // holds stays valid until it has, and is let go of only then. A
            // decoder drawing into a surface the system has taken back gets
            // errors, not a crash - the handle itself must not go first.
            val stale = ref
            ref = 0
            channel.invokeMethod("surfaceDestroyed", null, object : MethodChannel.Result {
                override fun success(result: Any?) = deleteGlobalRef(stale)
                override fun error(code: String, message: String?, details: Any?) = deleteGlobalRef(stale)
                override fun notImplemented() = deleteGlobalRef(stale)
            })
        }
    }

    private fun attach() {
        if (view != null) return
        val content = activity.findViewById<ViewGroup>(android.R.id.content) ?: return
        val surface = SurfaceView(activity).apply {
            // Under the window, which Flutter's own surface lies over: the
            // video shows wherever Flutter draws nothing.
            setZOrderMediaOverlay(false)
            setBackgroundColor(Color.TRANSPARENT)
            holder.addCallback(callback)
            layoutParams = FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        }
        content.addView(surface, 0)
        view = surface
    }

    private fun layout(left: Int, top: Int, width: Int, height: Int) {
        val surface = view ?: return
        val params = (surface.layoutParams as FrameLayout.LayoutParams)
        if (params.leftMargin == left && params.topMargin == top && params.width == width && params.height == height) return
        params.leftMargin = left
        params.topMargin = top
        params.width = width.coerceAtLeast(1)
        params.height = height.coerceAtLeast(1)
        surface.layoutParams = params
    }

    private fun detach() {
        val surface = view ?: return
        view = null
        (surface.parent as? ViewGroup)?.removeView(surface)
        surface.visibility = View.GONE
    }

    private fun release() {
        if (ref == 0L) return
        deleteGlobalRef(ref)
        ref = 0
    }

    companion object {
        private const val PREFS = "video_surface"
        private const val KEY = "enabled"

        fun enabled(context: Context): Boolean =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY, false)

        private const val TAG = "VideoSurfaceHost"
        private val helper: Class<*>? = try {
            Class.forName("com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper")
        } catch (error: Throwable) {
            Log.e(TAG, "MediaKitAndroidHelper missing", error)
            null
        }
        private val newRef: Method? = helper?.getDeclaredMethod("newGlobalObjectRef", Any::class.java)?.apply { isAccessible = true }
        private val deleteRef: Method? =
            helper?.getDeclaredMethod("deleteGlobalObjectRef", java.lang.Long.TYPE)?.apply { isAccessible = true }

        private fun newGlobalRef(value: Any): Long = try {
            newRef?.invoke(null, value) as? Long ?: 0
        } catch (error: Throwable) {
            Log.e(TAG, "newGlobalObjectRef", error)
            0
        }

        private fun deleteGlobalRef(ref: Long) {
            try {
                deleteRef?.invoke(null, ref)
            } catch (error: Throwable) {
                Log.e(TAG, "deleteGlobalObjectRef", error)
            }
        }
    }
}
