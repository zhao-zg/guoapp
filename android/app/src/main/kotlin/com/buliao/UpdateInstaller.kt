package com.buliao

import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

private const val PROGRESS_INTERVAL_MS = 200L
private const val INSTALL_PERMISSION_REQUEST = 7304

internal class UpdateInstaller(private val activity: MainActivity) {
    var installResult: MethodChannel.Result? = null
    var pendingInstall: File? = null
    private val installExecutor = Executors.newSingleThreadExecutor()

    private fun startUpdateDownload(url: String, version: String, result: MethodChannel.Result) {
        if (installResult != null) {
            result.error("download_busy", "正在下载上一个安装包", null)
            return
        }
        installResult = result
        val channel = activity.updateChannel
        val safeVersion = version.trim().ifEmpty { "latest" }
            .replace(Regex("[^0-9A-Za-z._+-]"), "_")
        val target = File(ApkInstaller.directory(activity), "buliao-$safeVersion.apk")
        var lastProgressAt = 0L
        installExecutor.execute {
            try {
                ApkInstaller.clear(activity, target)
                ApkInstaller.download(url, target) { received, total ->
                    val now = SystemClock.elapsedRealtime()
                    if (received < total && now - lastProgressAt < PROGRESS_INTERVAL_MS) {
                        return@download
                    }
                    lastProgressAt = now
                    activity.runOnUiThread {
                        channel?.invokeMethod(
                            "progress",
                            mapOf("received" to received, "total" to total),
                        )
                    }
                }
                activity.runOnUiThread { deliverInstall(target) }
            } catch (e: Exception) {
                activity.runOnUiThread {
                    installResult = null
                    result.error("download_failed", e.message ?: "下载安装包失败", null)
                }
            }
        }
    }

    private fun deliverInstall(apk: File) {
        val pending = installResult
        installResult = null
        try {
            if (!ApkInstaller.canInstall(activity)) {
                pendingInstall = apk
                pending?.success(mapOf("status" to "permission"))
                ApkInstaller.requestPermission(activity, INSTALL_PERMISSION_REQUEST)
                return
            }
            ApkInstaller.install(activity, apk)
            pending?.success(mapOf("status" to "installing"))
        } catch (e: Exception) {
            pending?.error("install_failed", e.message ?: "无法启动安装器", null)
        }
    }

    fun start(url: String, version: String, result: MethodChannel.Result) =
        startUpdateDownload(url, version, result)

    fun dispose() {
        installResult = null
        pendingInstall = null
        installExecutor.shutdown()
    }
}
