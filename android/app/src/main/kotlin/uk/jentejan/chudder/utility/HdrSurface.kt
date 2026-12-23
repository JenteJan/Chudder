package uk.jentejan.chudder.utility

import android.app.Activity
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.util.Log

/**
 * Whether mpv can draw HDR into a surface here: the screen shows HDR10, and
 * the graphics driver makes 10-bit surfaces tagged BT.2020 PQ. mpv has no way
 * back when its output fails to start, so both are asked beforehand.
 */
object HdrSurface {
    private const val TAG = "HdrSurface"

    private val driverCan: Boolean by lazy {
        try {
            askDriver()
        } catch (error: Exception) {
            Log.w(TAG, "HDR surfaces", error)
            false
        }
    }

    fun possible(activity: Activity): Boolean {
        val types = DisplayModeMatch.hdrTypes(activity)
        return ("hdr10" in types || "hdr10plus" in types) && driverCan
    }

    private fun askDriver(): Boolean {
        val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        val version = IntArray(2)
        // The display Flutter draws with too: started again is harmless, and it
        // is not ended here.
        if (!EGL14.eglInitialize(display, version, 0, version, 1)) return false
        val extensions = EGL14.eglQueryString(display, EGL14.EGL_EXTENSIONS)?.split(' ') ?: return false
        if ("EGL_EXT_gl_colorspace_bt2020_pq" !in extensions) return false
        // As mpv picks its config for --egl-output-format=rgb10_a2.
        val wanted = intArrayOf(
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGL14.EGL_RED_SIZE, 10,
            EGL14.EGL_GREEN_SIZE, 10,
            EGL14.EGL_BLUE_SIZE, 10,
            EGL14.EGL_ALPHA_SIZE, 2,
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(64)
        val count = IntArray(1)
        if (!EGL14.eglChooseConfig(display, wanted, 0, configs, 0, configs.size, count, 0)) return false
        fun size(config: EGLConfig, attribute: Int): Int {
            val value = IntArray(1)
            EGL14.eglGetConfigAttrib(display, config, attribute, value, 0)
            return value[0]
        }
        return configs.take(count[0]).filterNotNull().any {
            size(it, EGL14.EGL_RED_SIZE) == 10 && size(it, EGL14.EGL_ALPHA_SIZE) == 2
        }
    }
}
