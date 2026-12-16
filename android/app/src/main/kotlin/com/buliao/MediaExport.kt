package com.buliao

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.io.IOException

internal fun Context.exportVideo(source: File, folder: String, name: String) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
        @Suppress("DEPRECATION")
        val movies = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES)
        val directory = File(movies, folder)
        if (!directory.isDirectory && !directory.mkdirs()) throw IOException("无法创建 Movies/$folder")
        val target = File(directory, name)
        source.copyTo(target, overwrite = true)
        MediaScannerConnection.scanFile(this, arrayOf(target.path), arrayOf("video/mp4"), null)
        return
    }
    val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
    val relativePath = "${Environment.DIRECTORY_MOVIES}/$folder/"
    val existing = contentResolver.query(
        collection,
        arrayOf(MediaStore.Video.Media._ID),
        "${MediaStore.Video.Media.RELATIVE_PATH}=? AND ${MediaStore.Video.Media.DISPLAY_NAME}=?",
        arrayOf(relativePath, name),
        null
    )?.use { cursor ->
        if (cursor.moveToFirst()) ContentUris.withAppendedId(collection, cursor.getLong(0)) else null
    }
    val uri = existing ?: contentResolver.insert(collection, ContentValues().apply {
        put(MediaStore.Video.Media.DISPLAY_NAME, name)
        put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
        put(MediaStore.Video.Media.RELATIVE_PATH, relativePath)
        put(MediaStore.Video.Media.IS_PENDING, 1)
    }) ?: throw IOException("无法在 Movies 中创建文件")
    try {
        val output = contentResolver.openOutputStream(uri, "wt") ?: throw IOException("无法写入 Movies")
        output.use { stream -> source.inputStream().use { it.copyTo(stream) } }
        contentResolver.update(uri, ContentValues().apply {
            put(MediaStore.Video.Media.IS_PENDING, 0)
        }, null, null)
    } catch (e: Exception) {
        if (existing == null) runCatching { contentResolver.delete(uri, null, null) }
        throw e
    }
}
