@file:Suppress("DEPRECATION")
package de.koenigsforst.bni_app

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import java.util.ArrayDeque

internal interface LocalNsdApi {
    fun registerService(info:NsdServiceInfo,listener:NsdManager.RegistrationListener)
    fun unregisterService(listener:NsdManager.RegistrationListener)
    fun discoverServices(type:String,listener:NsdManager.DiscoveryListener)
    fun stopServiceDiscovery(listener:NsdManager.DiscoveryListener)
    fun resolveService(info:NsdServiceInfo,listener:NsdManager.ResolveListener)
}
private class AndroidLocalNsdApi(context:Context):LocalNsdApi {
    private val manager=context.getSystemService(NsdManager::class.java)
    override fun registerService(info:NsdServiceInfo,listener:NsdManager.RegistrationListener){manager.registerService(info,NsdManager.PROTOCOL_DNS_SD,listener)}
    override fun unregisterService(listener:NsdManager.RegistrationListener){manager.unregisterService(listener)}
    override fun discoverServices(type:String,listener:NsdManager.DiscoveryListener){manager.discoverServices(type,NsdManager.PROTOCOL_DNS_SD,listener)}
    override fun stopServiceDiscovery(listener:NsdManager.DiscoveryListener){manager.stopServiceDiscovery(listener)}
    override fun resolveService(info:NsdServiceInfo,listener:NsdManager.ResolveListener){manager.resolveService(info,listener)}
}

/* Adapted from Bonsoir Android 7.1.4, Copyright (c) 2019 Hugo DELAUNAY "Skyost".
 * MIT license: assets/third_party_licenses/bonsoir.txt.
 * Maintained local fork: no Flutter engine, coroutines or external plugin lifecycle.
 * Registration, resolution queue and disposal are owned by the native search service. */
internal class LocalNsdDiscovery(context:Context,private val ownId:String,port:Int,
    private val found:(String,NsdServiceInfo)->Unit,private val lost:(String)->Unit,private val state:(String)->Unit,
    private val manager:LocalNsdApi=AndroidLocalNsdApi(context)) : AutoCloseable {
    private val handler=Handler(Looper.getMainLooper())
    private data class Resolve(val service:NsdServiceInfo,val previous:NsdServiceInfo?=null)
    private val queue=ArrayDeque<Resolve>()
    private val queuedNames=mutableSetOf<String>()
    private val visibleNames=mutableSetOf<String>()
    private var resolution=0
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
            if(!closed && info.serviceType.trimEnd('.')==TYPE.trimEnd('.')){visibleNames.add(info.serviceName);enqueue(info)}
        }}
        override fun onServiceLost(info:NsdServiceInfo){handler.post{visibleNames.remove(info.serviceName);names.remove(info.serviceName)?.let(lost)}}
        override fun onDiscoveryStopped(type:String){discovering=false}
        override fun onStartDiscoveryFailed(type:String,error:Int){discovering=false;healthy=false;state("retry");RadioDiagnostics.event("lan","discovery_failed",reason="nsd_$error")}
        override fun onStopDiscoveryFailed(type:String,error:Int)=Unit
    }
    init {
        val info=NsdServiceInfo().also {it.serviceName="crosschapp-$ownId";it.serviceType=TYPE;it.port=port;it.setAttribute("id",ownId);it.setAttribute("v","1")}
        manager.registerService(info,registration)
        manager.discoverServices(TYPE,discovery)
    }
    fun refresh(id:String,previous:NsdServiceInfo){handler.post{
        if(!closed && names[previous.serviceName]==id && previous.serviceName in visibleNames)enqueue(previous,previous)
    }}
    private fun enqueue(info:NsdServiceInfo,previous:NsdServiceInfo?=null){
        if(closed || queue.size>=100 || !queuedNames.add(info.serviceName))return
        queue.add(Resolve(NsdServiceInfo().also{it.serviceName=info.serviceName;it.serviceType=info.serviceType},previous));resolveNext()
    }
    private fun resolveNext() {
        if(closed || resolving || queue.isEmpty())return
        resolving=true
        val request=queue.removeFirst();val info=request.service;val ticket=++resolution
        val started=android.os.SystemClock.elapsedRealtime()
        val timeout=Runnable {if(!closed && resolution==ticket && resolving){healthy=false;state("retry")}}
        handler.postDelayed(timeout,10000)
        try { manager.resolveService(info,object:NsdManager.ResolveListener {
            override fun onResolveFailed(service:NsdServiceInfo,error:Int){handler.post{if(closed || ticket!=resolution)return@post;handler.removeCallbacks(timeout);queuedNames.remove(info.serviceName);resolving=false;RadioDiagnostics.event("lan","resolve_failed",reason="nsd_$error");resolveNext()}}
            override fun onServiceResolved(service:NsdServiceInfo){handler.post{
                if(closed || ticket!=resolution)return@post
                handler.removeCallbacks(timeout);queuedNames.remove(info.serviceName);resolving=false
                if(service.serviceName in visibleNames) {
                    val id=service.attributes["id"]?.toString(Charsets.UTF_8)
                    if(id!=null && id!=ownId && id.matches(Regex("[a-f0-9]{16}")) && service.attributes["v"]?.toString(Charsets.UTF_8)=="1" && service.port in 1..65535){
                        request.previous?.let{old->
                            fun addresses(value:NsdServiceInfo)=if(android.os.Build.VERSION.SDK_INT>=34)value.hostAddresses else listOfNotNull(value.host)
                            val current=addresses(service)
                            BetaDiagnostics.raw("lan","endpoint_refreshed",listOf(if(old.port!=service.port)1 else 0,if(addresses(old).toSet()!=current.toSet())1 else 0,current.size.coerceAtMost(100),(android.os.SystemClock.elapsedRealtime()-started).coerceIn(0,120000).toInt()))
                        }
                        names.put(service.serviceName,id)?.takeIf{it!=id}?.let(lost);found(id,service)
                    }
                }
                resolveNext()
            }}
        }) }catch(_:Exception){handler.removeCallbacks(timeout);queuedNames.remove(info.serviceName);resolving=false;state("retry");resolveNext()}
    }
    override fun close() {
        if(closed)return;closed=true;resolution++;handler.removeCallbacksAndMessages(null);queue.clear();queuedNames.clear();visibleNames.clear()
        if(discovering)runCatching {manager.stopServiceDiscovery(discovery)}
        if(registered)runCatching {manager.unregisterService(registration)}
    }
    companion object { const val TYPE="_crosschapp._tcp." }
}
