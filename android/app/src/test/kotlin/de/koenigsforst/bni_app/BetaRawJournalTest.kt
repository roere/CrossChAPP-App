package de.koenigsforst.bni_app

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class BetaRawJournalTest {
    private val now=1800000000000L
    private fun record(seq:Int,time:Long=now,run:String="a".repeat(32))=BetaRawJournal.record(time,run,
        JSONObject().put("version","0.1.67").put("build",68),JSONArray(listOf(0,10,1,0,-1,0,0,seq,15,7,null,listOf(1))))
    private fun gap(reason:Int)=record(10000+reason)
    @Test fun serializationPreservesOriginalRawReadingsRunAndVersion(){
        val s=JSONObject();val r=record(1);BetaRawJournal.append(s,r,now,::gap)
        val loaded=BetaRawJournal.records(JSONObject(s.toString()),now,::gap).single()
        assertEquals(r.toString(),loaded.toString());assertEquals("0.1.67",loaded.getJSONObject(2).getString("version"))
        assertEquals(-60000L,BetaRawJournal.rowForReport(loaded,now+60000).getLong(0))
        assertEquals(0,loaded.getJSONArray(3).getInt(0))
    }
    @Test fun overflowIsBoundedAndLeavesAnExplicitRawGapMarker(){
        val s=JSONObject();repeat(BetaRawJournal.CAPACITY+5){BetaRawJournal.append(s,record(it),now,::gap)}
        val rows=BetaRawJournal.records(s,now,::gap)
        assertEquals(BetaRawJournal.CAPACITY+1,rows.size)
        assertTrue(rows.any{it.getJSONArray(3).getInt(7)==10001})
        assertFalse(rows.any{it.getJSONArray(3).getInt(7)==0})
    }
    @Test fun expiryIsVisibleAndDoesNotInventContinuousCoverage(){
        val s=JSONObject();BetaRawJournal.append(s,record(1,now-BetaRawJournal.MAX_AGE-1),now,::gap)
        val rows=BetaRawJournal.records(s,now,::gap)
        assertEquals(1,rows.size);assertEquals(10002,rows.single().getJSONArray(3).getInt(7))
    }
    @Test fun confirmedRemovalIsScopedToTheOriginalProcessRun(){
        val s=JSONObject();BetaRawJournal.append(s,record(1),now,::gap)
        BetaRawJournal.append(s,record(1,run="b".repeat(32)),now,::gap)
        BetaRawJournal.append(s,record(2),now,::gap)
        BetaRawJournal.remove(s,"a".repeat(32),setOf(1))
        val left=BetaRawJournal.records(s,now,::gap)
        assertEquals(2,left.size);assertTrue(left.any{it.getString(1)=="b".repeat(32)})
    }
    @Test fun permanentRejectionMarkerSurvivesPersistenceUntilIncluded(){
        val s=JSONObject();BetaRawJournal.markGap(s,3,gap(3))
        val restored=JSONObject(s.toString());assertEquals(1,BetaRawJournal.records(restored,now,::gap).size)
        BetaRawJournal.remove(restored,"a".repeat(32),setOf(10003))
        assertTrue(BetaRawJournal.records(restored,now,::gap).isEmpty())
    }
    @Test fun retryingAnAmbiguousLocalWriteDoesNotDuplicateRawEvents(){
        val s=JSONObject();val r=record(1)
        BetaRawJournal.append(s,r,now,::gap);BetaRawJournal.append(s,r,now,::gap)
        BetaRawJournal.markGap(s,6,gap(6))
        val all=BetaRawJournal.records(JSONObject(s.toString()),now,::gap)
        assertEquals(2,all.size);assertEquals(1,all.count{it.getJSONArray(3).getInt(7)==1})
        assertTrue(all.any{it.getJSONArray(3).getInt(7)==10006})
    }
}
