package de.koenigsforst.bni_app

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class UsageAndUploadDiagnosticTest {
    @Test fun missingOrOverflowedPlatformCountersStayUnknown(){
        assertEquals(-1L,AppUsageDiagnostics.counter(null));assertEquals(-1L,AppUsageDiagnostics.counter(-2))
        assertEquals(-1L,AppUsageDiagnostics.counter(Long.MAX_VALUE));assertEquals(0L,AppUsageDiagnostics.counter(0))
        assertEquals(4294967296L,AppUsageDiagnostics.counter(4294967296L))
    }
    @Test fun rawLongCountersDoNotTruncateAt32Bits(){
        val values=listOf(0L)+List(11){4294967296L}
        assertTrue(BetaRawWire.valid("app_usage_sample",values))
        assertFalse(BetaRawWire.valid("app_usage_sample",listOf(0L)+List(11){Long.MAX_VALUE}))
        assertFalse(BetaRawWire.valid("app_usage_sample",listOf(0L)+List(11){1.5}))
    }
    @Test fun rejectionReasonUsesOnlyAllowlistedTechnicalCodes(){
        assertEquals(7,BetaUploadError.code(JSONObject().put("diagnosticReason",7).put("message","private fixture")))
        assertEquals(1,BetaUploadError.code(JSONObject().put("error","app_invalid_parameters").put("diagnosticReason",99)))
        assertEquals(0,BetaUploadError.code(JSONObject().put("error","private fixture").put("diagnosticReason","7")))
        assertTrue(BetaRawWire.valid("upload_rejected",listOf(422,7,5,80,3584)))
    }
    @Test fun socketConnectFailuresRequireFreshDiscoveryButAttachFailuresDoNot(){
        assertTrue(LanConnectionDiagnostic.needsFreshEndpoint(2,java.net.ConnectException()))
        assertTrue(LanConnectionDiagnostic.needsFreshEndpoint(2,java.net.SocketTimeoutException()))
        assertFalse(LanConnectionDiagnostic.needsFreshEndpoint(3,java.net.ConnectException()))
        assertFalse(LanConnectionDiagnostic.needsFreshEndpoint(2,IllegalStateException()))
    }
}
