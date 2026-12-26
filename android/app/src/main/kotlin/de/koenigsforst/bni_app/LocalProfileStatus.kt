package de.koenigsforst.bni_app

import android.content.Context
import org.json.JSONObject

/** Optional metadata outside the immutable, certificate-bound contact card. */
internal data class RadioProfile(val card:String,val status:String?=null,val fields:String?=null) {
    fun map():Map<String,Any?> = mapOf("card" to card,"availabilityStatus" to status,"fields" to fields)
}
internal object ProfileStatusWire {
    fun valid(value:String?):String? = value?.takeIf{it.matches(Regex("[a-z][a-z0-9_]{0,63}"))}
    fun response(card:String,status:String?,capable:Boolean):JSONObject =
        JSONObject().put("type","profile").put("card",card).also {
            if(capable)it.put("availability_status",valid(status)?:JSONObject.NULL)
        }
    fun read(json:JSONObject,capable:Boolean,fieldsCapable:Boolean=false,member:String?=null):RadioProfile = RadioProfile(json.getString("card"),
        if(capable && !json.isNull("availability_status"))valid(json.optString("availability_status")) else null,
        if(fieldsCapable)PublicProfileWire.read(json.optJSONObject("profile_fields"),member)else null)
    fun marker(json:JSONObject,status:String?,capable:Boolean):JSONObject = json.also {
        if(capable)it.put("availability_status",valid(status)?:JSONObject.NULL)
    }
    fun markerStatus(json:JSONObject,capable:Boolean):String? =
        if(capable)valid(json.opt("availability_status") as? String) else null
}
internal class LocalProfileStatus(private val context:Context) {
    private val prefs get()=context.getSharedPreferences("crosschapp-availability",Context.MODE_PRIVATE)
    fun read(account:String):String? = ProfileStatusWire.valid(prefs.getString(account,null))
    fun save(account:String,status:String) {
        require(SearchSession.validAccount(account) && ProfileStatusWire.valid(status)!=null)
        check(prefs.edit().putString(account,status).commit())
    }
}
