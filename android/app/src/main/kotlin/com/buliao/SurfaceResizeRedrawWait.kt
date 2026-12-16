package com.buliao

import android.os.Handler
import android.os.Looper
import android.view.SurfaceHolder

private const val SURFACE_RESIZE_REDRAW_WAIT_MS = 100L

internal class SurfaceResizeRedrawWait : SurfaceHolder.Callback2 {
    private val handler = Handler(Looper.getMainLooper())
    private var size: Pair<Int, Int>? = null
    private var resized = false

    override fun surfaceCreated(holder: SurfaceHolder) {}

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        val next = width to height
        resized = size != null && size != next
        size = next
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        size = null
        resized = false
    }

    override fun surfaceRedrawNeeded(holder: SurfaceHolder) {}

    override fun surfaceRedrawNeededAsync(holder: SurfaceHolder, drawingFinished: Runnable) {
        if (!resized) return drawingFinished.run()
        resized = false
        handler.postDelayed(drawingFinished, SURFACE_RESIZE_REDRAW_WAIT_MS)
    }
}
