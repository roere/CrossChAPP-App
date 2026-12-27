package de.koenigsforst.bni_app

/** Prefer an existing LAN, then direct NAN, then BLE. Optional transports remain fallbacks.
 * Parallel mode bypasses selection; discovery stays available for recovery in automatic mode. */
internal object RadioTransportPolicy {
    fun rank(channel:String)=when(channel){"lan"->0;"aware"->1;"bluetooth"->2;"google"->3;"wifi"->4;"mesh"->5;else->100}
}

/** Discovery is shared by all people. A saved contact must never hide the next passer-by. */
internal object AutomaticScanPolicy {
    @Suppress("UNUSED_PARAMETER")
    fun rest(strategy:String,responsive:Set<String>,elapsedMillis:Long)=false
}
