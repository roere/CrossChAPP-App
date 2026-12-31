package de.koenigsforst.bni_app

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class MemberSearchPolicyTest {
    private fun presence(owned: Boolean = true): JSONObject {
        val caps = JSONObject().put("can_search",true).put("can_publish",true)
            .put("publication_block_reason",JSONObject.NULL).put("radius_values_m",JSONArray(listOf(500,1000,5000)))
        mapOf("default_radius_m" to 1000,"maximum_radius_m" to 5000,"minimum_publish_interval_s" to 30,
            "search_interval_s" to 30,"presence_ttl_s" to 120,"maximum_fix_age_s" to 60,
            "maximum_future_skew_s" to 10,"maximum_accuracy_m" to 100,"maximum_members" to 500,
            "maximum_search_response_bytes" to 1048576,"search_context_ttl_s" to 60,
            "maximum_request_body_bytes" to 4096,"client_timeout_s" to 10).forEach { (key,value) -> caps.put(key,value) }
        return JSONObject().put("ok",true).put("schema_version",2).put("generated_at","2026-12-15T08:00:00.123456Z")
            .put("visible",owned).put("owns_lease",owned).put("control_version","control_v1")
            .put("lease_id",if (owned) "lease_v1" else JSONObject.NULL)
            .put("expires_at",if (owned) "2026-12-15T08:02:00.123456Z" else JSONObject.NULL).put("capabilities",caps)
    }
    @Test fun leaseUsesRequestStartRatherThanWallClockOrLateResponse() {
        val parsed = PresenceWire.parse(presence(),1000,2000)
        assertTrue(parsed.owned); assertEquals(120000001000L,parsed.deadlineNanos)
        assertEquals("control_v1",parsed.control)
    }
    @Test fun invalidLeaseAndInconsistentOwnershipFailClosed() {
        for (json in listOf(presence().put("expires_at","2026-12-15T08:02:01.123456Z"),
            presence().put("visible",false),presence().put("control_version","bad/token"),
            presence(false).put("lease_id","stale"))) {
            try { PresenceWire.parse(json,1000,2000); fail("Invalid lease accepted") } catch (_: IllegalArgumentException) { }
        }
    }
    @Test fun capabilityChangesAndUnexpectedFieldsAreRejected() {
        val wrong = presence().also { it.getJSONObject("capabilities").put("maximum_accuracy_m",1000) }
        for (json in listOf(wrong,presence().put("new_field",true))) {
            try { PresenceWire.parse(json,1000,2000); fail("Invalid contract accepted") } catch (_: IllegalArgumentException) { }
        }
    }
    @Test fun staleInaccurateOrInvalidFixCannotBePublished() {
        assertTrue(PresenceWire.freshFix(50.0,7.0,100.0,60000000000))
        assertFalse(PresenceWire.freshFix(50.0,7.0,100.1,100))
        assertFalse(PresenceWire.freshFix(50.0,7.0,10.0,60000000001))
        assertFalse(PresenceWire.freshFix(50.0,7.0,10.0,-1))
        assertFalse(PresenceWire.freshFix(Double.NaN,7.0,10.0,100))
    }
    @Test fun calendarAndPrecisionAreStrict() {
        assertEquals("2026-12-15T08:00:00.123000Z",PresenceWire.wireTime(PresenceWire.utc("2026-12-15T08:00:00.123456Z")))
        for (time in listOf("2026-12-15T08:00:00Z","2026-12-32T08:00:00.000000Z","2026-12-15T08:00:00.000Z")) {
            try { PresenceWire.utc(time); fail("Invalid timestamp accepted") } catch (_: Exception) { }
        }
    }
    @Test fun betaRequiresExplicitCurrentPolicyWhileSavedOptOutAndMalformedValuesStayOff() {
        assertFalse(SearchChoices.parse(JSONObject()).any)
        assertFalse(SearchChoices().betaTest)
        assertFalse(SearchChoices.fresh().betaTest)
        assertFalse(SearchChoices.parse(JSONObject()).betaTest)
        assertFalse(SearchChoices.parse(JSONObject().put("betaTest",true)).betaTest)
        assertFalse(SearchChoices.parse(JSONObject().put("betaTest",false)).betaTest)
        assertFalse(SearchChoices.forAccount(null,"1001").betaTest)
        assertFalse(SearchChoices.parse(JSONObject().put("betaTest","true")).betaTest)
        val beta = SearchChoices(betaTest=true,betaConsentVersion=PrivacyAcknowledgement.POLICY_ID)
        assertEquals(beta,SearchChoices.parse(beta.json()))
        assertFalse(beta.any)
        assertFalse(SearchChoices.parse(JSONObject().put("server","true")).any)
        val original = SearchChoices(true,true,false)
        assertEquals(original,SearchChoices.parse(original.json()))
    }
    @Test fun accountAndTokenBindingCannotCrossSessions() {
        assertTrue(SearchSession.validAccount("1001")); assertFalse(SearchSession.validAccount("../1001"))
        assertNotEquals(SearchSession("1001","a".repeat(64)).fingerprint,SearchSession("1001","b".repeat(64)).fingerprint)
    }
}
