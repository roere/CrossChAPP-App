package de.koenigsforst.bni_app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/** Explicitly opted-in login credentials; excluded from backups and member logout cleanup. */
internal class LoginVault(context: Context) {
    private val root = File(context.noBackupFilesDir, "login-v1").also { check(it.isDirectory || it.mkdirs()) }
    private val record = AtomicFile(File(root, "login.bin"))
    private val alias = "bni-optional-login-v1"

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

    fun read(): String? {
        if (!record.baseFile.exists() && !File(root, "login.bin.bak").exists()) return null
        return try {
            require(record.baseFile.length() <= 128 * 1024 + 29)
            String(MemberVaultCrypto.decrypt(record.readFully(), key(), "optional-login"), Charsets.UTF_8)
        } catch (_: Exception) { clear(); null }
    }

    fun write(value: String) {
        val bytes = value.toByteArray(Charsets.UTF_8)
        require(bytes.size <= 128 * 1024)
        val encrypted = MemberVaultCrypto.encrypt(bytes, key(), "optional-login")
        val stream = record.startWrite()
        try { stream.write(encrypted); record.finishWrite(stream) }
        catch (error: Exception) { record.failWrite(stream); throw error }
    }

    fun clear() {
        KeyStore.getInstance("AndroidKeyStore").also { it.load(null); it.deleteEntry(alias) }
        record.delete()
        root.listFiles()?.forEach { check(it.delete() || !it.exists()) }
    }
}
