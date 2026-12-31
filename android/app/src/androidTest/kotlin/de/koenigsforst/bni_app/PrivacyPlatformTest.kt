package de.koenigsforst.bni_app

import android.util.AtomicFile
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.*
import org.junit.Assert.*
import java.io.File

class PrivacyPlatformTest {
    private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
    private val account="privacy-local-fixture"
    private val file get()=AtomicFile(File(context.noBackupFilesDir,"member-search-v1.json"))
    private var original:ByteArray?=null
    private fun write(root:JSONObject){val stream=file.startWrite();try{stream.write(root.toString().toByteArray());file.finishWrite(stream)}catch(e:Exception){file.failWrite(stream);throw e}}
    private fun receipt(id:String=account)=JSONObject().put("account_id",id).put("policy_id",PrivacyAcknowledgement.POLICY_ID)
        .put("language","de").put("document_sha256","a".repeat(64)).put("purpose","notice").put("enabled",true).put("confirmed_at","2026-12-31T08:00:00Z")
    private fun session(){MemberVault(context).write(JSONObject().put("version",1).put("server","https://it.roederstein.de").put("session",JSONObject().put("account_id",account).put("token","3".repeat(64))).toString(),emptyList())}
    @Before fun setup(){
        assertNull("Only an empty isolated emulator may run these fixtures",SearchSession.read(context))
        original=if(file.baseFile.exists())file.readFully()else null
        val root=original?.let{JSONObject(String(it))}?:JSONObject()
        root.optJSONObject("accounts")?.remove(account)
        root.optJSONObject("privacyAcknowledgements")?.remove(account)
        write(root)
    }
    @After fun cleanup(){
        MemberSearchPrefs(context).save(account,SearchChoices(betaTest=false))
        MemberVault(context).clear();BetaDiagnostics.reconcile(context,true)
        if(original==null)file.delete()else{
            val stream=file.startWrite();try{stream.write(original!!);file.finishWrite(stream)}catch(e:Exception){file.failWrite(stream);throw e}
        }
    }
    @Test fun legacyAutomaticActivationCannotCollectOrUploadAfterUpgrade(){
        val root=original?.let{JSONObject(String(it))}?:JSONObject()
        val accounts=root.optJSONObject("accounts")?:JSONObject()
        accounts.put(account,JSONObject().put("bluetooth",true).put("betaTest",true))
        root.put("accounts",accounts);root.optJSONObject("privacyAcknowledgements")?.remove(account);write(root)
        session()
        assertTrue(MemberSearchPrefs(context).choices(account).bluetooth)
        assertFalse(MemberSearchPrefs(context).choices(account).betaTest)
        assertFalse(BetaDiagnostics.optedIn(context))
        assertTrue(BetaDiagnostics.upload(context){_,_,_->fail("No network call without deliberate beta activation");JSONObject()})
        assertNull(MemberVault(context).readDocument("beta-diagnostics.bin"))
    }
    @Test fun noticeAloneStaysOffAndExplicitSavedChoiceSurvivesReopening(){
        val prefs=MemberSearchPrefs(context);prefs.acknowledgePrivacy(account,receipt());session()
        assertTrue(prefs.privacyAcknowledged(account));assertFalse(BetaDiagnostics.optedIn(context))
        prefs.save(account,SearchChoices(bluetooth=true,betaTest=true,betaConsentVersion=PrivacyAcknowledgement.POLICY_ID))
        assertTrue(MemberSearchPrefs(context).choices(account).betaTest)
        assertTrue(BetaDiagnostics.optedIn(context))
        prefs.save(account,SearchChoices(bluetooth=true,betaTest=false))
        assertFalse(BetaDiagnostics.optedIn(context));assertTrue(prefs.choices(account).bluetooth)
    }
    @Test fun manualMarkerWithoutAccountBoundNoticeIsRejected(){
        val prefs=MemberSearchPrefs(context)
        try{prefs.save(account,SearchChoices(betaTest=true,betaConsentVersion=PrivacyAcknowledgement.POLICY_ID));fail()}catch(_:IllegalArgumentException){}
        try{prefs.acknowledgePrivacy(account,receipt("another-account"));fail()}catch(_:IllegalArgumentException){}
        assertFalse(prefs.privacyAcknowledged(account));assertFalse(prefs.choices(account).betaTest)
    }
}
