package com.novelai.desktop.novel_ai_desktop

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "novelai_desktop/window"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openUrl" -> {
                    val raw = (call.arguments as? String)?.trim().orEmpty()
                    if (raw.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(raw)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "getSystemProxy" -> {
                    result.success(readAndroidSystemProxy())
                }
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
        return mapOf(
            "enabled" to enabled,
            "http" to httpSpec,
            "https" to httpsSpec,
            "proxy" to (httpsSpec ?: httpSpec),
        )
    }
}
