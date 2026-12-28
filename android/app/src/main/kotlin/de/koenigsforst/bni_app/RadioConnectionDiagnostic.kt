package de.koenigsforst.bni_app

import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLEngineResult

/** Fixed, bounded metadata only. Never retains packets, exceptions or peer identifiers. */
internal data class RadioConnectionDiagnostic(
    val attempt:Int, val role:Int, val phase:Int, val handshakeState:Int,
    val idleMs:Int, val progressMs:Int, val txBytes:Int, val rxBytes:Int,
    val txFrames:Int, val rxFrames:Int, val inputQueue:Int, val outputQueue:Int,
    val networkBuffer:Int, val clearBuffer:Int, val cause:String="none",
) {
    fun wire()=listOf(attempt,role,phase,handshakeState,idleMs,progressMs,txBytes,rxBytes,
        txFrames,rxFrames,inputQueue,outputQueue,networkBuffer,clearBuffer,BetaDiagnosticWire.reason(cause))
    fun local():Map<String,Any> = names.zip(wire()).associate { (name,value)->name to when(name) {
        "role"->roles[value];"phase"->phases[value];"handshakeState"->handshakes[value];"cause"->cause;else->value
    }}
    companion object {
        private val attempts=AtomicInteger()
        fun nextAttempt()=attempts.updateAndGet{if(it==Int.MAX_VALUE)1 else it+1}
        val names=listOf("attempt","role","phase","handshakeState","idleMs","progressMs","txBytes","rxBytes",
            "txFrames","rxFrames","inputQueue","outputQueue","networkBuffer","clearBuffer","cause")
        val roles=listOf("acceptor","initiator")
        val phases=listOf("start","task","wrap","send","receive","unwrap","peer_ready","message","send_queue","receive_queue")
        val handshakes=listOf("NOT_HANDSHAKING","FINISHED","NEED_TASK","NEED_WRAP","NEED_UNWRAP","NEED_UNWRAP_AGAIN","UNKNOWN")
        fun handshake(value:SSLEngineResult.HandshakeStatus)=handshakes.indexOf(value.name).takeIf{it>=0}?:6
        fun cause(error:Exception)=when(error) {
            is javax.net.ssl.SSLException->"SSLException"
            is java.security.cert.CertificateException->"CertificateException"
            is IllegalStateException->"IllegalStateException"
            is IllegalArgumentException->"IllegalArgumentException"
            is SecurityException->"SecurityException"
            is java.io.IOException->"IOException"
            is InterruptedException->"InterruptedException"
            is java.util.concurrent.ExecutionException->"ExecutionException"
            else->"unexpected_error"
        }
    }
}

internal data class RadioStreamFailure(val reason:String,val elapsedMs:Int,val connection:RadioConnectionDiagnostic)

internal interface RadioPipeFaultCode { val code:String }
internal class RadioPipeStateFault(override val code:String):IllegalStateException(),RadioPipeFaultCode
internal class RadioPipeArgumentFault(override val code:String):IllegalArgumentException(),RadioPipeFaultCode
