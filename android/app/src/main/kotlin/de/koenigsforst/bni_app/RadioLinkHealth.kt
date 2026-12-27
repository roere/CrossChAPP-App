package de.koenigsforst.bni_app

/** Bounded, account-local retry history. A brief success does not erase a flapping path. */
internal class RadioLinkHealth(private val now:()->Long) {
    private data class State(var failures:Int,var retryAt:Long,var touched:Long,var stableSince:Long?=null)
    private val states=linkedMapOf<Pair<String,String>,State>()
    @Synchronized fun canAttempt(channel:String,peer:String):Boolean {
        prune();return now()>=(states[channel to peer]?.retryAt?:Long.MIN_VALUE)
    }
    @Synchronized fun failed(channel:String,peer:String,contactPending:Boolean=false) {
        prune();val time=now();val key=channel to peer
        val failures=((states[key]?.failures?:0)+1).coerceAtMost(6)
        val delay=if(contactPending)when(failures){1->2000000000L;2->5000000000L;else->10000000000L}
            else (2000000000L shl (failures-1)).coerceAtMost(45000000000L)
        states.remove(key)
        if(states.size>=256)states.remove(states.keys.first())
        states[key]=State(failures,time+delay,time)
    }
    @Synchronized fun responsive(channel:String,peer:String) {
        prune();val key=channel to peer;val state=states[key]?:return
        val time=now();state.touched=time
        val since=state.stableSince
        if(since==null)state.stableSince=time
        else if(time-since>=30000000000L)states.remove(key)
    }
    @Synchronized fun clear(){states.clear()}
    private fun prune(){val time=now();states.entries.removeAll{time-it.value.touched>=300000000000L}}
}
