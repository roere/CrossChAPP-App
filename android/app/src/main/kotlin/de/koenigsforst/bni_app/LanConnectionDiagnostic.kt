package de.koenigsforst.bni_app

import java.io.IOException
import java.io.InterruptedIOException
import java.net.*

/** Fixed observations of a failed socket attempt; never exception messages or addresses. */
internal object LanConnectionDiagnostic {
    val phases=listOf("resolve","socket_create","socket_connect","attach")
    val errors=listOf("unknown","no_addresses","socket_timeout","connect_failed","no_route","socket_error",
        "unknown_host","security","invalid_state","invalid_argument","io","interrupted","other")
    fun errorCode(error:Exception?,addressCount:Int):Int = when {
        error==null && addressCount==0 -> 1
        error is SocketTimeoutException -> 2
        error is ConnectException -> 3
        error is NoRouteToHostException -> 4
        error is SocketException -> 5
        error is UnknownHostException -> 6
        error is SecurityException -> 7
        error is IllegalStateException -> 8
        error is IllegalArgumentException -> 9
        error is InterruptedIOException || error is InterruptedException -> 11
        error is IOException -> 10
        error!=null -> 12
        else -> 0
    }
    fun needsFreshEndpoint(phase:Int,error:Exception?):Boolean = phase==2 &&
        (error is ConnectException || error is NoRouteToHostException || error is SocketTimeoutException || error is SocketException)
    fun reason(error:Exception?):String = when(error) {
        is SecurityException -> "SecurityException"
        is IllegalStateException -> "IllegalStateException"
        is IllegalArgumentException -> "IllegalArgumentException"
        is InterruptedException -> "InterruptedException"
        is IOException, null -> "IOException"
        else -> "unexpected_error"
    }
    fun raw(phase:Int,error:Exception?,addressCount:Int,attempts:Int,errno:Int=0):List<Int> =
        listOf(phase.coerceIn(0,3),errorCode(error,addressCount),errno.coerceIn(0,4095),
            addressCount.coerceIn(0,100),attempts.coerceIn(0,100))
}
