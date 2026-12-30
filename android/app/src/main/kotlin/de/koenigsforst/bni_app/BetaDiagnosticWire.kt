package de.koenigsforst.bni_app

import org.json.JSONArray
import org.json.JSONObject

/** Generated enum order matches assets/config/beta-diagnostics-schema.json. */
internal object BetaDiagnosticWire {
    val channels = listOf("wifi","bluetooth","lan","aware","google","mesh","server","gps","identity","profile","device")
    val events = listOf("authenticated","connecting","discovered","disconnected","transport_disconnected","connection_failed","write_timeout","write_rejected","indication_timeout","indication_rejected","gatt_connected","gatt_disconnected","gatt_connect_requested","gatt_mtu","gatt_services","gatt_indications","stream_failed","authentication_failed","response_timeout","gps_received","gps_unavailable","fix_usable","fix_inaccurate","scan_paused","scan_resumed","scan_failed","advertising_started","certificate_ready","certificate_refresh_failed","certificate_unavailable","open2_sent","attach_requested","attached","publish_started","subscribe_started","network_request_failed","profile_request","profile_request_received","profile_response_queued","profile_received","profile_timeout","profile_error","profile_parse","profile_loaded","profile_displayed","profile_discarded","profile_closed","identity_before","native_profile","public_fields","legacy_profile","identity_after_profile","contact_card","photo","identity_after_photo","public_projection","platform_error","invalid_data","identity_unavailable","unexpected_error","photo_received","photo_unavailable","context_position","context_lifecycle","context_session","context_permission","contact_authenticated","encounter_saved","encounter_save_failed","connection_started","power_sample","radio_state","scan_state","advertising_state","advertising_failed","signal_observed","location_listener","service_state","retry_decision","coverage_started","coverage_stopped","recording_gap","upload_rejected","endpoint_refreshed","app_usage_sample")
    val reasons = listOf("none","status_0","status_133","status_8","status_19","status_22","status_62","other_status","mtu_23","mtu_185","mtu_247","mtu_517","other_mtu","TimeoutException","IllegalStateException","IllegalArgumentException","SecurityException","IOException","ExecutionException","platform_error","invalid_data","identity_unavailable","unexpected_error","handshake_timeout","input_idle_timeout","engine_wrap_closed","engine_unwrap_closed","wrap_buffer_full","unwrap_buffer_full","network_buffer_full","send_queue_full","receive_queue_full","unauthenticated_message","invalid_transport_frame","invalid_application_frame","connection_closed","transport_write_failed","peer_validation_failed","application_receive_failed","tls_engine_failed","SSLException","CertificateException","InterruptedException","gatt_operation_pending","gatt_rx_missing","gatt_write_rejected","gatt_indication_rejected","gatt_write_timeout","gatt_indication_timeout")

    fun trace(consent:Boolean,own:String,remote:String?):String? = if(consent && own.matches(Regex("[a-f0-9]{32}")) && remote?.matches(Regex("[a-f0-9]{32}"))==true) minOf(own,remote) else null
    const val MAX_BYTES = 3584
    fun reason(value:String):Int {
        val mapped=when {
            value.isEmpty()->"none"
            value.matches(Regex("status_0_mtu_[0-9]+"))->value.substringAfter("status_0_").takeIf{it in reasons}?:"other_mtu"
            value.startsWith("status_")->value.takeIf{it in reasons}?:"other_status"
            else->value.takeIf{it in reasons}?:"unexpected_error"
        }
        return reasons.indexOf(mapped)
    }
}

/** Pure bounded reducer; only the native wrapper reads the encrypted vault. */
internal object BetaDiagnosticQueue {
    fun fresh(account:String,fingerprint:String,now:Long)=JSONObject().put("account",account).put("fingerprint",fingerprint)
        .put("device",java.util.UUID.randomUUID().toString().replace("-",""))
        .put("created",now).put("day",now/86400000L).put("count",0).put("queue",JSONArray())
        .put("configAt",0L).put("configVersion",BetaUploadPolicy.CONFIG_VERSION).put("serverEnabled",true).put("overlapVersion",1).put("started",JSONObject()).put("stateReports",0)
    fun owned(old:JSONObject?,account:String,fingerprint:String,now:Long):JSONObject {
        if(old==null||old.optString("account")!=account||old.optString("fingerprint")!=fingerprint||
            now<old.optLong("created")||now-old.optLong("created")>=14*86400000L)return fresh(account,fingerprint,now)
        if(old.optLong("day")!=now/86400000L){old.put("day",now/86400000L).put("count",0).put("stateReports",0)}
        if(old.optInt("configVersion")<BetaUploadPolicy.CONFIG_VERSION)old.put("configAt",0L).put("configVersion",BetaUploadPolicy.CONFIG_VERSION)
        val retained=JSONArray();val q=old.getJSONArray("queue")
        for(i in 0 until q.length()){val item=q.getJSONObject(i);val captured=item.getLong("captured_ms");if(captured<=now+300000L&&now-captured<=7*86400000L&&retained.length()<64)retained.put(item)}
        old.put("queue",retained)
        if(!old.has("overlapVersion")){
            val started=JSONObject();for(i in 0 until retained.length())started.put(retained.getJSONObject(i).getString("id"),true)
            old.put("started",started).put("overlapVersion",1)
        }
        val started=old.optJSONObject("started")?:JSONObject();val ids=(0 until retained.length()).map{retained.getJSONObject(it).getString("id")}.toSet()
        for(id in started.keys().asSequence().toList())if(id !in ids)started.remove(id)
        old.put("started",started);return old
    }
    fun offer(state:JSONObject,report:JSONObject,now:Long):Boolean {
        require(report.toString().toByteArray(Charsets.UTF_8).size<=BetaDiagnosticWire.MAX_BYTES)
        if(!BetaUploadPolicy.canQueue(state,report.optString("trigger"))||!state.optBoolean("serverEnabled",true))return false
        val signatures=report.optJSONArray("events")?.let{rows->(0 until rows.length()).mapNotNull{val e=rows.getJSONArray(it);val stage=BetaDiagnosticWire.events[e.getInt(2)];if(stage.contains("timeout")||stage.contains("failed")||stage in setOf("profile_error","platform_error","invalid_data","identity_unavailable","unexpected_error")) "${e.getInt(1)}:${e.getInt(2)}" else null}.distinct()}?:emptyList()
        val previous=state.optJSONObject("lastErrors")?:JSONObject()
        if(report.optString("trigger")=="error"&&signatures.isNotEmpty()&&signatures.all{now-previous.optLong(it,0L)<600000L})return false
        signatures.forEach{previous.put(it,now)};state.put("lastErrors",previous)
        val queue=state.getJSONArray("queue");if(queue.length()>=64)queue.remove(0)
        queue.put(report);state.put("count",state.getInt("count")+1)
        if(report.optString("trigger")=="state")state.put("stateReports",state.optInt("stateReports")+1)
        return true
    }
    /** Exact confirmed sequences, not a high-water mark: omitted snapshot gaps stay sendable. */
    fun confirmed(state:JSONObject,report:JSONObject,sequence:Int):Boolean {
        val ranges=state.optJSONObject("confirmed")?.optJSONArray(report.optString("run"))?:return false
        for(i in 0 until ranges.length()){val range=ranges.getJSONArray(i);if(sequence in range.getInt(0)..range.getInt(1))return true}
        return false
    }
    private fun pruneConfirmed(state:JSONObject,report:JSONObject):JSONObject {
        if(!report.optString("run").matches(Regex("[a-f0-9]{32}")))return report
        val rows=report.optJSONArray("events")?:return report;val retained=JSONArray()
        for(i in 0 until rows.length()){val row=rows.getJSONArray(i);if(!confirmed(state,report,row.getInt(7)))retained.put(row)}
        return JSONObject(report.toString()).put("events",retained)
    }
    /** Freeze the exact body before the first attempt. Retries reuse it, even after an APK update. */
    fun prepare(state:JSONObject):JSONObject? {
        val queue=state.getJSONArray("queue");if(queue.length()==0)return null
        val report=queue.getJSONObject(0);val id=report.getString("id")
        val started=state.optJSONObject("started")?:JSONObject().also{state.put("started",it)}
        if(started.optBoolean(id))return report
        val pruned=pruneConfirmed(state,report)
        if(pruned.getJSONArray("events").length()==0){ack(state,id);return null}
        queue.put(0,pruned);started.put(id,true);return pruned
    }
    fun ack(state:JSONObject,id:String){
        val old=state.getJSONArray("queue");val q=JSONArray()
        for(i in 0 until old.length()){
            val report=old.getJSONObject(i)
            if(report.getString("id")!=id){q.put(report);continue}
            val run=report.optString("run");if(!run.matches(Regex("[a-f0-9]{32}")))continue
            val all=state.optJSONObject("confirmed")?:JSONObject().also{state.put("confirmed",it)}
            val values=sortedSetOf<Int>();val previous=all.optJSONArray(run)?:JSONArray()
            val ranges=mutableListOf<Pair<Int,Int>>()
            for(j in 0 until previous.length()){val range=previous.getJSONArray(j);ranges.add(range.getInt(0) to range.getInt(1))}
            val rows=report.optJSONArray("events")?:JSONArray()
            for(j in 0 until rows.length())values.add(rows.getJSONArray(j).getInt(7))
            ranges.addAll(values.map{it to it});ranges.sortBy{it.first}
            val merged=mutableListOf<Pair<Int,Int>>()
            for(range in ranges){val last=merged.lastOrNull();if(last!=null&&range.first.toLong()<=last.second.toLong()+1)merged[merged.lastIndex]=last.first to maxOf(last.second,range.second) else merged.add(range)}
            all.remove(run);all.put(run,JSONArray(merged.takeLast(128).map{listOf(it.first,it.second)}))
            while(all.length()>32)all.remove(all.keys().next())
        }
        state.put("queue",q);state.optJSONObject("started")?.remove(id)
    }
    /** A permanent rejection is not an acknowledgement of its event sequences. */
    fun discard(state:JSONObject,id:String){
        val old=state.getJSONArray("queue");val retained=JSONArray()
        for(i in 0 until old.length()){val r=old.getJSONObject(i);if(r.getString("id")!=id)retained.put(r)}
        state.put("queue",retained);state.optJSONObject("started")?.remove(id)
    }
}

/** RAM-only lookup: simultaneous radios must never replace each other's trace. */
internal class BetaDiagnosticTraces {
    data class Trace(val id:String,var operation:Int=0)
    private val values=linkedMapOf<String,Trace>()
    private fun remember(key:String,value:Trace){values[key]=value;while(values.size>96)values.remove(values.keys.first())}
    fun connect(channel:String,alias:String,peer:String,id:String){val trace=Trace(id);remember("$channel:$alias",trace);remember("$channel:$peer",trace)}
    fun operation(channel:String,peer:String,operation:Int){val trace=find(channel,peer)?:return;trace.operation=operation;remember("profile:$peer",trace)}
    fun find(channel:String,peer:String):Trace?=values["$channel:$peer"]
    fun byId(id:String):Trace?=values.values.firstOrNull{it.id==id}
    fun clear(){values.clear()}
}
