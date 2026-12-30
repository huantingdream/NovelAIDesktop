package com.novelai.desktop.novel_ai_desktop

import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var documents: DocumentPicker? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (documents?.onResult(requestCode, resultCode, data) != true) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        documents?.cancel()
        documents = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ImageClipboard.cleanExpired(applicationContext)
        val picker = DocumentPicker(this)
        documents = picker
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "novelai_desktop/window"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStorageKey" -> StorageKey.get(applicationContext, call.arguments, result)
                "pickDocuments" -> picker.open(call.arguments as? Map<*, *>, result)
                "openUrl" -> {
                    val raw = (call.arguments as? String)?.trim().orEmpty()
                    val parsed = if (raw.isEmpty()) null else Uri.parse(raw)
                    val scheme = parsed?.scheme?.lowercase()
                    if (parsed == null || (scheme != "http" && scheme != "https") || parsed.host.isNullOrBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, parsed).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "canRequestPackageInstalls" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        result.success(packageManager.canRequestPackageInstalls())
                    } else {
                        result.success(true)
                    }
                }
                "installApk" -> {
                    val apkPath = (call.arguments as? String)?.trim().orEmpty()
                    result.success(installDownloadedApk(apkPath))
                }
                "getSystemProxy" -> {
                    result.success(readAndroidSystemProxy())
                }
                "readImages" -> ImageClipboard.readImages(applicationContext, result)
                "copyPng" -> {
                    val bytes = call.arguments as? ByteArray
                    if (bytes == null) {
                        result.success(false)
                    } else {
                        ImageClipboard.copyPng(applicationContext, bytes, result)
                    }
                }
                "shareBook" -> result.success(shareBook(call.arguments as? String))
                "shareExport" -> result.success(shareExport(call.arguments as? String))
                "shareText" -> {
                    val args = call.arguments as? Map<*, *>
                    val text = (args?.get("text") as? String).orEmpty()
                    val subject = (args?.get("subject") as? String).orEmpty()
                    if (text.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, text)
                            if (subject.isNotEmpty()) {
                                putExtra(Intent.EXTRA_SUBJECT, subject)
                            }
                        }
                        val chooser = Intent.createChooser(
                            sendIntent,
                            subject.ifEmpty { "NovelAI Studio" }
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(chooser)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "openPath", "revealFile" -> {
                    result.success(false)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun shareBook(name: String?): Boolean {
        if (name.isNullOrBlank() || name != File(name).name || '\\' in name) return false
        val mime = when (name.substringAfterLast('.').lowercase()) {
            "txt" -> "text/plain"
            "md" -> "text/markdown"
            "epub" -> "application/epub+zip"
            "mp3" -> "audio/mpeg"
            "png" -> "image/png"
            else -> return false
        }
        return shareFile(filesDir, "Books", name, mime)
    }

    private fun shareExport(path: String?): Boolean {
        if (path.isNullOrBlank()) return false
        val source = File(path)
        val folder = source.parentFile ?: return false
        if (folder.name !in setOf("Backups", "Exports", "Scripts", "Stories")) return false
        val mime = when (source.extension.lowercase()) {
            "json", "story", "scenario", "lorebook", "naiv4vibe", "naiv4vibebundle" -> "application/json"
            "md" -> "text/markdown"
            "txt", "naiscript" -> "text/plain"
            else -> return false
        }
        return try {
            val parent = folder.parentFile?.canonicalFile ?: return false
            if (parent == File(filesDir, "Books").canonicalFile) {
                return shareFile(filesDir, "Books/${folder.name}", source.name, mime)
            }
            val external = getExternalFilesDir(null) ?: return false
            if (parent != File(external, "NovelAI/Output").canonicalFile) return false
            shareFile(external, "NovelAI/Output/${folder.name}", source.name, mime)
        } catch (_: Exception) {
            false
        }
    }

    private fun shareFile(base: File, folder: String, name: String, mime: String): Boolean {
        return try {
            val file = File(File(base.canonicalFile, folder), name)
            if (file.canonicalFile != file || !file.isFile) return false
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = mime
                clipData = ClipData.newRawUri(name, uri)
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(send, null))
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun installDownloadedApk(apkPath: String): String {
        if (apkPath.isEmpty()) return "failed"
        val file = File(apkPath)
        if (!file.exists() || !file.isFile) return "failed"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            try {
                val settingsIntent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(settingsIntent)
            } catch (_: Exception) {
                // Even if Settings fails to open, still report needs_permission
                // so the user knows to grant install-unknown-apps permission.
            }
            return "needs_permission"
        }
        return try {
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file
            )
            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(installIntent)
            "launched"
        } catch (_: Exception) {
            "failed"
        }
    }

    private fun readAndroidSystemProxy(): Map<String, Any?> {
        val httpHost = System.getProperty("http.proxyHost")?.trim().orEmpty()
        val httpPort = System.getProperty("http.proxyPort")?.trim().orEmpty()
        val httpsHost = System.getProperty("https.proxyHost")?.trim().orEmpty()
        val httpsPort = System.getProperty("https.proxyPort")?.trim().orEmpty()

        val httpSpec = if (httpHost.isNotEmpty() && httpPort.isNotEmpty()) {
            "$httpHost:$httpPort"
        } else {
            null
        }
        val httpsSpec = if (httpsHost.isNotEmpty() && httpsPort.isNotEmpty()) {
            "$httpsHost:$httpsPort"
        } else {
            httpSpec
        }
        val enabled = httpSpec != null || httpsSpec != null
        val bypass = System.getProperty("http.nonProxyHosts")?.trim().orEmpty()
        return mapOf(
            "enabled" to enabled,
            "http" to httpSpec,
            "https" to httpsSpec,
            "httpProxy" to httpSpec,
            "httpsProxy" to httpsSpec,
            "bypass" to bypass,
            "proxy" to (httpsSpec ?: httpSpec),
        )
    }
}
