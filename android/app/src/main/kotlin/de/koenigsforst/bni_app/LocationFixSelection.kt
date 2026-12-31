package de.koenigsforst.bni_app

import android.location.Location

/** Use the same quality rule for live callbacks and cached provider fixes.
 * A coarse/newer fix must not evict a still usable fix. Never refresh its age. */
internal object LocationFixSelection {
    fun usable(value:Location,nowNanos:Long):Boolean = value.hasAccuracy() &&
        PresenceWire.freshFix(value.latitude,value.longitude,value.accuracy.toDouble(),nowNanos-value.elapsedRealtimeNanos)

    fun accepts(previous:Location?,candidate:Location,nowNanos:Long):Boolean {
        val valid=usable(candidate,nowNanos)
        val oldValid=previous?.let{usable(it,nowNanos)}?:false
        if(valid!=oldValid)return valid
        return previous==null || candidate.elapsedRealtimeNanos>previous.elapsedRealtimeNanos
    }
}
