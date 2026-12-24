package de.koenigsforst.bni_app

import java.net.Socket
import java.util.concurrent.ConcurrentHashMap

/** A transport supplies bytes; identity, freshness and profiles stay in LocalRadioExchange. */
internal class SocketRadioLinks(private val channel:String, private val ownId:String,
    private val exchange:LocalRadioExchange) : AutoCloseable {
    private val sockets=ConcurrentHashMap<Socket,LocalRadioExchange.Link>()
    @Volatile private var closed=false
    fun attach(socket:Socket,client:Boolean,expectedId:String?) {
        if(closed || sockets.size>=8){socket.close();return}
        socket.tcpNoDelay=true;socket.soTimeout=45000
        val link=exchange.open(channel,ownId,expectedId,client,
            { bytes -> socket.getOutputStream().write(bytes) },
            { sockets.remove(socket);runCatching { socket.close() } })
        if(link==null){socket.close();return}
        sockets[socket]=link;link.start()
        Thread({
            try {
                val input=socket.getInputStream();val buffer=ByteArray(16384)
                while(!closed && !socket.isClosed){val count=input.read(buffer);if(count<0)break;link.pipe.receive(buffer.copyOf(count))}
            }catch(_:Exception){}finally{link.transportEnded();sockets.remove(socket);runCatching { socket.close() }}
        },"crosschapp-$channel-read").start()
    }
    private fun stop(intentional:Boolean){closed=true;sockets.values.toList().forEach {if(intentional)it.close() else it.transportEnded()};sockets.keys.toList().forEach {runCatching {it.close()}};sockets.clear()}
    fun lost()=stop(false)
    override fun close()=stop(true)
}
