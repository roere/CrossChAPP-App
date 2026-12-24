package de.koenigsforst.bni_app

import android.graphics.Bitmap
import android.graphics.Color
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream

class ProfilePhotoPlatformTest {
    private fun png():ByteArray {
        val bitmap=Bitmap.createBitmap(640,480,Bitmap.Config.ARGB_8888)
        return try {bitmap.eraseColor(Color.BLUE);ByteArrayOutputStream().also{assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG,100,it))}.toByteArray()}
        finally {bitmap.recycle()}
    }
    @Test fun thumbnailHasABoundedDecodableSizeAndNoRawImageMetadata(){
        val bytes=requireNotNull(LocalProfilePhotoSource.thumbnail(png()))
        assertTrue(bytes.size<=8192);assertTrue(LocalProfilePhotoSource.validImage(bytes))
        assertNull(LocalProfilePhotoSource.thumbnail(byteArrayOf(1,2,3)))
        assertFalse(LocalProfilePhotoSource.validImage(ByteArray(8193)))
    }
    @Test fun canonicalVaultLookupPreservesUrlAndRejectsOtherMembersAndRevisions(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val vault=MemberVault(context);val session=SearchSession("instrumentation","b".repeat(64))
        val url="https://example.org/own.jpg"
        val key=JSONArray(listOf("https://it.roederstein.de",session.account,"12345","synthetic-a","revision-1",url)).toString()
        fun state(revision:String)=JSONObject().put("version",1).put("server","https://it.roederstein.de")
            .put("session",JSONObject().put("account_id",session.account).put("token",session.token))
            .put("snapshot",JSONObject().put("account_id",session.account).put("chapter",JSONObject().put("id","12345"))
                .put("upserts",JSONArray().put(JSONObject().put("id","synthetic-a").put("photo_url",url).put("updated_at",revision))))
        try {
            vault.write(state("revision-1").toString(),listOf(key));vault.writePhoto(key,png())
            val source=LocalProfilePhotoSource(context)
            val identity=JSONObject().put("chapter_id","12345").put("member_id","synthetic-a")
            val own=source.read(session,identity)
            assertEquals(url,own.url);assertTrue(LocalProfilePhotoSource.validImage(requireNotNull(own.bytes)))
            val unknown=source.read(session,JSONObject().put("chapter_id","12345").put("member_id","synthetic-other"))
            assertNull(unknown.url);assertNull(unknown.bytes)
            vault.write(state("revision-2").toString(),listOf(key))
            val stale=source.read(session,identity);assertEquals(url,stale.url);assertNull(stale.bytes)
            vault.clear();assertNull(source.read(session,identity).bytes)
        }finally{vault.clear()}
    }
}
