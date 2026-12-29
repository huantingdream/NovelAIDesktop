package com.novelai.desktop.novel_ai_desktop

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/** SAF documents are streamed into a per-request cache directory. Only paths cross the channel. */
internal class DocumentPicker(private val activity: Activity) {
    companion object {
        private const val requestCode = 0x4e41
        private const val hardLimit = 96 * 1024 * 1024
        private val worker = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())
    }

    private data class Request(
        val result: MethodChannel.Result,
        val dir: File,
        val maxFiles: Int,
        val maxBytes: Int,
        val maxTotalBytes: Int,
        val extensionLimits: Map<*, *>?
    )
    private class TooLarge(val limit: Int) : Exception()
    private var pending: Request? = null

    init {
        // Dart normally removes each directory in finally. Recover interrupted imports on startup.
        val cache = activity.cacheDir
        worker.execute {
            val cutoff = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
            cache.listFiles()?.forEach {
                if (it.name.startsWith("nai-import-") && it.lastModified() < cutoff &&
                    it.isDirectory && !java.nio.file.Files.isSymbolicLink(it.toPath())
                ) it.deleteRecursively()
            }
        }
    }

    fun open(args: Map<*, *>?, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "A document picker is already open", null)
            return
        }
        try {
            requireNotNull(args)
            val dir = File(args["directory"] as String).canonicalFile
            require(dir.parentFile == activity.cacheDir.canonicalFile &&
                dir.name.startsWith("nai-import-") && dir.isDirectory)
            val request = Request(
                result, dir, (args["maxFiles"] as Int).coerceIn(1, 16),
                (args["maxBytes"] as Int).coerceIn(1, hardLimit),
                (args["maxTotalBytes"] as Int).coerceIn(1, hardLimit),
                args["extensionLimits"] as? Map<*, *>
            )
            val types = (args["mimeTypes"] as List<*>).filterIsInstance<String>()
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = types.singleOrNull() ?: "*/*"
                if (types.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, request.maxFiles > 1)
            }
            pending = request
            activity.startActivityForResult(intent, requestCode)
        } catch (_: Exception) {
            pending = null
            result.error("picker", "Cannot open the document picker", null)
        }
    }

    fun onResult(code: Int, status: Int, data: Intent?): Boolean {
        if (code != requestCode) return false
        val request = pending ?: return true
        pending = null
        val clip = data?.clipData
        if (status != Activity.RESULT_OK || data == null) {
            request.result.success(emptyList<String>())
            return true
        }
        if (clip != null && clip.itemCount > request.maxFiles) {
            request.result.error("too_many", "Too many documents", null)
            return true
        }
        val uris: List<Uri?> = if (clip == null) listOf(data.data)
            else List(clip.itemCount) { clip.getItemAt(it).uri }
        val resolver = activity.applicationContext.contentResolver
        worker.execute {
            try {
                var remaining = request.maxTotalBytes
                val paths = uris.mapIndexed { index, uri ->
                    require(uri != null && uri.scheme == ContentResolver.SCHEME_CONTENT)
                    val file = copyDocument(resolver, uri, request, index, remaining)
                    remaining -= file.length().toInt()
                    file.path
                }
                main.post { request.result.success(paths) }
            } catch (error: TooLarge) {
                main.post { request.result.error("too_large", "File too large", error.limit) }
            } catch (_: Exception) {
                main.post { request.result.error("read", "Cannot read document", null) }
            }
        }
        return true
    }

    fun cancel() {
        pending?.result?.success(emptyList<String>())
        pending = null
    }

    private fun copyDocument(
        resolver: ContentResolver, uri: Uri, request: Request, index: Int, remaining: Int
    ): File {
        var name: String? = null
        var size: Long? = null
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        resolver.query(uri, columns, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val n = cursor.getColumnIndex(columns[0])
                val s = cursor.getColumnIndex(columns[1])
                if (n >= 0) name = cursor.getString(n)
                if (s >= 0 && !cursor.isNull(s)) size = cursor.getLong(s)
            }
        }
        val leaf = (name ?: uri.lastPathSegment.orEmpty()).substringAfterLast('/')
            .substringAfterLast('\\').trim()
        require(leaf.isNotBlank() && leaf != "." && leaf != ".." && '\u0000' !in leaf)
        val extension = leaf.substringAfterLast('.', "").lowercase()
        val single = (request.extensionLimits?.get(extension) as? Int)
            ?.coerceIn(1, hardLimit) ?: request.maxBytes
        val limit = minOf(single, remaining.coerceAtLeast(0))
        val reportedLimit = if (single <= remaining) single else request.maxTotalBytes
        if ((size ?: -1L) > limit) throw TooLarge(reportedLimit)
        val folder = File(request.dir, index.toString())
        check(folder.mkdir())
        val file = File(folder, leaf)
        val source = resolver.openInputStream(uri) ?: throw IOException()
        source.use { input ->
            file.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var count = 0
                while (true) {
                    // Unknown or inaccurate provider sizes must obey the same limit.
                    val read = input.read(buffer, 0, minOf(buffer.size, limit - count + 1))
                    if (read < 0) break
                    if (read == 0) throw IOException()
                    if (read > limit - count) throw TooLarge(reportedLimit)
                    output.write(buffer, 0, read)
                    count += read
                }
            }
        }
        return file
    }
}
