package com.buliao

import android.net.ConnectivityManager
import android.net.Uri
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterSurfaceView
import android.Manifest
import android.app.PictureInPictureParams
import android.os.Build
import android.os.SystemClock
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.content.res.Resources
import android.graphics.Rect
import android.media.AudioManager
import android.provider.DocumentsContract
import android.view.MotionEvent
import android.view.OrientationEventListener
import android.view.WindowManager
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import com.buliao.player.DeviceClassification
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.math.roundToInt

private const val ORIENTATION_SETTLE_MS = 800L
private const val CREATE_DOCUMENT_REQUEST = 7301
private const val STORAGE_PERMISSION_REQUEST = 7302
private const val TV_PLAYBACK_REQUEST = 7303
private const val INSTALL_PERMISSION_REQUEST = 7304
private const val PICTURE_IN_PICTURE_ACTION = "com.buliao.PICTURE_IN_PICTURE_ACTION"

private const val LARGE_CANVAS_DP = 1000f
private const val TARGET_CANVAS_DP = 720f

class MainActivity : FlutterActivity() {
    internal var pictureInPicture: PlayerPictureInPicture? = null
    private var pictureInPictureReceiver: BroadcastReceiver? = null
    private var documentResult: MethodChannel.Result? = null
    private var permissionResult: MethodChannel.Result? = null
    private var televisionPlayback: MethodChannel.Result? = null
    private var textInput: TextInputBridge? = null
    private var dockTilt: DockTilt? = null
    private var mediaControls: MediaControls? = null
    private var exoPlayer: ExoPlayerBridge? = null
    private var deviceChannel: MethodChannel? = null
    internal var updateChannel: MethodChannel? = null
    private var danmakuChannel: MethodChannel? = null
    private var updateInstaller: UpdateInstaller? = null
    private val telemetry = DeviceTelemetry()
    private var televisionMode = false
    private var orientationListener: OrientationEventListener? = null
    private var orientationMode = "auto"
    private var heldOrientationMode: String? = null
    private var consumingMouseBack = false

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        if (!hasFocus) consumingMouseBack = false
        super.onWindowFocusChanged(hasFocus)
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        val action = ev.actionMasked
        if (action == MotionEvent.ACTION_DOWN) {
            val buttons = ev.buttonState
            if (buttons == MotionEvent.BUTTON_SECONDARY || buttons == MotionEvent.BUTTON_BACK) {
                consumingMouseBack = true
                return true
            }
            consumingMouseBack = false
        } else if (consumingMouseBack) {
            if (action == MotionEvent.ACTION_UP) {
                consumingMouseBack = false
                @Suppress("DEPRECATION")
                onBackPressed()
            } else if (action == MotionEvent.ACTION_CANCEL) {
                consumingMouseBack = false
            }
            return true
        }
        return super.dispatchTouchEvent(ev)
    }

    override fun dispatchGenericMotionEvent(ev: MotionEvent): Boolean {
        val action = ev.actionMasked
        if ((action == MotionEvent.ACTION_BUTTON_PRESS || action == MotionEvent.ACTION_BUTTON_RELEASE) &&
            (ev.actionButton == MotionEvent.BUTTON_SECONDARY || ev.actionButton == MotionEvent.BUTTON_BACK)
        ) {
            return true
        }
        return super.dispatchGenericMotionEvent(ev)
    }

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(scaleLargeCanvas(newBase))
    }

    private fun scaleLargeCanvas(base: Context): Context {
        val metrics = base.resources.displayMetrics
        if (metrics.density <= 0f) return base
        val shortestDp = minOf(metrics.widthPixels, metrics.heightPixels) / metrics.density
        if (shortestDp <= LARGE_CANVAS_DP) return base
        val densityOnly = Configuration().apply {
            densityDpi = (base.resources.configuration.densityDpi * shortestDp / TARGET_CANVAS_DP).roundToInt()
        }
        return runCatching { base.createConfigurationContext(densityOnly) }.getOrDefault(base)
    }

    private val televisionDevice by lazy { computeTelevisionDevice() }

    private fun isTelevisionDevice(): Boolean = televisionDevice

    private fun computeTelevisionDevice(): Boolean = DeviceClassification.isTelevision(this)

    private fun startUpdateDownload(url: String, version: String, result: MethodChannel.Result) {
        updateInstaller?.start(url, version, result)
    }

    private fun pictureInPictureSupported(): Boolean = isPictureInPictureSupported()

    private fun pictureInPictureStatus(): Map<String, Any> = pluginPictureInPictureStatus()

    private fun pictureInPictureParams(sourceRect: Rect? = null) =
        buildPluginPictureInPictureParams(pictureInPicture, sourceRect)

    private fun renderingPreferences() =
        getSharedPreferences("duanju_rendering", Context.MODE_PRIVATE)

    private fun compatibleRendering(): Boolean =
        renderingPreferences().getBoolean("compatibleRendering", false)

    override fun getFlutterShellArgs(): FlutterShellArgs {
        val args = super.getFlutterShellArgs()
        if (compatibleRendering()) args.add("--enable-impeller=false")
        return args
    }

    private fun restartApplication() {
        startActivity(Intent.makeRestartActivityTask(ComponentName(this, MainActivity::class.java)))
        Runtime.getRuntime().exit(0)
    }

    override fun setRequestedOrientation(requestedOrientation: Int) {
        val target =
            if (televisionMode) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE else requestedOrientation
        if (target == this.requestedOrientation) return
        super.setRequestedOrientation(target)
    }

    private fun setPlayerOrientation(mode: String) {
        when (mode) {
            "hold" -> {
                if (heldOrientationMode == null) heldOrientationMode = orientationMode
                orientationListener?.disable()
                orientationListener = null
                requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LOCKED
            }
            "release" -> {
                val held = heldOrientationMode ?: return
                heldOrientationMode = null
                applyPlayerOrientation(held)
            }
            else -> {
                heldOrientationMode = null
                applyPlayerOrientation(mode)
            }
        }
    }

    private fun applyPlayerOrientation(mode: String) {
        orientationListener?.disable()
        orientationListener = null
        orientationMode = mode
        val landscape = mode == "landscape"
        requestedOrientation = when (mode) {
            "landscape", "lockedLandscape" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            "portrait" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
            "lockedPortrait" -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            else -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
        if (!landscape && mode != "portrait") return
        val listener = object : OrientationEventListener(this) {
            private var reachedAt = 0L

            override fun onOrientationChanged(angle: Int) {
                if (angle == ORIENTATION_UNKNOWN) return
                val reached = if (landscape) angle in 60..120 || angle in 240..300
                    else angle <= 30 || angle >= 330
                val rotation = Settings.System.getInt(
                    contentResolver, Settings.System.ACCELEROMETER_ROTATION, 0
                )
                if (!reached || rotation != 1) {
                    reachedAt = 0L
                    return
                }
                val now = SystemClock.uptimeMillis()
                if (reachedAt == 0L) reachedAt = now
                if (now - reachedAt < ORIENTATION_SETTLE_MS) return
                disable()
                orientationListener = null
                orientationMode = "auto"
                requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            }
        }
        if (listener.canDetectOrientation()) {
            listener.enable()
            orientationListener = listener
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        televisionMode = if (savedInstanceState?.containsKey("duanju.televisionMode") == true) {
            savedInstanceState.getBoolean("duanju.televisionMode")
        } else isTelevisionDevice()
        super.onCreate(savedInstanceState)
        if (televisionMode) requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        else telemetry.preferHighRefreshRate(this, televisionMode)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
        if (pictureInPictureSupported()) registerPictureInPictureReceiver()
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun registerPictureInPictureReceiver() {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val action = intent.getStringExtra("action") ?: return
                deviceChannel?.invokeMethod("pictureInPictureAction", mapOf("action" to action))
            }
        }
        val filter = IntentFilter(PICTURE_IN_PICTURE_ACTION)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(receiver, filter)
        }
        pictureInPictureReceiver = receiver
    }

    override fun onDestroy() {
        exoPlayer?.dispose()
        exoPlayer = null
        pictureInPictureReceiver?.let { unregisterReceiver(it) }
        pictureInPictureReceiver = null
        super.onDestroy()
    }

    override fun onFlutterSurfaceViewCreated(flutterSurfaceView: FlutterSurfaceView) {
        super.onFlutterSurfaceViewCreated(flutterSurfaceView)
        flutterSurfaceView.holder.addCallback(SurfaceResizeRedrawWait())
    }

    override fun onPause() {
        dockTilt?.setResumed(false)
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        dockTilt?.setResumed(true)
        if (televisionMode) requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("duanju.televisionMode", televisionMode)
        super.onSaveInstanceState(outState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        textInput = TextInputBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        dockTilt = DockTilt(this, flutterEngine.dartExecutor.binaryMessenger)
        mediaControls = MediaControls(this, flutterEngine.dartExecutor.binaryMessenger)
        exoPlayer?.dispose()
        exoPlayer = ExoPlayerBridge(this, flutterEngine.dartExecutor.binaryMessenger, flutterEngine.renderer)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            ExoSurfaceViewFactory.VIEW_TYPE,
            ExoSurfaceViewFactory { exoPlayer },
        )
        flutterEngine.platformViewsController.registry.registerViewFactory(
            DanmakuPlatformViewFactory.VIEW_TYPE,
            DanmakuPlatformViewFactory(),
        )
        danmakuChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "duanju/danmaku")
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "update" -> {
                            val items = call.argument<List<*>?>("items")
                            val styleMap = call.argument<Map<*, *>?>("style")
                            val geoMap = call.argument<Map<*, *>?>("geometry")
                            val rate = (call.argument<Number>("rate")?.toFloat() ?: 1f)
                            if (items != null && styleMap != null && geoMap != null) {
                                DanmakuOverlayViewHolder.view?.updateDanmaku(
                                    items.mapNotNull { row ->
                                        row as? Map<*, *> ?: return@mapNotNull null
                                        DanmakuItemKt(
                                            id = (row["id"] as? String).orEmpty(),
                                            text = (row["text"] as? String).orEmpty(),
                                            timeMs = (row["timeMs"] as? Number)?.toLong() ?: 0L,
                                            count = (row["count"] as? Number)?.toInt() ?: 1,
                                        )
                                    },
                                    DanmakuStyleKt(
                                        scale = (styleMap["scale"] as? Number)?.toFloat() ?: 1f,
                                        color = (styleMap["color"] as? Number)?.toInt() ?: 0xFFFFFFFF.toInt(),
                                        opacity = (styleMap["opacity"] as? Number)?.toFloat() ?: 1f,
                                        bold = styleMap["bold"] as? Boolean ?: true,
                                        stroke = (styleMap["stroke"] as? Number)?.toFloat() ?: 0f,
                                        shadow = (styleMap["shadow"] as? Number)?.toFloat() ?: 3f,
                                        coverage = (styleMap["coverage"] as? Number)?.toFloat() ?: 0.5f,
                                        speed = (styleMap["speed"] as? Number)?.toFloat() ?: 1f,
                                    ),
                                    DanmakuGeometry(
                                        videoWidth = (geoMap["videoWidth"] as? Number)?.toInt() ?: 0,
                                        videoHeight = (geoMap["videoHeight"] as? Number)?.toInt() ?: 0,
                                        fit = (geoMap["fit"] as? String) ?: "auto",
                                    ),
                                    rate,
                                )
                                result.success(null)
                            } else {
                                result.error("invalid_args", "弹幕数据不完整", null)
                            }
                        }
                        "position" -> {
                            val pos = (call.argument<Number>("positionMs")?.toLong() ?: 0L)
                            DanmakuOverlayViewHolder.view?.updatePosition(pos)
                            result.success(null)
                        }
                        "dispose" -> {
                            DanmakuOverlayViewHolder.view?.dispose()
                            DanmakuOverlayViewHolder.view = null
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        updateChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "duanju/update")
            .also { channel ->
                updateInstaller = UpdateInstaller(this)
                channel.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "install" -> {
                            val url = call.argument<String>("url").orEmpty()
                            if (url.isEmpty()) {
                                result.error("invalid_url", "安装包地址为空", null)
                            } else {
                                startUpdateDownload(
                                    url,
                                    call.argument<String>("version").orEmpty(),
                                    result,
                                )
                            }
                        }
                        "canInstall" -> result.success(ApkInstaller.canInstall(this))
                        else -> result.notImplemented()
                    }
                }
            }
        deviceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "duanju/device")
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "deviceInfo" -> {
                            val version = packageManager.getPackageInfo(packageName, 0).versionName
                            result.success(
                                mapOf(
                                    "television" to isTelevisionDevice(),
                                    "version" to version,
                                    "compatibleRendering" to compatibleRendering(),
                                ),
                            )
                        }
                        "setTelevisionMode" -> {
                            val enabled = call.argument<Boolean>("enabled")
                            if (enabled == null) {
                                result.error("invalid_display_mode", "缺少电视模式状态", null)
                            } else {
                                val changed = televisionMode != enabled
                                televisionMode = enabled
                                if (enabled || changed) {
                                    requestedOrientation = if (enabled) {
                                        ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                                    } else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                                }
                                result.success(null)
                            }
                        }
                        "setPlayerOrientation" -> {
                            setPlayerOrientation(call.argument<String>("mode") ?: "auto")
                            result.success(null)
                        }
                        "battery" -> result.success(runCatching { telemetry.battery(this) }.getOrNull())
                        "playbackPower" -> result.success(runCatching { telemetry.playbackPower(this) }.getOrNull())
                        "compatibleRendering" -> result.success(compatibleRendering())
                        "setCompatibleRendering" -> {
                            val enabled = call.argument<Boolean>("enabled")
                            if (enabled == null) {
                                result.error("invalid_rendering_mode", "缺少兼容渲染模式状态", null)
                            } else if (!renderingPreferences().edit()
                                    .putBoolean("compatibleRendering", enabled).commit()) {
                                result.error("rendering_mode_not_saved", "兼容渲染模式未能保存", null)
                            } else {
                                result.success(null)
                                restartApplication()
                            }
                        }
                        "systemProxy" -> {
                            val connection = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                            val proxy = connection.defaultProxy
                            val host = proxy?.host.orEmpty()
                            val address = if (host.isNotEmpty() && (proxy?.port ?: 0) > 0) {
                                "http://${if (host.contains(':')) "[$host]" else host}:${proxy!!.port}"
                            } else ""
                            result.success(mapOf(
                                "http" to address,
                                "https" to address,
                                "bypass" to (proxy?.exclusionList?.toList() ?: emptyList<String>()),
                                "pac" to (proxy != null && proxy.pacFileUrl != Uri.EMPTY)
                            ))
                        }
                        "pictureInPictureStatus" -> result.success(pictureInPictureStatus())
                        "enterPictureInPicture" -> {
                            val width = call.argument<Int>("width") ?: 16
                            val height = call.argument<Int>("height") ?: 9
                            result.success(enterPlayerPictureInPicture(
                                width,
                                height,
                                call.argument<Int>("left"),
                                call.argument<Int>("top"),
                                call.argument<Int>("right"),
                                call.argument<Int>("bottom")
                            ))
                        }
                        "updatePictureInPicture" -> {
                            pictureInPicture = if (call.arguments == null) null else PlayerPictureInPicture(
                                call.argument<Int>("width") ?: 16,
                                call.argument<Int>("height") ?: 9,
                                call.argument<Boolean>("playing") ?: false,
                                call.argument<Boolean>("hasPrevious") ?: false,
                                call.argument<Boolean>("hasNext") ?: false,
                                call.argument<Boolean>("autoEnter") ?: false
                            )
                            if (pictureInPictureSupported()) {
                                runCatching { setPictureInPictureParams(pictureInPictureParams()) }
                            }
                            result.success(null)
                        }
                        "getBrightness" -> {
                            val lp = window.attributes
                            val current = if (lp.screenBrightness >= 0f) {
                                lp.screenBrightness.toDouble()
                            } else {
                                try {
                                    val sys = Settings.System.getInt(
                                        contentResolver,
                                        Settings.System.SCREEN_BRIGHTNESS
                                    )
                                    val resources = Resources.getSystem()
                                    val maxId = resources.getIdentifier(
                                        "config_screenBrightnessSettingMaximum", "integer", "android"
                                    )
                                    val max = if (maxId != 0) resources.getInteger(maxId) else 255
                                    (sys / max.coerceAtLeast(1).toDouble()).coerceIn(0.0, 1.0)
                                } catch (e: Exception) {
                                    0.5
                                }
                            }
                            result.success(current)
                        }
                        "setBrightness" -> {
                            val value = call.argument<Double>("brightness")?.toFloat()
                            if (value != null) {
                                val lp = window.attributes
                                lp.screenBrightness = value.coerceIn(0.01f, 1.0f)
                                window.attributes = lp
                                result.success(true)
                            } else {
                                result.error("invalid_arg", "缺少亮度数值", null)
                            }
                        }
                        "resetBrightness" -> {
                            val lp = window.attributes
                            lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                            window.attributes = lp
                            result.success(true)
                        }
                        "volume" -> {
                            val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                            val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                            result.success(
                                if (max > 0) audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max
                                else null
                            )
                        }
                        "setVolume" -> {
                            val value = call.argument<Double>("volume")
                            if (value == null) {
                                result.error("invalid_arg", "缺少音量数值", null)
                            } else {
                                val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                                val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                                val index = (value.coerceIn(0.0, 1.0) * max).roundToInt()
                                if (index != audio.getStreamVolume(AudioManager.STREAM_MUSIC)) {
                                    audio.setStreamVolume(AudioManager.STREAM_MUSIC, index, 0)
                                }
                                result.success(null)
                            }
                        }
                        "openNativePlayback" -> {
                            val url = call.argument<String>("url").orEmpty()
                            if (url.isEmpty()) {
                                result.error("invalid_url", "播放地址为空", null)
                            } else if (televisionPlayback != null) {
                                result.error("playback_busy", "原生播放页正在运行", null)
                            } else {
                                val headers = Bundle()
                                call.argument<Map<*, *>>("headers")?.forEach { (key, value) ->
                                    if (key != null && value != null) {
                                        headers.putString(key.toString(), value.toString())
                                    }
                                }
                                val nextHeaders = Bundle()
                                call.argument<Map<*, *>>("nextHeaders")?.forEach { (key, value) ->
                                    if (key != null && value != null) {
                                        nextHeaders.putString(key.toString(), value.toString())
                                    }
                                }
                                val playback = Intent(this, NativePlaybackActivity::class.java).apply {
                                    putExtra(NativePlaybackActivity.EXTRA_URL, url)
                                    putExtra(
                                        NativePlaybackActivity.EXTRA_TITLE,
                                        call.argument<String>("title").orEmpty()
                                    )
                                    putExtra(
                                        NativePlaybackActivity.EXTRA_POSITION_MS,
                                        call.argument<Number>("positionMs")?.toLong() ?: 0L
                                    )
                                    putExtra(
                                        NativePlaybackActivity.EXTRA_BUFFER_LEVEL,
                                        (call.argument<Number>("bufferLevel")?.toInt() ?: 3)
                                            .coerceIn(1, 5)
                                    )
                                    putExtra(NativePlaybackActivity.EXTRA_HEADERS, headers)
                                    putExtra(
                                        NativePlaybackActivity.EXTRA_TUNNEL,
                                        call.argument<Boolean>("tunnel") == true
                                    )
                                    putExtra(
                                        NativePlaybackActivity.EXTRA_DOLBY_VISION,
                                        call.argument<String>("dolbyVisionPolicy").orEmpty()
                                    )
                                    putExtra(
                                        NativePlaybackActivity.EXTRA_AUDIO_PASSTHROUGH,
                                        call.argument<String>("audioPassthrough").orEmpty()
                                    )
                                    putExtra(
                                        NativePlaybackActivity.EXTRA_NEXT_URL,
                                        call.argument<String>("nextUrl").orEmpty()
                                    )
                                    putExtra(
                                        NativePlaybackActivity.EXTRA_NEXT_TITLE,
                                        call.argument<String>("nextTitle").orEmpty()
                                    )
                                    putExtra(NativePlaybackActivity.EXTRA_NEXT_HEADERS, nextHeaders)
                                }
                                televisionPlayback = result
                                try {
                                    startActivityForResult(playback, TV_PLAYBACK_REQUEST)
                                } catch (e: Exception) {
                                    televisionPlayback = null
                                    result.error(
                                        "native_playback_failed",
                                        "无法打开原生播放页: ${e.message}",
                                        null
                                    )
                                }
                            }
                        }
                        "openExternalPlayer" -> {
                            val url = call.argument<String>("url")
                            val title = call.argument<String>("title") ?: "短剧"
                            if (!url.isNullOrEmpty()) {
                                try {
                                    val intent = Intent(Intent.ACTION_VIEW).apply {
                                        setDataAndType(Uri.parse(url), "video/*")
                                        putExtra("title", title)
                                        putExtra("return_result", true)
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    startActivity(intent)
                                    result.success(true)
                                } catch (e: Exception) {
                                    result.error("no_player", "未找到外部播放器: ${e.message}", null)
                                }
                            } else {
                                result.error("invalid_url", "播放地址为空", null)
                            }
                        }
                        "createDocument" -> {
                            val name = call.argument<String>("name")
                            if (name.isNullOrEmpty() || documentResult != null) {
                                result.error("invalid_document", "无法创建文件", null)
                            } else {
                                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = call.argument<String>("mimeType") ?: "application/octet-stream"
                                    putExtra(Intent.EXTRA_TITLE, name)
                                }
                                try {
                                    documentResult = result
                                    startActivityForResult(intent, CREATE_DOCUMENT_REQUEST)
                                } catch (e: Exception) {
                                    documentResult = null
                                    result.error("no_document_picker", "系统没有可用的文件保存界面", null)
                                }
                            }
                        }
                        "deleteDocument" -> {
                            val uri = call.argument<String>("uri")
                            result.success(uri != null && runCatching {
                                DocumentsContract.deleteDocument(contentResolver, Uri.parse(uri))
                            }.getOrDefault(false))
                        }
                        "requestVideoExport" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ||
                                checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                                PackageManager.PERMISSION_GRANTED) {
                                result.success(true)
                            } else if (permissionResult != null) {
                                result.error("permission_pending", "正在申请存储权限", null)
                            } else {
                                permissionResult = result
                                requestPermissions(
                                    arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                                    STORAGE_PERMISSION_REQUEST
                                )
                            }
                        }
                        "exportVideo" -> {
                            val source = call.argument<String>("source")
                            val folder = call.argument<String>("folder")
                            val name = call.argument<String>("name")
                            if (source.isNullOrEmpty() || folder.isNullOrEmpty() || name.isNullOrEmpty()) {
                                result.error("invalid_export", "导出参数无效", null)
                            } else {
                                Thread {
                                    val outcome = runCatching { exportVideo(File(source), folder, name) }
                                    runOnUiThread {
                                        outcome.fold(
                                            { result.success(null) },
                                            { result.error("export_failed", "导出失败：${it.message}", null) }
                                        )
                                    }
                                }.start()
                            }
                        }
                        else -> result.notImplemented()
                    }
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != STORAGE_PERMISSION_REQUEST) return
        val result = permissionResult ?: return
        permissionResult = null
        result.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pictureInPicture?.autoEnter != true || !pictureInPictureSupported()) return
        deviceChannel?.invokeMethod("pictureInPicturePending", null)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return
        val entered = runCatching { enterPictureInPictureMode(pictureInPictureParams()) }.getOrDefault(false)
        if (!entered) deviceChannel?.invokeMethod("pictureInPictureChanged", mapOf("active" to false))
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        deviceChannel?.invokeMethod(
            "pictureInPictureChanged",
            mapOf("active" to isInPictureInPictureMode)
        )
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == INSTALL_PERMISSION_REQUEST) {
            val apk = updateInstaller?.pendingInstall
            updateInstaller?.pendingInstall = null
            if (apk != null && apk.isFile && ApkInstaller.canInstall(this)) {
                try {
                    ApkInstaller.install(this, apk)
                    updateChannel?.invokeMethod("status", mapOf("status" to "installing"))
                } catch (e: Exception) {
                    updateChannel?.invokeMethod("status", mapOf("status" to "failed"))
                }
            } else {
                updateChannel?.invokeMethod("status", mapOf("status" to "denied"))
            }
            return
        }
        if (requestCode == TV_PLAYBACK_REQUEST) {
            val pending = televisionPlayback
            televisionPlayback = null
            pending?.success(
                if (resultCode == RESULT_OK && data != null) {
                    mapOf(
                        "positionMs" to data.getLongExtra(
                            NativePlaybackActivity.RESULT_POSITION_MS, 0L
                        ),
                        "durationMs" to data.getLongExtra(
                            NativePlaybackActivity.RESULT_DURATION_MS, 0L
                        ),
                        "completed" to data.getBooleanExtra(
                            NativePlaybackActivity.RESULT_COMPLETED, false
                        ),
                        "episodeOffset" to data.getIntExtra(
                            NativePlaybackActivity.RESULT_EPISODE_OFFSET, 0
                        ),
                    )
                } else null
            )
            return
        }
        if (requestCode != CREATE_DOCUMENT_REQUEST) {
            return super.onActivityResult(requestCode, resultCode, data)
        }
        val result = documentResult ?: return
        documentResult = null
        result.success(if (resultCode == RESULT_OK) data?.data?.toString() else null)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        orientationListener?.disable()
        orientationListener = null
        dockTilt?.dispose()
        dockTilt = null
        textInput?.dispose()
        textInput = null
        mediaControls?.dispose()
        mediaControls = null
        deviceChannel?.setMethodCallHandler(null)
        deviceChannel = null
        updateChannel?.setMethodCallHandler(null)
        updateChannel = null
        danmakuChannel?.setMethodCallHandler(null)
        danmakuChannel = null
        DanmakuOverlayViewHolder.view = null
        televisionPlayback = null
        updateInstaller?.dispose()
        updateInstaller = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
