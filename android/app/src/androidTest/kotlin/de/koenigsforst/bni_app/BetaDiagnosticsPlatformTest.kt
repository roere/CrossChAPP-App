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
  vault().write(state.toString(),emptyList());MemberSearchPrefs(context).save(account,SearchChoices(betaTest=true))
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
}
