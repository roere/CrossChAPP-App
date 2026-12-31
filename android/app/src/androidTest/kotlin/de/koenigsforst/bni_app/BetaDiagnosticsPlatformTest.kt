package de.koenigsforst.bni_app
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.*
import org.junit.Assert.*
import org.json.JSONObject
import org.json.JSONArray
import java.io.File
class BetaDiagnosticsPlatformTest {
 private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
 private val account="beta-local-fixture"
 private val token="1".repeat(64)
 private fun report(id:String)=JSONObject().put("schema_version",1).put("id",id).put("device","b".repeat(32)).put("run","c".repeat(32)).put("captured_ms",System.currentTimeMillis()).put("trigger","error").put("environment",JSONObject().put("platform","android").put("manufacturer","Synthetic").put("model","Test").put("os",33).put("version","0.1.59").put("build",60).put("flags",7).put("channels",2)).put("traces",JSONArray()).put("events",JSONArray().put(JSONArray(listOf(-1,1,6,0,-1,1,10,1))))
 private fun vault()=MemberVault(context)
 private fun seed():JSONObject {
  val state=JSONObject().put("version",1).put("server","https://it.roederstein.de").put("session",JSONObject().put("account_id",account).put("name","Synthetic").put("token",token))
  vault().write(state.toString(),emptyList())
  val prefs=MemberSearchPrefs(context)
  prefs.acknowledgePrivacy(account,JSONObject().put("account_id",account).put("policy_id",PrivacyAcknowledgement.POLICY_ID).put("language","de").put("document_sha256","a".repeat(64)).put("purpose","notice").put("enabled",true).put("confirmed_at","2026-12-31T07:00:00Z"))
  prefs.save(account,SearchChoices(betaTest=true,betaConsentVersion=PrivacyAcknowledgement.POLICY_ID))
  return BetaDiagnosticQueue.fresh(account,requireNotNull(SearchSession.read(context)).fingerprint,System.currentTimeMillis()).put("configAt",System.currentTimeMillis())
 }
 @Before fun empty(){assertNull("Only an empty isolated test installation is allowed",SearchSession.read(context))}
 @After fun cleanup(){MemberSearchPrefs(context).save(account,SearchChoices(betaTest=false));vault().clear();BetaDiagnostics.reconcile(context,true)}
 @Test fun queuedTechnicalReportsAreEncryptedAndAcknowledgedOnlyAfterAcceptance(){
  val state=seed();val report=report("a".repeat(32));state.getJSONArray("queue").put(report);vault().writeDocument("beta-diagnostics.bin",state.toString())
  val raw=File(context.noBackupFilesDir,"members-v1/beta-diagnostics.bin").readBytes().toString(Charsets.UTF_8)
  assertFalse(raw.contains("captured_ms"));assertFalse(raw.contains(account));assertFalse(raw.contains(token))
  var requests=0
  assertTrue(BetaDiagnostics.upload(context){_,path,body->requests++;assertEquals("diagnostics",path);assertEquals(report.getString("id"),body!!.getString("id"));JSONObject().put("ok",true).put("schema_version",1).put("accepted",true).put("id",body.getString("id"))})
  assertEquals(1,requests);assertEquals(0,JSONObject(vault().readDocument("beta-diagnostics.bin")!!).getJSONArray("queue").length())
 }
 @Test fun networkFailureRetainsTheSameReportForIdempotentRetry(){
  val state=seed();state.getJSONArray("queue").put(report("d".repeat(32)));vault().writeDocument("beta-diagnostics.bin",state.toString())
  try{BetaDiagnostics.upload(context){_,_,_->throw java.io.IOException("synthetic offline")};fail()}catch(_:java.io.IOException){}
  val saved=JSONObject(vault().readDocument("beta-diagnostics.bin")!!);assertEquals(1,saved.getJSONArray("queue").length());assertEquals("d".repeat(32),saved.getJSONArray("queue").getJSONObject(0).getString("id"))
 }
 @Test fun optOutDuringAnOutstandingReplyClearsQueueAndPreventsFurtherUpload(){
  val state=seed();state.getJSONArray("queue").put(report("e".repeat(32))).put(report("f".repeat(32)));vault().writeDocument("beta-diagnostics.bin",state.toString());var requests=0
  assertTrue(BetaDiagnostics.upload(context){_,_,body->requests++;MemberSearchPrefs(context).save(account,SearchChoices(betaTest=false));BetaDiagnostics.reconcile(context,true);JSONObject().put("ok",true).put("schema_version",1).put("accepted",true).put("id",body!!.getString("id"))})
  assertEquals(1,requests);assertNull(vault().readDocument("beta-diagnostics.bin"))
 }
 @Test fun delayedOldSessionReplyCannotRestoreQueueAfterLogout(){
  val state=seed();state.getJSONArray("queue").put(report("2".repeat(32)));vault().writeDocument("beta-diagnostics.bin",state.toString())
  assertTrue(BetaDiagnostics.upload(context){_,_,body->vault().clear();BetaDiagnostics.reconcile(context,true);JSONObject().put("ok",true).put("schema_version",1).put("accepted",true).put("id",body!!.getString("id"))})
  assertNull(SearchSession.read(context));assertNull(vault().readDocument("beta-diagnostics.bin"))
 }
 @Test fun encryptedQueueUploadsOnlyNewEventsAfterAcknowledgement(){
  val state=seed()
  fun rows(vararg sequences:Int)=JSONArray(sequences.map{listOf(-1,1,6,0,-1,1,10,it)})
  state.getJSONArray("queue").put(report("7".repeat(32)).put("events",rows(1,2)))
   .put(report("8".repeat(32)).put("events",rows(2,3)))
   .put(report("9".repeat(32)).put("events",rows(1,2,3)))
  vault().writeDocument("beta-diagnostics.bin",state.toString());val sent=mutableListOf<List<Int>>()
  assertTrue(BetaDiagnostics.upload(context){_,path,body->
   assertEquals("diagnostics",path);val data=body!!.getJSONArray("events")
   sent.add((0 until data.length()).map{data.getJSONArray(it).getInt(7)})
   JSONObject().put("ok",true).put("schema_version",1).put("accepted",true).put("id",body.getString("id"))
  })
  assertEquals(listOf(listOf(1,2),listOf(3)),sent)
  assertEquals(0,JSONObject(vault().readDocument("beta-diagnostics.bin")!!).getJSONArray("queue").length())
 }

 @Test fun connectionSnapshotSurvivesEncryptedStorageAndUpload(){
  val state=seed();val diagnostic=RadioConnectionDiagnostic(42,1,4,4,30000,29980,303,0,1,0,0,0,0,0,"IllegalStateException")
  val row=JSONArray(listOf(-1,1,BetaDiagnosticWire.events.indexOf("stream_failed"),BetaDiagnosticWire.reason("handshake_timeout"),-1,0,30035,1,127,46,JSONArray(diagnostic.wire())))
  val value=report("6".repeat(32)).put("schema_version",3).put("events",JSONArray().put(row))
  state.getJSONArray("queue").put(value);vault().writeDocument("beta-diagnostics.bin",state.toString())
  val raw=File(context.noBackupFilesDir,"members-v1/beta-diagnostics.bin").readBytes().toString(Charsets.UTF_8)
  assertFalse(raw.contains("captured_ms"));assertFalse(raw.contains(account))
  var requests=0
  assertTrue(BetaDiagnostics.upload(context){_,_,body->
   requests++;assertEquals(3,body!!.getInt("schema_version"))
   assertEquals(row.toString(),body.getJSONArray("events").getJSONArray(0).toString())
   JSONObject().put("ok",true).put("schema_version",1).put("accepted",true).put("id",body.getString("id"))
  })
  assertEquals(1,requests);assertEquals(0,JSONObject(vault().readDocument("beta-diagnostics.bin")!!).getJSONArray("queue").length())
 }
 private fun config(epoch:Long):JSONObject {
  val limits=JSONObject(context.assets.open("flutter_assets/assets/config/beta-diagnostics-schema.json").bufferedReader().use{it.readText()}).getJSONObject("limits")
  val response=JSONObject().put("ok",true).put("schema_version",1).put("enabled",true).put("quota_reset_ms",epoch).put("supported_schema_versions",JSONArray(listOf(1,2,3,4,5)))
  for(key in limits.keys())response.put(key,limits.get(key))
  return response
 }
 private fun stored()=JSONObject(vault().readDocument("beta-diagnostics.bin")!!)
 @Test fun upgradedConfigResetsLocalBudgetOnceWithoutRewritingFrozenReports(){
  val epoch=System.currentTimeMillis();val state=seed().put("count",20).put("stateReports",4).put("configVersion",3)
  val device=state.getString("device")
  val old=report("4".repeat(32)).put("device",device).put("schema_version",3)
   .put("events",JSONArray().put(JSONArray(listOf(-1,1,6,0,-1,1,10,1,7,2,null))))
  state.getJSONArray("queue").put(old);state.getJSONObject("started").put(old.getString("id"),true)
  vault().writeDocument("beta-diagnostics.bin",state.toString());val frozen=old.toString();var configurations=0;var originalSent=false;var rawSent=false
  assertTrue(BetaDiagnostics.upload(context){_,path,body->
   if(path=="diagnostics-config"){configurations++;config(epoch)}else{
    val value=requireNotNull(body)
    if(value.getString("id")==old.getString("id")){assertEquals(frozen,value.toString());originalSent=true}
    if(value.getInt("schema_version")==5)rawSent=true
    JSONObject().put("ok",true).put("schema_version",1).put("accepted",true).put("id",value.getString("id"))
   }
  })
  val saved=stored();assertEquals(1,configurations);assertTrue(originalSent);assertTrue(rawSent)
  assertEquals(device,saved.getString("device"));assertEquals(epoch,saved.getLong("quotaResetMs"));assertTrue(saved.getInt("count")<20)
  val count=saved.getInt("count");assertFalse(BetaUploadPolicy.applyQuotaReset(saved,epoch,System.currentTimeMillis()));assertEquals(count,saved.getInt("count"))
 }
 @Test fun prescribedDelaySurvivesStorageAndPreventsAnotherNetworkAttempt(){
  val state=seed();val original=report("5".repeat(32));state.getJSONArray("queue").put(original)
  vault().writeDocument("beta-diagnostics.bin",state.toString());var requests=0
  assertTrue(BetaDiagnostics.upload(context){_,_,_->requests++;throw BetaUploadFailure(429,3600000L)})
  val saved=stored();assertEquals(1,requests);assertTrue(saved.getLong("uploadNotBefore")>System.currentTimeMillis()+3500000L)
  assertEquals(original.toString(),saved.getJSONArray("queue").getJSONObject(0).toString())
  assertTrue(BetaDiagnostics.upload(context){_,_,_->requests++;throw AssertionError("must not access network during server delay")})
  assertEquals(1,requests);assertEquals(original.getString("id"),stored().getJSONArray("queue").getJSONObject(0).getString("id"))
 }
 @Test fun permanentlyRejectedHeadDoesNotBlockLaterReportsOrConfirmLostEvents(){
  val state=seed();val rejected=report("a".repeat(32));val accepted=report("b".repeat(32)).put("events",JSONArray().put(JSONArray(listOf(-1,1,6,0,-1,1,10,2))))
  state.getJSONArray("queue").put(rejected).put(accepted);vault().writeDocument("beta-diagnostics.bin",state.toString());var requests=0
  assertTrue(BetaDiagnostics.upload(context){_,_,body->
   requests++;val value=requireNotNull(body)
   if(value.getString("id")==rejected.getString("id"))throw BetaUploadFailure(422,null,7)
   JSONObject().put("ok",true).put("schema_version",1).put("accepted",true).put("id",value.getString("id"))
  })
  val saved=stored();assertEquals(2,requests);assertEquals(0,saved.getJSONArray("queue").length())
  assertFalse(BetaDiagnosticQueue.confirmed(saved,rejected,1));assertTrue(BetaDiagnosticQueue.confirmed(saved,accepted,2))
  assertTrue(saved.getJSONObject("rawGaps").has("3"))
  val raw=saved.getJSONArray("rawJournal");val rejection=(0 until raw.length()).map{raw.getJSONArray(it).getJSONArray(3)}.first{it.getInt(2)==BetaDiagnosticWire.events.indexOf("upload_rejected")}
  assertEquals(422,rejection.getJSONArray(11).getInt(0));assertEquals(7,rejection.getJSONArray(11).getInt(1))
 }
 @Test fun typedRawTransitionsAndPowerReadingsAreEncryptedAndUploadedInBoundedV5(){
  val state=seed().put("wireVersion",5);vault().writeDocument("beta-diagnostics.bin",state.toString())
  BetaDiagnostics.reconcile(context,true)
  val reading=listOf(1,1,2,0,1);BetaDiagnostics.raw("bluetooth","scan_state",reading)
  BetaDiagnostics.samplePower(true);BetaDiagnostics.raw("device","app_usage_sample",AppUsageDiagnostics.read(context));BetaDiagnostics.flushRaw()
  val deadline=android.os.SystemClock.elapsedRealtime()+5000
  fun hasRaw():Boolean=runCatching{stored().optJSONArray("rawJournal")?.let{rows->(0 until rows.length()).any{
   rows.getJSONArray(it).getJSONArray(3).getInt(2)==BetaDiagnosticWire.events.indexOf("scan_state")
  }}==true}.getOrDefault(false)
  while(!hasRaw()&&android.os.SystemClock.elapsedRealtime()<deadline)Thread.sleep(25)
  assertTrue(hasRaw())
  val encrypted=File(context.noBackupFilesDir,"members-v1/beta-diagnostics.bin").readBytes().toString(Charsets.UTF_8)
  assertFalse(encrypted.contains("rawJournal"));assertFalse(encrypted.contains(account));var seen=false;var power=false
  assertTrue(BetaDiagnostics.upload(context){_,path,body->
   assertEquals("diagnostics",path);val value=requireNotNull(body);assertEquals(5,value.getInt("schema_version"))
   assertTrue(value.toString().toByteArray(Charsets.UTF_8).size<=3584);val rows=value.getJSONArray("events");assertTrue(rows.length()<=80)
   for(i in 0 until rows.length()){
    val row=rows.getJSONArray(i);assertEquals(12,row.length())
    when(BetaDiagnosticWire.events[row.getInt(2)]){
     "scan_state"->{assertEquals(JSONArray(reading).toString(),row.getJSONArray(11).toString());seen=true}
     "power_sample"->{assertEquals(6,row.getJSONArray(11).length());power=true}
    }
   }
   assertFalse(value.toString().contains("latitude"));assertFalse(value.toString().contains(token))
   JSONObject().put("ok",true).put("schema_version",1).put("accepted",true).put("id",value.getString("id"))
  })
  assertTrue(seen);assertTrue(power)
 }
 @Test fun ownUidCountersAreBoundedWithoutAdditionalPermissions(){
  val values=AppUsageDiagnostics.read(context);assertEquals(12,values.size)
  assertTrue(BetaRawWire.valid("app_usage_sample",values));assertTrue(values[1]>=0);assertTrue(values[2]>=0)
  assertEquals(android.content.pm.PackageManager.PERMISSION_DENIED,context.checkSelfPermission("android.permission.BATTERY_STATS"))
 }
 @Test fun concurrentWorkersNeverTransmitTheSamePendingReportTwice(){
  val state=seed();state.getJSONArray("queue").put(report("f".repeat(32)));vault().writeDocument("beta-diagnostics.bin",state.toString())
  val entered=java.util.concurrent.CountDownLatch(1);val release=java.util.concurrent.CountDownLatch(1)
  val requests=java.util.concurrent.atomic.AtomicInteger();val failed=java.util.concurrent.atomic.AtomicReference<Throwable>()
  val first=Thread{
   try{assertTrue(BetaDiagnostics.upload(context){_,_,body->
    requests.incrementAndGet();entered.countDown();assertTrue(release.await(10,java.util.concurrent.TimeUnit.SECONDS))
    JSONObject().put("ok",true).put("schema_version",1).put("accepted",true).put("id",requireNotNull(body).getString("id"))
   })}catch(t:Throwable){failed.set(t)}
  }
  first.start()
  try{
   assertTrue(entered.await(5,java.util.concurrent.TimeUnit.SECONDS))
   assertTrue(BetaDiagnostics.upload(context){_,_,_->requests.incrementAndGet();throw AssertionError("duplicate worker must not transmit")})
   assertEquals(1,requests.get())
  }finally{release.countDown();first.join(10000)}
  failed.get()?.let{throw it};assertFalse(first.isAlive);assertEquals(1,requests.get());assertEquals(0,stored().getJSONArray("queue").length())
 }
 @Test fun configurationFailureDelayIsRespectedEvenWhileConfigurationIsStale(){
  val state=seed().put("configAt",0L);state.getJSONArray("queue").put(report("0".repeat(32)));vault().writeDocument("beta-diagnostics.bin",state.toString())
  var requests=0
  assertTrue(BetaDiagnostics.upload(context){_,path,_->requests++;assertEquals("diagnostics-config",path);throw BetaUploadFailure(503,3600000L)})
  assertTrue(stored().getBoolean("deferConfig"));assertEquals(0L,stored().getLong("configAt"))
  assertTrue(BetaDiagnostics.upload(context){_,_,_->requests++;throw AssertionError("stale configuration must honor prescribed delay")})
  assertEquals(1,requests);assertEquals(1,stored().getJSONArray("queue").length())
 }
}
