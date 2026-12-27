package de.koenigsforst.bni_app

import java.nio.ByteBuffer
import java.security.cert.X509Certificate
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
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
    private val failure: (String)->Unit = {},
) : AutoCloseable {
    private val incoming=ArrayBlockingQueue<ByteArray>(256)
    private val outgoing=ArrayBlockingQueue<ByteArray>(32)
    @Volatile private var closed=false
    fun receive(bytes:ByteArray) {
        require(bytes.isNotEmpty() && bytes.size<=32768)
        if(!closed && !incoming.offer(bytes.copyOf()))close()
    }
    fun send(bytes:ByteArray) {
        require(bytes.size in 1..57344)
        val frame=ByteBuffer.allocate(bytes.size+4).putInt(bytes.size).put(bytes).array()
        check(!closed && outgoing.offer(frame))
    }
    fun run() {
        val network=ByteBuffer.allocate(65536);val clear=ByteBuffer.allocate(65536)
        val wrapped=ByteBuffer.allocate(65536);val empty=ByteBuffer.allocate(0)
        var application:ByteBuffer?=null;var authenticated=false
        val started=clock();var lastInput=started
        try {
            engine.beginHandshake()
            while(!closed) {
                val now=clock()
                check(authenticated || now-started<30000000000L)
                check(now-lastInput<45000000000L)
                while(engine.handshakeStatus==SSLEngineResult.HandshakeStatus.NEED_TASK) {
                    val task=engine.delegatedTask ?: break;task.run()
                }
                if(!authenticated && engine.handshakeStatus==SSLEngineResult.HandshakeStatus.NOT_HANDSHAKING) {
                    authenticated=true;ready(engine.session.peerCertificates.first() as X509Certificate)
                }
                if(authenticated && application==null)application=outgoing.poll()?.let(ByteBuffer::wrap)
                wrapped.clear()
                val result=engine.wrap(application ?: empty,wrapped)
                check(result.status!=SSLEngineResult.Status.CLOSED && result.status!=SSLEngineResult.Status.BUFFER_OVERFLOW)
                if(wrapped.position()>0)sendWire(wrapped.array().copyOf(wrapped.position()))
                if(application?.hasRemaining()==false)application=null
                var input=incoming.poll(if(result.bytesProduced()>0)0 else 50,TimeUnit.MILLISECONDS)
                while(input!=null) {
                    check(input.size<=network.remaining());network.put(input);lastInput=clock();input=incoming.poll()
                }
                network.flip()
                var again=true
                while(again && !closed && (network.hasRemaining() || engine.handshakeStatus.name=="NEED_UNWRAP_AGAIN")) {
                    val before=network.position();val unwrapped=engine.unwrap(network,clear)
                    check(unwrapped.status!=SSLEngineResult.Status.CLOSED && unwrapped.status!=SSLEngineResult.Status.BUFFER_OVERFLOW)
                    if(!authenticated && engine.handshakeStatus==SSLEngineResult.HandshakeStatus.NOT_HANDSHAKING) {
                        authenticated=true;ready(engine.session.peerCertificates.first() as X509Certificate)
                    }
                    clear.flip()
                    while(clear.remaining()>=4) {
                        clear.mark();val size=clear.int;require(size in 1..57344)
                        if(clear.remaining()<size){clear.reset();break}
                        val payload=ByteArray(size);clear.get(payload)
                        check(authenticated);message(payload)
                    }
                    clear.compact()
                    again=unwrapped.status!=SSLEngineResult.Status.BUFFER_UNDERFLOW &&
                        (network.position()!=before || unwrapped.bytesProduced()>0) &&
                        engine.handshakeStatus !in setOf(SSLEngineResult.HandshakeStatus.NEED_WRAP,SSLEngineResult.HandshakeStatus.NEED_TASK)
                }
                network.compact()
            }
        } catch (error:Exception) { if(!closed && error !is java.util.concurrent.CancellationException)failure(error.javaClass.simpleName) }
        finally {
            closed=true;incoming.clear();outgoing.clear()
            try{engine.closeOutbound()}catch(_:Exception){}
            ended(if(authenticated)"disconnected" else "authentication_failed")
        }
    }
    override fun close(){closed=true}
}
