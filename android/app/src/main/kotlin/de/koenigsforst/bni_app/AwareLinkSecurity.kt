package de.koenigsforst.bni_app

import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.params.HKDFParameters
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters
import java.security.SecureRandom
import java.util.Base64

/** Ephemeral link encryption using established BC X25519/HKDF primitives.
 * NAN exchanges public keys only. Application identity still requires the existing mutual TLS.
 * Recreate for every discovery-session generation; never log keys or derived passphrases. */
internal class AwareLinkSecurity {
    private val key = X25519PrivateKeyParameters(SecureRandom())
    val publicKey: String = encode(key.generatePublicKey().encoded)
    fun message(kind: String, ownId: String): ByteArray {
        require(kind in setOf("open2", "ready2") && validId(ownId))
        return "$kind:$ownId:$publicKey".toByteArray(Charsets.US_ASCII)
    }
    fun passphrase(ownId: String, peer: Message): String {
        require(validId(ownId) && ownId != peer.id)
        val secret = ByteArray(32)
        key.generateSecret(X25519PublicKeyParameters(decode(peer.publicKey), 0), secret, 0)
        val ordered = if (ownId < peer.id) listOf(ownId, publicKey, peer.id, peer.publicKey)
            else listOf(peer.id, peer.publicKey, ownId, publicKey)
        val output = ByteArray(32)
        try {
            HKDFBytesGenerator(SHA256Digest()).apply {
                init(HKDFParameters(secret, "CrossChAPP Aware v2".toByteArray(Charsets.US_ASCII),
                    ordered.joinToString("\u0000").toByteArray(Charsets.US_ASCII)))
                generateBytes(output, 0, output.size)
            }
            return encode(output)
        } finally { secret.fill(0); output.fill(0) }
    }
    data class Message(val kind: String, val id: String, val publicKey: String)
    companion object {
        fun validId(id: String) = id.matches(Regex("[a-f0-9]{16}"))
        private fun encode(bytes: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
        private fun decode(value: String): ByteArray {
            require(value.matches(Regex("[A-Za-z0-9_-]{43}")))
            val bytes = Base64.getUrlDecoder().decode(value)
            require(bytes.size == 32 && encode(bytes) == value)
            return bytes
        }
        fun parse(bytes: ByteArray): Message? = try {
            require(bytes.size in 60..128 && bytes.all { it.toInt() in 32..126 })
            val fields = bytes.toString(Charsets.US_ASCII).split(':')
            require(fields.size == 3 && fields[0] in setOf("open2", "ready2") && validId(fields[1]))
            decode(fields[2])
            Message(fields[0], fields[1], fields[2])
        } catch (_: IllegalArgumentException) { null }
    }
}

/** Retain session-bound matches when credentials or a preferred channel delay a connection.
 * Five attempts per burst, then five minutes of cooldown; at most 64 retained matches. */
internal class AwarePeerAttempts<T>(private val ownId: String) {
    private data class Entry<T>(var value: T, var attempts: Int = 0, var nextAt: Long = 0)
    private val peers = linkedMapOf<String, Entry<T>>()
    fun observe(id: String, value: T) {
        if (!AwareLinkSecurity.validId(id) || id <= ownId) return
        val old = peers[id]
        if (old != null) {
            if (old.value != value) peers[id] = Entry(value)
        } else if (peers.size < 64) peers[id] = Entry(value)
    }
    fun value(id: String): T? = peers[id]?.value
    fun due(now: Long, allowed: (String) -> Boolean) = peers.entries
        .filter { now >= it.value.nextAt && allowed(it.key) }.take(8)
        .map { it.key to it.value.value }
    fun attempted(id: String, now: Long, contactPending:Boolean=false) {
        peers[id]?.let {
            it.attempts++
            it.nextAt = now + if(contactPending)when(it.attempts){1->2000L;2->5000L;else->10000L}
                else if (it.attempts >= 5) { it.attempts = 0; 300000L }
                else 5000L * (1L shl (it.attempts - 1))
        }
    }
    fun forget(value: T) { peers.entries.removeAll { it.value.value == value } }
    fun clear() { peers.clear() }
}
