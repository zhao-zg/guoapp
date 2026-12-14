package com.guoapp

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * 应用内更新用的安装包下载与安装。下载落在 cache 里，装完由系统安装器接管。
 */
object ApkInstaller {
    const val MIME_TYPE = "application/vnd.android.package-archive"

    private const val DIRECTORY = "updates"
    private const val CONNECT_TIMEOUT_MS = 20_000
    private const val READ_TIMEOUT_MS = 30_000
    private const val MAX_REDIRECTS = 5
    private const val BUFFER_SIZE = 128 * 1024

    fun directory(context: Context): File =
        File(context.cacheDir, DIRECTORY).also { it.mkdirs() }

    /** 8.0 起安装未知来源应用需要单独授权。 */
    fun canInstall(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return context.packageManager.canRequestPackageInstalls()
    }

    fun requestPermission(activity: Activity, requestCode: Int) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:${activity.packageName}"),
        )
        activity.startActivityForResult(intent, requestCode)
    }

    fun install(activity: Activity, apk: File) {
        val uri = FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.fileprovider",
            apk,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, MIME_TYPE)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        activity.startActivity(intent)
    }

    /** 清掉上一版留下的安装包，避免缓存越堆越多。 */
    fun clear(context: Context, keep: File? = null) {
        val directory = directory(context)
        directory.listFiles()?.forEach { file ->
            if (keep == null || file.absolutePath != keep.absolutePath) {
                file.delete()
            }
        }
    }

    fun download(url: String, target: File, onProgress: (Long, Long) -> Unit): File {
        var current = URL(url)
        for (attempt in 0..MAX_REDIRECTS) {
            val connection = (current.openConnection() as HttpURLConnection).apply {
                instanceFollowRedirects = false
                connectTimeout = CONNECT_TIMEOUT_MS
                readTimeout = READ_TIMEOUT_MS
                requestMethod = "GET"
                setRequestProperty("User-Agent", "guoapp-updater")
                setRequestProperty("Accept", "application/octet-stream")
            }
            try {
                val code = connection.responseCode
                if (code in 300..399) {
                    val location = connection.getHeaderField("Location")
                        ?: throw IOException("安装包跳转地址缺失")
                    current = URL(current, location)
                    continue
                }
                if (code != HttpURLConnection.HTTP_OK) {
                    throw IOException("下载安装包失败：HTTP $code")
                }
                val contentType = connection.contentType.orEmpty().lowercase()
                if (contentType.startsWith("text/")) {
                    throw IOException("返回了网页而非安装包")
                }
                val total = connection.contentLengthLong
                target.parentFile?.let { parent -> if (!parent.exists()) parent.mkdirs() }
                connection.inputStream.use { input ->
                    target.outputStream().use { output ->
                        val buffer = ByteArray(BUFFER_SIZE)
                        var received = 0L
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            output.write(buffer, 0, read)
                            received += read
                            onProgress(received, total)
                        }
                    }
                }
                if (target.length() <= 0L) throw IOException("安装包内容为空")
                return target
            } finally {
                connection.disconnect()
            }
        }
        throw IOException("安装包跳转次数过多")
    }
}
