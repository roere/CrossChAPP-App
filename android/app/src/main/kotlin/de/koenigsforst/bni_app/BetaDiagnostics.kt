@file:Suppress("MissingPermission")
package de.koenigsforst.bni_app

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.PowerManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.work.*
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/** Opt-in technical telemetry. Peer lookup keys live in RAM and never enter a report. */
internal object BetaDiagnostics {
    private const val DOCUMENT="beta-diagnostics.bin"
    private const val JOB="crosschapp-beta-diagnostics"
    private const val PERIODIC="crosschapp-beta-diagnostics-periodic"
    private const val TAG="crosschapp-beta-diagnostics-all"
    private val lock=Any()
    private val uploadLock=java.util.concurrent.locks.ReentrantLock()
    private val handler by lazy {Handler(Looper.getMainLooper())}
    private val io=java.util.concurrent.Executors.newSingleThreadExecutor()
    private var context:Context?=null
    @Volatile private var enabled=false
    @Volatile private var enabledChannels=0
    @Volatile private var fingerprint:String?=null
    private var reconciled:String?=null
    private data class Event(val time:Long,val channel:Int,val stage:Int,val reason:Int,val trace:String,val operation:Int,val duration:Int,val sequence:Int,val flags:Int,val channels:Int,val connection:RadioConnectionDiagnostic?,val raw:List<Long>?)
    private val traces=BetaDiagnosticTraces()
    private val events=ArrayDeque<Event>()
    private val cooldown=linkedMapOf<String,Long>()
    private var runId=java.util.UUID.randomUUID().toString().replace("-","")
    private var sequence=0
    private var pendingKind="sample"
    private var sampleCount=0
    private var pending=false
    private val rawStates=linkedMapOf<String,List<Long>>()
    private data class PendingRaw(val wall:Long,val run:String,val event:Event)
    private val pendingRaw=ArrayDeque<PendingRaw>()
    private var rawWriteScheduled=false
    private var pendingRawGap=false
    private var pendingStorageGap=false
    private data class RawBatch(val key:String?,val rows:List<PendingRaw>,val overflow:Boolean,val storageFailure:Boolean)
    @Volatile private var baseEnvironment:JSONObject?=null
    @Volatile private var deferredUntil=0L
    fun optedIn(context:Context):Boolean=runCatching{SearchSession.read(context)?.let{MemberSearchPrefs(context).choices(it.account).betaTest}==true}.getOrDefault(false)
    fun reconcile(input:Context,force:Boolean=false){
        try{applyReconcile(input,force)}catch(_:Exception){enabled=false}
    }
    private fun applyReconcile(input:Context,force:Boolean){
        val app=input.applicationContext;context=app;val wasEnabled=enabled
        val session=SearchSession.read(app);val consent=session!=null&&MemberSearchPrefs(app).choices(session.account).betaTest
        enabledChannels=if(consent)channelFlags(MemberSearchPrefs(app).choices(session!!.account))else 0
        val key=if(consent)session!!.account+":"+session.fingerprint else "off"
        val changed=synchronized(lock){if(!force&&reconciled==key)return;val changed=reconciled!=key;reconciled=key;if(changed){enabled=false;fingerprint=null;events.clear();traces.clear();cooldown.clear();rawStates.clear();pendingRaw.clear();rawWriteScheduled=false;pendingRawGap=false;pendingStorageGap=false;deferredUntil=0;sampleCount=0;sequence=0;runId=java.util.UUID.randomUUID().toString().replace("-","");pending=false};changed}
        if(changed)handler.removeCallbacksAndMessages(null)
        if(!consent){synchronized(MemberVault.accessLock){MemberVault(app).deleteDocument(DOCUMENT)};WorkManager.getInstance(app).cancelUniqueWork(JOB);WorkManager.getInstance(app).cancelUniqueWork(PERIODIC);WorkManager.getInstance(app).cancelAllWorkByTag(TAG);return}
        val current=requireNotNull(session)
        val state=synchronized(MemberVault.accessLock){
            if(SearchSession.read(app)!=current||!MemberSearchPrefs(app).choices(current.account).betaTest)return
            val vault=MemberVault(app);val old=runCatching{vault.readDocument(DOCUMENT)?.let(::JSONObject)}.getOrNull()
            BetaDiagnosticQueue.owned(old,current.account,current.fingerprint,System.currentTimeMillis()).also{vault.writeDocument(DOCUMENT,it.toString())}
        }
        synchronized(lock){if(reconciled==key){fingerprint=key;enabled=state.optBoolean("serverEnabled",true)}}
        if(wasEnabled!=enabled)synchronized(lock){rawStates.clear()}
        deferredUntil=state.optLong("uploadNotBefore")
        if(enabled&&(changed||!wasEnabled)){
            val currentRun=runId
            io.execute{runCatching{withState(app,key){saved->
                if(saved.optString("openRun")!=currentRun){
                    if(saved.has("openRun"))BetaRawJournal.markGap(saved,0,rawRecord("recording_gap",listOf(0)))
                    if(saved.optBoolean("loggingDisabled"))BetaRawJournal.markGap(saved,5,rawRecord("recording_gap",listOf(5)))
                    saved.remove("loggingDisabled")
                    saved.put("openRun",currentRun)
                    val row=rawRecord("coverage_started",listOf(0))
                    BetaRawJournal.append(saved,row,System.currentTimeMillis()){rawRecord("recording_gap",listOf(it))}
                }
            }}}
        }
        val constraints=Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()
        WorkManager.getInstance(app).enqueueUniquePeriodicWork(PERIODIC,ExistingPeriodicWorkPolicy.KEEP,
            PeriodicWorkRequestBuilder<BetaDiagnosticsWorker>(6,TimeUnit.HOURS).setConstraints(constraints).addTag(TAG).build())
        val stale=System.currentTimeMillis()-state.optLong("configAt")>=6*3600000L
        if(state.getJSONArray("queue").length()>0||stale)schedule(app,if(stale&&!state.optBoolean("deferConfig"))0 else deferredUntil)
    }
    fun trace(channel:String,alias:String,peer:String,id:String){synchronized(lock){if(enabled)traces.connect(channel,alias,peer,id)}}
    fun operation(channel:String,peer:String,operation:Int){synchronized(lock){traces.operation(channel,peer,operation)}}
    fun raw(channel:String,stage:String,values:List<Number>,peer:String=""){
        if(!enabled||!BetaRawWire.valid(stage,values))return
        if(stage in BetaRawWire.states)synchronized(lock){
            val key="$channel:$stage";val signature=BetaRawWire.signature(stage,values)
            if(rawStates[key]==signature)return
            rawStates[key]=signature.toList();while(rawStates.size>96)rawStates.remove(rawStates.keys.first())
        }
        offer(channel,stage,peer,traceId=if(stage=="signal_observed")""else null,raw=values)
    }
    fun offer(channel:String,stage:String,peer:String="",reason:String="",operation:Int?=null,duration:Int=0,traceId:String?=null,connection:RadioConnectionDiagnostic?=null,raw:List<Number>?=null){
        if(!enabled)return
        if(raw!=null&&!BetaRawWire.valid(stage,raw))return
        val c=BetaDiagnosticWire.channels.indexOf(channel);val s=BetaDiagnosticWire.events.indexOf(stage);if(c<0||s<0)return
        val now=SystemClock.elapsedRealtime();var trigger:String?=null;val run=fingerprint
        val flags=context?.let(::environmentFlags)?:0;val channels=enabledChannels
        synchronized(lock){
            if(!enabled||run!=fingerprint)return
            val trace=if(traceId==null)traces.find(channel,peer)else if(traceId.isEmpty())null else traces.byId(traceId)?:BetaDiagnosticTraces.Trace(traceId);if(events.size>=300)events.removeFirst()
            val event=Event(now,c,s,BetaDiagnosticWire.reason(reason),trace?.id?:"",operation?:trace?.operation?:0,duration.coerceIn(0,120000),++sequence,flags,channels,connection,raw?.map{it.toLong()})
            events.addLast(event)
            if(raw!=null&&stage in BetaRawWire.states){
                if(pendingRaw.size>=BetaRawJournal.CAPACITY){pendingRaw.removeFirst();pendingRawGap=true}
                pendingRaw.addLast(PendingRaw(System.currentTimeMillis(),runId,event))
                if(!rawWriteScheduled){rawWriteScheduled=true;handler.postDelayed({io.execute{runCatching{drainRawPending()}}},5000L)}
            }
            val failed=stage.contains("timeout")||stage.contains("failed")||stage in setOf("profile_error","platform_error","invalid_data","identity_unavailable","unexpected_error")
            if(failed){val key="$c:$s";if(now-(cooldown[key]?:-600000L)>=600000L){cooldown[key]=now;trigger="error"}}
            else if(stage in setOf("profile_displayed","profile_response_queued","encounter_saved")){sampleCount++;if(sampleCount%20==1)trigger="sample"}
            if(trigger=="error")pendingKind="error"
            if(trigger!=null&&!pending){pending=true;if(trigger!="error")pendingKind="sample";handler.postDelayed({io.execute{runCatching{capture(run,synchronized(lock){pendingKind})}}},10000L)}
        }
    }
    private fun channelFlags(choices:SearchChoices):Int {
        var result=0
        listOf(choices.wifi,choices.bluetooth,choices.lan,choices.aware,choices.google,choices.mesh,choices.server).forEachIndexed{i,v->if(v)result=result or(1 shl i)}
        return result
    }
    private fun environmentFlags(app:Context):Int {
        var result=0
        // Fixed booleans only; no identifiers, addresses, contact fields or free text.
        listOf(MemberSearchService.blePermission(app),MemberSearchService.wifiPermission(app),MemberSearchService.locationPermission(app),MemberSearchRuntime.uiVisible,
            runCatching{app.getSystemService(android.os.PowerManager::class.java).isInteractive}.getOrDefault(false),
            runCatching{app.getSystemService(android.bluetooth.BluetoothManager::class.java).adapter?.isEnabled==true}.getOrDefault(false),
            runCatching{app.applicationContext.getSystemService(android.net.wifi.WifiManager::class.java).isWifiEnabled}.getOrDefault(false))
            .forEachIndexed{i,v->if(v)result=result or(1 shl i)}
        return result
    }
    private fun environment(flags:Int,channels:Int):JSONObject {
        val base=baseEnvironment?:run{
            val app=requireNotNull(context);val info=app.packageManager.getPackageInfo(app.packageName,0)
            fun safe(s:String,max:Int)=s.replace(Regex("[^A-Za-z0-9._ -]"),"").take(max).ifEmpty{"unknown"}
            JSONObject().put("platform","android").put("manufacturer",safe(Build.MANUFACTURER,32)).put("model",safe(Build.MODEL,64))
                .put("os",Build.VERSION.SDK_INT).put("version",safe(info.versionName?:"0.0.0",32))
                .put("build",if(Build.VERSION.SDK_INT>=28)info.longVersionCode else info.versionCode.toLong()).also{baseEnvironment=it}
        }
        return JSONObject(base.toString()).put("flags",flags).put("channels",channels)
    }
    private fun wire(e:Event,elapsed:Long,ids:List<String>)=JSONArray(listOf(e.time-elapsed,e.channel,e.stage,e.reason,
        ids.indexOf(e.trace),e.operation,e.duration,e.sequence,e.flags,e.channels,
        e.connection?.let{JSONArray(it.wire())}?:JSONObject.NULL,e.raw?.let{JSONArray(it)}?:JSONObject.NULL))
    private fun withState(app:Context,key:String?,action:(JSONObject)->Unit){
        synchronized(MemberVault.accessLock){
            if(!enabled||key==null||key!=fingerprint)return
            val session=SearchSession.read(app)?:return
            if(session.account+":"+session.fingerprint!=key||!MemberSearchPrefs(app).choices(session.account).betaTest)return
            val vault=MemberVault(app);val old=runCatching{vault.readDocument(DOCUMENT)?.let(::JSONObject)}.getOrNull()
            val saved=BetaDiagnosticQueue.owned(old,session.account,session.fingerprint,System.currentTimeMillis())
            action(saved);vault.writeDocument(DOCUMENT,saved.toString())
        }
    }
    private fun drainRawPending(){
        val app=context?:return
        val batch=synchronized(lock){
            val snapshot=RawBatch(fingerprint,pendingRaw.toList(),pendingRawGap,pendingStorageGap)
            pendingRaw.clear();pendingRawGap=false;pendingStorageGap=false;rawWriteScheduled=false;snapshot
        }
        if(batch.rows.isEmpty()&&!batch.overflow&&!batch.storageFailure)return
        try{
            // Build metadata outside the vault lock used by encounter saving.
            val records=batch.rows.map{r->BetaRawJournal.record(r.wall,r.run,environment(r.event.flags,r.event.channels),wire(r.event,r.event.time,emptyList()))}
            withState(app,batch.key){saved->
                val now=System.currentTimeMillis()
                for(record in records)BetaRawJournal.append(saved,record,now){rawRecord("recording_gap",listOf(it))}
                if(batch.overflow)BetaRawJournal.markGap(saved,1,rawRecord("recording_gap",listOf(1)))
                if(batch.storageFailure)BetaRawJournal.markGap(saved,6,rawRecord("recording_gap",listOf(6)))
            }
        }catch(_:Exception){
            synchronized(lock){
                if(!enabled||fingerprint!=batch.key)return
                val combined=batch.rows+pendingRaw.toList();pendingRaw.clear()
                pendingRawGap=pendingRawGap||batch.overflow||combined.size>BetaRawJournal.CAPACITY
                pendingRaw.addAll(combined.takeLast(BetaRawJournal.CAPACITY));pendingStorageGap=true
                if(!rawWriteScheduled){rawWriteScheduled=true;handler.postDelayed({io.execute{runCatching{drainRawPending()}}},30000L)}
            }
        }
    }
    fun flushRaw(){io.execute{runCatching{drainRawPending()}}}
    private fun rawRecord(stage:String,values:List<Number>):JSONArray {
        val app=requireNotNull(context);val flags=environmentFlags(app);val channels=enabledChannels
        val event=synchronized(lock){Event(SystemClock.elapsedRealtime(),BetaDiagnosticWire.channels.indexOf("device"),
            BetaDiagnosticWire.events.indexOf(stage),0,"",0,0,++sequence,flags,channels,null,values.map{it.toLong()})}
        return BetaRawJournal.record(System.currentTimeMillis(),runId,environment(flags,channels),wire(event,event.time,emptyList()))
    }
    private fun powerValues(app:Context):List<Int> {
        val battery=runCatching{app.registerReceiver(null,IntentFilter(Intent.ACTION_BATTERY_CHANGED))}.getOrNull()
        val percent=runCatching{app.getSystemService(BatteryManager::class.java).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)}.getOrDefault(-1).takeIf{it in 0..100}?:-1
        fun bit(read:()->Boolean)=runCatching{if(read())1 else 0}.getOrDefault(-1)
        val power=app.getSystemService(PowerManager::class.java)
        return listOf(percent,battery?.getIntExtra(BatteryManager.EXTRA_STATUS,-1)?.takeIf{it in 1..5}?:-1,
            battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED,-1)?.takeIf{it in 0..15}?:-1,
            bit{power.isPowerSaveMode},bit{power.isDeviceIdleMode},bit{power.isIgnoringBatteryOptimizations(app.packageName)})
    }
    fun samplePower(force:Boolean=false){
        val app=context?:return;if(!enabled)return
        val values=powerValues(app)
        if(force)offer("device","power_sample",raw=values)else raw("device","power_sample",values)
    }
    private fun report(state:JSONObject,run:String,now:Long,trigger:String,env:JSONObject,rows:JSONArray,traces:List<String> = emptyList())=
        JSONObject().put("schema_version",5).put("id",java.util.UUID.randomUUID().toString().replace("-",""))
            .put("device",state.getString("device")).put("run",run).put("captured_ms",now).put("trigger",trigger)
            .put("environment",env).put("traces",JSONArray(traces)).put("events",rows)
    /** Existing periodic/upload work drains the raw journal; transitions never start a request. */
    private fun flushRawState(app:Context,key:String){
        drainRawPending()
        withState(app,key){saved->
            if(saved.optInt("wireVersion",3)<5)return@withState
            val now=System.currentTimeMillis()
            if(!BetaUploadPolicy.canFlushState(saved,now))return@withState
            val power=rawRecord("power_sample",powerValues(app))
            BetaRawJournal.append(saved,power,now){rawRecord("recording_gap",listOf(it))}
            repeat(1){
                val records=BetaRawJournal.records(saved,now){rawRecord("recording_gap",listOf(it))}
                for(group in records.groupBy{it.getString(1)}.entries){
                    val run=group.key;val identity=JSONObject().put("run",run)
                    val known=group.value.filter{BetaDiagnosticQueue.confirmed(saved,identity,it.getJSONArray(3).getInt(7))}
                    BetaRawJournal.remove(saved,run,known.map{it.getJSONArray(3).getInt(7)}.toSet())
                }
                if(!BetaUploadPolicy.canQueue(saved,"state"))return@withState
                val remaining=BetaRawJournal.records(saved,now){rawRecord("recording_gap",listOf(it))}
                val first=remaining.firstOrNull()?:return@withState;val run=first.getString(1)
                val selected=remaining.filter{it.getString(1)==run}.take(80)
                val rows=JSONArray(selected.map{BetaRawJournal.rowForReport(it,now)})
                val packet=report(saved,run,now,"state",first.getJSONObject(2),rows)
                while(packet.toString().toByteArray(Charsets.UTF_8).size>BetaDiagnosticWire.MAX_BYTES&&rows.length()>1)rows.remove(rows.length()-1)
                if(!BetaDiagnosticQueue.offer(saved,packet,now))return@withState
                saved.put("stateSlot",now/(6*3600000L))
                BetaRawJournal.remove(saved,run,(0 until rows.length()).map{rows.getJSONArray(it).getInt(7)}.toSet())
            }
        }
    }
    private fun capture(run:String?,trigger:String){
        val app=context?:return
        if(!enabled||run!=fingerprint)return
        raw("device","power_sample",powerValues(app))
        val now=System.currentTimeMillis();val elapsed=SystemClock.elapsedRealtime()
        val rows=synchronized(lock){pending=false;if(!enabled||run!=fingerprint)return;events.filter{elapsed-it.time in 0..120000L}.takeLast(80)}
        if(rows.isEmpty())return
        synchronized(MemberVault.accessLock){
            val session=SearchSession.read(app)?:return;if(session.account+":"+session.fingerprint!=run||!MemberSearchPrefs(app).choices(session.account).betaTest)return
            val vault=MemberVault(app);val old=runCatching{vault.readDocument(DOCUMENT)?.let(::JSONObject)}.getOrNull();val state=BetaDiagnosticQueue.owned(old,session.account,session.fingerprint,now)
            val choices=MemberSearchPrefs(app).choices(session.account)
            val flags=environmentFlags(app);val channels=channelFlags(choices)
            val ids=rows.map{it.trace}.filter{it.isNotEmpty()}.distinct().take(16)
            val data=JSONArray();rows.forEach{e->data.put(wire(e,elapsed,ids))}
            val report=report(state,runId,now,trigger,environment(flags,channels),data,ids)
            while(report.toString().toByteArray(Charsets.UTF_8).size>BetaDiagnosticWire.MAX_BYTES&&data.length()>1)data.remove(0)
            if(BetaDiagnosticQueue.offer(state,report,now)){vault.writeDocument(DOCUMENT,state.toString());schedule(app,deferredUntil)}
        }
    }
    private fun schedule(context:Context,notBefore:Long=0){
        val delay=(notBefore-System.currentTimeMillis()).coerceIn(0,BetaUploadPolicy.MAX_DEFER_MS)
        val work=OneTimeWorkRequestBuilder<BetaDiagnosticsWorker>().setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL,30,TimeUnit.SECONDS).setInitialDelay(delay,TimeUnit.MILLISECONDS).addTag(TAG).build()
        WorkManager.getInstance(context).enqueueUniqueWork(if(delay>0)"$JOB-at-$notBefore"else JOB,ExistingWorkPolicy.KEEP,work)
    }
    private fun current(context:Context,session:SearchSession)=SearchSession.read(context)==session&&MemberSearchPrefs(context).choices(session.account).betaTest
    private fun request(context:Context,session:SearchSession,path:String,body:JSONObject?=null):JSONObject {
        require(path in setOf("diagnostics-config","diagnostics"));check(current(context,session)&&!Thread.currentThread().isInterrupted)
        val connection=URL("https://it.roederstein.de/api/plugins/crosschapp/app/v1/$path").openConnection()as HttpURLConnection
        try{
            connection.instanceFollowRedirects=false;connection.useCaches=false;connection.connectTimeout=4000;connection.readTimeout=5000
            connection.requestMethod=if(body==null)"GET"else"POST";connection.setRequestProperty("Authorization","Bearer ${session.token}");connection.setRequestProperty("Accept","application/json");connection.setRequestProperty("Cache-Control","no-store")
            if(body!=null){val bytes=body.toString().toByteArray(Charsets.UTF_8);require(bytes.size<=BetaDiagnosticWire.MAX_BYTES);connection.doOutput=true;connection.setRequestProperty("Content-Type","application/json");connection.setFixedLengthStreamingMode(bytes.size);check(current(context,session));connection.outputStream.use{it.write(bytes)}}
            val status=connection.responseCode
            if(status!=200){
                val code=runCatching{connection.errorStream?.use{input->
                    val out=java.io.ByteArrayOutputStream();val buffer=ByteArray(256)
                    while(out.size()<=1024){val n=input.read(buffer,0,minOf(buffer.size,1025-out.size()));if(n<0)break;out.write(buffer,0,n)}
                    if(out.size()>1024)0 else BetaUploadError.code(JSONObject(out.toString("UTF-8")))
                }?:0}.getOrDefault(0)
                throw BetaUploadFailure(status,BetaUploadPolicy.retryAfterMillis(connection.getHeaderField("Retry-After"),System.currentTimeMillis()),code)
            }
            check(connection.contentType?.substringBefore(';')?.trim()=="application/json");check(connection.getHeaderField("Cache-Control")?.lowercase()?.contains("no-store")==true)
            val output=java.io.ByteArrayOutputStream();val started=SystemClock.elapsedRealtime();connection.inputStream.use{input->val buffer=ByteArray(1024);while(true){val n=input.read(buffer);if(n<0)break;require(output.size()+n<=8192&&SystemClock.elapsedRealtime()-started<=10000);output.write(buffer,0,n)}};val bytes=output.toByteArray();check(current(context,session));return JSONObject(String(bytes,Charsets.UTF_8)).also{require(it.opt("ok")==true&&it.opt("schema_version")==1)}
        }finally{connection.disconnect()}
    }
    fun upload(context:Context,transport:((SearchSession,String,JSONObject?)->JSONObject)?=null):Boolean {
        if(!uploadLock.tryLock())return true
        try{return uploadExclusive(context,transport)}finally{uploadLock.unlock()}
    }
    private fun uploadExclusive(context:Context,transport:((SearchSession,String,JSONObject?)->JSONObject)?):Boolean {
        reconcile(context)
        val session=SearchSession.read(context)
        if(session==null||!MemberSearchPrefs(context).choices(session.account).betaTest){reconcile(context,true);return true}
        fun state():JSONObject=synchronized(MemberVault.accessLock){check(current(context,session));val v=MemberVault(context);val old=runCatching{v.readDocument(DOCUMENT)?.let(::JSONObject)}.getOrNull();BetaDiagnosticQueue.owned(old,session.account,session.fingerprint,System.currentTimeMillis()).also{v.writeDocument(DOCUMENT,it.toString())}}
        fun call(path:String,body:JSONObject?=null):JSONObject=transport?.invoke(session,path,body)?:request(context,session,path,body)
        fun defer(status:Int,delay:Long,failure:Boolean=false,configuration:Boolean=false):Boolean {
            if(!current(context,session))return true
            val until=System.currentTimeMillis()+delay.coerceIn(1000,BetaUploadPolicy.MAX_DEFER_MS)
            synchronized(MemberVault.accessLock){
                if(!current(context,session))return true
                val updated=state();updated.put("uploadNotBefore",until).put("deferStatus",status).put("deferConfig",configuration)
                if(failure)updated.put("deferAttempts",(updated.optInt("deferAttempts")+1).coerceAtMost(12))
                MemberVault(context).writeDocument(DOCUMENT,updated.toString())
            }
            deferredUntil=until;schedule(context,until);return true
        }
        fun prescribedFailure(failure:BetaUploadFailure,configuration:Boolean=false):Boolean {
            if(!current(context,session))return true
            val wait=BetaUploadPolicy.prescribedDelay(failure.status,failure.retryAfterMillis,state().optInt("deferAttempts"))?:throw failure
            return defer(failure.status,wait,true,configuration)
        }
        var saved=state()
        if(saved.optBoolean("deferConfig")&&saved.optLong("uploadNotBefore")>System.currentTimeMillis()){
            deferredUntil=saved.getLong("uploadNotBefore");schedule(context,deferredUntil);return true
        }
        if(System.currentTimeMillis()-saved.optLong("configAt")>=6*3600000L){
            val config=try{call("diagnostics-config")}catch(failure:BetaUploadFailure){return prescribedFailure(failure,true)}
            require(config.opt("enabled")is Boolean)
            for((key,value)in mapOf("cooldown_seconds" to 600,"daily_reports" to 20,"maximum_report_bytes" to 3584,"maximum_events" to 80,"queue_days" to 7,"retention_days" to 14,"success_every" to 20))require(config.opt(key)==value)
            val versions=config.optJSONArray("supported_schema_versions")
            val version=if(versions!=null&&(0 until versions.length()).any{versions.optInt(it)==5})5 else if(versions!=null&&(0 until versions.length()).any{versions.optInt(it)==4})4 else 3
            val epoch=if(config.has("quota_reset_ms")){
                val value=config.opt("quota_reset_ms");require(value is Int||value is Long)
                (value as Number).toLong().also{require(it in 0..4102444800000L)}
            }else 0L
            synchronized(MemberVault.accessLock){
                if(!current(context,session))return true
                saved=state();val now=System.currentTimeMillis()
                if(saved.optBoolean("deferConfig")){
                    saved.remove("uploadNotBefore");saved.remove("deferStatus");saved.put("deferAttempts",0).put("deferConfig",false)
                }
                saved.put("configAt",now).put("serverEnabled",config.getBoolean("enabled")).put("wireVersion",version)
                BetaUploadPolicy.applyQuotaReset(saved,epoch,now)
                if(!config.getBoolean("enabled")){
                    saved.put("queue",JSONArray()).put("loggingDisabled",true)
                    saved.remove("rawJournal");saved.remove("rawGaps");saved.remove("openRun")
                }
                MemberVault(context).writeDocument(DOCUMENT,saved.toString())
            }
            reconcile(context,true)
        }
        if(!saved.optBoolean("serverEnabled",true))return true
        saved=state();deferredUntil=saved.optLong("uploadNotBefore")
        if(deferredUntil>System.currentTimeMillis()){schedule(context,deferredUntil);return true}
        if(saved.optInt("wireVersion",3)>=5)AppUsageDiagnostics.sample(context)?.let{raw("device","app_usage_sample",it)}
        flushRawState(context,session.account+":"+session.fingerprint)
        repeat(4){
            if(!current(context,session))return true;saved=state();val queue=saved.getJSONArray("queue");if(queue.length()==0)return true
            val report=synchronized(MemberVault.accessLock){
                if(!current(context,session))return true
                val updated=state();val prepared=BetaDiagnosticQueue.prepare(updated)
                MemberVault(context).writeDocument(DOCUMENT,updated.toString());prepared
            }?:return@repeat
            if(report.optInt("schema_version",1)>saved.optInt("wireVersion",3))return defer(0,6*3600000L)
            val response=try{call("diagnostics",report)}catch(failure:BetaUploadFailure){
                if(failure.status in setOf(400,409,413,415,422)){
                    synchronized(MemberVault.accessLock){
                        if(!current(context,session))return true
                        val updated=state();BetaDiagnosticQueue.discard(updated,report.getString("id"))
                        if(enabled){
                            BetaRawJournal.markGap(updated,3,rawRecord("recording_gap",listOf(3)))
                            val rejection=listOf(failure.status,failure.errorCode,report.getInt("schema_version"),report.getJSONArray("events").length(),report.toString().toByteArray(Charsets.UTF_8).size)
                            BetaRawJournal.append(updated,rawRecord("upload_rejected",rejection),System.currentTimeMillis()){rawRecord("recording_gap",listOf(it))}
                        }
                        MemberVault(context).writeDocument(DOCUMENT,updated.toString())
                    }
                    return@repeat
                }
                return prescribedFailure(failure)
            }
            require(response.opt("accepted")==true&&response.optString("id")==report.getString("id"))
            synchronized(MemberVault.accessLock){
                if(!current(context,session))return true
                val updated=state();BetaDiagnosticQueue.ack(updated,report.getString("id"))
                updated.remove("uploadNotBefore");updated.remove("deferStatus");updated.put("deferAttempts",0).put("deferConfig",false)
                MemberVault(context).writeDocument(DOCUMENT,updated.toString());deferredUntil=0
            }
        }
        return state().getJSONArray("queue").length()==0
    }
}
internal class BetaDiagnosticsWorker(context:Context,parameters:WorkerParameters):Worker(context,parameters){
    override fun doWork():Result=try{if(BetaDiagnostics.upload(applicationContext))Result.success()else if(runAttemptCount<12)Result.retry()else Result.success()}catch(_:Exception){if(runAttemptCount<12&&BetaDiagnostics.optedIn(applicationContext))Result.retry()else Result.success()}
}
