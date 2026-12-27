package de.koenigsforst.bni_app
import org.junit.Assert.*
import org.junit.Test
import org.json.JSONObject
import org.json.JSONArray
class BetaDiagnosticQueueTest {
 private val now=1800000000000L
 private fun report(id:String="a".repeat(32),time:Long=now)=JSONObject().put("id",id).put("captured_ms",time).put("events",JSONArray())
 @Test fun noConsentOrLegacyPeerNeverCreatesSharedTrace(){
  val a="a".repeat(32);val b="b".repeat(32)
  assertNull(BetaDiagnosticWire.trace(false,a,b));assertNull(BetaDiagnosticWire.trace(true,a,null));assertNull(BetaDiagnosticWire.trace(true,a,"bad"))
  assertEquals(BetaDiagnosticWire.trace(true,a,b),BetaDiagnosticWire.trace(true,b,a));assertNotEquals(BetaDiagnosticWire.trace(true,a,b),BetaDiagnosticWire.trace(true,b,"c".repeat(32)))
 }
 @Test fun accountAndSessionChangeDestroyPreviousQueueAndDevice(){
  val old=BetaDiagnosticQueue.fresh("1001","session-a",now);BetaDiagnosticQueue.offer(old,report(),now)
  for((account,session)in listOf("1002" to "session-b","1001" to "session-b")){
   val fresh=BetaDiagnosticQueue.owned(old,account,session,now)
   assertEquals(0,fresh.getJSONArray("queue").length());assertNotEquals(old.getString("device"),fresh.getString("device"))
  }
 }
 @Test fun quotaSurvivesPersistenceAndDayResetIsBounded(){
  var state=BetaDiagnosticQueue.fresh("1001","s",now)
  repeat(20){assertTrue(BetaDiagnosticQueue.offer(state,report(it.toString()),now));state=JSONObject(state.toString())}
  assertFalse(BetaDiagnosticQueue.offer(state,report(),now))
  state=BetaDiagnosticQueue.owned(state,"1001","s",now+86400000L);assertEquals(0,state.getInt("count"));assertTrue(BetaDiagnosticQueue.offer(state,report(time=now+86400000L),now+86400000L))
 }
 @Test fun serverSwitchPreventsQueueing(){val state=BetaDiagnosticQueue.fresh("1001","s",now).put("serverEnabled",false);assertFalse(BetaDiagnosticQueue.offer(state,report(),now));assertEquals(0,state.getJSONArray("queue").length())}
 @Test fun pendingLegacyReportsKeepTheirVersionWhileNewReportsKeepEventState(){
  val state=BetaDiagnosticQueue.fresh("1001","s",now)
  val old=report("old").put("schema_version",1).put("environment",JSONObject().put("version","0.1.60").put("build",61))
  val fresh=report("new").put("schema_version",2).put("environment",JSONObject().put("version","0.1.61").put("build",62))
   .put("events",JSONArray().put(JSONArray(listOf(-1,1,7,2,-1,1,0,1,103,46))))
  assertTrue(BetaDiagnosticQueue.offer(state,old,now));assertTrue(BetaDiagnosticQueue.offer(state,fresh,now))
  val restored=BetaDiagnosticQueue.owned(JSONObject(state.toString()),"1001","s",now)
  val queue=restored.getJSONArray("queue")
  assertEquals(1,queue.getJSONObject(0).getInt("schema_version"));assertEquals(61,queue.getJSONObject(0).getJSONObject("environment").getInt("build"))
  assertEquals(2,queue.getJSONObject(1).getInt("schema_version"));assertEquals(103,queue.getJSONObject(1).getJSONArray("events").getJSONArray(0).getInt(8))
 }
 @Test fun expiredAndFutureQueueEntriesDisappear(){
  val state=BetaDiagnosticQueue.fresh("1001","s",now);val q=state.getJSONArray("queue");q.put(report("old",now-8*86400000L));q.put(report("future",now+600000));q.put(report("current"));
  val result=BetaDiagnosticQueue.owned(state,"1001","s",now);assertEquals(1,result.getJSONArray("queue").length());assertEquals("current",result.getJSONArray("queue").getJSONObject(0).getString("id"))
 }
 @Test fun acknowledgementDoesNotDeleteOtherReports(){val s=BetaDiagnosticQueue.fresh("1001","s",now);BetaDiagnosticQueue.offer(s,report("one"),now);BetaDiagnosticQueue.offer(s,report("two"),now);BetaDiagnosticQueue.ack(s,"one");assertEquals(1,s.getJSONArray("queue").length());assertEquals("two",s.getJSONArray("queue").getJSONObject(0).getString("id"))}
 @Test fun oversizedPayloadNeverEntersEncryptedQueue(){val s=BetaDiagnosticQueue.fresh("1001","s",now);try{BetaDiagnosticQueue.offer(s,report().put("unexpected","x".repeat(4000)),now);fail()}catch(_:IllegalArgumentException){};assertEquals(0,s.getJSONArray("queue").length())}
 @Test fun rotationAndClockRollbackReplacePseudonym(){val s=BetaDiagnosticQueue.fresh("1001","s",now);assertNotEquals(s.getString("device"),BetaDiagnosticQueue.owned(s,"1001","s",now+15*86400000L).getString("device"));assertNotEquals(s.getString("device"),BetaDiagnosticQueue.owned(s,"1001","s",now-1).getString("device"))}
 @Test fun exceptionMessagesHaveNoReasonSlot(){assertEquals(BetaDiagnosticWire.reasons.indexOf("unexpected_error"),BetaDiagnosticWire.reason("token=secret@example.invalid"));assertEquals(BetaDiagnosticWire.reasons.indexOf("status_133"),BetaDiagnosticWire.reason("status_133"));assertEquals(BetaDiagnosticWire.reasons.indexOf("mtu_247"),BetaDiagnosticWire.reason("status_0_mtu_247"))}
 @Test fun repeatedFailureCooldownSurvivesPersistence(){
  val state=BetaDiagnosticQueue.fresh("1001","s",now)
  fun failure(id:String,time:Long,stage:Int=6)=report(id,time).put("trigger","error").put("events",JSONArray().put(JSONArray(listOf(-1,1,stage,0,-1,1,1,1))))
  assertTrue(BetaDiagnosticQueue.offer(state,failure("one",now),now))
  val restored=JSONObject(state.toString())
  assertFalse(BetaDiagnosticQueue.offer(restored,failure("two",now+599999L),now+599999L))
  assertTrue(BetaDiagnosticQueue.offer(restored,failure("three",now+600000L),now+600000L))
  assertTrue(BetaDiagnosticQueue.offer(restored,failure("different",now+600001L,16),now+600001L))
 }

 @Test fun parallelRadiosKeepSeparateConnectionsAndSelectedProfileOperation(){
  val traces=BetaDiagnosticTraces();traces.connect("bluetooth","alias","peer","a".repeat(32));traces.connect("aware","alias","peer","b".repeat(32))
  assertEquals("a".repeat(32),traces.find("bluetooth","alias")!!.id);assertEquals("b".repeat(32),traces.find("aware","peer")!!.id);assertNull(traces.find("profile","peer"))
  traces.operation("bluetooth","peer",3);assertEquals("a".repeat(32),traces.find("profile","peer")!!.id);assertEquals(3,traces.find("profile","peer")!!.operation)
  traces.operation("aware","peer",-4);assertEquals("b".repeat(32),traces.find("profile","peer")!!.id);assertEquals(3,traces.find("bluetooth","peer")!!.operation);assertEquals(-4,traces.byId("b".repeat(32))!!.operation)
  traces.clear();assertNull(traces.find("profile","peer"))
 }

 private fun snapshot(id:String,run:String="a".repeat(32),vararg sequences:Int):JSONObject = report(id)
  .put("run",run).put("events",JSONArray(sequences.map{listOf(-1,1,1,0,-1,0,0,it)}))
 private fun sequences(r:JSONObject)=r.getJSONArray("events").let{rows->(0 until rows.length()).map{rows.getJSONArray(it).getInt(7)}}
 @Test fun onlyAcknowledgedEventsAreRemovedFromLaterSnapshots(){
  var state=BetaDiagnosticQueue.fresh("1001","s",now)
  BetaDiagnosticQueue.offer(state,snapshot("one",sequences=intArrayOf(1,2,4)),now)
  BetaDiagnosticQueue.offer(state,snapshot("two",sequences=intArrayOf(2,3,4,5)),now)
  assertEquals(listOf(1,2,4),sequences(BetaDiagnosticQueue.prepare(state)!!))
  BetaDiagnosticQueue.ack(state,"one");state=JSONObject(state.toString())
  assertEquals(listOf(3,5),sequences(BetaDiagnosticQueue.prepare(state)!!))
 }
 @Test fun retriesKeepTheIdenticalBodyUntilServerAcknowledgesIt(){
  val state=BetaDiagnosticQueue.fresh("1001","s",now)
  BetaDiagnosticQueue.offer(state,snapshot("one",sequences=intArrayOf(1,2)),now)
  val first=BetaDiagnosticQueue.prepare(state)!!.toString()
  val restored=BetaDiagnosticQueue.owned(JSONObject(state.toString()),"1001","s",now)
  assertEquals(first,BetaDiagnosticQueue.prepare(restored)!!.toString())
  assertFalse(restored.has("confirmed"));assertEquals(1,restored.getJSONArray("queue").length())
 }
 @Test fun alreadyQueuedOverlapsDisappearWithoutAnotherRequest(){
  val state=BetaDiagnosticQueue.fresh("1001","s",now)
  BetaDiagnosticQueue.offer(state,snapshot("one",sequences=intArrayOf(1,2)),now)
  BetaDiagnosticQueue.offer(state,snapshot("two",sequences=intArrayOf(1,2)),now)
  BetaDiagnosticQueue.prepare(state);BetaDiagnosticQueue.ack(state,"one")
  assertNull(BetaDiagnosticQueue.prepare(state));assertEquals(0,state.getJSONArray("queue").length())
 }
 @Test fun restartedRunsAndAccountsKeepTheirEvents(){
  val state=BetaDiagnosticQueue.fresh("1001","s",now)
  BetaDiagnosticQueue.offer(state,snapshot("one",sequences=intArrayOf(1)),now);BetaDiagnosticQueue.prepare(state);BetaDiagnosticQueue.ack(state,"one")
  BetaDiagnosticQueue.offer(state,snapshot("two",run="b".repeat(32),sequences=intArrayOf(1)),now)
  assertEquals(listOf(1),sequences(BetaDiagnosticQueue.prepare(state)!!))
  assertFalse(BetaDiagnosticQueue.owned(state,"1002","s",now).has("confirmed"))
 }
 @Test fun pendingReportsFromOlderApksStayByteIdentical(){
  val state=BetaDiagnosticQueue.fresh("1001","s",now);state.remove("overlapVersion");state.remove("started")
  BetaDiagnosticQueue.offer(state,snapshot("old",sequences=intArrayOf(1,3)),now)
  val original=state.getJSONArray("queue").getJSONObject(0).toString()
  val upgraded=BetaDiagnosticQueue.owned(JSONObject(state.toString()),"1001","s",now)
  assertEquals(original,BetaDiagnosticQueue.prepare(upgraded)!!.toString())
 }

}
