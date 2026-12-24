package de.koenigsforst.bni_app

/** Prefer an existing LAN, then direct NAN, then BLE. Optional transports remain fallbacks.
 * Parallel mode bypasses selection; discovery stays available for recovery in automatic mode. */
internal object RadioTransportPolicy {
    fun rank(channel:String)=when(channel){"lan"->0;"aware"->1;"bluetooth"->2;"google"->3;"wifi"->4;"mesh"->5;else->100}
}

/** Rest only the BLE scanner for at most 30 s; advertising, GATT and data links remain. */
internal object AutomaticScanPolicy {
    fun rest(strategy:String,responsive:Set<String>,elapsedMillis:Long)=strategy=="automatic" &&
        responsive.any{it=="lan" || it=="aware"} && elapsedMillis/30000%2==1L
}
