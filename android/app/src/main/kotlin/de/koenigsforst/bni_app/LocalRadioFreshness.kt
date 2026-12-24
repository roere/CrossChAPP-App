package de.koenigsforst.bni_app

/** Conservative request-bound lifetime; queued/replayed replies cannot refresh old coordinates. */
internal object LocalRadioFreshness {
    fun deadline(requestStarted:Long,received:Long,reportedAgeMs:Long):Long {
        require(requestStarted>=0 && received>=requestStarted && received-requestStarted<=10000000000L)
        require(reportedAgeMs in 0..60000)
        val deadline=requestStarted+60000000000L-reportedAgeMs*1000000L
        require(deadline>received)
        return deadline
    }
}
