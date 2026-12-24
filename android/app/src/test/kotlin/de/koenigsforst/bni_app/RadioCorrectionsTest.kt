package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test
import org.json.JSONObject

class RadioCorrectionsTest {
    @org.junit.Before fun setClock(){RadioDiagnostics.clock={0L}}
    @org.junit.After fun resetClock(){RadioDiagnostics.clear();RadioDiagnostics.clock=android.os.SystemClock::elapsedRealtime}
    private val a="8000000000000001"
    private val b="9000000000000002"
    @Test fun awareProtectedLinkDerivesSamePairBoundPassphrase(){
        val first=AwareLinkSecurity();val second=AwareLinkSecurity()
        val open=requireNotNull(AwareLinkSecurity.parse(first.message("open2",a)))
        val ready=requireNotNull(AwareLinkSecurity.parse(second.message("ready2",b)))
        val key=first.passphrase(a,ready)
        assertEquals(key,second.passphrase(b,open));assertEquals(43,key.length)
        assertFalse(first.message("open2",a).toString(Charsets.US_ASCII).contains(key))
        assertNotEquals(key,first.passphrase(a,ready.copy(id="9000000000000003")))
        assertNotEquals(key,AwareLinkSecurity().passphrase(a,ready))
    }
    @Test fun malformedAwareControlHasNoLegacyFallback(){
        val valid=AwareLinkSecurity().message("open2",a).toString(Charsets.US_ASCII)
        for(value in listOf("open:$a",valid+":extra",valid+"=",valid.replace("open2","open3"),
            valid.replace(a,"not-an-alias"),"x".repeat(129),valid.replace(':','\n'))){
            assertNull(value,AwareLinkSecurity.parse(value.toByteArray()))
        }
        assertNotNull(AwareLinkSecurity.parse(valid.toByteArray()))
    }
    @Test fun retainedAwarePeerCanStartAfterDelayedCredentials(){
        val attempts=AwarePeerAttempts<String>(a);attempts.observe(b,"session-1/peer-5")
        assertTrue(attempts.due(0){false}.isEmpty())
        assertEquals(listOf(b to "session-1/peer-5"),attempts.due(60000){true})
        attempts.attempted(b,60000)
        assertTrue(attempts.due(64999){true}.isEmpty());assertEquals(1,attempts.due(65000){true}.size)
    }
    @Test fun duplicateDiscoveryPreservesBackoffButNewSessionRestartsIt(){
        val attempts=AwarePeerAttempts<String>(a);attempts.observe(b,"one");attempts.attempted(b,100)
        attempts.observe(b,"one");assertTrue(attempts.due(101){true}.isEmpty())
        attempts.observe(b,"two");assertEquals(listOf(b to "two"),attempts.due(101){true})
        attempts.forget("one");assertEquals("two",attempts.value(b))
        attempts.forget("two");assertNull(attempts.value(b))
    }
    @Test fun awareRetriesAndPeerRetentionAreBounded(){
        val attempts=AwarePeerAttempts<Int>(a)
        for(i in 1..100)attempts.observe("900000000000%04x".format(i),i)
        assertEquals(8,attempts.due(0){true}.size);assertNull(attempts.value("9000000000000064"))
        var now=0L
        for(wait in listOf(5000L,10000L,20000L,40000L,300000L)){
            assertTrue(attempts.due(now){it=="9000000000000001"}.isNotEmpty())
            attempts.attempted("9000000000000001",now)
            assertTrue(attempts.due(now+wait-1){it=="9000000000000001"}.isEmpty());now+=wait
        }
        assertTrue(attempts.due(now){it=="9000000000000001"}.isNotEmpty())
        attempts.clear();assertTrue(attempts.due(now){true}.isEmpty())
    }
    @Test fun compatibilityWindowIsShortForegroundOnlyWithCooldown(){
        val policy=BleDiscoveryPolicy(30000)
        assertFalse(policy.compatibility(29999,true));assertTrue(policy.compatibility(30000,true))
        assertTrue(policy.compatibility(49999,true));assertFalse(policy.compatibility(50000,true))
        assertFalse(policy.compatibility(329999,true));assertTrue(policy.compatibility(330000,true))
        assertFalse(policy.compatibility(330001,false));assertFalse(policy.compatibility(330002,true))
    }
    @Test fun appMatchStopsCompatibilityAndBackgroundNeverStartsIt(){
        val policy=BleDiscoveryPolicy(0)
        assertFalse(policy.compatibility(0,false));assertFalse(policy.compatibility(100000,false))
        assertFalse(policy.compatibility(129999,true));assertTrue(policy.compatibility(130000,true))
        policy.matched(130100);assertFalse(policy.compatibility(130101,true))
        assertFalse(policy.compatibility(430099,true));assertTrue(policy.compatibility(430100,true))
    }
    @Test fun diagnosticMetadataAndPeerDetailsExcludeSensitiveFields(){
        RadioDiagnostics.clear()
        RadioDiagnostics.state("environment",mapOf("model" to "Synthetic phone","appVersion" to "0.1.33",
            "token" to "secret-token","latitude" to 51.0,"serial" to "secret-serial"))
        val output=RadioDiagnostics.export(mapOf("token" to "secret-token",
            "peers" to listOf(mapOf("id" to "random-alias","name" to "secret-person","latitude" to 51.0)),
            "markers" to listOf(mapOf("peer" to "random-alias","longitude" to 7.0))))
        for(value in listOf("secret-","latitude","longitude","serial","token","name"))assertFalse(value,output.contains(value))
        assertEquals("Synthetic phone",JSONObject(output).getJSONObject("metadata").getJSONObject("environment").getString("model"))
        RadioDiagnostics.clear()
    }
    @Test fun repeatedGpsFixesPreserveRareFailuresAndBufferStaysBounded(){
        RadioDiagnostics.clear();RadioDiagnostics.event("aware","network_request_failed",reason="IllegalArgumentException")
        repeat(400){RadioDiagnostics.event("gps","fix_usable")}
        assertEquals(2,JSONObject(RadioDiagnostics.export(emptyMap())).getJSONArray("events").length())
        RadioDiagnostics.event("gps","fix_inaccurate")
        assertEquals(3,JSONObject(RadioDiagnostics.export(emptyMap())).getJSONArray("events").length())
        repeat(400){RadioDiagnostics.event("bluetooth","gatt_connect_requested")}
        assertEquals(300,JSONObject(RadioDiagnostics.export(emptyMap())).getJSONArray("events").length())
        RadioDiagnostics.clear()
    }
    @Test fun credentialFailureOmitsExceptionMessages(){
        val error=IllegalArgumentException("secret bearer token and contact data")
        assertEquals("IllegalArgumentException",RadioCredentialFailure.reason(error))
        try{credentialStep("certificate_key_binding"){throw error};fail("must propagate")}
        catch(failure:RadioCredentialFailure){
            assertEquals("certificate_key_binding_IllegalArgumentException",RadioCredentialFailure.reason(failure))
            assertFalse(RadioCredentialFailure.reason(failure).contains("secret"))
        }
    }
}
