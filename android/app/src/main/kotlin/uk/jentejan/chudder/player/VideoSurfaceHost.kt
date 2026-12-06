package uk.jentejan.chudder.player

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Point
import android.graphics.Rect
import android.os.Build
import android.util.Log
import android.view.Surface
import android.view.SurfaceControl
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.ChecksSdkIntAtLeast
import androidx.annotation.RequiresApi
import androidx.core.view.OneShotPreDrawListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.lang.reflect.Method

/**
 * A layer under the (see-through) Flutter view for mpv to draw into.
 *
 * Through Flutter's own texture the picture is an image the engine samples
 * on its next frame: the frame's timing is lost (on a Chromecast HD a 24 fps
 * film broke its 2-3 pulldown every other frame, where ExoPlayer's
 * SurfaceView did not once) and so is its colour space - HDR arrived as SDR
 * and the TV never switched. A layer of its own is composed by the system
 * straight to the screen, as ExoPlayer's is.
 *
 * Dart asks for it with `attach`, gets the surface back as `surfaceCreated`
 * with the handle mpv takes as `wid`, places it with `layout` wherever the
 * picture is on screen (answered once it is there), hides it with `hide`
 * while no picture is up, and lets go with `detach`. While the surface goes
 * away Dart is told first (`surfaceDestroyed`), and waited for, so mpv is
 * never left drawing into a surface that no longer exists.
 *
 * Android 10 and up, mpv draws into a layer of our own under a SurfaceView
 * that covers the whole window. That layer is moved and scaled by
 * transactions sent the moment Dart has laid out a frame, so it keeps up
 * with a picture that flies, shrinks into the mini player or is dragged
 * about, and its buffers never change size for it: mpv draws on as it was.
 * Before Android 10 there is no such layer, and the SurfaceView itself is
 * moved and resized by layout, a frame or two behind (see [followsMoves]).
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

    /** The layer mpv draws into, Android 10 and up, and its surface. */
    private var layer: SurfaceControl? = null
    private var layerSurface: Surface? = null

    /** The SurfaceView's own surface the layer sits on. */
    private var layerParent: SurfaceControl? = null

    /** The layer's buffer size, 0 until Dart has asked for one. */
    private var bufferWidth = 0
    private var bufferHeight = 0

    /** Where Dart last put the picture, kept for a layer made after it. */
    private var placement: Rect? = null
    private var shown = false

    /** The film's frame rate for the surface, 0 for none (see [applyFrameRate]). */
    private var frameRate = 0f

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                // Whether video can go under the app now.
                "active" -> result.success(active)
                // Whether the picture can follow a picture that moves.
                "followsMoves" -> result.success(followsMoves)
                "enabled" -> result.success(enabled(activity))
                // Asked for from the next start on.
                "setEnabled" -> {
                    activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                        .putBoolean(KEY, call.arguments as Boolean).apply()
                    result.success(true)
                }
                // The screen made again, so a changed setting is in effect at
                // once: whether the window is see-through is fixed when it is
                // made. The app itself runs on - its engine outlives the
                // screen (audio_service keeps it) - and so does the page.
                "reopen" -> {
                    result.success(true)
                    activity.window.decorView.post {
                        activity.startActivity(
                            Intent(activity, activity.javaClass)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                        )
                        @Suppress("DEPRECATION")
                        activity.overridePendingTransition(0, 0)
                    }
                }
                "attach" -> {
                    attach()
                    result.success(followsMoves)
                }
                "layout" -> {
                    val args = call.arguments as List<*>
                    val values = args.map { (it as Number).toInt() }
                    layout(
                        Rect(values[0], values[1], values[0] + values[2], values[1] + values[3]),
                        values.getOrElse(4) { 0 },
                        values.getOrElse(5) { 0 },
                    ) { result.success(true) }
                }
                "hide" -> {
                    hide()
                    result.success(true)
                }
                "frameRate" -> {
                    frameRate = (call.arguments as Number).toFloat()
                    applyFrameRate()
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
            val surface = if (followsMoves) makeLayer() else holder.surface
            if (surface == null) return
            ref = newGlobalRef(surface)
            applyFrameRate()
            val (width, height) = if (followsMoves) bufferWidth to bufferHeight else {
                val frame = holder.surfaceFrame
                frame.width() to frame.height()
            }
            channel.invokeMethod("surfaceCreated", listOf(ref, width, height))
        }

        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            if (followsMoves) {
                // The SurfaceView's own size is not the picture's: the layer
                // keeps its buffers. Only a new surface under it is followed.
                followParent()
                return
            }
            channel.invokeMethod("surfaceChanged", listOf(ref, width, height))
        }

        override fun surfaceDestroyed(holder: SurfaceHolder) {
            // Dart takes mpv off the surface (vo=null, wid=0); the handle mpv
            // holds stays valid until it has, and is let go of only then. A
            // decoder drawing into a surface the system has taken back gets
            // errors, not a crash - the handle itself must not go first.
            val stale = ref
            ref = 0
            val staleLayer = layer
            val staleSurface = layerSurface
            layer = null
            layerSurface = null
            layerParent = null
            val done = {
                deleteGlobalRef(stale)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) releaseLayer(staleLayer, staleSurface)
            }
            channel.invokeMethod("surfaceDestroyed", null, object : MethodChannel.Result {
                override fun success(result: Any?) = done()
                override fun error(code: String, message: String?, details: Any?) = done()
                override fun notImplemented() = done()
            })
        }
    }

    private fun attach() {
        // Not on an opaque screen. Flutter's surface then lies under the
        // window too, beside this one rather than over it, and the picture
        // came out over the app - its controls hidden under the film.
        if (!active || view != null) return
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

    /**
     * Puts the picture at [rect], in pixels of the window, from a buffer of
     * [width] by [height] (Android 10 and up; 0 keeps the one there is).
     * [placed] once it is there.
     */
    private fun layout(rect: Rect, width: Int, height: Int, placed: () -> Unit) {
        val target = Rect(rect.left, rect.top, rect.left + rect.width().coerceAtLeast(1), rect.top + rect.height().coerceAtLeast(1))
        placement = target
        shown = true
        if (followsMoves) {
            val resized = width > 0 && height > 0 && (width != bufferWidth || height != bufferHeight)
            if (resized) {
                bufferWidth = width
                bufferHeight = height
            }
            if (layer != null) {
                place(resized)
                if (resized) channel.invokeMethod("surfaceChanged", listOf(ref, bufferWidth, bufferHeight))
            }
            return placed()
        }
        moveView(target, placed)
    }

    /**
     * The layer to [placement], in one transaction sent at once: the system
     * applies it with the next frame it composes, the very one Flutter's
     * frame that asked for it is most often in. Scaled rather than resized,
     * so mpv's buffers stay as they are and it draws on undisturbed.
     */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun place(resized: Boolean) {
        val control = layer ?: return
        val target = placement
        val transaction = SurfaceControl.Transaction()
        if (resized) transaction.setBufferSize(control, bufferWidth, bufferHeight)
        if (target != null && bufferWidth > 0 && bufferHeight > 0) {
            @Suppress("DEPRECATION")
            transaction.setGeometry(control, Rect(0, 0, bufferWidth, bufferHeight), target, Surface.ROTATION_0)
        }
        transaction.setVisibility(control, shown && target != null)
        transaction.apply()
    }

    /**
     * Before Android 10: the SurfaceView itself moved, and mpv draws into it
     * at its new size. It moves as the window draws, so [placed] comes after
     * the next draw: until then Dart keeps the picture covered.
     */
    private fun moveView(target: Rect, placed: () -> Unit) {
        val surface = view ?: return placed()
        val params = (surface.layoutParams as FrameLayout.LayoutParams)
        if (params.leftMargin == target.left && params.topMargin == target.top &&
            params.width == target.width() && params.height == target.height()
        ) return placed()
        params.leftMargin = target.left
        params.topMargin = target.top
        params.width = target.width()
        params.height = target.height()
        surface.layoutParams = params
        OneShotPreDrawListener.add(surface) { surface.post { placed() } }
    }

    /** No picture up anywhere: the layer out of sight, mpv drawing on into it. */
    private fun hide() {
        shown = false
        if (followsMoves && layer != null) place(false)
    }

    /** The layer mpv draws into, on the SurfaceView's surface. */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun makeLayer(): Surface? {
        val parent = view?.surfaceControl ?: return null
        if (bufferWidth <= 0 || bufferHeight <= 0) {
            // The screen's size on its side until Dart asks for the picture's.
            val size = Point()
            @Suppress("DEPRECATION")
            activity.windowManager.defaultDisplay.getRealSize(size)
            bufferWidth = maxOf(size.x, size.y, 1)
            bufferHeight = minOf(size.x, size.y).coerceAtLeast(1)
        }
        return try {
            val control = SurfaceControl.Builder()
                .setName("chudder video")
                .setParent(parent)
                .setBufferSize(bufferWidth, bufferHeight)
                .setFormat(PixelFormat.RGBA_8888)
                .setOpaque(true)
                .build()
            layer = control
            layerParent = parent
            place(false)
            Surface(control).also { layerSurface = it }
        } catch (error: Exception) {
            Log.e(TAG, "video layer", error)
            null
        }
    }

    /** The SurfaceView made a new surface of its own: the layer goes onto it. */
    private fun followParent() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val control = layer ?: return
        val parent = view?.surfaceControl ?: return
        if (parent === layerParent) return
        layerParent = parent
        SurfaceControl.Transaction().reparent(control, parent).apply()
        place(false)
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun releaseLayer(control: SurfaceControl?, surface: Surface?) {
        try {
            if (control != null && control.isValid) {
                SurfaceControl.Transaction().reparent(control, null).apply()
                control.release()
            }
            surface?.release()
        } catch (error: Exception) {
            Log.w(TAG, "video layer release", error)
        }
    }

    /**
     * The film's rate on the surface, as a fixed source: the system then runs
     * a 90 or 120 Hz screen at a rate the film divides into evenly (24 fps at
     * 120 or 48 Hz, not 90) when it can do so seamlessly. A hint, not a mode
     * switch - no black moment, which is why a phone gets this rather than the
     * television's preferred display mode. Android 11 and up.
     */
    private fun applyFrameRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val compatibility =
            if (frameRate > 0) Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE else Surface.FRAME_RATE_COMPATIBILITY_DEFAULT
        try {
            val control = layer
            if (control != null) {
                SurfaceControl.Transaction().setFrameRate(control, frameRate, compatibility).apply()
                return
            }
            val surface = view?.holder?.surface ?: return
            if (!surface.isValid) return
            surface.setFrameRate(frameRate, compatibility)
        } catch (error: Exception) {
            Log.w(TAG, "setFrameRate($frameRate)", error)
        }
    }

    private fun detach() {
        val surface = view ?: return
        view = null
        placement = null
        shown = false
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

        /**
         * Whether the picture's layer can be moved and scaled by transactions
         * (Android 10 and up), keeping up with a picture that moves. Before,
         * only a television - whose picture never moves - has the layer.
         */
        @ChecksSdkIntAtLeast(api = Build.VERSION_CODES.Q)
        val followsMoves: Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q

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
