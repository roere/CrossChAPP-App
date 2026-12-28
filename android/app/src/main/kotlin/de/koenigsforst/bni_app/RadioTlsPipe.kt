package de.koenigsforst.bni_app

import java.nio.ByteBuffer
import java.security.cert.X509Certificate
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.SSLEngine
import javax.net.ssl.SSLEngineResult

/** The same bounded TLS byte stream runs over TCP and reliable GATT indications/writes. */
internal class RadioTlsPipe(
    private val engine: SSLEngine,
    private val sendWire: (ByteArray)->Unit,
    private val ready: (X509Certificate)->Unit,
    private val message: (ByteArray)->Unit,
    private val ended: (String)->Unit,
    private val clock: ()->Long = System::nanoTime,
    private val failure: (RadioStreamFailure)->Unit = {},
) : AutoCloseable {
    private val incoming=ArrayBlockingQueue<ByteArray>(256)
    private val outgoing=ArrayBlockingQueue<ByteArray>(32)
    private val work=RadioWorkSignal()
    @Volatile private var closed=false
    private val attempt=RadioConnectionDiagnostic.nextAttempt()
    private val reported=AtomicBoolean()
    private val txBytes=AtomicLong();private val rxBytes=AtomicLong()
    private val txFrames=AtomicLong();private val rxFrames=AtomicLong()
    @Volatile private var started=clock()
    @Volatile private var receivedAt=started
    @Volatile private var progressedAt=started
    @Volatile private var phase=0
    @Volatile private var networkUsed=0
    @Volatile private var clearUsed=0
    private fun bounded(value:Long)=value.coerceIn(0,Int.MAX_VALUE.toLong()).toInt()
    private fun milliseconds(value:Long)=bounded(value/1000000).coerceAtMost(120000)
    fun diagnostic(cause:String="none"):RadioConnectionDiagnostic {
        val now=clock()
        return RadioConnectionDiagnostic(attempt,if(engine.useClientMode)1 else 0,phase,
            RadioConnectionDiagnostic.handshake(engine.handshakeStatus),milliseconds(now-receivedAt),milliseconds(now-progressedAt),
            bounded(txBytes.get()),bounded(rxBytes.get()),bounded(txFrames.get()),bounded(rxFrames.get()),
            incoming.size,outgoing.size,networkUsed,clearUsed,cause)
    }
    private fun report(error:Exception,reason:String?=null,atPhase:Int?=null) {
        if(closed || error is java.util.concurrent.CancellationException || !reported.compareAndSet(false,true))return
        val code=reason?:(error as? RadioPipeFaultCode)?.code?:when(phase) {
            3->"transport_write_failed";6->"peer_validation_failed";7->"application_receive_failed";else->"tls_engine_failed"
        }
        // A diagnostic callback must not change transport completion or retry behavior.
        runCatching {val value=diagnostic(RadioConnectionDiagnostic.cause(error));failure(RadioStreamFailure(code,milliseconds(clock()-started),if(atPhase==null)value else value.copy(phase=atPhase)))}
    }
    private fun requireState(value:Boolean,code:String){if(!value)throw RadioPipeStateFault(code)}
    fun receive(bytes:ByteArray) {
        if(bytes.isEmpty() || bytes.size>32768){val error=RadioPipeArgumentFault("invalid_transport_frame");report(error,atPhase=9);throw error}
        if(!closed) {
            if(!incoming.offer(bytes.copyOf())){report(RadioPipeStateFault("receive_queue_full"),atPhase=9);close()}
            else {rxBytes.addAndGet(bytes.size.toLong());rxFrames.incrementAndGet();receivedAt=clock();work.changed()}
        }
    }
    fun send(bytes:ByteArray) {
        if(bytes.size !in 1..57344){val error=RadioPipeArgumentFault("invalid_application_frame");report(error,atPhase=8);throw error}
        val frame=ByteBuffer.allocate(bytes.size+4).putInt(bytes.size).put(bytes).array()
        if(closed)throw RadioPipeStateFault("connection_closed")
        if(!outgoing.offer(frame)){val error=RadioPipeStateFault("send_queue_full");report(error,atPhase=8);throw error}
        work.changed()
    }
    fun run() {
        val network=ByteBuffer.allocate(65536);val clear=ByteBuffer.allocate(65536)
        val wrapped=ByteBuffer.allocate(65536);val empty=ByteBuffer.allocate(0)
        var application:ByteBuffer?=null;var authenticated=false
        started=clock();receivedAt=started;progressedAt=started;var lastInput=started
        try {
            engine.beginHandshake()
            while(!closed) {
                val observed=work.snapshot()
                var progressed=false
                val now=clock()
                requireState(authenticated || now-started<30000000000L,"handshake_timeout")
                requireState(now-lastInput<45000000000L,"input_idle_timeout")
                while(engine.handshakeStatus==SSLEngineResult.HandshakeStatus.NEED_TASK) {
                    phase=1;val task=engine.delegatedTask ?: break;task.run();progressedAt=clock();progressed=true
                }
                if(!authenticated && engine.handshakeStatus==SSLEngineResult.HandshakeStatus.NOT_HANDSHAKING) {
                    authenticated=true;phase=6;ready(engine.session.peerCertificates.first() as X509Certificate)
                }
                if(authenticated && application==null)application=outgoing.poll()?.let(ByteBuffer::wrap)
                wrapped.clear()
                phase=2;val result=engine.wrap(application ?: empty,wrapped)
                requireState(result.status!=SSLEngineResult.Status.CLOSED,"engine_wrap_closed")
                requireState(result.status!=SSLEngineResult.Status.BUFFER_OVERFLOW,"wrap_buffer_full")
                if(result.bytesConsumed()>0 || result.bytesProduced()>0){progressedAt=clock();progressed=true}
                if(wrapped.position()>0){phase=3;sendWire(wrapped.array().copyOf(wrapped.position()));txBytes.addAndGet(wrapped.position().toLong());txFrames.incrementAndGet();progressedAt=clock()}
                if(application?.hasRemaining()==false)application=null
                phase=4;var input=incoming.poll()
                while(input!=null) {
                    requireState(input.size<=network.remaining(),"network_buffer_full");network.put(input);networkUsed=network.position();lastInput=clock();progressed=true;input=incoming.poll()
                }
                network.flip()
                var again=true
                while(again && !closed && (network.hasRemaining() || engine.handshakeStatus.name=="NEED_UNWRAP_AGAIN")) {
                    phase=5;val before=network.position();val unwrapped=engine.unwrap(network,clear);clearUsed=clear.position()
                    requireState(unwrapped.status!=SSLEngineResult.Status.CLOSED,"engine_unwrap_closed")
                    requireState(unwrapped.status!=SSLEngineResult.Status.BUFFER_OVERFLOW,"unwrap_buffer_full")
                    if(unwrapped.bytesConsumed()>0 || unwrapped.bytesProduced()>0){progressedAt=clock();progressed=true}
                    if(!authenticated && engine.handshakeStatus==SSLEngineResult.HandshakeStatus.NOT_HANDSHAKING) {
                        authenticated=true;phase=6;ready(engine.session.peerCertificates.first() as X509Certificate)
                    }
                    clear.flip()
                    while(clear.remaining()>=4) {
                        clear.mark();val size=clear.int;if(size !in 1..57344)throw RadioPipeArgumentFault("invalid_application_frame")
                        if(clear.remaining()<size){clear.reset();break}
                        val payload=ByteArray(size);clear.get(payload)
                        requireState(authenticated,"unauthenticated_message");phase=7;message(payload)
                    }
                    clear.compact();clearUsed=clear.position()
                    again=unwrapped.status!=SSLEngineResult.Status.BUFFER_UNDERFLOW &&
                        (network.position()!=before || unwrapped.bytesProduced()>0) &&
                        engine.handshakeStatus !in setOf(SSLEngineResult.HandshakeStatus.NEED_WRAP,SSLEngineResult.HandshakeStatus.NEED_TASK)
                }
                network.compact();networkUsed=network.position()
                // Android's engine may finish inside an empty wrap without
                // consuming or producing bytes. Observe that state transition
                // before waiting, so peer validation cannot await another packet.
                if(!authenticated && engine.handshakeStatus==SSLEngineResult.HandshakeStatus.NOT_HANDSHAKING) {
                    authenticated=true;phase=6;ready(engine.session.peerCertificates.first() as X509Certificate);progressed=true
                }
                // Input, output and close wake this connection immediately. Idle links
                // wait only until their existing handshake/input deadline, without
                // changing either deadline or the SSLEngine validation/record format.
                val runnable=engine.handshakeStatus in setOf(SSLEngineResult.HandshakeStatus.NEED_TASK,SSLEngineResult.HandshakeStatus.NEED_WRAP) ||
                    engine.handshakeStatus.name=="NEED_UNWRAP_AGAIN"
                if(!closed && !progressed && !runnable) {
                    val remaining=minOf(45000000000L-(clock()-lastInput),
                        if(authenticated)Long.MAX_VALUE else 30000000000L-(clock()-started))
                    work.await(observed,remaining.coerceAtLeast(1))
                }
            }
        } catch (error:Exception) { report(error) }
        finally {
            closed=true;incoming.clear();outgoing.clear()
            try{engine.closeOutbound()}catch(_:Exception){}
            ended(if(authenticated)"disconnected" else "authentication_failed")
        }
    }
    override fun close(){closed=true;work.changed()}
}
