package de.koenigsforst.bni_app
import org.junit.Assert.*
import org.junit.Test
import java.net.*

class LanConnectionDiagnosticTest {
    @Test fun connectionErrorsKeepDistinctFixedCodes(){
        val errors=listOf(SocketTimeoutException(),ConnectException(),NoRouteToHostException(),SocketException(),
            UnknownHostException(),SecurityException(),IllegalStateException(),IllegalArgumentException(),java.io.IOException())
        assertEquals((2..10).toList(),errors.map{LanConnectionDiagnostic.errorCode(it,1)})
    }
    @Test fun emptyResolutionDoesNotPretendToBeAConnectTimeout(){
        assertEquals(listOf(0,1,0,0,0),LanConnectionDiagnostic.raw(0,null,0,0))
    }
    @Test fun errnoAndLastAttemptArePreservedWithoutExceptionText(){
        val raw=LanConnectionDiagnostic.raw(2,ConnectException("private host 192.0.2.1:1234"),2,2,111)
        assertEquals(listOf(2,3,111,2,2),raw)
        assertTrue(BetaRawWire.valid("connection_failed",raw))
        assertFalse(raw.toString().contains("192.0.2.1"))
    }
    @Test fun invalidRawRangesAreRejected(){
        assertFalse(BetaRawWire.valid("connection_failed",listOf(4,3,111,1,1)))
        assertFalse(BetaRawWire.valid("connection_failed",listOf(2,3,4096,1,1)))
        assertFalse(BetaRawWire.valid("connection_failed",listOf(2,3,111,1)))
    }
    @Test fun legacyStateCodesAreStableAndUnknownRemainsOther(){
        assertEquals(3,BetaRawWire.radioStateCode("running"))
        assertEquals(12,BetaRawWire.radioStateCode("future_unknown"))
        assertEquals(13,BetaRawWire.radioStateCode("waiting_for_network"))
        assertEquals(14,BetaRawWire.radioStateCode("unavailable"))
        assertTrue(BetaRawWire.valid("radio_state",listOf(14,0)))
        assertFalse(BetaRawWire.valid("radio_state",listOf(15,0)))
    }
    @Test fun reasonsAreBoundedForSubclassesAndUnrecognizedExceptions(){
        assertEquals("IOException",LanConnectionDiagnostic.reason(ConnectException("sensitive")))
        assertEquals("SecurityException",LanConnectionDiagnostic.reason(SecurityException()))
        assertEquals("unexpected_error",LanConnectionDiagnostic.reason(Exception("sensitive")))
    }
}
