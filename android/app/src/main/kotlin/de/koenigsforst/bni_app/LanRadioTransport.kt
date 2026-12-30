package de.koenigsforst.bni_app

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.nsd.NsdServiceInfo
import java.net.*
import java.util.concurrent.ConcurrentHashMap

internal class LanRadioTransport(private val context:Context,private val exchange:LocalRadioExchange,
    private val ownId:String) : AutoCloseable {
    private var network:Network?=null
    private var address:InetAddress?=null
    private var server:ServerSocket?=null
    private var discovery:LocalNsdDiscovery?=null
    private var links:SocketRadioLinks?=null
    private val known=ConcurrentHashMap<String,NsdServiceInfo>()
    private val refreshRequired=ConcurrentHashMap<String,NsdServiceInfo>()
    private val retryAt=ConcurrentHashMap<String,Long>()
    private val connecting=ConcurrentHashMap<String,Int>()
    @Volatile private var generation=0
    fun reconcile() {
        if(android.os.Build.VERSION.SDK_INT>=37 && context.checkSelfPermission("android.permission.ACCESS_LOCAL_NETWORK")!=android.content.pm.PackageManager.PERMISSION_GRANTED){stop();MemberSearchRuntime.lanStatus="permission";return}
        val manager=context.getSystemService(ConnectivityManager::class.java)
        val current=manager.allNetworks.firstOrNull {manager.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)==true}
        val candidates=current?.let {manager.getLinkProperties(it)?.linkAddresses?.map {a->a.address}?.filter{a->!a.isLoopbackAddress}}?:emptyList()
        val host=candidates.firstOrNull{it is Inet4Address}?:candidates.firstOrNull()
        if(current==null || host==null){stop();MemberSearchRuntime.lanStatus="waiting_for_network";return}
        if(current!=network || host!=address || server==null || discovery?.healthy==false) {
            stop();network=current;address=host
            try {
                val listener=ServerSocket(0,8,host).also {it.soTimeout=2000};server=listener
                RadioDiagnostics.event("lan","listener_ready")
                val active=SocketRadioLinks("lan",ownId,exchange);links=active;val run=generation
                MemberSearchRuntime.lanStatus="starting"
                discovery=LocalNsdDiscovery(context,ownId,listener.localPort,{id,info->if(known.size<100 || known.containsKey(id)){known[id]=info;refreshRequired.remove(id);connect(id,info)}},
                    {id->known.remove(id);refreshRequired.remove(id);retryAt.remove(id)}, {MemberSearchRuntime.lanStatus=it})
                Thread({
                    while(run==generation && !listener.isClosed)try {active.attach(listener.accept(),false,null)}catch(_:SocketTimeoutException){}catch(_:Exception){break}
                },"crosschapp-lan-server").start()
            }catch(error:Exception){stop();MemberSearchRuntime.lanStatus="retry";RadioDiagnostics.event("lan","transport_failed",reason=error.javaClass.simpleName)}
        }
        known.toMap().forEach { (id,info)->connect(id,info) }
    }
    private fun connect(id:String,info:NsdServiceInfo) {
        MemberSearchRuntime.seen(id,"lan")
        exchange.discovered(id)
        if(ownId>=id || exchange.credentials==null || exchange.inProgress("lan",id) || !exchange.wants("lan",id))return
        val now=android.os.SystemClock.elapsedRealtime()
        val current=network?:return;val active=links?:return;val run=generation
        if(refreshRequired[id]===info){
            if(now>=(retryAt[id]?:0)){retryAt[id]=now+exchange.retryMillis("lan",id);discovery?.refresh(id,info)}
            return
        }
        if(now<(retryAt[id]?:0) || connecting.putIfAbsent(id,run)!=null)return;retryAt[id]=now+exchange.retryMillis("lan",id)
        Thread({
            try {
            val started=android.os.SystemClock.elapsedRealtime()
            var phase=0;var addressCount=0;var attempts=0;var failure:Exception?=null
            try {
                val candidates=if(android.os.Build.VERSION.SDK_INT>=34)info.hostAddresses else listOfNotNull(info.host)
                addressCount=candidates.size
                var attached=false
                for(host in candidates) {
                    attempts++;phase=1
                    val socket=current.socketFactory.createSocket()
                    phase=2
                    try {socket.connect(InetSocketAddress(host,info.port),5000)}
                    catch(error:Exception){failure=error;runCatching{socket.close()};continue}
                    if(run!=generation){runCatching{socket.close()};return@Thread}
                    phase=3
                    try {active.attach(socket,true,id)}catch(error:Exception){runCatching{socket.close()};throw error}
                    attached=true;break
                }
                if(attached)return@Thread
            }catch(error:Exception){failure=error}
            if(run==generation){
                if(LanConnectionDiagnostic.needsFreshEndpoint(phase,failure) && known[id]===info)refreshRequired[id]=info
                exchange.attemptFailed("lan",id)
                retryAt[id]=android.os.SystemClock.elapsedRealtime()+exchange.retryMillis("lan",id)
                val errno=generateSequence<Throwable>(failure){it.cause}.take(5)
                    .filterIsInstance<android.system.ErrnoException>().firstOrNull()?.errno?:0
                RadioDiagnostics.event("lan","connection_failed",id,reason=LanConnectionDiagnostic.reason(failure),
                    duration=(android.os.SystemClock.elapsedRealtime()-started).coerceIn(0,120000).toInt(),
                    raw=LanConnectionDiagnostic.raw(phase,failure,addressCount,attempts,errno))
            }
            }finally{connecting.remove(id,run)}
        },"crosschapp-lan-connect").start()
    }
    private fun stop(intentional:Boolean=false){generation++;discovery?.close();discovery=null;runCatching{server?.close()};server=null;if(intentional)links?.close() else links?.lost();links=null;known.clear();refreshRequired.clear();retryAt.clear();connecting.clear();network=null;address=null}
    override fun close(){stop(true);MemberSearchRuntime.lanStatus="off"}
}
