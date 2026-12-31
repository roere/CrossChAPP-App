package de.koenigsforst.bni_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Bundle
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/** Android framework providers only: no Google Maps or Play Services location SDK. */
class LocationBridge(private val activity: Activity, messenger: BinaryMessenger) :
    EventChannel.StreamHandler, LocationListener {
    private val manager = activity.getSystemService(LocationManager::class.java)
    private val prefs = activity.getSharedPreferences("bni_location", Activity.MODE_PRIVATE)
    private val methods = MethodChannel(messenger, "de.koenigsforst.bni_app/location")
    private val events = EventChannel(messenger, "de.koenigsforst.bni_app/positions")
    private var sink: EventChannel.EventSink? = null
    private var permissionResult: MethodChannel.Result? = null
    private val registeredProviders=linkedSetOf<String>()
    private var selectedLocation:Location?=null

    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(status())
                "elapsedRealtimeNanos" -> result.success(SystemClock.elapsedRealtimeNanos())
                "requestPermission" -> {
                    if (hasPermission() || status() == "deniedForever") result.success(status())
                    else if (permissionResult != null) result.error("request_pending", null, null)
                    else {
                        permissionResult = result
                        prefs.edit().putBoolean("asked", true).apply()
                        activity.requestPermissions(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION,
                            Manifest.permission.ACCESS_COARSE_LOCATION), REQUEST_CODE)
                    }
                }
                "openLocationSettings" -> open(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS), result)
                "openAppSettings" -> open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${activity.packageName}")), result)
                "openAttribution" -> open(Intent(Intent.ACTION_VIEW,
                    Uri.parse("https://www.openstreetmap.org/copyright")), result)
                else -> result.notImplemented()
            }
        }
    }

    private fun hasPermission(): Boolean =
        activity.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
        activity.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun providers(): List<String> = manager.getProviders(true).filter {
        it == LocationManager.GPS_PROVIDER || it == LocationManager.NETWORK_PROVIDER
    }

    private fun status(): String {
        if (!hasPermission()) {
            val blocked = prefs.getBoolean("asked", false) &&
                !activity.shouldShowRequestPermissionRationale(Manifest.permission.ACCESS_FINE_LOCATION) &&
                !activity.shouldShowRequestPermissionRationale(Manifest.permission.ACCESS_COARSE_LOCATION)
            return if (blocked) "deniedForever" else "denied"
        }
        return if (providers().isEmpty()) "disabled" else "granted"
    }

    private fun open(intent: Intent, result: MethodChannel.Result) {
        try {
            activity.startActivity(intent)
            result.success(true)
        } catch (_: android.content.ActivityNotFoundException) {
            result.success(false)
        }
    }

    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST_CODE) return false
        permissionResult?.success(status())
        permissionResult = null
        return true
    }

    @Suppress("MissingPermission")
    override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink) {
        stop()
        sink = eventSink
        if (status() != "granted") {
            eventSink.error(status(), null, null)
            return
        }
        try {
            val enabled = providers()
            val recent = enabled.mapNotNull {
                try { manager.getLastKnownLocation(it) } catch (_: SecurityException) { null }
            }
                .filter { SystemClock.elapsedRealtimeNanos() - it.elapsedRealtimeNanos in 0..120_000_000_000L }
                .fold<Location,Location?>(null){previous,candidate->
                    if(LocationFixSelection.accepts(previous,candidate,SystemClock.elapsedRealtimeNanos()))candidate else previous
                }
            recent?.let { onLocationChanged(it) }
            var registered = 0
            // Register available providers even if currently disabled, so enabling GPS
            // also works without reopening the map. Some old Android versions require
            // fine permission for GPS; a coarse-only grant can still use the network provider.
            for (provider in manager.allProviders.filter {
                it == LocationManager.GPS_PROVIDER || it == LocationManager.NETWORK_PROVIDER
            }) {
                try {
                    manager.requestLocationUpdates(provider, 2_000L, 0f, this, Looper.getMainLooper())
                    registeredProviders.add(provider)
                    BetaDiagnostics.raw("gps","location_listener",listOf(if(provider==LocationManager.GPS_PROVIDER)1 else 2,1,2000,1,1))
                    registered++
                } catch (_: SecurityException) {
                    // Keep providers allowed by the user's chosen accuracy.
                }
            }
            if (registered == 0) eventSink.error("unavailable", null, null)
        } catch (_: SecurityException) {
            stop()
            eventSink.error("denied", null, null)
        } catch (_: IllegalArgumentException) {
            stop()
            eventSink.error("unavailable", null, null)
        }
    }

    override fun onLocationChanged(location: Location) {
        if (!location.latitude.isFinite() || !location.longitude.isFinite()) return
        if(!LocationFixSelection.accepts(selectedLocation,location,SystemClock.elapsedRealtimeNanos()))return
        selectedLocation=Location(location)
        // Share the actual provider fix with the running local exchange. The map
        // never supplies coordinates from another person or refreshes a timestamp.
        MemberSearchService.offerMapLocation(location)
        sink?.success(mapOf("latitude" to location.latitude, "longitude" to location.longitude,
            "accuracy" to location.accuracy.toDouble(), "timestamp" to location.time,
            "elapsedRealtimeNanos" to location.elapsedRealtimeNanos))
    }

    override fun onProviderDisabled(provider: String) {
        if (providers().isEmpty()) sink?.error("disabled", null, null)
    }

    override fun onProviderEnabled(provider: String) = Unit
    @Deprecated("Required for compatibility with Android versions before API 30")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit

    override fun onCancel(arguments: Any?) { stop(); sink = null }

    fun stop() {
        manager.removeUpdates(this)
        for(provider in registeredProviders)BetaDiagnostics.raw("gps","location_listener",listOf(if(provider==LocationManager.GPS_PROVIDER)1 else 2,0,2000,9,1))
        registeredProviders.clear()
        selectedLocation=null
    }

    fun close() {
        stop()
        sink = null
        permissionResult?.error("closed", null, null)
        permissionResult = null
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
    }

    companion object { const val REQUEST_CODE = 4103 }
}
