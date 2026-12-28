package de.koenigsforst.bni_app

/** Only advertising frequency changes. Discovery and transmit power remain intact.
 * Hold fast advertising after a new observation to avoid stop/start oscillation. */
internal class BleAdvertisingPowerPolicy {
    private var fastUntil=0L
    fun fast(now:Long,foreground:Boolean,pendingContact:Boolean):Boolean {
        if(foreground || pendingContact)fastUntil=now+60000L
        return foreground || pendingContact || now<fastUntil
    }
}

/** Slow GPS only after a minute of precise, recent, explicitly stationary fixes.
 * Missing/uncertain speed, movement, stale fixes and pending contacts stay fast. */
internal class LocationPowerPolicy(private val now:()->Long) {
    private var stationarySince:Long?=null
    private var measuredAt:Long?=null
    fun observe(fixMillis:Long,accurate:Boolean,speed:Double?,speedAccuracy:Double?) {
        val time=now();val age=time-fixMillis
        if(age !in 0..60000 || !accurate || speed==null || !speed.isFinite() ||
            speed<0 || speed>0.4 || speedAccuracy==null || !speedAccuracy.isFinite() || speedAccuracy !in 0.0..0.5) {
            clear();return
        }
        val previous=measuredAt
        if(previous==null || fixMillis-previous>45000)stationarySince=fixMillis
        if(previous==null || fixMillis>previous)measuredAt=fixMillis
    }
    fun intervalMillis(foreground:Boolean,pendingContact:Boolean):Long {
        val time=now();val measured=measuredAt;val since=stationarySince
        return if(!foreground && !pendingContact && measured!=null && since!=null &&
            time-measured in 0..45000 && time-since>=60000)30000L else 10000L
    }
    fun clear(){stationarySince=null;measuredAt=null}
}
