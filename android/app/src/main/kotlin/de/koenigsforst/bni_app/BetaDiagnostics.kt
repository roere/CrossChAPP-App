@file:Suppress("MissingPermission")
package de.koenigsforst.bni_app

import android.content.Context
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
    private val lock=Any()
    private val handler by lazy {Handler(Looper.getMainLooper())}
    private val io=java.util.concurrent.Executors.newSingleThreadExecutor()
    private var context:Context?=null
    @Volatile private var enabled=false
    @Volatile private var enabledChannels=0
    @Volatile private var fingerprint:String?=null
    private var reconciled:String?=null
    private data class Event(val time:Long,val channel:Int,val stage:Int,val reason:Int,val trace:String,val operation:Int,val duration:Int,val sequence:Int,val flags:Int,val channels:Int,val connection:RadioConnectionDiagnostic?)
    private val traces=BetaDiagnosticTraces()
    private val events=ArrayDeque<Event>()
    private val cooldown=linkedMapOf<String,Long>()
    private var runId=java.util.UUID.randomUUID().toString().replace("-","")
    private var sequence=0
    private var pendingKind="sample"
    private var sampleCount=0
    private var pending=false
    fun optedIn(context:Context):Boolean=runCatching{SearchSession.read(context)?.let{MemberSearchPrefs(context).choices(it.account).betaTest}==true}.getOrDefault(false)
    fun reconcile(input:Context,force:Boolean=false){
        try{applyReconcile(input,force)}catch(_:Exception){enabled=false}
    }
    private fun applyReconcile(input:Context,force:Boolean){
        val app=input.applicationContext;context=app
        val session=SearchSession.read(app);val consent=session!=null&&MemberSearchPrefs(app).choices(session.account).betaTest
        enabledChannels=if(consent)channelFlags(MemberSearchPrefs(app).choices(session!!.account))else 0
        val key=if(consent)session!!.account+":"+session.fingerprint else "off"
        val changed=synchronized(lock){if(!force&&reconciled==key)return;val changed=reconciled!=key;reconciled=key;if(changed){enabled=false;fingerprint=null;events.clear();traces.clear();cooldown.clear();sampleCount=0;sequence=0;runId=java.util.UUID.randomUUID().toString().replace("-","");pending=false};changed}
        if(changed)handler.removeCallbacksAndMessages(null)
        if(!consent){synchronized(MemberVault.accessLock){MemberVault(app).deleteDocument(DOCUMENT)};WorkManager.getInstance(app).cancelUniqueWork(JOB);WorkManager.getInstance(app).cancelUniqueWork(PERIODIC);return}
        val current=requireNotNull(session)
        val state=synchronized(MemberVault.accessLock){
            if(SearchSession.read(app)!=current||!MemberSearchPrefs(app).choices(current.account).betaTest)return
            val vault=MemberVault(app);val old=runCatching{vault.readDocument(DOCUMENT)?.let(::JSONObject)}.getOrNull()
            BetaDiagnosticQueue.owned(old,current.account,current.fingerprint,System.currentTimeMillis()).also{vault.writeDocument(DOCUMENT,it.toString())}
        }
        synchronized(lock){if(reconciled==key){fingerprint=key;enabled=state.optBoolean("serverEnabled",true)}}
        val constraints=Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()
        WorkManager.getInstance(app).enqueueUniquePeriodicWork(PERIODIC,ExistingPeriodicWorkPolicy.KEEP,
            PeriodicWorkRequestBuilder<BetaDiagnosticsWorker>(6,TimeUnit.HOURS).setConstraints(constraints).build())
        if(state.getJSONArray("queue").length()>0||System.currentTimeMillis()-state.optLong("configAt")>=6*3600000L)schedule(app)
    }
    fun trace(channel:String,alias:String,peer:String,id:String){synchronized(lock){if(enabled)traces.connect(channel,alias,peer,id)}}
    fun operation(channel:String,peer:String,operation:Int){synchronized(lock){traces.operation(channel,peer,operation)}}
    fun offer(channel:String,stage:String,peer:String="",reason:String="",operation:Int?=null,duration:Int=0,traceId:String?=null,connection:RadioConnectionDiagnostic?=null){
        if(!enabled)return
        val c=BetaDiagnosticWire.channels.indexOf(channel);val s=BetaDiagnosticWire.events.indexOf(stage);if(c<0||s<0)return
        val now=SystemClock.elapsedRealtime();var trigger:String?=null;val run=fingerprint
        val flags=context?.let(::environmentFlags)?:0;val channels=enabledChannels
        synchronized(lock){
            if(!enabled||run!=fingerprint)return
            val trace=if(traceId==null)traces.find(channel,peer)else if(traceId.isEmpty())null else traces.byId(traceId)?:BetaDiagnosticTraces.Trace(traceId);if(events.size>=300)events.removeFirst()
            events.addLast(Event(now,c,s,BetaDiagnosticWire.reason(reason),trace?.id?:"",operation?:trace?.operation?:0,duration.coerceIn(0,120000),++sequence,flags,channels,connection))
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
    private fun capture(run:String?,trigger:String){
        val app=context?:return;val now=System.currentTimeMillis();val elapsed=SystemClock.elapsedRealtime()
        val rows=synchronized(lock){pending=false;if(!enabled||run!=fingerprint)return;events.filter{elapsed-it.time in 0..120000L}.takeLast(80)}
        if(rows.isEmpty())return
        synchronized(MemberVault.accessLock){
            val session=SearchSession.read(app)?:return;if(session.account+":"+session.fingerprint!=run||!MemberSearchPrefs(app).choices(session.account).betaTest)return
            val vault=MemberVault(app);val old=runCatching{vault.readDocument(DOCUMENT)?.let(::JSONObject)}.getOrNull();val state=BetaDiagnosticQueue.owned(old,session.account,session.fingerprint,now)
            val choices=MemberSearchPrefs(app).choices(session.account);val info=app.packageManager.getPackageInfo(app.packageName,0)
            fun safe(s:String,max:Int)=s.replace(Regex("[^A-Za-z0-9._ -]"),"").take(max).ifEmpty{"unknown"}
            val flags=environmentFlags(app);val channels=channelFlags(choices)
            val ids=rows.map{it.trace}.filter{it.isNotEmpty()}.distinct().take(16)
            val data=JSONArray();rows.forEach{e->data.put(JSONArray(listOf(e.time-elapsed,e.channel,e.stage,e.reason,ids.indexOf(e.trace),e.operation,e.duration,e.sequence,e.flags,e.channels,e.connection?.let{JSONArray(it.wire())}?:JSONObject.NULL)))}
            val report=JSONObject().put("schema_version",3).put("id",java.util.UUID.randomUUID().toString().replace("-",""))
                .put("device",state.getString("device")).put("run",runId).put("captured_ms",now).put("trigger",trigger)
                .put("environment",JSONObject().put("platform","android").put("manufacturer",safe(Build.MANUFACTURER,32)).put("model",safe(Build.MODEL,64)).put("os",Build.VERSION.SDK_INT).put("version",safe(info.versionName?:"0.0.0",32)).put("build",if(Build.VERSION.SDK_INT>=28)info.longVersionCode else info.versionCode.toLong()).put("flags",flags).put("channels",channels))
                .put("traces",JSONArray(ids)).put("events",data)
            while(report.toString().toByteArray(Charsets.UTF_8).size>BetaDiagnosticWire.MAX_BYTES&&data.length()>1)data.remove(0)
            if(BetaDiagnosticQueue.offer(state,report,now)){vault.writeDocument(DOCUMENT,state.toString());schedule(app)}
        }
    }
    private fun schedule(context:Context){WorkManager.getInstance(context).enqueueUniqueWork(JOB,ExistingWorkPolicy.KEEP,OneTimeWorkRequestBuilder<BetaDiagnosticsWorker>().setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).setBackoffCriteria(BackoffPolicy.EXPONENTIAL,30,TimeUnit.SECONDS).build())}
    private fun current(context:Context,session:SearchSession)=SearchSession.read(context)==session&&MemberSearchPrefs(context).choices(session.account).betaTest
    private fun request(context:Context,session:SearchSession,path:String,body:JSONObject?=null):JSONObject {
        require(path in setOf("diagnostics-config","diagnostics"));check(current(context,session)&&!Thread.currentThread().isInterrupted)
        val connection=URL("https://it.roederstein.de/api/plugins/crosschapp/app/v1/$path").openConnection()as HttpURLConnection
        try{
            connection.instanceFollowRedirects=false;connection.useCaches=false;connection.connectTimeout=4000;connection.readTimeout=5000
            connection.requestMethod=if(body==null)"GET"else"POST";connection.setRequestProperty("Authorization","Bearer ${session.token}");connection.setRequestProperty("Accept","application/json");connection.setRequestProperty("Cache-Control","no-store")
            if(body!=null){val bytes=body.toString().toByteArray(Charsets.UTF_8);require(bytes.size<=BetaDiagnosticWire.MAX_BYTES);connection.doOutput=true;connection.setRequestProperty("Content-Type","application/json");connection.setFixedLengthStreamingMode(bytes.size);check(current(context,session));connection.outputStream.use{it.write(bytes)}}
            check(connection.responseCode==200);check(connection.contentType?.substringBefore(';')?.trim()=="application/json");check(connection.getHeaderField("Cache-Control")?.lowercase()?.contains("no-store")==true)
            val output=java.io.ByteArrayOutputStream();val started=SystemClock.elapsedRealtime();connection.inputStream.use{input->val buffer=ByteArray(1024);while(true){val n=input.read(buffer);if(n<0)break;require(output.size()+n<=8192&&SystemClock.elapsedRealtime()-started<=10000);output.write(buffer,0,n)}};val bytes=output.toByteArray();check(current(context,session));return JSONObject(String(bytes,Charsets.UTF_8)).also{require(it.opt("ok")==true&&it.opt("schema_version")==1)}
        }finally{connection.disconnect()}
    }
    fun upload(context:Context,transport:((SearchSession,String,JSONObject?)->JSONObject)?=null):Boolean {
        val session=SearchSession.read(context)
        if(session==null||!MemberSearchPrefs(context).choices(session.account).betaTest){reconcile(context,true);return true}
        fun state():JSONObject=synchronized(MemberVault.accessLock){check(current(context,session));val v=MemberVault(context);val old=runCatching{v.readDocument(DOCUMENT)?.let(::JSONObject)}.getOrNull();BetaDiagnosticQueue.owned(old,session.account,session.fingerprint,System.currentTimeMillis()).also{v.writeDocument(DOCUMENT,it.toString())}}
        fun call(path:String,body:JSONObject?=null):JSONObject=transport?.invoke(session,path,body)?:request(context,session,path,body)
        var saved=state()
        if(System.currentTimeMillis()-saved.optLong("configAt")>=6*3600000L){
            val config=call("diagnostics-config");require(config.opt("enabled")is Boolean)
            for((key,value)in mapOf("cooldown_seconds" to 600,"daily_reports" to 20,"maximum_report_bytes" to 3584,"maximum_events" to 80,"queue_days" to 7,"retention_days" to 14,"success_every" to 20))require(config.opt(key)==value)
            synchronized(MemberVault.accessLock){if(!current(context,session))return true;saved=state();saved.put("configAt",System.currentTimeMillis()).put("serverEnabled",config.getBoolean("enabled"));if(!config.getBoolean("enabled"))saved.put("queue",JSONArray());MemberVault(context).writeDocument(DOCUMENT,saved.toString())}
            reconcile(context,true)
        }
        if(!saved.optBoolean("serverEnabled",true))return true
        repeat(4){
            if(!current(context,session))return true;saved=state();val queue=saved.getJSONArray("queue");if(queue.length()==0)return true
            val report=synchronized(MemberVault.accessLock){
                if(!current(context,session))return true
                val updated=state();val prepared=BetaDiagnosticQueue.prepare(updated)
                MemberVault(context).writeDocument(DOCUMENT,updated.toString());prepared
            }?:return@repeat
            val response=call("diagnostics",report);require(response.opt("accepted")==true&&response.optString("id")==report.getString("id"))
            synchronized(MemberVault.accessLock){if(!current(context,session))return true;val updated=state();BetaDiagnosticQueue.ack(updated,report.getString("id"));MemberVault(context).writeDocument(DOCUMENT,updated.toString())}
        }
        return state().getJSONArray("queue").length()==0
    }
}
internal class BetaDiagnosticsWorker(context:Context,parameters:WorkerParameters):Worker(context,parameters){
    override fun doWork():Result=try{if(BetaDiagnostics.upload(applicationContext))Result.success()else if(runAttemptCount<12)Result.retry()else Result.success()}catch(_:Exception){if(runAttemptCount<12&&BetaDiagnostics.optedIn(applicationContext))Result.retry()else Result.success()}
}
