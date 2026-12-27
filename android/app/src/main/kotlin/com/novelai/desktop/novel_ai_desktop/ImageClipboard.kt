package com.novelai.desktop.novel_ai_desktop

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

internal object ImageClipboard {
    private const val maxImageBytes = 32 * 1024 * 1024
    private const val maxTotalBytes = 96 * 1024 * 1024
    private val formats = setOf("image/png", "image/jpeg", "image/gif", "image/webp")
    private val fileTypes = setOf("jpg", "jpeg", "gif", "png", "webp")
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lifetime = TimeUnit.HOURS.toMillis(1)

    fun readImages(context: Context, result: MethodChannel.Result) {
        // Only obtain the clip during the foreground paste gesture. Android
        // shares both images and copied files via provider-granted URIs.
        val clip = try {
            context.getSystemService(ClipboardManager::class.java)?.primaryClip
        } catch (_: SecurityException) {
            null
        }
        if (clip == null) {
            result.success(emptyList<ByteArray>())
            return
        }
        val uris = (0 until minOf(128, clip.itemCount)).mapNotNull { index ->
            clip.getItemAt(index).uri?.takeIf {
                it.scheme == ContentResolver.SCHEME_CONTENT && !it.authority.isNullOrEmpty()
            }
        }
        val imageClip = clip.description.hasMimeType("image/*")
        worker.execute {
            val images = ArrayList<ByteArray>()
            var remaining = maxTotalBytes
            for (uri in uris) {
                if (images.size >= 16 || remaining <= 0) break
                val data = try {
                    readImage(context.contentResolver, uri, imageClip, minOf(maxImageBytes, remaining))
                } catch (_: Exception) {
                    // A grant may expire or a provider may disappear after copy.
                    null
                } ?: continue
                images.add(data)
                remaining -= data.size
            }
            mainHandler.post { result.success(images) }
        }
    }

    private fun readImage(
        resolver: ContentResolver, uri: Uri, imageClip: Boolean, limit: Int
    ): ByteArray? {
        val type = resolver.getType(uri)?.lowercase()
        val extension = uri.lastPathSegment?.substringAfterLast('.', "")?.lowercase()
        if (type == null || (type !in formats && type != "image/jpg")) {
            // Some file managers expose only the generic document type.
            if (type != null && type != "application/octet-stream" && type != "image/*") return null
            if (!imageClip && (extension == null || extension !in fileTypes)) return null
        }
        val source = resolver.openAssetFileDescriptor(uri, "r") ?: return null
        val data = source.use { file ->
            val length = file.length
            if (length == 0L || length > limit.toLong()) return null
            file.createInputStream().use { stream ->
                if (length > 0) {
                    ByteArray(length.toInt()).also { DataInputStream(stream).readFully(it) }
                } else {
                    val buffer = ByteArray(64 * 1024)
                    val output = ByteArrayOutputStream()
                    while (true) {
                        val count = stream.read(buffer)
                        if (count < 0) break
                        if (count == 0 || count > limit - output.size()) return null
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                }
            }
        }
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, options)
        val mime = options.outMimeType ?: return null
        if (mime !in formats ||
            options.outWidth !in 1..16384 || options.outHeight !in 1..16384 ||
            options.outWidth.toLong() * options.outHeight > 32_000_000L
        ) return null
        return data
    }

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
        // Keep decoding and temp file I/O off the UI thread, then publish the
        // clip and deliver MethodChannel.Result on the main thread.
        worker.execute {
            val prepared = try {
                preparePng(context, bytes)
            } catch (_: Exception) {
                null
            }
            if (prepared == null) {
                mainHandler.post { result.success(false) }
                return@execute
            }
            val (dir, image, clip) = prepared
            mainHandler.post {
                val clipboard = context.getSystemService(ClipboardManager::class.java)
                val copied = if (clipboard == null) {
                    false
                } else {
                    try {
                        clipboard.setPrimaryClip(clip)
                        true
                    } catch (_: Exception) {
                        false
                    }
                }
                result.success(copied)
                worker.execute {
                    if (copied) {
                        expire(image, lifetime)
                        dir.listFiles()?.forEach { if (it != image) it.delete() }
                    } else {
                        image.delete()
                    }
                }
            }
        }
    }

    private fun preparePng(context: Context, bytes: ByteArray): Triple<File, File, ClipData>? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        if (options.outMimeType != "image/png" || options.outWidth <= 0 || options.outHeight <= 0) {
            return null
        }
        if (context.getSystemService(ClipboardManager::class.java) == null) return null
        val dir = directory(context)
        if (!dir.isDirectory && !dir.mkdirs()) return null
        val image = File.createTempFile("image-", ".png", dir)
        return try {
            image.writeBytes(bytes)
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", image)
            // ClipboardManager grants readers access to this URI only.
            val clip = ClipData("Image", arrayOf("image/png"), ClipData.Item(uri))
            Triple(dir, image, clip)
        } catch (error: Exception) {
            image.delete()
            throw error
        }
    }
}
