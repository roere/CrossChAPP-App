package de.koenigsforst.bni_app

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.util.concurrent.Executors
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/** All state/photo mutations share one queue; stale photo writes require a current key. */
internal class MemberVaultBridge(context: Context, messenger: BinaryMessenger) {
    private val vault = MemberVault(context.applicationContext)
    private val login = LoginVault(context.applicationContext)
    private val executor = Executors.newSingleThreadExecutor()
    private val handler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "de.koenigsforst.bni_app/members")

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method !in setOf("read", "write", "clear", "readPhoto", "writePhoto", "readLogin", "writeLogin", "clearLogin", "encounters")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            executor.execute {
                try {
                    val value: Any? = synchronized(MemberVault.accessLock) { when (call.method) {
                        "encounters" -> EncounterJournal.command(context, requireNotNull(call.argument<String>("account")), requireNotNull(call.argument<String>("operation")), JSONObject(call.arguments as Map<*, *>))
                        "read" -> vault.read()
                        "write" -> { vault.write(requireNotNull(call.argument<String>("value")), requireNotNull(call.argument<List<String>>("photoKeys"))); null }
                        "clear" -> { vault.clear(); null }
                        "readPhoto" -> vault.readPhoto(requireNotNull(call.argument<String>("key")))
                        "writePhoto" -> { vault.writePhoto(requireNotNull(call.argument<String>("key")), requireNotNull(call.argument<ByteArray>("bytes"))); null }
                        "readLogin" -> login.read()
                        "writeLogin" -> { login.write(requireNotNull(call.argument<String>("value"))); null }
                        "clearLogin" -> { login.clear(); null }
                        else -> null
                    } }
                    if (call.method in setOf("write", "clear")) { BetaDiagnostics.reconcile(context); MemberSearchService.reconcileIfRunning() }
                    handler.post { result.success(value) }
                } catch (_: Exception) {
                    // Never return file paths, tokens, profile contents or crypto details.
                    handler.post { result.error("member_storage_unavailable", null, null) }
                }
            }
        }
    }

    fun close() { channel.setMethodCallHandler(null); executor.shutdown() }
}

internal class MemberVault(context: Context) {
    companion object { val accessLock = Any() }
    private val root = File(context.noBackupFilesDir, "members-v1").also { check(it.isDirectory || it.mkdirs()) }
    private val state = AtomicFile(File(root, "state.bin"))
    private val alias = "bni-member-vault-v1"
    private var allowed = emptySet<String>()
    private var loaded = false

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").also { it.load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true).build())
            generateKey()
        }
    }

    private fun digest(value: String): String = MessageDigest.getInstance("SHA-256")
        .digest(value.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
    private fun photo(key: String) = File(root, "p_${digest(key)}.bin")

    private fun atomicWrite(file: AtomicFile, bytes: ByteArray) {
        val stream = file.startWrite()
        try { stream.write(bytes); file.finishWrite(stream) }
        catch (error: Exception) { file.failWrite(stream); throw error }
    }

    fun read(): String? {
        loaded = true
        if (!state.baseFile.exists() && !File(root, "state.bin.bak").exists()) { allowed = emptySet(); return null }
        return try {
            require(state.baseFile.length() <= 8L * 1024 * 1024)
            val json = JSONObject(String(MemberVaultCrypto.decrypt(state.readFully(), key(), "state"), Charsets.UTF_8))
            val keys = json.getJSONArray("photoKeys")
            allowed = (0 until keys.length()).map { keys.getString(it) }.toSet()
            json.getString("value")
        } catch (_: Exception) { clear(); null }
    }

    fun write(value: String, keys: List<String>) {
        require(value.toByteArray(Charsets.UTF_8).size <= 6 * 1024 * 1024 && keys.size <= 10000)
        require(keys.all { it.length <= 65536 })
        val bytes = JSONObject().put("value", value).put("photoKeys", JSONArray(keys)).toString().toByteArray(Charsets.UTF_8)
        require(bytes.size <= 8 * 1024 * 1024)
        atomicWrite(state, MemberVaultCrypto.encrypt(bytes, key(), "state"))
        allowed = keys.toSet()
        loaded = true
        val filenames = allowed.map { photo(it).name }.toSet()
        root.listFiles()?.filter { it.name.startsWith("p_") && it.name !in filenames }?.forEach { check(it.delete() || !it.exists()) }
    }

    fun clear() {
        allowed = emptySet()
        loaded = true
        // Destroying the key also makes any undeletable/cancelled old record unreadable.
        KeyStore.getInstance("AndroidKeyStore").also { it.load(null); it.deleteEntry(alias) }
        state.delete()
        root.listFiles()?.forEach { check(it.delete() || !it.exists()) }
    }

    fun readDocument(name: String): String? {
        require(name in setOf("encounters.bin", "beta-diagnostics.bin"))
        val file = AtomicFile(File(root, name))
        val backup = File(root, name + ".bak")
        if (!file.baseFile.exists() && !backup.exists()) return null
        require(file.baseFile.length() <= 6L * 1024 * 1024 + 29 && backup.length() <= 6L * 1024 * 1024 + 29)
        return String(MemberVaultCrypto.decrypt(file.readFully(), key(), name), Charsets.UTF_8)
    }

    fun writeDocument(name: String, value: String) {
        require(name in setOf("encounters.bin", "beta-diagnostics.bin"))
        val bytes = value.toByteArray(Charsets.UTF_8)
        require(bytes.size <= 6 * 1024 * 1024)
        atomicWrite(AtomicFile(File(root, name)), MemberVaultCrypto.encrypt(bytes, key(), name))
    }

    fun deleteDocument(name: String) {
        require(name == "beta-diagnostics.bin")
        AtomicFile(File(root, name)).delete()
    }

    fun photoKeys(): Set<String> { if (!loaded) read(); return allowed.toSet() }

    fun readPhoto(key: String): ByteArray? {
        if (!loaded) read()
        if (key !in allowed) return null
        val file = photo(key)
        if (!file.exists()) return null
        return try {
            require(file.length() <= 2L * 1024 * 1024 + 29)
            MemberVaultCrypto.decrypt(file.readBytes(), key(), file.name).also { file.setLastModified(System.currentTimeMillis()) }
        } catch (_: Exception) { file.delete(); null }
    }

    fun writePhoto(key: String, bytes: ByteArray) {
        if (!loaded) read()
        if (key !in allowed) return
        require(bytes.size <= 2 * 1024 * 1024)
        val file = photo(key)
        atomicWrite(AtomicFile(file), MemberVaultCrypto.encrypt(bytes, key(), file.name))
        var files = root.listFiles()?.filter { it.name.startsWith("p_") && it.name.endsWith(".bin") } ?: emptyList()
        var size = files.sumOf { it.length() }
        for (old in files.sortedBy { it.lastModified() }) {
            if (size <= 64L * 1024 * 1024) break
            val length = old.length()
            if (old.delete()) size -= length
        }
    }
}
