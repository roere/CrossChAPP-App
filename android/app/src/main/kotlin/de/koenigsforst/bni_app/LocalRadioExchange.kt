package de.koenigsforst.bni_app

import android.content.Context
import android.location.Location
import android.os.SystemClock
import org.json.JSONObject
import java.security.cert.X509Certificate
import java.util.concurrent.*

/** Local traffic never uses the server presence service. Only certificate renewal needs HTTPS. */
internal class LocalRadioExchange(private val context:Context,
    private val photoSource:(SearchSession,RadioCredentials)->LocalProfilePhoto={session,material->LocalProfilePhotoSource(context).read(session,material.identity)},
    private val sourceFor:(SearchSession)->RadioCredentialSource={LocalRadioCredentials(context,it)}) : AutoCloseable {
    @Volatile var credentials:RadioCredentials?=null;private set
    @Volatile var location:Location?=null
    @Volatile private var fingerprint:String?=null
    private var refreshAfter=0L
    private var refreshing=false
    @Volatile private var generation=0
    @Volatile private var closed=false
    private val issuer=Executors.newSingleThreadExecutor()
    private val contactWriter=Executors.newSingleThreadExecutor()
    private val contactFirst=ContactFirstPolicy(SystemClock::elapsedRealtime)
    @Volatile var contactWork:(()->Unit)?=null
    private val links=ConcurrentHashMap<String,Link>()
    private data class MeshStream(val origin:String,val link:Link,val window:MeshReceiveWindow)
    private val meshStreams=ConcurrentHashMap<String,MeshStream>()
    private val preferenceLock=Any()
    private val health=RadioLinkHealth(SystemClock::elapsedRealtimeNanos)
    @Volatile private var nodeId:String?=null
    @Volatile private var relay:MeshRelay?=null
    private val meshHandler=android.os.Handler(android.os.Looper.getMainLooper())
    private val meshTick=object:Runnable {
        override fun run(){if(!closed && choices.available && choices.local && choices.mesh && meshSupported){relay?.tick();meshHandler.postDelayed(this,1000)}}
    }
    private val meshSupported get()=credentials?.tls?.supportedSSLParameters?.protocols?.contains("TLSv1.3")==true
    @Volatile private var choices=SearchChoices()
    @Synchronized fun reconcile(session:SearchSession,settings:SearchChoices) {
        if(closed)return
        if(choices.mesh!=settings.mesh || choices.betaTest!=settings.betaTest)links.values.toList().forEach {it.close()}
        choices=settings
        meshHandler.removeCallbacks(meshTick)
        if(settings.available && settings.local && settings.mesh)meshHandler.postDelayed(meshTick,1000)
        if(fingerprint!=session.fingerprint){generation++;links.values.forEach { it.close() };links.clear();health.clear();contactFirst.clear();relay?.clear();meshStreams.clear();credentials=null;fingerprint=session.fingerprint;refreshAfter=0;refreshing=false}
        links.values.filter { !settings.enabled(it.channel) }.forEach {it.close()}
        if(!settings.available || !settings.local){links.values.forEach { it.close() };links.clear();relay?.clear();meshStreams.clear();MemberSearchRuntime.meshStatus="off";return}
        links.values.forEach { it.tick() }
        if(settings.mesh){if(meshSupported)relay?.tick();MemberSearchRuntime.meshStatus=if(credentials==null)"starting" else if(meshSupported)"running" else "unsupported"}
        else {relay?.clear();meshStreams.values.toList().forEach{it.link.close()};meshStreams.clear();MemberSearchRuntime.meshStatus="off"}
        val now=SystemClock.elapsedRealtime()
        if(refreshing||now<refreshAfter)return
        refreshing=true;refreshAfter=now+60000
        val run=generation
        issuer.execute {
            try {
                synchronized(this){if(run!=generation || closed)return@execute}
                val source=sourceFor(session)
                val cached=credentials ?: source.load()
                synchronized(this){
                    if(run!=generation || closed)return@execute
                    credentials=cached
                    RadioDiagnostics.event("identity",if(hasValidCredentials())"cache_ready" else "cache_missing")
                }
                // A failed refresh must not stall discovered peers that can use a valid offline certificate.
                if(hasValidCredentials())MemberSearchService.reconcileIfRunning()
                val value=source.refresh()
                synchronized(this){if(run==generation && !closed){
                    credentials=value;refreshAfter=SystemClock.elapsedRealtime()+3600000
                    RadioDiagnostics.event("identity","certificate_ready")
                }}
                MemberSearchService.reconcileIfRunning()
            }catch(error:Exception){synchronized(this){if(run==generation && !closed){
                RadioDiagnostics.event("identity",if(hasValidCredentials())"certificate_refresh_failed" else "certificate_unavailable",
                    reason=RadioCredentialFailure.reason(error))
            }}}
            finally{synchronized(this){if(run==generation)refreshing=false}}
        }
    }
    fun hasValidCredentials():Boolean=credentials?.certificate?.let {
        val now=System.currentTimeMillis();now>=it.notBefore.time && now<it.notAfter.time
    }?:false
    fun diagnosticState():Map<String,Any> = mapOf("credentialReady" to hasValidCredentials(),
        "credentialRemainingMinutes" to ((credentials?.certificate?.notAfter?.time?:0)-System.currentTimeMillis()).coerceAtLeast(0)/60000,
        "credentialRefreshing" to refreshing)

    fun open(channel:String,ownId:String,expectedId:String?,client:Boolean,send:(ByteArray)->Unit,disconnect:()->Unit,keyOverride:String?=null):Link? {
        val material=credentials ?: return null
        if(material.certificate.notAfter.time<=System.currentTimeMillis())return null
        val key=keyOverride?:"$channel:${expectedId?:java.util.UUID.randomUUID()}"
        if(links.size>=16 && (expectedId==null || contactFirst.pending(expectedId))){
            links.values.firstOrNull{!it.busy() && it.remoteId?.let{remote->!contactFirst.pending(remote)}==true}?.close()
        }
        if(links.size>=16||links.containsKey(key))return null
        val link=Link(key,channel,ownId,expectedId,material,client,send,disconnect)
        links[key]=link;return link
    }
    fun connected(channel:String,id:String)=links.values.any {it.channel==channel && it.remoteId==id && it.hello}
    fun inProgress(channel:String,id:String)=links.containsKey("$channel:$id")
    fun responsiveChannels()=links.values.filter{it.responsive()}.map{it.channel}.toSet()
    fun disconnect(channel:String,id:String){links.values.filter{it.channel==channel && it.remoteId==id}.forEach{it.close()}}
    fun transportLost(channel:String,id:String){links.values.filter{it.channel==channel && it.remoteId==id}.forEach{it.transportEnded()}}
    fun discovered(id:String){contactFirst.observed(id);if(contactFirst.pending(id))contactWork?.invoke()}
    fun pendingContacts()=contactFirst.pendingAny()
    fun contactPending(id:String)=contactFirst.pending(id)
    fun retryMillis(channel:String,id:String)=contactFirst.retryMillis(channel,id)
    fun attemptFailed(channel:String,id:String){
        contactFirst.failed(channel,id);val pending=contactFirst.pending(id);health.failed(channel,id,pending)
        BetaDiagnostics.raw(channel,"retry_decision",listOf(if(pending)1 else 0,health.retryDelayMillis(channel,id),if(pending)4 else 5),id)
        contactWork?.invoke()
    }
    fun tickContacts(){links.values.toList().forEach{it.tick()}}
    fun wants(channel:String,id:String):Boolean {
        if(connected(channel,id))return false
        if(!health.canAttempt(channel,id,contactFirst.pending(id)))return false
        if(choices.strategy!="automatic" || contactFirst.pending(id))return true
        return links.values.none {it.responsive() && it.remoteId==id && RadioTransportPolicy.rank(it.channel)<RadioTransportPolicy.rank(channel)}
    }
    @Synchronized fun node(id:String) {
        if(nodeId==id)return
        meshStreams.values.toList().forEach {it.link.close()};meshStreams.clear();relay?.clear();nodeId=id
        relay=MeshRelay(id,
            {links.filterValues {it.hello && it.meshCapable && it.channel!="mesh"}.keys},
            {key,packet->links[key]?.emit(packet)},
            {destination->if(id<destination && links.values.none{it.hello && it.remoteId==destination})openMesh(destination)},
            {origin,stream,sequence,bytes->
                val active=meshStreams[stream]?:if(origin<id)openMesh(origin,stream,false) else null
                if(active!=null && active.origin==origin)runCatching{active.window.receive(sequence,bytes)}.onFailure{active.link.close()}
            },now={SystemClock.elapsedRealtimeNanos()},failed={stream->meshStreams[stream]?.link?.close()})
    }
    private fun openMesh(destination:String,stream:String=java.util.UUID.randomUUID().toString().replace("-",""),client:Boolean=true):MeshStream? {
        if(!choices.mesh || !choices.available || !meshSupported || meshStreams.size>=8)return null
        val own=nodeId?:return null
        val sequence=java.util.concurrent.atomic.AtomicInteger()
        val link=open("mesh",own,destination,client,{bytes->
            bytes.asList().chunked(4096).forEach {relay?.transmit(destination,stream,sequence.getAndIncrement(),it.toByteArray())}
        },{meshStreams.remove(stream)},"mesh:$stream")?:return null
        val value=MeshStream(destination,link,MeshReceiveWindow{link.pipe.receive(it)})
        meshStreams[stream]=value;MemberSearchRuntime.seen(destination,"mesh");link.start();return value
    }
    private fun preferred(active:Link):Boolean = synchronized(preferenceLock) {
        if(choices.strategy!="automatic")return@synchronized true
        val remote=active.remoteId?:return@synchronized true
        if(contactFirst.pending(remote) || active.busy())return@synchronized true
        val peer=active.identity?.optString("peer_id")?:return@synchronized true
        val others=links.values.filter {it!==active && it.hello && it.identity?.optString("peer_id")==peer}
        val ready=(others+active).filter{it.responsive() && !contactFirst.pending(it.remoteId?:"")}
        val best=ready.minWithOrNull(compareBy<Link>{RadioTransportPolicy.rank(it.channel)}.thenBy{it.key})?:return@synchronized true
        // Keep the working link until the replacement answers an application request.
        if(!active.responsive())return@synchronized RadioTransportPolicy.rank(active.channel)<RadioTransportPolicy.rank(best.channel)
        if(best!==active)return@synchronized false
        others.filter {!it.busy() && (it.responsive() || RadioTransportPolicy.rank(it.channel)>=RadioTransportPolicy.rank(best.channel))}
            .forEach {it.close()};return@synchronized true
    }
    fun profile(peerId:String):String = profileDetails(peerId).card
    fun profileDetails(peerId:String):RadioProfile {
        require(peerId.matches(Regex("[a-f0-9]{64}")))
        val link=links.values.filter { it.identity?.optString("peer_id")==peerId && it.hello }
            .minWithOrNull(compareBy<Link>{if(it.responsive())0 else 1}.thenBy{RadioTransportPolicy.rank(it.channel)}) ?: error("peer_unavailable")
        return link.profile()
    }
    fun photo(peerId:String):LocalProfilePhoto {
        require(peerId.matches(Regex("[a-f0-9]{64}")))
        val link=links.values.filter{it.identity?.optString("peer_id")==peerId && it.hello}
            .minWithOrNull(compareBy<Link>{if(it.responsive())0 else 1}.thenBy{RadioTransportPolicy.rank(it.channel)})
            ?:return LocalProfilePhoto()
        return link.photo()
    }
    override fun close(){synchronized(this){closed=true;generation++;credentials=null;meshHandler.removeCallbacksAndMessages(null);contactFirst.clear();links.values.toList().forEach { it.close() };links.clear();meshStreams.clear();relay?.clear();relay=null;MemberSearchRuntime.meshStatus="off"};issuer.shutdownNow();contactWriter.shutdownNow()}

    inner class Link(val key:String,val channel:String,private val ownId:String,private val expectedId:String?,
        private val material:RadioCredentials,private val client:Boolean,send:(ByteArray)->Unit,private val disconnect:()->Unit):AutoCloseable {
        private val connectionId=java.util.UUID.randomUUID().toString()
        private val terminated=java.util.concurrent.atomic.AtomicBoolean()
        private val linkFingerprint=fingerprint
        private val linkGeneration=generation
        private val recording=java.util.concurrent.atomic.AtomicBoolean()
        @Volatile private var nextContactWrite=0L
        @Volatile private var busyUntil=0L
        fun busy()=profileResult!=null || photoResult!=null || SystemClock.elapsedRealtimeNanos()<busyUntil
        private fun recordContact(observedAt:Long=System.currentTimeMillis()) {
            if(closed || linkGeneration!=generation || linkFingerprint!=fingerprint || !recording.compareAndSet(false,true))return
            val person=identity?.let{JSONObject(it.toString())}?:run{recording.set(false);return}
            val id=remoteId?:run{recording.set(false);return}
            val session=SearchSession.read(context)?.takeIf{it.fingerprint==linkFingerprint}?:run{recording.set(false);return}
            try {contactWriter.execute {
                try {
                    synchronized(this@LocalRadioExchange){check(!closed && linkGeneration==generation && linkFingerprint==fingerprint)}
                    EncounterJournal.contact(context,session,person,observedAt)
                    synchronized(this@LocalRadioExchange){
                        if(closed || linkGeneration!=generation || linkFingerprint!=fingerprint)return@execute
                        val first=contactFirst.pending(id);contactFirst.saved(id);nextContactWrite=SystemClock.elapsedRealtime()+30000
                        if(first)BetaDiagnostics.offer(channel,"encounter_saved",id,duration=contactFirst.elapsed(id))
                    }
                    meshHandler.post{if(!closed && linkGeneration==generation)links.values.filter{it.identity?.optString("peer_id")==person.optString("peer_id")}.forEach{if(!preferred(it))it.close()}}
                } catch(_:Exception){
                    if(!closed && linkGeneration==generation){
                        BetaDiagnostics.offer(channel,"encounter_save_failed",id,reason="IOException")
                        if(System.currentTimeMillis()-observedAt<86400000L)meshHandler.postDelayed({recordContact(observedAt)},2000)
                    }
                } finally {recording.set(false)}
            }}catch(_:RejectedExecutionException){recording.set(false)}
        }
        @Volatile var identity:JSONObject?=null;private set
        @Volatile var hello=false;private set
        @Volatile var meshCapable=false;private set
        @Volatile var remoteId:String?=null;private set
        @Volatile private var photoCapable=false
        @Volatile private var statusCapable=false
        private var fieldsCapable=false
        private val diagnosticOffer=java.util.UUID.randomUUID().toString().replace("-","")
        private var diagnosticTrace:String?=null
        private var diagnosticOperation=0
        private fun diagnostic(stage:String,peer:String,reason:String="",operation:Int?=null,duration:Int=0){
            BetaDiagnostics.offer("profile",stage,peer,reason,operation,duration,if(choices.betaTest)diagnosticTrace?:""else "")
        }
        @Volatile private var markerStatusCapable=false
        private var photoRequest:String?=null
        private var photoResult:CompletableFuture<LocalProfilePhoto>?=null
        private var queryId=0
        private val queries=ConcurrentHashMap<Int,Long>()
        private var nextQuery=0L
        @Volatile private var lastResponse=0L
        @Volatile private var answered=false
        fun responsive()=hello && answered && SystemClock.elapsedRealtimeNanos()-lastResponse<30000000000L
        @Volatile private var profileResult:CompletableFuture<RadioProfile>?=null
        private val engine=material.tls.createSSLEngine().also {
            it.useClientMode=client;if(!client)it.needClientAuth=true
            it.enabledProtocols=it.supportedProtocols.filter { p->p in (if(channel=="mesh")setOf("TLSv1.3") else setOf("TLSv1.3","TLSv1.2")) }.toTypedArray()
        }
        val pipe=RadioTlsPipe(engine,send,::authenticated,::message,::ended,
            failure={RadioDiagnostics.event(channel,"stream_failed",remoteId?:expectedId?:"",it.reason,connection=it.connection,duration=it.elapsedMs)})
        fun start(){expectedId?.let {MemberSearchRuntime.stage(it,channel,"connecting")};RadioDiagnostics.event(channel,"connecting",expectedId?:"");RadioDiagnostics.event(channel,"connection_started",expectedId?:"",connection=pipe.diagnostic());Thread({pipe.run()},"crosschapp-$channel-tls").start()}
        fun emit(json:JSONObject)=pipe.send(json.toString().toByteArray(Charsets.UTF_8))
        private fun authenticated(cert:X509Certificate) {
            material.certificate.checkValidity()
            val person=LocalRadioCredentials.identity(cert)
            require(person.getString("peer_id")!=material.identity.getString("peer_id"))
            identity=person
            val hello=JSONObject().put("type","hello").put("id",ownId).put("photo_version",1).put("status_version",1).put("profile_fields_version",1).put("marker_status_version",1).put("mesh_version",if(channel!="mesh" && choices.mesh && meshSupported)1 else 0)
            if(choices.betaTest)hello.put("diagnostics_trace",diagnosticOffer)
            emit(hello)
        }
        @Synchronized fun tick() {
            if(!hello)return
            try {
                material.certificate.checkValidity();(engine.session.peerCertificates.first() as X509Certificate).checkValidity()
                val now=SystemClock.elapsedRealtimeNanos()
                if(now-lastResponse>=30000000000L){finish("response_timeout",false);return}
                if(now>=nextQuery) {
                    nextQuery=now+15000000000L;queries.clear();val id=++queryId;queries[id]=now
                    emit(JSONObject().put("type","query").put("request",id))
                }
            }catch(_:Exception){close()}
        }
        private fun message(bytes:ByteArray) {
            val session=SearchSession.read(context)
            require(session?.fingerprint==linkFingerprint && linkFingerprint==fingerprint && session!=null && !MemberSearchPrefs(context).blocked(session))
            val choices=MemberSearchPrefs(context).choices(session.account)
            require(choices.enabled(channel))
            val json=JSONObject(String(bytes,Charsets.UTF_8))
            val person=requireNotNull(identity)
            when(json.getString("type")) {
                "hello"->{
                    require(!hello);val other=json.getString("id");require(other.matches(Regex("[a-f0-9]{16}")) && other!=ownId && (expectedId==null||other==expectedId))
                    if(choices.strategy=="automatic" && !health.canAttempt(channel,other,contactFirst.pending(other))){close();return}
                    remoteId=other;hello=true;lastResponse=SystemClock.elapsedRealtimeNanos();discovered(other)
                    diagnosticTrace=BetaDiagnosticWire.trace(choices.betaTest,diagnosticOffer,json.optString("diagnostics_trace"));diagnosticTrace?.let{BetaDiagnostics.trace(channel,other,person.getString("peer_id"),it)}
                    photoCapable=json.optInt("photo_version")==1
                    statusCapable=json.optInt("status_version")==1
                    fieldsCapable=json.optInt("profile_fields_version")==1
                    markerStatusCapable=json.optInt("marker_status_version")==1
                    meshCapable=json.optInt("mesh_version")==1
                    if(!preferred(this)){close();return}
                    MemberSearchRuntime.verified(other,channel,person,connectionId)
                    RadioDiagnostics.event(channel,"authenticated",other)
                    BetaDiagnostics.offer(channel,"contact_authenticated",other,duration=contactFirst.elapsed(other),connection=pipe.diagnostic())
                    recordContact();tick()
                }
                "query"->{
                    require(hello);MemberSearchRuntime.seen(requireNotNull(remoteId),channel)
                    val reply=JSONObject().put("type","fix").put("request",json.getInt("request"))
                    val fix=location?.let(::Location);val now=SystemClock.elapsedRealtimeNanos()
                    if(fix!=null && PresenceWire.freshFix(fix.latitude,fix.longitude,fix.accuracy.toDouble(),now-fix.elapsedRealtimeNanos)) {
                        reply.put("age_ms",(now-fix.elapsedRealtimeNanos+999999)/1000000).put("latitude",fix.latitude).put("longitude",fix.longitude)
                            .put("accuracy",fix.accuracy.toDouble()).put("observed_at",PresenceWire.wireTime(fix.time))
                    }
                    emit(ProfileStatusWire.marker(reply,LocalProfileStatus(context).read(session.account),markerStatusCapable))
                }
                "fix"->{
                    require(hello);val started=queries.remove(json.getInt("request"))?:return
                    val now=SystemClock.elapsedRealtimeNanos();require(now>=started && now-started<=10000000000L)
                    MemberSearchRuntime.seen(requireNotNull(remoteId),channel)
                    if(!json.has("age_ms")){responded();RadioDiagnostics.event(channel,"gps_unavailable",remoteId?:"");return}
                    val age=json.getLong("age_ms");require(age in 0..60000)
                    val latitude=json.getDouble("latitude");val longitude=json.getDouble("longitude");val accuracy=json.getDouble("accuracy")
                    require(PresenceWire.freshFix(latitude,longitude,accuracy,age*1000000L+now-started))
                    val expiry=LocalRadioFreshness.deadline(started,now,age)
                    require(expiry>now)
                    MemberSearchRuntime.position(requireNotNull(remoteId),channel,latitude,longitude,accuracy,json.getString("observed_at"),expiry,connectionId,
                        ProfileStatusWire.markerStatus(json,markerStatusCapable))
                    responded()
                    RadioDiagnostics.event(channel,"gps_received",remoteId?:"")
                }
                "photo_request"->{
                    require(hello && photoCapable)
                    busyUntil=SystemClock.elapsedRealtimeNanos()+15000000000L
                    val request=json.getString("request");require(request.matches(Regex("[a-f0-9]{32}")))
                    val photo=runCatching{photoSource(session,material)}.getOrDefault(LocalProfilePhoto())
                    emit(ProfilePhotoWire.response(request,photo))
                }
                "photo"->{
                    require(hello && photoCapable)
                    synchronized(this){
                        if(photoRequest!=json.optString("request") || photoResult==null)return
                        val photo=ProfilePhotoWire.read(json,LocalProfilePhotoSource.Companion::validImage)
                        photoResult?.complete(photo)
                        RadioDiagnostics.event(channel,if(photo.bytes!=null)"photo_received" else "photo_unavailable",remoteId?:"")
                    }
                }
                "profile_request"->{
                    busyUntil=SystemClock.elapsedRealtimeNanos()+15000000000L
                    require(hello)
                    val operation=if(choices.betaTest&&diagnosticTrace!=null)json.optInt("diagnostic_request").takeIf{it in -1000000..1000000}?:0 else 0
                    diagnostic("profile_request_received",person.getString("peer_id"),operation=operation)
                    val response=ProfileStatusWire.response(material.card,LocalProfileStatus(context).read(session.account),statusCapable)
                    if(fieldsCapable)runCatching{LocalPublicProfileSource(context).read(session,material.identity)}.getOrNull()?.let{response.put("profile_fields",JSONObject(it))}
                    if(choices.betaTest&&diagnosticTrace!=null&&operation!=0)response.put("diagnostic_request",operation)
                    emit(response)
                    diagnostic("profile_response_queued",person.getString("peer_id"),operation=operation)
                }
                "profile"->{
                    require(hello);val card=json.getString("card")
                    require(card.toByteArray(Charsets.UTF_8).size<=4096 && LocalRadioCredentials.sha256(card)==person.getString("card_sha256"))
                    val pending=synchronized(this){profileResult.also { profileResult=null }}
                    try{val profile=ProfileStatusWire.read(json,statusCapable,fieldsCapable,person.getString("member_id"));pending?.complete(profile);diagnostic(if(pending!=null)"profile_received"else"profile_discarded",person.getString("peer_id"),operation=if(choices.betaTest&&diagnosticTrace!=null)json.optInt("diagnostic_request").takeIf{it in -1000000..1000000}?:0 else 0)}
                    catch(error:Exception){pending?.completeExceptionally(error);diagnostic("profile_error",person.getString("peer_id"),error.javaClass.simpleName);throw error}
                }
                "mesh"->{
                    require(hello && channel!="mesh" && meshCapable && choices.mesh)
                    val ingress=IngressLinkPolicy.resolve(key,remoteId,
                        mapOf(key to IngressLinkPolicy.Link(requireNotNull(remoteId),this)),{links[key]})
                    if(ingress!=null)relay?.receive(key,json)
                }
                else->error("protocol")
            }
        }
        fun photo():LocalProfilePhoto {
            val pending=synchronized(this){
                if(!hello || !photoCapable || photoResult!=null)return LocalProfilePhoto()
                photoRequest=java.util.UUID.randomUUID().toString().replace("-","")
                CompletableFuture<LocalProfilePhoto>().also{photoResult=it}
            }
            try {
                emit(JSONObject().put("type","photo_request").put("request",photoRequest))
                return pending.get(10,TimeUnit.SECONDS)
            }catch(_:Exception){return LocalProfilePhoto()}
            finally{synchronized(this){if(photoResult===pending){photoResult=null;photoRequest=null}}}
        }
        fun profile():RadioProfile {
            val result=synchronized(this) {
                check(hello && profileResult==null)
                CompletableFuture<RadioProfile>().also { profileResult=it }
            }
            val started=SystemClock.elapsedRealtime();val peer=identity?.optString("peer_id")?:""
            diagnosticOperation=if(kotlin.math.abs(diagnosticOperation)>=999999)1 else kotlin.math.abs(diagnosticOperation)+1
            val operation=if(client)diagnosticOperation else -diagnosticOperation
            BetaDiagnostics.operation(channel,peer,operation);diagnostic("profile_request",peer,operation=operation)
            try {val request=JSONObject().put("type","profile_request");if(choices.betaTest&&diagnosticTrace!=null)request.put("diagnostic_request",operation);emit(request);return result.get(10,TimeUnit.SECONDS).also{diagnostic("profile_loaded",peer,operation=operation,duration=(SystemClock.elapsedRealtime()-started).toInt())}}
            catch(error:Exception){diagnostic(if(error is TimeoutException)"profile_timeout" else "profile_error",peer,error.javaClass.simpleName,operation,(SystemClock.elapsedRealtime()-started).toInt());throw error}
            finally {synchronized(this){if(profileResult===result)profileResult=null}}
        }
        private fun responded() {
            lastResponse=SystemClock.elapsedRealtimeNanos();answered=true
            remoteId?.let{contactFirst.observed(it)}
            if(SystemClock.elapsedRealtime()>=nextContactWrite)recordContact()
            remoteId?.let{health.responsive(channel,it)}
            if(!preferred(this))close()
        }
        private fun finish(reason:String,intentional:Boolean) {
            if(!terminated.compareAndSet(false,true))return
            hello=false;queries.clear();photoResult?.complete(LocalProfilePhoto());photoResult=null;photoRequest=null;profileResult?.completeExceptionally(IllegalStateException("peer_unavailable"))
            links.remove(key,this);(remoteId?:expectedId)?.let { MemberSearchRuntime.disconnected(it,channel,reason,connectionId) }
            if(!intentional)(remoteId?:expectedId)?.let{attemptFailed(channel,it)}
            RadioDiagnostics.event(channel,reason,remoteId?:expectedId?:"")
            pipe.close()
            disconnect()
        }
        private fun ended(reason:String)=finish(reason,false)
        fun transportEnded()=finish("transport_disconnected",false)
        override fun close()=finish("disconnected",true)
    }
}
