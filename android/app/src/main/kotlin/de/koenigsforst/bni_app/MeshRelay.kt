package de.koenigsforst.bni_app

import org.json.JSONObject
import java.util.UUID

/** Bounded, volatile forwarding of opaque end-to-end TLS records. Never receives profiles or GPS.
 * Transport encryption is owned by LocalRadioExchange, independently of relay participation. */
internal class MeshRelay(private val own:String,private val neighbors:()->Set<String>,
    private val send:(String,JSONObject)->Unit,private val discovered:(String)->Unit,
    private val delivered:(String,String,Int,ByteArray)->Unit,
    private val now:()->Long=System::nanoTime,private val failed:(String)->Unit={}) {
    private val seen=linkedMapOf<String,Long>()
    private val routes=linkedMapOf<String,Long>()
    private data class Pending(val packet:JSONObject,val created:Long,var sent:Long)
    private val pending=linkedMapOf<String,Pending>()
    private var lastAnnouncement=Long.MIN_VALUE
    @Synchronized fun tick() {
        prune()
        val current=now()
        val expired=pending.filterValues {current-it.created>=30000000000L}.keys.toList()
        expired.forEach {key->pending.remove(key)?.let{failed(it.packet.getString("stream"))}}
        pending.values.filter {current-it.sent>=1000000000L}.take(16).forEach {
            it.sent=current
            val retry=JSONObject(it.packet.toString()).put("id",UUID.randomUUID().toString().replace("-",""))
            remember(retry.getString("id"));broadcast(retry,null)
        }
        if(lastAnnouncement==Long.MIN_VALUE || now()-lastAnnouncement>=15000000000L) {
            lastAnnouncement=now();val packet=base("announce").put("origin",own)
            remember(packet.getString("id"));broadcast(packet,null)
        }
    }
    @Synchronized fun transmit(destination:String,stream:String,sequence:Int,bytes:ByteArray) {
        require(node(destination) && destination!=own && stream.matches(Regex("[a-f0-9]{32}")) && sequence>=0 && bytes.size in 1..4096)
        val packet=base("data").put("origin",own).put("destination",destination).put("stream",stream)
            .put("sequence",sequence).put("bytes",org.bouncycastle.util.encoders.Base64.toBase64String(bytes))
        require(pending.size<256)
        pending["$stream:$sequence"]=Pending(packet,now(),now())
        remember(packet.getString("id"));broadcast(packet,null)
    }
    @Synchronized fun receive(ingress:String,packet:JSONObject) {
        prune()
        if(ingress !in neighbors() || packet.toString().length>8192)return
        val id=packet.optString("id");val origin=packet.optString("origin");val hops=packet.optInt("hops",-1)
        if(packet.optInt("version")!=1 || !id.matches(Regex("[a-f0-9]{32}")) || !node(origin) || origin==own || hops !in 0..3 || seen.containsKey(id))return
        val kind=packet.optString("kind")
        if(kind !in setOf("announce","data","ack"))return
        if(kind=="data" || kind=="ack") {
            val destination=packet.optString("destination");val stream=packet.optString("stream");val sequence=packet.optLong("sequence",-1)
            if(!node(destination) || !stream.matches(Regex("[a-f0-9]{32}")) || sequence !in 0..Int.MAX_VALUE.toLong())return
            remember(id)
            if(kind=="ack") {
                if(destination==own){val key="$stream:$sequence";if(pending[key]?.packet?.optString("destination")==origin)pending.remove(key);return}
            }else {
                val bytes=runCatching{org.bouncycastle.util.encoders.Base64.decode(packet.getString("bytes"))}.getOrNull()?:return
                if(bytes.size !in 1..4096)return
                if(destination==own){
                    delivered(origin,stream,sequence.toInt(),bytes)
                    val ack=base("ack").put("origin",own).put("destination",origin).put("stream",stream).put("sequence",sequence)
                    remember(ack.getString("id"));broadcast(ack,null);return
                }
            }
        }else {
            remember(id)
            if(routes.containsKey(origin) || routes.size<100){routes[origin]=now();discovered(origin)}
        }
        if(hops<3)broadcast(JSONObject(packet.toString()).put("hops",hops+1),ingress)
    }
    @Synchronized fun clear(){seen.clear();routes.clear();pending.clear();lastAnnouncement=Long.MIN_VALUE}
    private fun base(kind:String)=JSONObject().put("type","mesh").put("version",1).put("kind",kind)
        .put("id",UUID.randomUUID().toString().replace("-","")).put("hops",0)
    private fun node(id:String)=id.matches(Regex("[a-f0-9]{16}"))
    private fun remember(id:String){if(seen.size>=2048)seen.remove(seen.keys.first());seen[id]=now()}
    private fun prune(){val current=now();seen.entries.removeAll{current-it.value>60000000000L};routes.entries.removeAll{current-it.value>45000000000L}}
    private fun broadcast(packet:JSONObject,except:String?){neighbors().filter{it!=except}.take(16).forEach {runCatching{send(it,packet)}}}
}

/** Reorders the bounded records of a virtual byte stream when paths arrive at different times. */
internal class MeshReceiveWindow(private val deliver:(ByteArray)->Unit) {
    private var next=0
    private val waiting=sortedMapOf<Int,ByteArray>()
    @Synchronized fun receive(sequence:Int,bytes:ByteArray) {
        require(sequence>=0 && bytes.size in 1..4096)
        if(sequence<next)return
        if(waiting.containsKey(sequence))return
        require(sequence-next<=128 && waiting.size<128)
        waiting.putIfAbsent(sequence,bytes.copyOf())
        while(true){val data=waiting.remove(next)?:break;next++;deliver(data)}
    }
}
