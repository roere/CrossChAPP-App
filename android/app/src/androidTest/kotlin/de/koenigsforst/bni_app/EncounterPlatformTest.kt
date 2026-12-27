package de.koenigsforst.bni_app

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Only disposable emulator state. Refuse to replace any existing account. */
@RunWith(AndroidJUnit4::class)
class EncounterPlatformTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val account = "synthetic-encounter-one"
    private val other = "synthetic-encounter-two"
    private val id = "a".repeat(64)
    private val peer = "b".repeat(64)
    private var ownsFixture = false
    private fun vault() = MemberVault(context)
    private fun login(owner: String = account) = vault().write(JSONObject().put("version",1)
        .put("server","https://it.roederstein.de").put("session",JSONObject().put("account_id",owner).put("token","e".repeat(64)).put("name","Synthetic encounter account")).toString(),emptyList())
    private fun call(operation: String, args: JSONObject = JSONObject(), owner: String = account) =
        JSONObject(EncounterJournal.command(context,owner,operation,args))
    private fun configure(owner: String = account) = call("configure",JSONObject().put("enabled",true)
        .put("retention_days",10).put("repeat_after_absence_minutes",10).put("maximum_people",1000),owner)
    private fun person() = JSONObject().put("memberId",id).put("peerId",peer).put("name","Synthetic encounter person")
        .put("chapterId","12345").put("chapterName","Synthetic chapter")
    private fun observe(owner: String = account) = call("observe",JSONObject().put("people",JSONArray().put(person())),owner)
    private fun only(state: JSONObject) = state.getJSONObject("entries").let { it.getJSONObject(it.keys().next()) }
    @Before fun isolate() {
        check(SearchSession.read(context)==null && vault().read()==null && !MemberSearchRuntime.running) { "disposable empty target required" }
        ownsFixture=true;vault().clear();login();configure()
    }
    @After fun cleanup() { if(ownsFixture) vault().clear() }
    @Test fun journalSurvivesFreshVaultAndContainsNoPlaintext() {
        val first=only(observe());val state=only(call("read"))
        assertEquals(first.getLong("metAt"),state.getLong("metAt"));assertEquals(id,state.getString("memberId"))
        val disk=File(context.noBackupFilesDir,"members-v1/encounters.bin").readBytes().toString(Charsets.ISO_8859_1)
        assertFalse(disk.contains("Synthetic encounter person"));assertFalse(disk.contains(id))
        assertFalse(state.has("latitude"));assertFalse(state.has("token"))
    }
    @Test fun staleAccountClearCannotEraseAnotherOwnersJournal() {
        observe();login(other);assertEquals(0,call("read",owner=other).getJSONObject("entries").length())
        configure(other);observe(other);call("clear",owner=account)
        assertEquals(1,call("read",owner=other).getJSONObject("entries").length())
    }
    @Test fun anotherAccountCannotReadCurrentHistory() {
        observe()
        try { call("read",owner=other);fail("foreign account accepted") } catch(_:IllegalArgumentException) {}
        assertEquals(1,call("read").getJSONObject("entries").length())
    }
    @Test fun expiryRemovesOldRecordAndItsContactProjection() {
        val entry=only(observe());call("profile",JSONObject().put("key",entry.getString("key")).put("profile",JSONObject().put("id",id).put("full_name","Synthetic encounter person").put("phone","synthetic contact")))
        synchronized(MemberVault.accessLock) {
            val state=JSONObject(vault().readDocument("encounters.bin")!!)
            only(state).put("lastSeen",System.currentTimeMillis()-11L*86400000)
            vault().writeDocument("encounters.bin",state.toString())
        }
        assertEquals(0,call("read").getJSONObject("entries").length())
    }
    @Test fun foregroundAndBackgroundUseOneDeduplicatedJournalWithoutNotificationConsent() {
        val p=mapOf("peerId" to peer,"memberId" to id,"name" to "Synthetic encounter person","chapterId" to "12345","chapterName" to "Synthetic chapter",
            "channels" to listOf("lan"),"status" to mapOf("lan" to "authenticated"))
        EncounterJournal.local(context,SearchSession.read(context)!!,listOf(p),SearchChoices(lan=true,notifications=false))
        val entry=only(call("read"));val stamp=entry.getLong("metAt")
        call("ack",JSONObject().put("entries",JSONArray().put(JSONObject().put("key",entry.getString("key")).put("metAt",stamp))))
        observe();EncounterJournal.local(context,SearchSession.read(context)!!,listOf(p),SearchChoices(lan=true,notifications=false))
        val state=call("read");assertEquals(1,state.getJSONObject("entries").length());assertEquals(stamp,only(state).getLong("seenAt"));assertEquals(stamp,only(state).getLong("metAt"))
    }
    @Test fun anOldBackgroundCallbackCannotRecordAfterSessionReplacement() {
        val previous=SearchSession.read(context)!!
        val state=JSONObject(vault().read()!!);state.getJSONObject("session").put("token","f".repeat(64));vault().write(state.toString(),emptyList())
        val p=mapOf("peerId" to peer,"memberId" to id,"name" to "Synthetic encounter person","chapterId" to "12345","chapterName" to "Synthetic chapter",
            "channels" to listOf("lan"),"status" to mapOf("lan" to "authenticated"))
        EncounterJournal.local(context,previous,listOf(p),SearchChoices(lan=true))
        assertEquals(0,call("read").getJSONObject("entries").length())
    }
    @Test fun logoutRemovesTheJournalAndPreventsReadingUntilAnotherLogin() {
        observe();vault().clear()
        assertFalse(File(context.noBackupFilesDir,"members-v1/encounters.bin").exists())
        try { call("read");fail("logged-out read accepted") } catch(_:IllegalArgumentException) {}
        login();assertEquals(0,call("read").getJSONObject("entries").length())
    }
    private fun identity()=JSONObject().put("member_id",id).put("peer_id",peer).put("name","Synthetic encounter person").put("chapter_id","12345").put("chapter_name","Synthetic chapter")
    @Test fun ordinaryAccountReceiptIsActuallyEncryptedAndDurableWithoutHistoryPermission(){
        call("configure",JSONObject().put("enabled",false).put("retention_days",10).put("repeat_after_absence_minutes",10).put("maximum_people",1000))
        EncounterJournal.contact(context,SearchSession.read(context)!!,identity())
        val state=call("read");assertEquals(0,state.getJSONObject("entries").length())
        assertTrue(state.getJSONObject("contactReceipts").has(id))
        val disk=File(context.noBackupFilesDir,"members-v1/encounters.bin").readBytes().toString(Charsets.ISO_8859_1)
        assertFalse(disk.contains(id));assertFalse(disk.contains("Synthetic encounter person"))
        assertTrue(JSONObject(MemberVault(context).readDocument("encounters.bin")!!).getJSONObject("contactReceipts").has(id))
    }
    @Test fun delayedReceiptCannotBeConfirmedUnderAnotherAccount(){
        val previous=SearchSession.read(context)!!;login(other)
        try{EncounterJournal.contact(context,previous,identity());fail("stale contact accepted")}catch(_:IllegalArgumentException){}
        assertEquals(0,call("read",owner=other).getJSONObject("contactReceipts").length())
    }
    @Test fun anEncryptionOrWriteFailureNeverReturnsASuccessfulContactReceipt(){
        val stateFile=File(context.noBackupFilesDir,"members-v1/encounters.bin")
        stateFile.delete();check(stateFile.mkdir())
        // AtomicFile can replace an empty directory successfully. A nonempty one
        // makes the final rename fail and exercises the encrypted readback guard.
        val blocker=File(stateFile,"synthetic-write-blocker").also{it.writeText("fixture")}
        try{EncounterJournal.contact(context,SearchSession.read(context)!!,identity());fail("unwritable contact was confirmed")}catch(error:Exception){assertNotNull(error)}finally{blocker.delete();stateFile.delete()}
    }

}
