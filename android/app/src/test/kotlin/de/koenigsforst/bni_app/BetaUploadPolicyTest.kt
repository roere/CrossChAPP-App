package de.koenigsforst.bni_app

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class BetaUploadPolicyTest {
    private val now=1800000000000L
    @Test fun secondsAndHttpDateUseTheServerDelay(){
        assertEquals(3600000L,BetaUploadPolicy.retryAfterMillis("3600",now))
        val format=java.text.SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss 'GMT'",java.util.Locale.US)
        format.timeZone=java.util.TimeZone.getTimeZone("GMT")
        assertEquals(60000L,BetaUploadPolicy.retryAfterMillis(format.format(java.util.Date(now+60000)),now))
        assertEquals(0L,BetaUploadPolicy.retryAfterMillis(format.format(java.util.Date(now-60000)),now))
    }
    @Test fun invalidOrOverflowingHeadersCannotBreakScheduling(){
        assertNull(BetaUploadPolicy.retryAfterMillis("-5",now))
        assertNull(BetaUploadPolicy.retryAfterMillis("password=private",now))
        assertNull(BetaUploadPolicy.retryAfterMillis(null,now))
        assertEquals(BetaUploadPolicy.MAX_DEFER_MS,BetaUploadPolicy.retryAfterMillis("9".repeat(80),now))
    }
    @Test fun resetIsAppliedOnceAndPreservesQueueIdentityAndReceipts(){
        val s=BetaDiagnosticQueue.fresh("1001","session",now).put("count",20).put("stateReports",4)
        s.put("confirmed",JSONObject().put("run",JSONArray().put(JSONArray(listOf(1,5)))))
        val request=JSONObject().put("id","frozen").put("schema_version",3)
        s.getJSONArray("queue").put(request);s.put("started",JSONObject().put("frozen",true))
        val device=s.getString("device");val queued=s.getJSONArray("queue").toString();val confirmed=s.getJSONObject("confirmed").toString()
        s.put("uploadNotBefore",now+3600000).put("deferStatus",429)
        assertTrue(BetaUploadPolicy.applyQuotaReset(s,now,now))
        assertEquals(0,s.getInt("count"));assertEquals(0,s.getInt("stateReports"));assertFalse(s.has("uploadNotBefore"))
        assertEquals(device,s.getString("device"));assertEquals(queued,s.getJSONArray("queue").toString());assertEquals(confirmed,s.getJSONObject("confirmed").toString())
        s.put("count",1);assertFalse(BetaUploadPolicy.applyQuotaReset(s,now,now+1));assertEquals(1,s.getInt("count"))
    }
    @Test fun OldOrFutureResetsDoNotReopenTodaysBudget(){
        val s=BetaDiagnosticQueue.fresh("a","b",now).put("count",20)
        assertFalse(BetaUploadPolicy.applyQuotaReset(s,now-86400000,now));assertEquals(20,s.getInt("count"))
        assertFalse(BetaUploadPolicy.applyQuotaReset(s,now+300001,now));assertEquals(20,s.getInt("count"))
    }
    @Test fun reserveFourStateBatchesWithinTheExistingTwentyReportLimit(){
        val s=BetaDiagnosticQueue.fresh("a","b",now).put("count",16)
        assertFalse(BetaUploadPolicy.canQueue(s,"error"));assertFalse(BetaUploadPolicy.canQueue(s,"sample"))
        assertTrue(BetaUploadPolicy.canQueue(s,"state"))
        s.put("stateReports",4).put("count",4)
        assertFalse(BetaUploadPolicy.canQueue(s,"state"));assertTrue(BetaUploadPolicy.canQueue(s,"error"))
        s.put("count",20);assertFalse(BetaUploadPolicy.canQueue(s,"error"));assertFalse(BetaUploadPolicy.canQueue(s,"state"))
    }
    @Test fun RawBoundsRejectStringsAndOutOfRangeReadingsByContract(){
        assertTrue(BetaRawWire.valid("power_sample",listOf(43,3,0,0,1,0)))
        assertFalse(BetaRawWire.valid("power_sample",listOf(101,3,0,0,1,0)))
        assertTrue(BetaRawWire.valid("signal_observed",listOf(-72)))
        assertFalse(BetaRawWire.valid("signal_observed",listOf(-128)))
        assertFalse(BetaRawWire.valid("untrusted",listOf(1)))
    }
    @Test fun repeatedErrorUploadsCannotUseAllStateSlotsEarly(){
        val s=BetaDiagnosticQueue.fresh("a","b",now)
        assertTrue(BetaUploadPolicy.canFlushState(s,now))
        s.put("stateSlot",now/(6*3600000L)).put("count",1).put("stateReports",1)
        assertFalse(BetaUploadPolicy.canFlushState(s,now+1000))
        assertTrue(BetaUploadPolicy.canFlushState(s,now+6*3600000L))
        assertTrue(BetaUploadPolicy.applyQuotaReset(s,now+1000,now+1000))
        assertTrue(BetaUploadPolicy.canFlushState(s,now+1000))
    }
    @Test fun prescribedWaitIsAMinimumAndRepeatedFailuresCannotCreateFastRetryLoops(){
        assertEquals(30000L,BetaUploadPolicy.prescribedDelay(429,0,0))
        assertEquals(3600000L,BetaUploadPolicy.prescribedDelay(429,3600000,0))
        assertEquals(60000L,BetaUploadPolicy.prescribedDelay(503,0,1))
        assertEquals(6*3600000L,BetaUploadPolicy.prescribedDelay(503,0,12))
        assertEquals(6*3600000L,BetaUploadPolicy.prescribedDelay(401,null,0))
        assertNull(BetaUploadPolicy.prescribedDelay(422,null,0))
        assertNull(BetaUploadPolicy.prescribedDelay(500,null,0))
    }
}
