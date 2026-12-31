package de.koenigsforst.bni_app
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class PrivacyAcknowledgementTest {
    private fun receipt()=JSONObject().put("account_id","1001").put("policy_id",PrivacyAcknowledgement.POLICY_ID)
        .put("language","de").put("document_sha256","a".repeat(64)).put("purpose","notice").put("enabled",true).put("confirmed_at","2026-12-31T08:00:00Z")
    @Test fun acknowledgementNeverSubstitutesForAnExplicitBetaChoice(){
        assertTrue(PrivacyAcknowledgement.valid("1001",receipt()))
        assertFalse(SearchChoices.fresh().betaTest)
        assertFalse(SearchChoices.parse(JSONObject().put("betaTest",true)).betaTest)
        assertFalse(SearchChoices.parse(JSONObject()).betaTest)
        assertTrue(SearchChoices.parse(JSONObject().put("betaTest",true).put("betaConsentVersion",PrivacyAcknowledgement.POLICY_ID)).betaTest)
    }
    @Test fun invalidOrForeignReceiptsAreNotAccepted(){
        assertFalse(PrivacyAcknowledgement.valid("1002",receipt()))
        assertFalse(PrivacyAcknowledgement.valid("1001",null))
        for(field in listOf("account_id","policy_id","document_sha256","language","purpose","enabled","confirmed_at")){
            assertFalse(field,PrivacyAcknowledgement.valid("1001",receipt().put(field,if(field=="enabled")false else "invalid")))
        }
    }
    @Test fun explicitChoiceSurvivesOnlyItsCurrentPolicyVersion(){
        val selected=SearchChoices(betaTest=true,betaConsentVersion=PrivacyAcknowledgement.POLICY_ID)
        assertEquals(selected,SearchChoices.parse(selected.json()))
        assertFalse(SearchChoices.parse(selected.json().put("betaConsentVersion","older")).betaTest)
        assertFalse(SearchChoices.parse(selected.json().put("betaTest",false)).betaTest)
    }
}
