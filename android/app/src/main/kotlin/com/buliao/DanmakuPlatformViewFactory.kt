package com.guoapp

import android.content.Context
import android.view.View
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

object DanmakuOverlayViewHolder {
    @Volatile
    var view: DanmakuOverlayView? = null
        set(value) {
            field?.let { old ->
                if (old !== value) old.dispose()
            }
            field = value
        }
}

class DanmakuPlatformViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val danmakuView = DanmakuOverlayView(context)
        DanmakuOverlayViewHolder.view = danmakuView
        return DanmakuPlatformView(danmakuView)
    }

    companion object {
        const val VIEW_TYPE = "duanju/danmaku_overlay"
    }
}

private class DanmakuPlatformView(
    private val danmakuView: DanmakuOverlayView,
) : PlatformView {

    private var disposed = false

    override fun getView(): View = danmakuView

    override fun dispose() {
        if (disposed) return
        disposed = true
        danmakuView.dispose()
    }
}
