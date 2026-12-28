package de.koenigsforst.bni_app

import org.json.JSONArray
import org.json.JSONObject

/** Bounded raw transitions in the existing encrypted vault, not computed statistics.
 * Record: [wall-clock ms, original process run, original environment, original row].
 * The row's relative time is rewritten only when making a new, unstarted report.
 */
internal object BetaRawJournal {
    const val CAPACITY=256
    const val MAX_AGE=7*86400000L
    private const val JOURNAL="rawJournal"
    private const val GAPS="rawGaps"
    fun record(time:Long,run:String,environment:JSONObject,row:JSONArray)=JSONArray()
        .put(time).put(run).put(JSONObject(environment.toString())).put(JSONArray(row.toString()))
    private fun trim(state:JSONObject,now:Long,gap:(Int)->JSONArray):JSONArray {
        val source=state.optJSONArray(JOURNAL)?:JSONArray();val kept=JSONArray();var lost=false
        for(i in 0 until source.length()){
            val r=source.optJSONArray(i)
            if(r==null||r.length()!=4||r.optLong(0)>now+300000L||now-r.optLong(0)>MAX_AGE){lost=true;continue}
            kept.put(r)
        }
        state.put(JOURNAL,kept)
        if(lost)markGap(state,2,gap(2))
        return kept
    }
    fun markGap(state:JSONObject,reason:Int,record:JSONArray){
        require(reason in 0..6)
        val gaps=state.optJSONObject(GAPS)?:JSONObject().also{state.put(GAPS,it)}
        // A pending marker per cause makes incompleteness visible without an unbounded error loop.
        gaps.put(reason.toString(),record)
    }
    fun append(state:JSONObject,record:JSONArray,now:Long,gap:(Int)->JSONArray){
        val rows=trim(state,now,gap)
        for(i in 0 until rows.length()){
            val existing=rows.getJSONArray(i)
            if(existing.getString(1)==record.getString(1)&&existing.getJSONArray(3).getInt(7)==record.getJSONArray(3).getInt(7))return
        }
        if(rows.length()>=CAPACITY){rows.remove(0);markGap(state,1,gap(1))}
        rows.put(record)
    }
    fun records(state:JSONObject,now:Long,gap:(Int)->JSONArray):List<JSONArray>{
        val rows=trim(state,now,gap);val result=mutableListOf<JSONArray>()
        for(i in 0 until rows.length())result.add(rows.getJSONArray(i))
        val gaps=state.optJSONObject(GAPS)?:JSONObject()
        for(key in gaps.keys().asSequence().toList()){
            val r=gaps.optJSONArray(key)
            if(r==null||r.length()!=4||now-r.optLong(0)>MAX_AGE||r.optLong(0)>now+300000L)gaps.remove(key)
            else result.add(r)
        }
        return result.sortedBy{it.getLong(0)}
    }
    fun remove(state:JSONObject,run:String,sequences:Set<Int>){
        fun included(r:JSONArray)=r.getString(1)==run && r.getJSONArray(3).getInt(7) in sequences
        val rows=state.optJSONArray(JOURNAL)?:JSONArray();val retained=JSONArray()
        for(i in 0 until rows.length()){val r=rows.getJSONArray(i);if(!included(r))retained.put(r)}
        state.put(JOURNAL,retained)
        val gaps=state.optJSONObject(GAPS)?:return
        for(key in gaps.keys().asSequence().toList())if(included(gaps.getJSONArray(key)))gaps.remove(key)
    }
    fun rowForReport(record:JSONArray,capturedMs:Long):JSONArray =
        JSONArray(record.getJSONArray(3).toString()).put(0,record.getLong(0)-capturedMs)
}
