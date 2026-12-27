@file:Suppress("MissingPermission","DEPRECATION")
package de.koenigsforst.bni_app

import android.content.*
import android.net.wifi.p2p.*
import android.os.Build
import android.os.SystemClock
import java.net.*
import java.util.concurrent.ConcurrentHashMap

/** P2P discovery -> group -> TCP -> the same mutual TLS protocol used by BLE. */
internal class WifiRadioTransport(private val context:Context,private val exchange:LocalRadioExchange,private val ownId:String,
    private val manager:WifiP2pManager,private val channel:WifiP2pManager.Channel):AutoCloseable {
    @Volatile private var closed=false
    @Volatile private var groupAddress:String?=null
    @Volatile private var connectingUntil=0L
    private var expected:String?=null
    private val known=ConcurrentHashMap<String,Pair<WifiP2pDevice,Long>>()
    private var server:ServerSocket?=null
    private val sockets=ConcurrentHashMap<Socket,LocalRadioExchange.Link>()
    private val receiver=object:BroadcastReceiver(){
        override fun onReceive(c:Context,intent:Intent){if(intent.action==WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)refresh()}
    }
    init {
        val filter=IntentFilter(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)
        if(Build.VERSION.SDK_INT>=33)context.registerReceiver(receiver,filter,Context.RECEIVER_EXPORTED)else context.registerReceiver(receiver,filter)
        refresh()
    }
    fun discovered(id:String,device:WifiP2pDevice,remember:Boolean=true) {
        if(remember)exchange.discovered(id)
        if(remember && (known.size<100 || known.containsKey(id)))known[id]=Pair(device,SystemClock.elapsedRealtime())
        if(closed||ownId>=id||exchange.credentials==null||!exchange.wants("wifi",id)||groupAddress!=null||SystemClock.elapsedRealtime()<connectingUntil)return
        connectingUntil=SystemClock.elapsedRealtime()+30000;expected=id
        MemberSearchRuntime.stage(id,"wifi","connecting");RadioDiagnostics.event("wifi","group_connecting",id)
        val config=WifiP2pConfig().also { it.deviceAddress=device.deviceAddress;it.groupOwnerIntent=7 }
        manager.connect(channel,config,object:WifiP2pManager.ActionListener{
            override fun onSuccess(){refresh()}
            override fun onFailure(reason:Int){exchange.attemptFailed("wifi",id);connectingUntil=SystemClock.elapsedRealtime()+exchange.retryMillis("wifi",id);RadioDiagnostics.event("wifi","group_failed",id,"p2p_$reason")}
        })
    }
    fun retry() {
        val now=SystemClock.elapsedRealtime();known.entries.removeAll { now-it.value.second>120000 }
        known.toMap().forEach { (id,value)->discovered(id,value.first,false) }
    }
    fun refresh() {
        if(closed)return
        manager.requestConnectionInfo(channel){ info ->
            if(closed)return@requestConnectionInfo
            if(!info.groupFormed||info.groupOwnerAddress==null){drop();return@requestConnectionInfo}
            val address=info.groupOwnerAddress.hostAddress?:return@requestConnectionInfo
            if(groupAddress==address && (server!=null || sockets.isNotEmpty()))return@requestConnectionInfo
            if(exchange.credentials==null)return@requestConnectionInfo
            drop();groupAddress=address
            Thread({
                try {
                    if(info.isGroupOwner) {
                        val listener=ServerSocket().also { it.reuseAddress=true;it.bind(InetSocketAddress(info.groupOwnerAddress,PORT));it.soTimeout=2000 }
                        if(closed || groupAddress!=address){listener.close();return@Thread}
                        server=listener
                        while(!closed && groupAddress==address && !listener.isClosed) {
                            try {attach(listener.accept(),false,null)}catch(_:SocketTimeoutException){}
                        }
                    }else {
                        val socket=Socket();socket.connect(InetSocketAddress(info.groupOwnerAddress,PORT),5000)
                        attach(socket,true,expected)
                    }
                }catch(_:Exception){RadioDiagnostics.event("wifi","tcp_failed",expected?:"");groupAddress=null}
            },"crosschapp-wifi-tcp").start()
        }
    }
    private fun attach(socket:Socket,client:Boolean,expectedId:String?) {
        if(closed||sockets.size>=8){socket.close();return}
        socket.tcpNoDelay=true;socket.soTimeout=45000
        val link=exchange.open("wifi",ownId,expectedId,client,{ bytes -> socket.getOutputStream().write(bytes) },{
            sockets.remove(socket);try{socket.close()}catch(_:Exception){}
        })
        if(link==null){socket.close();return}
        sockets[socket]=link;link.start()
        Thread({
            try {
                val input=socket.getInputStream();val buffer=ByteArray(16384)
                while(!closed && !socket.isClosed){val count=input.read(buffer);if(count<0)break;link.pipe.receive(buffer.copyOf(count))}
            }catch(_:Exception){}finally{link.transportEnded();sockets.remove(socket);try{socket.close()}catch(_:Exception){}}
        },"crosschapp-wifi-read").start()
    }
    private fun drop() {
        groupAddress=null;try{server?.close()}catch(_:Exception){};server=null
        sockets.values.toList().forEach {if(closed)it.close() else it.transportEnded()};sockets.clear()
    }
    override fun close(){closed=true;try{context.unregisterReceiver(receiver)}catch(_:Exception){};drop();try{manager.cancelConnect(channel,null);manager.removeGroup(channel,null)}catch(_:Exception){}}
    companion object{private const val PORT=38974}
}
