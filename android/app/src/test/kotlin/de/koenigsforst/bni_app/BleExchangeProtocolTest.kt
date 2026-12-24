package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class BleExchangeProtocolTest {
    private class Pairing {
        val ab = ArrayDeque<ByteArray>(); val ba = ArrayDeque<ByteArray>()
        var ar = 0; var br = 0; var ad = 0; var bd = 0
        var aReceived: ByteArray? = null; var bReceived: ByteArray? = null
        val ac = "{\"name\":\"Synthetic A\"}".toByteArray(); val bc = "{\"name\":\"Synthetic B\"}".toByteArray()
        val a = BleExchangeProtocol(ac.copyOf(), { ab.add(it) }, { ar++ }, { aReceived = it }, { ad++ })
        val b = BleExchangeProtocol(bc.copyOf(), { ba.add(it) }, { br++ }, { bReceived = it }, { bd++ })
        init { a.begin(); b.begin(); drain() }
        fun drain() {
            var limit = 100
            while (ab.isNotEmpty() || ba.isNotEmpty()) {
                check(limit-- > 0)
                if (ab.isNotEmpty()) b.receive(ab.removeFirst())
                if (ba.isNotEmpty()) a.receive(ba.removeFirst())
            }
        }
    }
    @Test fun noCardIsSentUntilBothPeopleApprove() {
        val p = Pairing(); assertEquals(1, p.ar); assertEquals(1, p.br)
        assertNull(p.aReceived); assertNull(p.bReceived)
        p.a.approve(); p.drain(); assertNull(p.aReceived); assertNull(p.bReceived)
        p.b.approve(); p.drain()
        assertArrayEquals(p.bc, p.aReceived); assertArrayEquals(p.ac, p.bReceived)
        assertEquals(1, p.ad); assertEquals(1, p.bd)
    }
    @Test fun reusedConsentFromAnotherConnectionIsRejected() {
        val first = Pairing(); first.a.approve(); val consent = first.ab.removeFirst()
        val other = Pairing()
        assertThrows(IllegalArgumentException::class.java) { other.b.receive(consent) }; assertNull(other.bReceived)
    }
    @Test fun duplicateApprovalAndHelloAreRejected() {
        val p = Pairing(); p.a.approve(); val consent = p.ab.first().copyOf(); p.drain()
        assertThrows(IllegalArgumentException::class.java) { p.b.receive(consent) }
        assertThrows(IllegalStateException::class.java) { p.a.approve() }
        assertThrows(IllegalArgumentException::class.java) { p.b.receive(byteArrayOf(1) + ByteArray(16)) }
    }
    @Test fun closingBeforePeerApprovalCannotReleaseTheCard() {
        val p = Pairing(); p.a.approve(); p.drain(); p.a.close(); p.b.approve()
        assertThrows(IllegalStateException::class.java) { p.a.receive(p.ba.removeFirst()) }
        assertNull(p.aReceived); assertNull(p.bReceived)
    }
    @Test fun completeCardNeedsAnAcknowledgementOfTheCorrectBytes() {
        val p = Pairing(); p.a.approve(); p.drain(); p.b.approve()
        p.a.receive(p.ba.removeFirst()); p.b.receive(p.ab.removeFirst()); p.a.receive(p.ba.removeFirst())
        val bad = p.ba.removeFirst(); bad[bad.lastIndex] = (bad.last().toInt() xor 1).toByte()
        assertThrows(IllegalArgumentException::class.java) { p.a.receive(bad) }
        assertEquals(0, p.ad); assertNull(p.aReceived)
    }
    @Test fun boundedFragmentsWorkAtDefaultAndNegotiatedMtu() {
        for (mtu in listOf(23, 185, 247, 517)) {
            val bytes = ByteArray(4129) { (it % 251).toByte() }; val parser = BleFrames(); var received: ByteArray? = null
            for (frame in BleFrames.split(bytes, 0, mtu)) {
                assertTrue(frame.size <= mtu - 3)
                parser.receive(frame)?.let { assertNull(received); received = it }
            }
            assertArrayEquals(bytes, received)
            assertArrayEquals(byteArrayOf(1), parser.receive(BleFrames.split(byteArrayOf(1), 1, mtu).single()))
        }
    }
    @Test fun oversizedTruncatedReorderedAndRepeatedFramesCannotAllocateOrFinish() {
        val good = BleFrames.split(ByteArray(80), 0, 23)
        assertThrows(IllegalArgumentException::class.java) { BleFrames().receive(good[1]) }
        assertThrows(IllegalArgumentException::class.java) { BleFrames().receive(good[0].copyOf(6)) }
        assertThrows(IllegalArgumentException::class.java) { BleFrames().receive(byteArrayOf(0xB1.toByte(), 0, 0, 0, 127, 127, 1)) }
        val parser = BleFrames(); parser.receive(good[0])
        assertThrows(IllegalArgumentException::class.java) { parser.receive(good[0]) }
    }
    @Test fun publicationTimeStrictlyRejectsImpossibleDatesAndOffsets() {
        assertEquals("2026-12-14T20:00:00Z", PublicationTime.format(PublicationTime.parse("2026-12-14T20:00:00Z")))
        for (value in listOf("2026-02-30T00:00:00Z", "2026-12-14", "2026-12-14T20:00:00+01:00", "2026-12-14T20:00:00Zjunk")) {
            assertThrows(Exception::class.java) { PublicationTime.parse(value) }
        }
    }
}
