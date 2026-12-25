package de.koenigsforst.bni_app

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** Installation-wide request history: survives updates, excluded from backup.
 * It contains permission names only, never an account, token or location. */
internal class MemberSearchPermissions(private val activity:Activity) {
    private val file=AtomicFile(File(activity.noBackupFilesDir,"search-permissions-v1.json"))
    private val handled=mutableSetOf<String>()
    private var readable=true
    init {
        try {
            if(file.baseFile.exists() || File(file.baseFile.path+".bak").exists()) {
                require(file.baseFile.length()<=16384)
                val json=JSONObject(String(file.readFully(),Charsets.UTF_8))
                require(json.getInt("version")==1)
                val values=json.getJSONArray("handled");require(values.length()<=32)
                for(i in 0 until values.length())handled.add(values.getString(i))
            }
        }catch(_:Exception){readable=false}
        // Respect requests made by the existing map location action too.
        if(activity.getSharedPreferences("bni_location",Activity.MODE_PRIVATE).getBoolean("asked",false)) {
            handled.add(Manifest.permission.ACCESS_FINE_LOCATION)
            handled.add(Manifest.permission.ACCESS_COARSE_LOCATION)
        }
    }
    private fun required(choices:SearchChoices)=MemberSearchPermissionPolicy.required(
        choices,Build.VERSION.SDK_INT,activity.applicationInfo.targetSdkVersion)
    private fun granted(required:List<String>)=required.filter {
        activity.checkSelfPermission(it)==PackageManager.PERMISSION_GRANTED
    }.toSet()
    private fun rationale(required:List<String>)=required.filter {
        activity.shouldShowRequestPermissionRationale(it)
    }.toSet()
    private fun remember(values:Set<String>) {
        if(handled.containsAll(values))return
        val next=handled+values
        val json=JSONObject().put("version",1).put("handled",JSONArray(next.sorted()))
        val stream=file.startWrite()
        try {stream.write(json.toString().toByteArray(Charsets.UTF_8));file.finishWrite(stream)}
        catch(error:Exception){file.failWrite(stream);throw error}
        handled.addAll(values)
    }
    fun plan(choices:SearchChoices,automatic:Boolean):List<String> {
        val required=required(choices);val granted=granted(required);val rationale=rationale(required)
        // Do not turn damaged history into an automatic dialog loop.
        if(automatic && !readable)return emptyList()
        val request=MemberSearchPermissionPolicy.prompt(required,granted,handled,rationale,automatic)
        // Persist before requesting, also remembering grants later revoked by Android.
        remember(granted+rationale+request.toSet())
        return request
    }
    fun snapshot(choices:SearchChoices):Map<String,Any> {
        val required=required(choices);val granted=granted(required);val rationale=rationale(required)
        val missing=required.filter{it !in granted}
        val requestable=MemberSearchPermissionPolicy.prompt(required,granted,handled,rationale,false)
        return mapOf("supported" to true,"missing" to missing,
            "requestable" to requestable.isNotEmpty(),
            "settingsRequired" to missing.any{it in handled && it !in rationale})
    }
}
