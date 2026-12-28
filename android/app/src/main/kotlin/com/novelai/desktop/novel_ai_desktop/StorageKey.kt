package com.novelai.desktop.novel_ai_desktop

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.file.Files
import java.security.KeyStore
import java.security.SecureRandom
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** A device-bound, non-exportable wrapping key protects the Dart data key. */
internal object StorageKey {
    private const val storeName = "AndroidKeyStore"
    private val keyIdPattern = Regex("[0-9a-f]{32}")
    private const val ivSize = 12
    private const val keySize = 32
    private const val tagSize = 16
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun get(context: Context, arguments: Any?, result: MethodChannel.Result) {
        val create: Boolean
        val suffix: String
        if (arguments is Boolean) {
            create = arguments
            suffix = ""
        } else {
            val fields = arguments as? Map<*, *>
            val flag = fields?.get("create")
            val keyId = fields?.get("keyId")
            if (fields?.size != 2 || flag !is Boolean || keyId !is String ||
                !keyIdPattern.matches(keyId)) {
                result.error("storage_key", "Invalid key request", null)
                return
            }
            create = flag
            suffix = "-$keyId"
        }
        worker.execute {
            try {
                val key = readOrCreate(context.noBackupFilesDir, create, suffix)
                main.post {
                    try {
                        result.success(key)
                    } finally {
                        key?.fill(0)
                    }
                }
            } catch (_: Exception) {
                main.post { result.error("storage_key", "Storage key unavailable", null) }
            }
        }
    }

    private fun readOrCreate(dir: File, create: Boolean, suffix: String): ByteArray? {
        // An explicit recovery gets its own envelope AND wrapping key. Never
        // replace the old alias if Android temporarily denies access to it.
        val alias = "novelai.storage.v1$suffix"
        val file = File(dir, "storage_key_v1$suffix")
        val missing = Files.notExists(file.toPath())
        if (missing && !create) return null
        val store = KeyStore.getInstance(storeName).apply { load(null) }
        val master = if (store.containsAlias(alias)) {
            store.getKey(alias, null) as SecretKey
        } else {
            // A missing or invalid master must never replace an existing envelope.
            check(missing && create)
            KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, storeName).apply {
                init(KeyGenParameterSpec.Builder(
                    alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build())
            }.generateKey()
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        if (missing) {
            cipher.init(Cipher.ENCRYPT_MODE, master)
            val iv = cipher.iv
            check(iv.size == ivSize)
            val key = ByteArray(keySize).also { SecureRandom().nextBytes(it) }
            val sealed = try {
                cipher.doFinal(key)
            } finally {
                key.fill(0)
            }
            val temp = File.createTempFile("storage_key_", ".tmp", dir)
            try {
                temp.outputStream().use {
                    it.write(iv)
                    it.write(sealed)
                    it.fd.sync()
                }
                Files.move(temp.toPath(), file.toPath())
            } finally {
                temp.delete()
            }
        }
        // Verify the persisted envelope before letting Dart save any credentials.
        check(file.length() == (ivSize + keySize + tagSize).toLong())
        val envelope = file.readBytes()
        cipher.init(Cipher.DECRYPT_MODE, master, GCMParameterSpec(tagSize * 8, envelope, 0, ivSize))
        return cipher.doFinal(envelope, ivSize, keySize + tagSize).also { check(it.size == keySize) }
    }
}
