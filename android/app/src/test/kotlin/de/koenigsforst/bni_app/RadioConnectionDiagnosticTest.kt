package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.*

class RadioConnectionDiagnosticTest {
    private fun engine()=SSLContext.getDefault().createSSLEngine().also{it.useClientMode=true}
    private fun pipe(failures:MutableList<RadioStreamFailure>)=RadioTlsPipe(engine(),{},{},{},{},failure={failures.add(it)})
    @Test fun missingResponseNamesTheDeadlineAndCapturesProgress() {
        val failures=mutableListOf<RadioStreamFailure>();val clock=AtomicLong()
        // Advance the clock when the first handshake record leaves the transport;
        // an idle event-driven connection no longer calls a fake clock in a poll loop.
        val pipe=RadioTlsPipe(engine(),{clock.set(31000000000L)},{},{},{},clock={clock.get()},failure={failures.add(it)})
        pipe.run()
        val error=failures.single()
        assertEquals("handshake_timeout",error.reason)
        assertEquals("IllegalStateException",error.connection.cause)
        assertTrue(error.elapsedMs>=30000);assertTrue(error.connection.txBytes>0)
        assertEquals(0,error.connection.rxBytes);assertTrue(error.connection.idleMs>0)
        assertEquals("NEED_UNWRAP",RadioConnectionDiagnostic.handshakes[error.connection.handshakeState])
    }
    @Test fun fullSendQueueHasItsOwnReasonAndActualCapacity() {
        val failures=mutableListOf<RadioStreamFailure>();val pipe=pipe(failures)
        repeat(32){pipe.send(byteArrayOf(1))}
        repeat(2){try{pipe.send(byteArrayOf(2));fail("full queue accepted")}catch(_:IllegalStateException){}}
        val error=failures.single();assertEquals("send_queue_full",error.reason)
        assertEquals(32,error.connection.outputQueue);assertEquals("send_queue",RadioConnectionDiagnostic.phases[error.connection.phase]);pipe.close()
    }
    @Test fun fullReceiveQueueReportsBeforeItsOriginalClose() {
        val failures=mutableListOf<RadioStreamFailure>();val pipe=pipe(failures)
        repeat(257){pipe.receive(byteArrayOf(1))}
        val error=failures.single();assertEquals("receive_queue_full",error.reason)
        assertEquals(256,error.connection.inputQueue);assertEquals(256,error.connection.rxFrames)
        assertEquals("receive_queue",RadioConnectionDiagnostic.phases[error.connection.phase])
        pipe.receive(byteArrayOf(2));assertEquals(1,failures.size)
    }
    @Test fun attemptsAndRolesExistBeforeAuthentication() {
        val failures=mutableListOf<RadioStreamFailure>();val one=pipe(failures)
        val server=SSLContext.getDefault().createSSLEngine().also{it.useClientMode=false}
        val two=RadioTlsPipe(server,{},{},{},{})
        assertNotEquals(one.diagnostic().attempt,two.diagnostic().attempt)
        assertEquals(1,one.diagnostic().role);assertEquals(0,two.diagnostic().role)
        one.close();two.close()
    }
    @Test fun normalCancellationAndLateSendDoNotInventFailures() {
        val failures=mutableListOf<RadioStreamFailure>();val pipe=pipe(failures);pipe.close()
        try{pipe.send(byteArrayOf(1));fail("closed stream accepted")}catch(_:IllegalStateException){}
        assertTrue(failures.isEmpty())
    }
    @Test fun exceptionTextAndPacketsCannotEnterTheSnapshot() {
        val failures=mutableListOf<RadioStreamFailure>()
        RadioTlsPipe(engine(),{throw java.io.IOException("secret-token contact@example.invalid")},{},{},{},failure={failures.add(it)}).run()
        val error=failures.single();assertEquals("transport_write_failed",error.reason)
        val wire=error.connection.wire();assertEquals(15,wire.size)
        assertFalse(error.toString().contains("secret-token"));assertFalse(error.toString().contains("@"))
        assertEquals("IOException",error.connection.cause)
    }
    @Test fun failedDiagnosticSinkCannotPreventTransportCompletion() {
        var ended=false
        RadioTlsPipe(engine(),{throw java.io.IOException()},{},{},{ended=true},failure={throw IllegalStateException("sink")}).run()
        assertTrue(ended)
    }
    @Test fun exactGattFailureCodeSurvivesTheStreamBoundary() {
        for(reason in listOf("gatt_write_timeout","gatt_indication_rejected","gatt_operation_pending")){
            val failures=mutableListOf<RadioStreamFailure>()
            RadioTlsPipe(engine(),{throw RadioPipeStateFault(reason)},{},{},{},failure={failures.add(it)}).run()
            assertEquals(reason,failures.single().reason)
            assertEquals("IllegalStateException",failures.single().connection.cause)
            assertEquals("send",RadioConnectionDiagnostic.phases[failures.single().connection.phase])
        }
    }
    private class FaultEngine(private val target:SSLContext,val operation:String,val status:SSLEngineResult.Status):SSLEngine() {
        private val base=target.createSSLEngine().also{it.useClientMode=true}
        override fun beginHandshake(){}
        override fun getHandshakeStatus()=if(operation=="wrap")SSLEngineResult.HandshakeStatus.NEED_WRAP else SSLEngineResult.HandshakeStatus.NEED_UNWRAP
        override fun wrap(srcs:Array<out ByteBuffer>,offset:Int,length:Int,dst:ByteBuffer)=SSLEngineResult(if(operation=="wrap")status else SSLEngineResult.Status.OK,handshakeStatus,0,0)
        override fun unwrap(src:ByteBuffer,dsts:Array<out ByteBuffer>,offset:Int,length:Int)=SSLEngineResult(status,handshakeStatus,0,0)
        override fun getDelegatedTask():Runnable?=null
        override fun closeInbound(){};override fun closeOutbound(){}
        override fun isInboundDone()=false;override fun isOutboundDone()=false
        override fun getSupportedCipherSuites()=base.supportedCipherSuites
        override fun getEnabledCipherSuites()=base.enabledCipherSuites
        override fun setEnabledCipherSuites(value:Array<out String>){}
        override fun getSupportedProtocols()=base.supportedProtocols
        override fun getEnabledProtocols()=base.enabledProtocols
        override fun setEnabledProtocols(value:Array<out String>){}
        override fun getSession()=base.session
        override fun getUseClientMode()=true;override fun setUseClientMode(value:Boolean){}
        override fun getNeedClientAuth()=false;override fun setNeedClientAuth(value:Boolean){}
        override fun getWantClientAuth()=false;override fun setWantClientAuth(value:Boolean){}
        override fun getEnableSessionCreation()=false;override fun setEnableSessionCreation(value:Boolean){}
    }
    @Test fun closedEnginesAndBufferExhaustionRemainDistinct() {
        for((operation,status,reason)in listOf(
            Triple("wrap",SSLEngineResult.Status.CLOSED,"engine_wrap_closed"),
            Triple("wrap",SSLEngineResult.Status.BUFFER_OVERFLOW,"wrap_buffer_full"),
            Triple("unwrap",SSLEngineResult.Status.CLOSED,"engine_unwrap_closed"),
            Triple("unwrap",SSLEngineResult.Status.BUFFER_OVERFLOW,"unwrap_buffer_full"))) {
            val failures=mutableListOf<RadioStreamFailure>();val pipe=RadioTlsPipe(FaultEngine(SSLContext.getDefault(),operation,status),{},{},{},{},failure={failures.add(it)})
            if(operation=="unwrap")pipe.receive(byteArrayOf(1))
            pipe.run();assertEquals(reason,failures.single().reason)
        }
    }
}
