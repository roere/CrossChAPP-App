package de.koenigsforst.bni_app

/** RAM only. A radio alias is not successful until the encrypted contact write returned.
 * Forgotten/rotated aliases always need a fresh confirmation, even for known members. */
internal class ContactFirstPolicy(private val now:()->Long) {
    private data class Contact(val first:Long,var seen:Long,var saved:Boolean=false)
    private val contacts=linkedMapOf<String,Contact>()
    private val failures=linkedMapOf<Pair<String,String>,Int>()
    @Synchronized fun observed(id:String) {
        prune();val time=now();contacts[id]?.let{it.seen=time;return}
        if(contacts.size>=100){val old=contacts.entries.firstOrNull{it.value.saved}?.key?:contacts.minByOrNull{it.value.seen}?.key;old?.let(contacts::remove)}
        contacts[id]=Contact(time,time)
    }
    @Synchronized fun saved(id:String){
        observed(id)
        contacts[id]?.let{if(!it.saved)failures.keys.removeAll{key->key.second==id};it.saved=true}
    }
    @Synchronized fun pending(id:String):Boolean {prune();return contacts[id]?.saved!=true}
    @Synchronized fun pendingAny():Boolean {prune();return contacts.values.any{!it.saved}}
    @Synchronized fun elapsed(id:String)=(now()-(contacts[id]?.first?:now())).coerceIn(0,120000).toInt()
    @Synchronized fun failed(channel:String,id:String){val key=channel to id;failures[key]=((failures[key]?:0)+1).coerceAtMost(3)}
    @Synchronized fun retryMillis(channel:String,id:String):Long =
        if(!pending(id))when(failures[channel to id]?:1){0,1->30000L;2->60000L;else->120000L}
        else when(failures[channel to id]?:1){1->2000L;2->5000L;else->10000L}
    @Synchronized fun clear(){contacts.clear();failures.clear()}
    private fun prune(){
        val time=now();contacts.entries.removeAll{time-it.value.seen>=120000L}
        failures.keys.removeAll{it.second !in contacts}
    }
}
