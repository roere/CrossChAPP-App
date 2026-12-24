package de.koenigsforst.bni_app

import java.security.MessageDigest
import java.security.SecureRandom

/** Bounded messages over an Android GATT channel requiring authenticated encryption.
 * No account/session token, GPS coordinate or personal value appears in discovery.
 * Both explicit approvals are required before either contact card is transmitted.
 */
internal class BleExchangeProtocol(
    private val card: ByteArray,
    private val send: (ByteArray) -> Unit,
    private val requestApproval: () -> Unit,
    private val received: (ByteArray) -> Unit,
    private val finished: () -> Unit,
) {
    private val nonce = ByteArray(16).also { SecureRandom().nextBytes(it) }
    private var remote: ByteArray? = null
    private var approved = false
    private var remoteApproved = false
    private var cardSent = false
    private var remoteCard: ByteArray? = null
    private var acknowledged = false
    private var completed = false
    private var closed = false

    init { require(card.size in 2..MAX_CARD) }
    fun begin() { check(!closed); send(byteArrayOf(HELLO) + nonce) }
    fun approve() {
        check(!closed && remote != null && !approved)
        approved = true
        send(bound(CONSENT))
        maybeSend()
    }
    private fun bound(type: Byte): ByteArray = byteArrayOf(type) + nonce + requireNotNull(remote)
    fun receive(message: ByteArray) {
        check(!closed)
        require(message.isNotEmpty() && message.size <= MAX_CARD + 33)
        val type = message[0]
        if (type == HELLO) {
            require(remote == null && message.size == 17)
            val incoming = message.copyOfRange(1, 17)
            require(!incoming.contentEquals(nonce))
            remote = incoming
            requestApproval()
            return
        }
        val peer = requireNotNull(remote)
        require(message.size >= 33 && message.copyOfRange(1, 17).contentEquals(peer) &&
            message.copyOfRange(17, 33).contentEquals(nonce))
        when (type) {
            CONSENT -> {
                require(message.size == 33 && !remoteApproved)
                remoteApproved = true
                maybeSend()
            }
            CARD -> {
                require(approved && remoteApproved && remoteCard == null && message.size in 35..MAX_CARD + 33)
                val bytes = message.copyOfRange(33, message.size)
                remoteCard = bytes
                send(bound(ACK) + hash(bytes))
                complete()
            }
            ACK -> {
                require(cardSent && !acknowledged && message.size == 65 &&
                    MessageDigest.isEqual(message.copyOfRange(33, 65), hash(card)))
                acknowledged = true
                complete()
            }
            else -> throw IllegalArgumentException("unknown_message")
        }
    }
    private fun maybeSend() {
        if (approved && remoteApproved && !cardSent) {
            cardSent = true
            send(bound(CARD) + card)
        }
    }
    private fun complete() {
        if (!completed && cardSent && acknowledged && remoteCard != null) {
            completed = true
            received(requireNotNull(remoteCard).copyOf())
            finished()
        }
    }
    fun close() { closed = true; card.fill(0); remoteCard?.fill(0); remote?.fill(0); nonce.fill(0) }
    companion object {
        const val MAX_CARD = 4096
        private const val HELLO: Byte = 1
        private const val CONSENT: Byte = 2
        private const val CARD: Byte = 3
        private const val ACK: Byte = 4
        private fun hash(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes)
    }
}

/** Length and contiguous offsets are checked before buffering. No ATT long writes. */
internal class BleFrames {
    private var expectedSequence = 0
    private var buffered: ByteArray? = null
    private var offset = 0
    fun receive(frame: ByteArray): ByteArray? {
        require(frame.size in 7..512 && frame[0] == 0xB1.toByte())
        val sequence = frame[1].toInt() and 255
        val at = ((frame[2].toInt() and 255) shl 8) or (frame[3].toInt() and 255)
        val length = ((frame[4].toInt() and 255) shl 8) or (frame[5].toInt() and 255)
        require(sequence == expectedSequence && length in 1..BleExchangeProtocol.MAX_CARD + 33 && at == offset)
        if (buffered == null) { require(at == 0); buffered = ByteArray(length) }
        val buffer = requireNotNull(buffered)
        val count = frame.size - 6
        require(length == buffer.size && offset + count <= length)
        frame.copyInto(buffer, offset, 6)
        offset += count
        if (offset != length) return null
        buffered = null; offset = 0; expectedSequence = (expectedSequence + 1) and 255
        return buffer
    }
    fun close() { buffered?.fill(0); buffered = null; offset = 0 }
    companion object {
        fun split(bytes: ByteArray, sequence: Int, mtu: Int): List<ByteArray> {
            require(bytes.size in 1..BleExchangeProtocol.MAX_CARD + 33 && sequence in 0..255)
            val capacity = (mtu.coerceIn(23, 247) - 9)
            return (bytes.indices step capacity).map { offset ->
                byteArrayOf(0xB1.toByte(), sequence.toByte(), (offset ushr 8).toByte(), offset.toByte(),
                    (bytes.size ushr 8).toByte(), bytes.size.toByte()) +
                    bytes.copyOfRange(offset, minOf(offset + capacity, bytes.size))
            }
        }
    }
}
