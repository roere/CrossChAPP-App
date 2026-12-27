package de.koenigsforst.bni_app

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class EncounterJournalTest {
    private val start = 1800000000000L
    private fun state() = JSONObject().put("account", "one").put("enabled", false).put("entries", JSONObject())
    private fun config(enabled: Boolean = true, days: Int = 10, maximum: Int = 1000) = JSONObject()
        .put("retention_days", days).put("repeat_after_absence_minutes", 10).put("maximum_people", maximum).put("enabled", enabled)
    private fun person(id: String = "a".repeat(64), peer: String = "b".repeat(64)) = JSONObject()
        .put("memberId",id).put("peerId",peer).put("name","Synthetic person").put("chapterId","12345").put("chapterName","Synthetic chapter")
    private fun observe(s: JSONObject, now: Long, vararg people: JSONObject) = EncounterJournal.apply(s,"observe",JSONObject().put("people",JSONArray(people.toList())),now)
    private fun entry(s: JSONObject) = s.getJSONObject("entries").let { it.getJSONObject(it.keys().next()) }
    @Test fun continuousPresenceDoesNotInflateBadgeAndStaleAcknowledgementCannotConsumeRepeat() {
        val s=state();EncounterJournal.apply(s,"configure",config(),start)
        observe(s,start,person(),person());val first=entry(s).getLong("metAt")
        val ack=JSONObject().put("entries",JSONArray().put(JSONObject().put("key",entry(s).getString("key")).put("metAt",first)))
        EncounterJournal.apply(s,"ack",ack,start)
        for (i in 1..30) observe(s,start+i*60000L,person())
        assertEquals(1,s.getJSONObject("entries").length());assertEquals(first,entry(s).getLong("metAt"));assertEquals(first,entry(s).getLong("seenAt"))
        observe(s,start+40*60000L,person());assertEquals(start+40*60000L,entry(s).getLong("metAt"))
        EncounterJournal.apply(s,"ack",ack,start+40*60000L);assertEquals(first,entry(s).getLong("seenAt"))
        assertFalse(s.toString().contains("latitude"));assertFalse(s.toString().contains("token"))
    }
    @Test fun canonicalMemberDeduplicatesAcrossChangedPeerAndOnlyLatestMeetingSurvives() {
        val s=state();EncounterJournal.apply(s,"configure",config(),start)
        observe(s,start,person());observe(s,start+600000,person(peer="c".repeat(64)))
        assertEquals(1,s.getJSONObject("entries").length());assertEquals("c".repeat(64),entry(s).getString("peerId"))
        assertEquals(start+600000,entry(s).getLong("metAt"))
    }
    @Test fun retentionAndGrantWithdrawalRemoveContactsEvenIfThereAreNoNewDiscoveries() {
        val s=state();EncounterJournal.apply(s,"configure",config(),start);observe(s,start,person())
        EncounterJournal.apply(s,"read",JSONObject(),start+11*86400000L);assertEquals(0,s.getJSONObject("entries").length())
        observe(s,start+11*86400000L,person());EncounterJournal.apply(s,"configure",config(false),start+11*86400000L)
        observe(s,start+11*86400000L,person());assertEquals(0,s.getJSONObject("entries").length())
    }
    @Test fun capacityIsBoundedAndUnknownDevicesCannotBecomePeople() {
        val s=state();EncounterJournal.apply(s,"configure",config(maximum=2),start)
        for(i in 0..4) observe(s,start+i*60000L,person(id="person$i",peer=("a".repeat(63)+i)))
        assertEquals(2,s.getJSONObject("entries").length())
        observe(s,start+400000,JSONObject().put("name","Unassigned radio"));assertEquals(2,s.getJSONObject("entries").length())
    }
    @Test fun profilesMustMatchTheAuthenticatedIdentityAndClearRemovesAllContactMaterial() {
        val s=state();EncounterJournal.apply(s,"configure",config(),start);observe(s,start,person())
        val key=entry(s).getString("key")
        EncounterJournal.apply(s,"profile",JSONObject().put("key",key).put("profile",JSONObject().put("id","wrong").put("phone","synthetic")),start)
        assertFalse(entry(s).has("profile"))
        EncounterJournal.apply(s,"profile",JSONObject().put("key",key).put("profile",JSONObject().put("id","a".repeat(64)).put("phone","synthetic")),start)
        assertTrue(entry(s).has("profile"))
        EncounterJournal.apply(s,"clear",JSONObject(),start);assertEquals(0,s.getJSONObject("entries").length())
    }
    @Test fun invalidConfigurationAndFutureDatedRowsCannotExtendRetention() {
        val s=state()
        try { EncounterJournal.apply(s,"configure",config(days=0),start);fail() } catch(_:IllegalArgumentException) {}
        EncounterJournal.apply(s,"configure",config(),start);observe(s,start,person())
        EncounterJournal.apply(s,"read",JSONObject(),start-60000);assertEquals(0,s.getJSONObject("entries").length())
    }
    private fun contact(s:JSONObject,at:Long,written:Long=at)=EncounterJournal.apply(s,"contact",JSONObject().put("person",person()).put("observedAt",at),written)
    @Test fun ordinaryAccountGetsOnlyATechnicalReceiptWithoutNamesOrHistory(){
        val s=state();EncounterJournal.apply(s,"configure",config(false),start);contact(s,start)
        assertEquals(0,s.getJSONObject("entries").length())
        val receipt=s.getJSONObject("contactReceipts").getJSONObject("a".repeat(64))
        assertEquals(setOf("metAt","lastSeen"),receipt.keys().asSequence().toSet())
        assertFalse(s.toString().contains("Synthetic"));assertFalse(s.toString().contains("latitude"))
    }
    @Test fun savedReceiptAndGrantedHistoryHaveTheActualEncounterTime(){
        val s=state();EncounterJournal.apply(s,"configure",config(),start);contact(s,start,start+20000)
        assertEquals(start,entry(s).getLong("metAt"))
        assertEquals(start,s.getJSONObject("contactReceipts").getJSONObject("a".repeat(64)).getLong("lastSeen"))
        contact(s,start+30000,start+40000);assertEquals(start,entry(s).getLong("metAt"))
        contact(s,start+630000);assertEquals(start+630000,entry(s).getLong("metAt"))
    }
    @Test fun delayedOldWriteCannotMoveANewerEncounterBackwards(){
        val s=state();EncounterJournal.apply(s,"configure",config(),start)
        contact(s,start);contact(s,start+700000);contact(s,start+1000,start+700001)
        assertEquals(start+700000,entry(s).getLong("metAt"))
        assertEquals(start+700000,s.getJSONObject("contactReceipts").getJSONObject("a".repeat(64)).getLong("lastSeen"))
    }
    @Test fun technicalReceiptsExpireAndLogoutClearsThemIndependentlyOfHistoryGrant(){
        val s=state();EncounterJournal.apply(s,"configure",config(false),start);contact(s,start)
        EncounterJournal.apply(s,"read",JSONObject(),start+86400001);assertEquals(0,s.getJSONObject("contactReceipts").length())
        contact(s,start+86400001);EncounterJournal.apply(s,"clear",JSONObject(),start+86400002)
        assertEquals(0,s.getJSONObject("contactReceipts").length())
    }

}
