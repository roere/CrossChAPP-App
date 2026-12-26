package de.koenigsforst.bni_app

import android.content.Context
import org.json.JSONObject

/** Only the established public Chapter detail fields, never owner-private data. */
internal object PublicProfileWire {
    const val MAX_BYTES=49152
    val fields=setOf("id","full_name","company","category","business_description","phone","email",
        "website_url","profile_url","photo_url","street","postal_code","city","country_code")
    fun read(value:JSONObject?,member:String?=null):String? {
        if(value==null)return null
        require(value.keys().asSequence().all {it in fields})
        require(value.toString().toByteArray(Charsets.UTF_8).size<=MAX_BYTES)
        require(value.optString("id").matches(Regex("[a-f0-9]{64}")))
        if(member!=null)require(value.getString("id")==member)
        require(value.optString("full_name").isNotBlank())
        for(key in fields)if(!value.isNull(key)){
            val text=value.get(key);require(text is String && text.length<=32768 && !text.any{it.code==0})
        }
        return value.toString()
    }
}

internal class LocalPublicProfileSource(private val context:Context) {
    fun read(session:SearchSession,identity:JSONObject):String? = synchronized(MemberVault.accessLock) {
        if(SearchSession.read(context)?.token!=session.token)return@synchronized null
        val state=JSONObject(MemberVault(context).read()?:return@synchronized null)
        val owner=state.getJSONObject("session")
        if(owner.optString("account_id")!=session.account||owner.optString("token")!=session.token)return@synchronized null
        val member=identity.getString("member_id");val chapter=identity.getString("chapter_id")
        val snapshot=state.optJSONObject("snapshot")
        val row=if(snapshot?.optString("account_id")==session.account&&snapshot.optJSONObject("chapter")?.optString("id")==chapter){
            val rows=snapshot.optJSONArray("upserts")
            rows?.let{(0 until it.length()).map{index->it.getJSONObject(index)}.singleOrNull{it.optString("id")==member}}
        }else null
        val own=state.optJSONObject("self_profile")
        val fallback=if(own?.optString("account_id")==session.account&&own.optString("member_id")==member&&own.optString("chapter_id")==chapter)own.optJSONObject("public_profile")else null
        val source=row?:fallback?:return@synchronized null
        val public=JSONObject()
        for(key in PublicProfileWire.fields)public.put(key,source.opt(key)?:JSONObject.NULL)
        PublicProfileWire.read(public,member)
    }
}
