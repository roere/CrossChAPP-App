package de.koenigsforst.bni_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import org.json.JSONObject
import android.content.pm.PackageManager
import android.os.*
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

internal class MemberSearchBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger,"de.koenigsforst.bni_app/member_search")
    private val handler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val prefs = MemberSearchPrefs(activity)
    private var pending: MethodChannel.Result? = null
    private var closed = false
    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "markPublish") { MemberSearchRuntime.lastPublishNanos = SystemClock.elapsedRealtimeNanos(); RadioDiagnostics.event("server","publish_requested"); result.success(null); return@setMethodCallHandler }
            if (call.method == "markSearch") { MemberSearchRuntime.lastSearchNanos = SystemClock.elapsedRealtimeNanos(); RadioDiagnostics.event("server","search_requested"); result.success(null); return@setMethodCallHandler }
            if (call.method !in setOf("load","save","reconcile","suspend","radius","profile","profileDetails","availability","photo","diagnostics","foundPeople")) { result.notImplemented(); return@setMethodCallHandler }
            executor.execute {
                try {
                    when (call.method) {
                        "availability" -> {
                            val session=requireNotNull(SearchSession.read(activity))
                            require(session.account==call.argument<String>("accountId"))
                            LocalProfileStatus(activity).save(session.account,requireNotNull(call.argument<String>("statusId")))
                            handler.post { result.success(null) }
                        }
                        "profileDetails" -> {
                            val session=requireNotNull(SearchSession.read(activity))
                            require(!prefs.blocked(session))
                            val profile=MemberSearchService.localProfileDetails(requireNotNull(call.argument<String>("peerId")))
                            require(SearchSession.read(activity)?.token==session.token && !prefs.blocked(session))
                            handler.post { result.success(profile) }
                        }
                        "photo" -> {
                            val session=requireNotNull(SearchSession.read(activity))
                            require(!prefs.blocked(session))
                            val photo=MemberSearchService.localPhoto(requireNotNull(call.argument<String>("peerId")))
                            require(SearchSession.read(activity)?.token==session.token && !prefs.blocked(session))
                            handler.post { result.success(photo) }
                        }
                        "profile" -> {
                            val session=requireNotNull(SearchSession.read(activity))
                            require(!prefs.blocked(session))
                            val card=MemberSearchService.localProfile(requireNotNull(call.argument<String>("peerId")))
                            require(SearchSession.read(activity)?.token==session.token && !prefs.blocked(session))
                            handler.post { result.success(card) }
                        }
                        "diagnostics" -> {
                            val session=requireNotNull(SearchSession.read(activity))
                            val snapshot=MemberSearchRuntime.snapshot(session).toMutableMap()
                            val foreground=call.argument<Map<String,Any?>>("foreground")?:emptyMap()
                            snapshot["foreground"]=foreground.filterKeys { it in setOf("fresh","error","count","radius") }
                            snapshot["markers"]=call.argument<List<Map<String,Any?>>>("markers")?:emptyList<Map<String,Any?>>()
                            val info=activity.packageManager.getPackageInfo(activity.packageName,0)
                            val bt=activity.getSystemService(android.bluetooth.BluetoothManager::class.java)?.adapter
                            RadioDiagnostics.state("environment",mapOf("appVersion" to info.versionName,
                                "appBuild" to if(Build.VERSION.SDK_INT>=28)info.longVersionCode else info.versionCode.toLong(),
                                "manufacturer" to Build.MANUFACTURER,"model" to Build.MODEL,"sdk" to Build.VERSION.SDK_INT,
                                "uiVisible" to MemberSearchRuntime.uiVisible,"interactive" to activity.getSystemService(PowerManager::class.java).isInteractive,
                                "bleFeature" to activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE),
                                "awareFeature" to activity.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_AWARE),
                                "wifiDirectFeature" to activity.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_DIRECT),
                                "blePermission" to MemberSearchService.blePermission(activity),"wifiPermission" to MemberSearchService.wifiPermission(activity),
                                "locationPermission" to MemberSearchService.locationPermission(activity),
                                "bluetoothEnabled" to runCatching{bt?.isEnabled==true}.getOrDefault(false),
                                "wifiEnabled" to activity.applicationContext.getSystemService(android.net.wifi.WifiManager::class.java).isWifiEnabled))
                            RadioDiagnostics.state("settings",prefs.choices(session.account).map())
                            MemberSearchService.updateDiagnostics()
                            val report=RadioDiagnostics.export(snapshot)
                            handler.post {
                                try {
                                    require(SearchSession.read(activity)?.token==session.token)
                                    val send=Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT,report)
                                    activity.startActivity(Intent.createChooser(send,null));result.success(null)
                                }catch(_:Exception){result.error("diagnostics_unavailable",null,null)}
                            }
                        }
                        "load" -> {
                            val account = requireNotNull(call.argument<String>("accountId"))
                            require(SearchSession.validAccount(account))
                            val value = prefs.choices(account).map()
                            handler.post { result.success(value) }
                        }
                        "save" -> {
                            val account = requireNotNull(call.argument<String>("accountId"))
                            val session = requireNotNull(SearchSession.read(activity))
                            require(session.account == account)
                            val choices = SearchChoices.parse(JSONObject(requireNotNull(call.arguments as? Map<*,*>)))
                            prefs.save(account,choices)
                            if (!choices.notifications) NearbyNotifications.get(activity).cancel()
                            MemberSearchRecovery.schedule(activity,choices.any)
                            handler.post {
                                if (closed) { result.error("closed",null,null); return@post }
                                val permissions = permissions(choices).filter { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
                                if (permissions.isNotEmpty() && pending == null) {
                                    pending = result
                                    activity.requestPermissions(permissions.toTypedArray(),REQUEST)
                                } else { MemberSearchService.ensure(activity); result.success(null) }
                            }
                        }
                        "reconcile" -> {
                            val session = SearchSession.read(activity)
                            val choices = session?.let { prefs.choices(it.account) } ?: SearchChoices()
                            if (session == null) NearbyNotifications.get(activity).cancel()
                            MemberSearchRecovery.schedule(activity,choices.any)
                            if (session != null) MemberSearchService.ensure(activity) else { LocalRadioCredentials.clear(activity); MemberSearchService.reconcileIfRunning() }
                            val alerts = NearbyNotifications.get(activity)
                            val value = MemberSearchRuntime.snapshot(session) + mapOf(
                                "foundNotificationsSupported" to true,
                                "foundNotificationsPermitted" to alerts.permitted(),
                                "foundNotificationMinimumSeconds" to alerts.minimumSeconds)
                            handler.post { result.success(value) }
                        }
                        "foundPeople" -> {
                            val session = requireNotNull(SearchSession.read(activity))
                            require(call.argument<String>("accountId") == session.account)
                            require(prefs.choices(session.account).enabled("server"))
                            val people = requireNotNull(call.argument<List<String>>("people"))
                            require(people.size <= 500)
                            NearbyNotifications.get(activity).offer(session, people.toSet())
                            handler.post { result.success(null) }
                        }
                        "suspend" -> {
                            SearchSession.read(activity)?.let { prefs.block(it) }
                            MemberSearchService.reconcileIfRunning()
                            handler.post { result.success(null) }
                        }
                        "radius" -> { prefs.radius(requireNotNull(call.argument<Number>("value")).toInt()); handler.post { result.success(null) } }
                    }
                } catch (_: Exception) { handler.post { result.error("member_search_unavailable",null,null) } }
            }
        }
    }
    private fun permissions(choices: SearchChoices): List<String> =
        MemberSearchPermissionPolicy.required(choices,Build.VERSION.SDK_INT,activity.applicationInfo.targetSdkVersion)
    fun onPermissionResult(code: Int): Boolean {
        if (code != REQUEST) return false
        if (closed) return true
        val result = pending; pending = null
        executor.execute {
            try { MemberSearchService.ensure(activity); handler.post { result?.success(null) } }
            catch (_: Exception) { handler.post { result?.error("member_search_unavailable",null,null) } }
        }
        return true
    }
    fun resume() { if (!closed) executor.execute { MemberSearchService.ensure(activity) } }
    fun close() { closed = true; channel.setMethodCallHandler(null); pending?.error("closed",null,null); pending = null; executor.shutdown() }
    companion object { const val REQUEST = 4107 }
}
