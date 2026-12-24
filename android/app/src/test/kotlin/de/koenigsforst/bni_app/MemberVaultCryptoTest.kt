package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test
import javax.crypto.KeyGenerator

class MemberVaultCryptoTest {
    @Test fun encryptedRecordsHidePlaintextAndUseDistinctNonces() {
        val key = KeyGenerator.getInstance("AES").apply { init(128) }.generateKey()
        val plaintext = "synthetic-session-and-member-profile".toByteArray()
        val first = MemberVaultCrypto.encrypt(plaintext, key, "state")
        val second = MemberVaultCrypto.encrypt(plaintext, key, "state")
        assertFalse(first.contentEquals(second))
        assertFalse(String(first).contains("synthetic-session"))
        assertArrayEquals(plaintext, MemberVaultCrypto.decrypt(first, key, "state"))
    }

    @Test fun tamperingWrongKeyAndSwappedRecordAreRejected() {
        val generator = KeyGenerator.getInstance("AES").apply { init(128) }
        val key = generator.generateKey()
        val encrypted = MemberVaultCrypto.encrypt("private".toByteArray(), key, "photo-a")
        for ((bytes, secret, label) in listOf(
            Triple(encrypted, generator.generateKey(), "photo-a"),
            Triple(encrypted, key, "photo-b"),
            Triple(encrypted.copyOf().apply { this[lastIndex] = (this[lastIndex].toInt() xor 1).toByte() }, key, "photo-a")
        )) {
            try { MemberVaultCrypto.decrypt(bytes, secret, label); fail("Unauthenticated ciphertext accepted") }
            catch (_: java.security.GeneralSecurityException) { }
        }
    }
}
