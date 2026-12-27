@file:Suppress("MissingPermission", "DEPRECATION")
package de.koenigsforst.bni_app

import android.content.*
import android.content.pm.PackageManager
import android.net.*
import android.net.wifi.aware.*
import android.os.*
import java.net.*

/* Capability/lifecycle checks adapted from Bitchat's WifiAwareSupport,
 * MIT, Copyright (c) 2025; assets/third_party_licenses/bitchat.txt.
 * NAN exchanges ephemeral public keys for the protected Android data path.
 * Person identification and application data still require mutual TLS. */
internal class AwareRadioTransport(private val context:Context,private val exchange:LocalRadioExchange,
    private val ownId:String) : AutoCloseable {
    private val handler=Handler(Looper.getMainLooper())
    private val connectivity=context.getSystemService(ConnectivityManager::class.java)
    private val manager=if(Build.VERSION.SDK_INT>=29)context.getSystemService(WifiAwareManager::class.java) else null
    private var session:WifiAwareSession?=null
    private var publish:PublishDiscoverySession?=null
    private var subscribe:SubscribeDiscoverySession?=null
    private var attaching=false
    private var listener:ServerSocket?=null
    private var links:SocketRadioLinks?=null
    private data class Match(val source:SubscribeDiscoverySession,val peer:PeerHandle)
    private data class Request(val callback:ConnectivityManager.NetworkCallback,val publicKey:String,val started:Long=SystemClock.elapsedRealtime(),var authenticated:Boolean=false)
    private val requests=linkedMapOf<String,Request>()
    private val known=AwarePeerAttempts<Match>(ownId)
    private var security:AwareLinkSecurity?=null
    private var generation=0
    private var messageId=0
    private var retryAt=0L
    private var closed=false
    private val receiver=object:BroadcastReceiver(){override fun onReceive(c:Context,i:Intent){if(i.action==WifiAwareManager.ACTION_WIFI_AWARE_STATE_CHANGED){stop();if(!closed)reconcile()}}}
    init {
        val filter=IntentFilter(WifiAwareManager.ACTION_WIFI_AWARE_STATE_CHANGED)
        if(Build.VERSION.SDK_INT>=33)context.registerReceiver(receiver,filter,Context.RECEIVER_EXPORTED)else context.registerReceiver(receiver,filter)
    }
    fun reconcile() {
        if(closed)return
        requests.toMap().forEach { (id,r)->
            if(exchange.connected("aware",id))r.authenticated=true
            else if(r.authenticated || !exchange.wants("aware",id) || SystemClock.elapsedRealtime()-r.started>45000){
                RadioDiagnostics.event("aware","request_released",id);release(id,r.callback,!r.authenticated && SystemClock.elapsedRealtime()-r.started>45000)
            }
        }
        if(Build.VERSION.SDK_INT<29 || !context.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_AWARE) || manager==null){MemberSearchRuntime.awareStatus="unsupported";return}
        if(!MemberSearchService.wifiPermission(context)){stop();MemberSearchRuntime.awareStatus="permission";return}
        if(!manager.isAvailable){stop();MemberSearchRuntime.awareStatus="unavailable";return}
        if(session!=null){retryKnown();return}
        if(attaching || SystemClock.elapsedRealtime()<retryAt)return
        attaching=true;val run=generation;MemberSearchRuntime.awareStatus="starting"
        RadioDiagnostics.event("aware","attach_requested")
        try { manager.attach(object:AttachCallback(){
            override fun onAttachFailed(){if(run==generation)failed("attach_failed")}
            override fun onAwareSessionTerminated(){if(run==generation)failed("attach_terminated")}
            override fun onAttached(value:WifiAwareSession){
                if(run!=generation || closed){value.close();return}
                attaching=false;session=value;security=AwareLinkSecurity()
                RadioDiagnostics.event("aware","attached")
                try {
                    val server=ServerSocket().also {it.reuseAddress=true;it.bind(InetSocketAddress(InetAddress.getByName("::"),0));it.soTimeout=2000};listener=server
                    val active=SocketRadioLinks("aware",ownId,exchange);links=active
                    Thread({while(run==generation && !server.isClosed)try{active.attach(server.accept(),false,null)}catch(_:SocketTimeoutException){}catch(_:Exception){break}},"crosschapp-aware-server").start()
                    value.publish(PublishConfig.Builder().setServiceName(SERVICE).setServiceSpecificInfo(ownId.toByteArray()).build(),object:DiscoverySessionCallback(){
                        override fun onPublishStarted(s:PublishDiscoverySession){if(run==generation){publish=s;MemberSearchRuntime.awareStatus="running";RadioDiagnostics.event("aware","publish_started")}else s.close()}
                        override fun onSessionConfigFailed(){if(run==generation)failed("publish_failed")}
                        override fun onSessionTerminated(){if(run==generation)failed("publish_terminated")}
                        override fun onMessageSendFailed(id:Int){if(run==generation)RadioDiagnostics.event("aware","control_send_failed")}
                        override fun onMessageReceived(peer:PeerHandle,data:ByteArray){
                            if(run!=generation)return
                            val message=parse(data)?:return
                            if(message.kind!="open2" || message.id>=ownId)return
                            val source=publish?:return;MemberSearchRuntime.seen(message.id,"aware")
                            RadioDiagnostics.event("aware","open_received",message.id)
                            if(!exchange.hasValidCredentials()){RadioDiagnostics.event("aware","waiting_identity",message.id);return}
                            if(request(message,source,peer,false,run))send(source,peer,"ready2")
                        }
                    },handler)
                    value.subscribe(SubscribeConfig.Builder().setServiceName(SERVICE).build(),object:DiscoverySessionCallback(){
                        override fun onSubscribeStarted(s:SubscribeDiscoverySession){if(run==generation){subscribe=s;RadioDiagnostics.event("aware","subscribe_started")}else s.close()}
                        override fun onSessionConfigFailed(){if(run==generation)failed("subscribe_failed")}
                        override fun onSessionTerminated(){if(run==generation)failed("subscribe_terminated")}
                        override fun onMessageSendFailed(id:Int){if(run==generation)RadioDiagnostics.event("aware","control_send_failed")}
                        override fun onServiceDiscovered(peer:PeerHandle,info:ByteArray,filter:MutableList<ByteArray>){
                            if(run!=generation || info.size!=16)return
                            val id=info.toString(Charsets.UTF_8);if(!valid(id))return
                            exchange.discovered(id)
                            MemberSearchRuntime.seen(id,"aware")
                            subscribe?.let {known.observe(id,Match(it,peer))};retryKnown()
                        }
                        override fun onServiceLost(peer:PeerHandle,reason:Int){if(run==generation)subscribe?.let{known.forget(Match(it,peer))}}
                        override fun onMessageReceived(peer:PeerHandle,data:ByteArray){
                            if(run!=generation)return
                            val message=parse(data)?:return
                            val match=known.value(message.id)?:return
                            if(message.kind!="ready2" || match.source!==subscribe || match.peer!=peer)return
                            RadioDiagnostics.event("aware","ready_received",message.id)
                            if(exchange.hasValidCredentials() && exchange.wants("aware",message.id))request(message,match.source,peer,true,run)
                        }
                    },handler)
                }catch(error:Exception){failed("start_${error.javaClass.simpleName}")}
            }
        },handler) }catch(error:Exception){failed("attach_${error.javaClass.simpleName}")}
    }
    private fun valid(id:String)=id!=ownId && AwareLinkSecurity.validId(id)
    private fun parse(data:ByteArray):AwareLinkSecurity.Message? {
        val result=AwareLinkSecurity.parse(data)?.takeIf{valid(it.id)}
        if(result==null)RadioDiagnostics.event("aware","control_rejected",reason=if(data.size<=128 && (data.toString(Charsets.US_ASCII).startsWith("open:") || data.toString(Charsets.US_ASCII).startsWith("ready:")))"peer_upgrade_required" else "invalid_message")
        return result
    }
    private fun send(source:DiscoverySession,peer:PeerHandle,kind:String) {
        try {source.sendMessage(peer,++messageId,security?.message(kind,ownId)?:return);RadioDiagnostics.event("aware","${kind}_sent")}
        catch(error:Exception){RadioDiagnostics.event("aware","control_send_failed",reason=error.javaClass.simpleName)}
    }
    private fun retryKnown() {
        if(!exchange.hasValidCredentials()){RadioDiagnostics.event("aware","waiting_identity");return}
        val now=SystemClock.elapsedRealtime()
        known.due(now){!requests.containsKey(it) && exchange.wants("aware",it)}.forEach{(id,match)->
            if(match.source===subscribe){known.attempted(id,now,exchange.contactPending(id));send(match.source,match.peer,"open2")}
        }
    }
    private fun request(message:AwareLinkSecurity.Message,discovery:DiscoverySession,peer:PeerHandle,client:Boolean,run:Int):Boolean {
        if(Build.VERSION.SDK_INT<29 || run!=generation)return false
        val id=message.id
        requests[id]?.let {if(it.publicKey==message.publicKey)return true else release(id,it.callback)}
        if(requests.size>=8)return false
        var connecting=false
        val callback=object:ConnectivityManager.NetworkCallback(){
            override fun onAvailable(network:Network){if(run==generation)RadioDiagnostics.event("aware","network_available",id)}
            override fun onCapabilitiesChanged(network:Network,caps:NetworkCapabilities){
                if(!client || connecting || run!=generation || requests[id]?.callback!==this)return
                val info=caps.transportInfo as? WifiAwareNetworkInfo?:return
                if(info.port !in 1..65535)return
                connecting=true;RadioDiagnostics.event("aware","socket_connecting",id)
                Thread({try {
                    val socket=network.socketFactory.createSocket()
                    try {socket.connect(InetSocketAddress(info.peerIpv6Addr,info.port),5000)
                        handler.post {if(run!=generation || requests[id]?.callback!==this)socket.close() else {RadioDiagnostics.event("aware","socket_connected",id);links?.attach(socket,true,id)?:socket.close()}}
                    }catch(error:Exception){socket.close();throw error}
                }catch(error:Exception){handler.post {if(run==generation){RadioDiagnostics.event("aware","socket_failed",id,error.javaClass.simpleName);release(id,this)}}}},"crosschapp-aware-connect").start()
            }
            override fun onUnavailable(){if(run==generation){RadioDiagnostics.event("aware","network_unavailable",id);release(id,this)}}
            override fun onLost(network:Network){if(run==generation){RadioDiagnostics.event("aware","network_lost",id);release(id,this)}}
        }
        try {
            val builder=WifiAwareNetworkSpecifier.Builder(discovery,peer)
            secureAwareBuilder(builder,requireNotNull(security).passphrase(ownId,message))
            if(!client)builder.setPort(listener?.localPort?:return false).setTransportProtocol(6)
            val request=NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI_AWARE).setNetworkSpecifier(builder.build()).build()
            requests[id]=Request(callback,message.publicKey)
            connectivity.requestNetwork(request,callback,handler,30000)
            RadioDiagnostics.event("aware","network_requested",id);return true
        }catch(error:Exception){release(id,callback);RadioDiagnostics.event("aware","network_request_failed",id,error.javaClass.simpleName);return false}
    }
    private fun release(id:String,callback:ConnectivityManager.NetworkCallback,failed:Boolean=true){if(requests[id]?.callback===callback){val wasConnected=exchange.connected("aware",id);requests.remove(id);runCatching{connectivity.unregisterNetworkCallback(callback)};if(closed)exchange.disconnect("aware",id) else {exchange.transportLost("aware",id);if(failed && !wasConnected)exchange.attemptFailed("aware",id)}}}
    private fun failed(reason:String){RadioDiagnostics.event("aware",reason);stop();retryAt=SystemClock.elapsedRealtime()+10000;MemberSearchRuntime.awareStatus="retry"}
    private fun stop(){generation++;attaching=false;known.clear();security=null;requests.toMap().forEach{(id,r)->release(id,r.callback,false)};publish?.close();publish=null;subscribe?.close();subscribe=null;session?.close();session=null;runCatching{listener?.close()};listener=null;links?.close();links=null}
    override fun close(){if(closed)return;closed=true;runCatching{context.unregisterReceiver(receiver)};stop();MemberSearchRuntime.awareStatus="off"}
    companion object {private const val SERVICE="crosschapp-v1"}
}

/** Explicit common cipher on Android 13+, legacy secure builder on Android 10–12. */
internal fun secureAwareBuilder(builder:WifiAwareNetworkSpecifier.Builder,passphrase:String):WifiAwareNetworkSpecifier.Builder =
    if(Build.VERSION.SDK_INT>=33)builder.setDataPathSecurityConfig(awareSecurityConfig(passphrase))
    else builder.setPskPassphrase(passphrase)

internal fun awareSecurityConfig(passphrase:String):WifiAwareDataPathSecurityConfig = WifiAwareDataPathSecurityConfig.Builder(Characteristics.WIFI_AWARE_CIPHER_SUITE_NCS_SK_128).setPskPassphrase(passphrase).build()
