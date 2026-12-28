package de.koenigsforst.bni_app

import android.os.SystemClock
import org.json.JSONArray
import org.json.JSONObject

/** Bounded RAM only. No tokens, contact fields, MAC addresses or coordinate history. */
internal object RadioDiagnostics {
    internal var clock:()->Long=SystemClock::elapsedRealtime
    private val events=ArrayDeque<Map<String,Any>>()
    private val repeated=linkedMapOf<String,Pair<String,Long>>()
    private val states=linkedMapOf<String,Map<String,Any>>()
    private val stateKeys=setOf("scanRunning","scanWanted","advertising","scanMode","scanResults","appMatches","batchResults",
        "credentialReady","credentialRemainingMinutes","credentialRefreshing","appVersion","appBuild","manufacturer","model","sdk",
        "uiVisible","interactive","bleFeature","awareFeature","wifiDirectFeature","blePermission","wifiPermission","locationPermission",
        "bluetoothEnabled","wifiEnabled","available","server","wifi","bluetooth","lan","aware","mesh","google","strategy","advertiseMode")
    @Synchronized fun state(group:String,values:Map<String,Any?>){
        require(group in setOf("bluetooth","identity","environment","settings"))
        states[group]=values.filterKeys{it in stateKeys}.mapNotNull{(key,value)->
            when(value){is Boolean,is Number->key to value;is String->key to value.take(100);else->null}
        }.toMap()
    }
    @Synchronized fun event(channel:String,stage:String,peer:String="",reason:String="",connection:RadioConnectionDiagnostic?=null,duration:Int=0,raw:List<Int>?=null) {
        require(channel in setOf("wifi","bluetooth","lan","aware","google","mesh","server","gps","identity","profile"))
        val now=clock()
        BetaDiagnostics.offer(channel,stage,peer,reason,duration=duration,connection=connection,raw=raw)
        // Preserve changes immediately, but retain room for rare connection failures.
        if(channel=="gps" || stage in setOf("waiting_identity","waiting_initiator","strategy_wait","certificate_unavailable","certificate_refresh_failed","cache_missing","control_rejected")){
            val key="$channel:${if(channel=="gps")"fix" else stage}:$peer"
            val signature="$stage:$reason"
            val previous=repeated[key]
            if(previous?.first==signature && now-previous.second<60000)return
            if(repeated.size>=128 && !repeated.containsKey(key))repeated.remove(repeated.keys.first())
            repeated[key]=signature to now
        }
        if(events.size>=300)events.removeFirst()
        events.addLast(mapOf("elapsed_ms" to now,"channel" to channel,
            "stage" to stage,"peer" to peer.takeLast(8),"reason" to reason.take(64))+
            (connection?.let{mapOf("connection" to it.local(),"duration_ms" to duration)}?:emptyMap()))
    }
    @Synchronized fun clear(){events.clear();repeated.clear();states.clear()}
    @Synchronized fun export(snapshot:Map<String,Any?>):String=JSONObject().put("schema_version",1)
        .put("elapsed_ms",clock()).put("metadata",JSONObject(states.mapValues{JSONObject(it.value)})).put("events",JSONArray(events.map { JSONObject(it) }))
        .put("runtime",JSONObject(snapshot.filterKeys { it in setOf("running","serverRunning","wifiStatus","bluetoothStatus","lanStatus","awareStatus","googleStatus","meshStatus","authFailure","error","foreground") }))
        .put("markers",JSONArray((snapshot["markers"] as? List<*>)?.take(500)?.filterIsInstance<Map<*,*>>()?.map { marker ->
            JSONObject(marker.filterKeys { it in setOf("peer","channels","measurementAgeMs","expiresInMs","accuracy") })
        }?:emptyList<JSONObject>()))
        .put("peers",JSONArray((snapshot["peers"] as? List<*>)?.take(100)?.filterIsInstance<Map<*,*>>()?.map { peer ->
            JSONObject(peer.filterKeys { it in setOf("id","channels","status","seenAgeMs","gpsAgeMs","accuracy","connectionAgeMs") })
        }?:emptyList<JSONObject>())).toString(2)
}
