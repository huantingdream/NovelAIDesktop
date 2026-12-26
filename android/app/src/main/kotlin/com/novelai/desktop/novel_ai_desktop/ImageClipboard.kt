package com.novelai.desktop.novel_ai_desktop

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.BitmapFactory
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

internal object ImageClipboard {
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private val lifetime = TimeUnit.HOURS.toMillis(1)

    private fun directory(context: Context) = File(context.cacheDir, "clipboard_images")

    private fun expire(file: File, delay: Long) {
        if (delay <= 0) {
            file.delete()
        } else {
            // Capture only the temporary file, never the image bytes or Activity.
            worker.schedule(Runnable { file.delete() }, delay, TimeUnit.MILLISECONDS)
        }
    }

    // Restore expiry on startup if Android terminated the process after a copy.
    fun cleanExpired(context: Context) {
        worker.execute {
            val now = System.currentTimeMillis()
            directory(context).listFiles()?.forEach { file ->
                val age = (now - file.lastModified()).coerceAtLeast(0L)
                expire(file, lifetime - age)
            }
        }
    }

    fun copyPng(context: Context, bytes: ByteArray, result: MethodChannel.Result) {
        // Serialize writes and expiry off the UI thread so a second copy cannot
        // delete another in-flight image before it reaches the clipboard.
        worker.execute {
            val copied = try {
                publish(context, bytes)
            } catch (_: Exception) {
                false
            }
            result.success(copied)
        }
    }

    private fun publish(context: Context, bytes: ByteArray): Boolean {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        if (options.outMimeType != "image/png" || options.outWidth <= 0 || options.outHeight <= 0) {
            return false
        }
        val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return false
        val dir = directory(context)
        if (!dir.isDirectory && !dir.mkdirs()) return false
        val image = File.createTempFile("image-", ".png", dir)
        try {
            image.writeBytes(bytes)
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", image)
            // ClipboardManager grants readers access to this URI only.
            val clip = ClipData("Image", arrayOf("image/png"), ClipData.Item(uri))
            clipboard.setPrimaryClip(clip)
        } catch (error: Exception) {
            image.delete()
            throw error
        }
        expire(image, lifetime)
        dir.listFiles()?.forEach { if (it != image) it.delete() }
        return true
    }
}
