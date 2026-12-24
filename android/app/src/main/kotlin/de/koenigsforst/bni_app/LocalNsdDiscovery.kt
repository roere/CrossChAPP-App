@file:Suppress("DEPRECATION")
package de.koenigsforst.bni_app

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import java.util.ArrayDeque

/* Adapted from Bonsoir Android 7.1.4, Copyright (c) 2019 Hugo DELAUNAY "Skyost".
 * MIT license: assets/third_party_licenses/bonsoir.txt.
 * Maintained local fork: no Flutter engine, coroutines or external plugin lifecycle.
 * Registration, resolution queue and disposal are owned by the native search service. */
internal class LocalNsdDiscovery(context:Context,private val ownId:String,port:Int,
    private val found:(String,NsdServiceInfo)->Unit,private val lost:(String)->Unit,private val state:(String)->Unit) : AutoCloseable {
    private val manager=context.getSystemService(NsdManager::class.java)
    private val handler=Handler(Looper.getMainLooper())
    private val queue=ArrayDeque<NsdServiceInfo>()
    private var resolving=false
    private var closed=false
    private var registered=false
    private var discovering=false
    @Volatile var healthy=true;private set
    private val names=mutableMapOf<String,String>()
    private val registration=object:NsdManager.RegistrationListener {
        override fun onServiceRegistered(info:NsdServiceInfo){if(closed)runCatching{manager.unregisterService(this)} else {registered=true;state("running");RadioDiagnostics.event("lan","advertising")}}
        override fun onRegistrationFailed(info:NsdServiceInfo,error:Int){healthy=false;state("retry");RadioDiagnostics.event("lan","registration_failed",reason="nsd_$error")}
        override fun onServiceUnregistered(info:NsdServiceInfo){registered=false}
        override fun onUnregistrationFailed(info:NsdServiceInfo,error:Int)=Unit
    }
    private val discovery=object:NsdManager.DiscoveryListener {
        override fun onDiscoveryStarted(type:String){discovering=true;RadioDiagnostics.event("lan","discovery_running");if(closed)runCatching{manager.stopServiceDiscovery(this)}}
        override fun onServiceFound(info:NsdServiceInfo){handler.post {
            if(!closed && info.serviceType.trimEnd('.')==TYPE.trimEnd('.') && queue.size<100){queue.add(info);resolveNext()}
        }}
        override fun onServiceLost(info:NsdServiceInfo){handler.post{names.remove(info.serviceName)?.let(lost)}}
        override fun onDiscoveryStopped(type:String){discovering=false}
        override fun onStartDiscoveryFailed(type:String,error:Int){discovering=false;healthy=false;state("retry");RadioDiagnostics.event("lan","discovery_failed",reason="nsd_$error")}
        override fun onStopDiscoveryFailed(type:String,error:Int)=Unit
    }
    init {
        val info=NsdServiceInfo().also {it.serviceName="crosschapp-$ownId";it.serviceType=TYPE;it.port=port;it.setAttribute("id",ownId);it.setAttribute("v","1")}
        manager.registerService(info,NsdManager.PROTOCOL_DNS_SD,registration)
        manager.discoverServices(TYPE,NsdManager.PROTOCOL_DNS_SD,discovery)
    }
    private fun resolveNext() {
        if(closed || resolving || queue.isEmpty())return
        resolving=true
        val info=queue.removeFirst()
        val timeout=Runnable {if(resolving){healthy=false;state("retry")}}
        handler.postDelayed(timeout,10000)
        try { manager.resolveService(info,object:NsdManager.ResolveListener {
            override fun onResolveFailed(service:NsdServiceInfo,error:Int){handler.post{handler.removeCallbacks(timeout);resolving=false;RadioDiagnostics.event("lan","resolve_failed",reason="nsd_$error");resolveNext()}}
            override fun onServiceResolved(service:NsdServiceInfo){handler.post{
                handler.removeCallbacks(timeout);resolving=false
                if(!closed) {
                    val id=service.attributes["id"]?.toString(Charsets.UTF_8)
                    if(id!=null && id!=ownId && id.matches(Regex("[a-f0-9]{16}")) && service.attributes["v"]?.toString(Charsets.UTF_8)=="1" && service.port in 1..65535){names[service.serviceName]=id;found(id,service)}
                }
                resolveNext()
            }}
        }) }catch(_:Exception){handler.removeCallbacks(timeout);resolving=false;state("retry")}
    }
    override fun close() {
        if(closed)return;closed=true;handler.removeCallbacksAndMessages(null);queue.clear()
        if(discovering)runCatching {manager.stopServiceDiscovery(discovery)}
        if(registered)runCatching {manager.unregisterService(registration)}
    }
    companion object { const val TYPE="_crosschapp._tcp." }
}
