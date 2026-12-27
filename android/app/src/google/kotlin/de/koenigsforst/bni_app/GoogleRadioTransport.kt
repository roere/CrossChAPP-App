@file:Suppress("MissingPermission")
package de.koenigsforst.bni_app

import android.content.Context
import android.os.SystemClock
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.nearby.Nearby
import com.google.android.gms.nearby.connection.*
import com.google.android.gms.tasks.Tasks
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/** Optional byte transport. Constructed only after an explicit saved choice.
 * Application mutual TLS is required before any identity/GPS/profile is accepted.
 * Build with -PcrosschappGoogleNearby=false to remove the SDK and this adapter. */
internal class GoogleRadioTransport(private val context:Context,private val exchange:LocalRadioExchange,
    private val ownId:String) : OptionalRadioTransport {
    private val client=Nearby.getConnectionsClient(context)
    private val peers=ConcurrentHashMap<String,String>()
    private val links=ConcurrentHashMap<String,LocalRadioExchange.Link>()
    private val retries=ConcurrentHashMap<String,Long>()
    private val connecting=ConcurrentHashMap<String,Long>()
    @Volatile private var closed=false
    private var advertising=false
    private var discovering=false
    private var pendingAdvertising=false
    private var pendingDiscovery=false
    private val payloads=object:PayloadCallback(){
        override fun onPayloadReceived(endpoint:String,payload:Payload){
            val bytes=payload.asBytes()
            if(payload.type==Payload.Type.BYTES && bytes!=null && bytes.size in 1..32768)runCatching{links[endpoint]?.pipe?.receive(bytes)}
        }
        override fun onPayloadTransferUpdate(endpoint:String,update:PayloadTransferUpdate){
            if(update.status==PayloadTransferUpdate.Status.FAILURE || update.status==PayloadTransferUpdate.Status.CANCELED){
                RadioDiagnostics.event("google","transfer_failed",peers[endpoint]?:"","status_${update.status}_${update.bytesTransferred}_${update.totalBytes}")
                links[endpoint]?.transportEnded()
            }
        }
    }
    private val lifecycle=object:ConnectionLifecycleCallback(){
        override fun onConnectionInitiated(endpoint:String,info:ConnectionInfo){
            val id=info.endpointName
            if(closed || id==ownId || !id.matches(Regex("[a-f0-9]{16}")) || peers.size>=100 || exchange.credentials==null){client.rejectConnection(endpoint);return}
            peers[endpoint]=id;exchange.discovered(id);connecting.putIfAbsent(endpoint,SystemClock.elapsedRealtime())
            client.acceptConnection(endpoint,payloads).addOnFailureListener{
                RadioDiagnostics.event("google","accept_failed",id,failureReason(it));client.disconnectFromEndpoint(endpoint)
            }
        }
        override fun onConnectionResult(endpoint:String,result:ConnectionResolution){
            val id=peers[endpoint]?:return;connecting.remove(endpoint)
            if(closed || !result.status.isSuccess){if(!closed)exchange.attemptFailed("google",id);client.disconnectFromEndpoint(endpoint);return}
            val link=exchange.open("google",ownId,id,ownId<id,{bytes->
                bytes.asList().chunked(16384).forEach {chunk->
                    try{Tasks.await(client.sendPayload(endpoint,Payload.fromBytes(chunk.toByteArray())),5,TimeUnit.SECONDS)}
                    catch(error:Exception){RadioDiagnostics.event("google","send_failed",id,failureReason(error));throw error}
                }
            },{links.remove(endpoint);client.disconnectFromEndpoint(endpoint)})
            if(link==null){client.disconnectFromEndpoint(endpoint);return}
            links[endpoint]=link;link.start()
        }
        override fun onDisconnected(endpoint:String){links[endpoint]?.transportEnded()}
    }
    private val discovery=object:EndpointDiscoveryCallback(){
        override fun onEndpointFound(endpoint:String,info:DiscoveredEndpointInfo){
            val id=info.endpointName
            if(closed || info.serviceId!=SERVICE || id==ownId || !id.matches(Regex("[a-f0-9]{16}")) || peers.size>=100)return
            peers[endpoint]=id;exchange.discovered(id);MemberSearchRuntime.seen(id,"google");connect(endpoint,id)
        }
        override fun onEndpointLost(endpoint:String){if(!links.containsKey(endpoint))peers.remove(endpoint)}
    }
    private fun connect(endpoint:String,id:String){
        if(closed || ownId>=id || exchange.credentials==null || links.containsKey(endpoint) || !exchange.wants("google",id))return
        val now=SystemClock.elapsedRealtime();if(now<(retries[endpoint]?:0) || connecting.putIfAbsent(endpoint,now)!=null)return;retries[endpoint]=now+exchange.retryMillis("google",id)
        client.requestConnection(ownId,endpoint,lifecycle).addOnFailureListener{connecting.remove(endpoint);exchange.attemptFailed("google",id);retries[endpoint]=SystemClock.elapsedRealtime()+exchange.retryMillis("google",id);RadioDiagnostics.event("google","connection_failed",id,failureReason(it))}
    }
    override fun reconcile(){
        if(closed)return
        if(GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context)!=ConnectionResult.SUCCESS){MemberSearchRuntime.googleStatus="unsupported";return}
        if(!MemberSearchService.wifiPermission(context) || !MemberSearchService.blePermission(context)){MemberSearchRuntime.googleStatus="permission";return}
        if(android.os.Build.VERSION.SDK_INT>=37 && context.checkSelfPermission("android.permission.ACCESS_LOCAL_NETWORK")!=android.content.pm.PackageManager.PERMISSION_GRANTED){MemberSearchRuntime.googleStatus="permission";return}
        if(!advertising && !pendingAdvertising){
            pendingAdvertising=true
            client.startAdvertising(ownId,SERVICE,lifecycle,AdvertisingOptions.Builder().setStrategy(Strategy.P2P_CLUSTER).build())
                .addOnSuccessListener{pendingAdvertising=false;advertising=true;if(closed)client.stopAdvertising()}
                .addOnFailureListener{pendingAdvertising=false;MemberSearchRuntime.googleStatus="retry"}
        }
        if(!discovering && !pendingDiscovery){
            pendingDiscovery=true
            client.startDiscovery(SERVICE,discovery,DiscoveryOptions.Builder().setStrategy(Strategy.P2P_CLUSTER).build())
                .addOnSuccessListener{pendingDiscovery=false;discovering=true;if(closed)client.stopDiscovery()}
                .addOnFailureListener{pendingDiscovery=false;MemberSearchRuntime.googleStatus="retry"}
        }
        MemberSearchRuntime.googleStatus=if(advertising && discovering)"running" else "starting"
        val now=SystemClock.elapsedRealtime();connecting.toMap().filterValues{now-it>=30000}.keys.forEach{connecting.remove(it);client.disconnectFromEndpoint(it);peers[it]?.let{id->exchange.attemptFailed("google",id)}}
        peers.toMap().forEach{(endpoint,id)->connect(endpoint,id)}
    }
    override fun close(){if(closed)return;closed=true;client.stopAdvertising();client.stopDiscovery();links.values.toList().forEach{it.close()};links.clear();client.stopAllEndpoints();peers.clear();retries.clear();connecting.clear();MemberSearchRuntime.googleStatus="off"}
    private fun failureReason(error:Throwable):String {
        val cause=error.cause?:error
        return if(cause is com.google.android.gms.common.api.ApiException)"api_${cause.statusCode}" else cause.javaClass.simpleName
    }
    companion object{private const val SERVICE="de.koenigsforst.bni_app.crosschapp.local.v1"}
}
