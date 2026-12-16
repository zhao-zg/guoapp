package com.buliao

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.graphics.Rect
import android.os.Build
import android.util.Rational
import androidx.annotation.ChecksSdkIntAtLeast
import androidx.annotation.RequiresApi

internal data class PlayerPictureInPicture(
    val width: Int,
    val height: Int,
    val playing: Boolean,
    val hasPrevious: Boolean,
    val hasNext: Boolean,
    val autoEnter: Boolean
)

private const val PICTURE_IN_PICTURE_ACTION = "com.buliao.PICTURE_IN_PICTURE_ACTION"

@ChecksSdkIntAtLeast(api = Build.VERSION_CODES.O)
internal fun Context.isPictureInPictureSupported(): Boolean {
    return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
}

internal fun Activity.pluginPictureInPictureStatus(): Map<String, Any> {
    return mapOf(
        "supported" to isPictureInPictureSupported(),
        "active" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode)
    )
}

internal fun MainActivity.enterPlayerPictureInPicture(
    width: Int,
    height: Int,
    left: Int?,
    top: Int?,
    right: Int?,
    bottom: Int?
): Map<String, Any> {
    if (!isPictureInPictureSupported()) return pluginPictureInPictureStatus()
    pictureInPicture = pictureInPicture?.copy(width = width, height = height)
        ?: PlayerPictureInPicture(width, height, true, false, false, false)
    return runCatching {
        val sourceRect = if (left != null && top != null && right != null && bottom != null &&
            right > left && bottom > top) Rect(left, top, right, bottom) else null
        val entered = enterPictureInPictureMode(buildPluginPictureInPictureParams(pictureInPicture, sourceRect))
        pluginPictureInPictureStatus() + ("requested" to entered)
    }.getOrElse { pluginPictureInPictureStatus() }
}

@RequiresApi(Build.VERSION_CODES.O)
internal fun MainActivity.buildPluginPictureInPictureParams(
    state: PlayerPictureInPicture?,
    sourceRect: Rect? = null
): PictureInPictureParams {
    val builder = PictureInPictureParams.Builder()
    if (state != null) {
        builder.setAspectRatio(Rational(state.width.coerceIn(1, 10000), state.height.coerceIn(1, 10000)))
        builder.setActions(listOf(
            pictureInPictureAction(this, 1, "previous", R.drawable.ic_pip_previous, "上一集", state.hasPrevious),
            if (state.playing) {
                pictureInPictureAction(this, 2, "toggle", R.drawable.ic_pip_pause, "暂停", true)
            } else {
                pictureInPictureAction(this, 2, "toggle", R.drawable.ic_pip_play, "播放", true)
            },
            pictureInPictureAction(this, 3, "next", R.drawable.ic_pip_next, "下一集", state.hasNext)
        ))
    } else {
        builder.setActions(emptyList())
    }
    if (sourceRect != null) builder.setSourceRectHint(sourceRect)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        builder.setAutoEnterEnabled(state?.autoEnter == true)
    }
    return builder.build()
}

@RequiresApi(Build.VERSION_CODES.O)
private fun pictureInPictureAction(
    context: Context,
    request: Int,
    action: String,
    icon: Int,
    title: String,
    enabled: Boolean
): RemoteAction {
    val intent = Intent(PICTURE_IN_PICTURE_ACTION).setPackage(context.packageName).putExtra("action", action)
    val pending = PendingIntent.getBroadcast(
        context, request, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
    return RemoteAction(Icon.createWithResource(context, icon), title, title, pending).apply {
        isEnabled = enabled
    }
}
