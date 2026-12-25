package de.koenigsforst.bni_app

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val updateExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var updateChannel: MethodChannel? = null
    private var locationBridge: LocationBridge? = null
    private var memberVault: MemberVaultBridge? = null
    private var localBluetooth: LocalBluetoothBridge? = null
    private var memberSearch: MemberSearchBridge? = null
    private var translationBridge: TranslationBridge? = null
    private var contactImport: ContactImportBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        locationBridge = LocationBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        memberVault = MemberVaultBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        memberSearch = MemberSearchBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        localBluetooth = LocalBluetoothBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        translationBridge = TranslationBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        contactImport = ContactImportBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        val repository = UpdateRepository(applicationContext)
        if (BuildConfig.F_DROID_VARIANT) UpdateWorker.schedule(applicationContext)
        updateChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "de.koenigsforst.bni_app/updates").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (BuildConfig.F_DROID_VARIANT && call.method != "installedVersion") {
                    // This distribution receives updates through F-Droid only.
                    when (call.method) {
                        "loadDownloadAddress" -> result.success(call.argument<String>("defaultAddress"))
                        "openUpdate" -> result.success(false)
                        "saveDownloadAddress" -> result.error("unsupported", null, null)
                        "configure", "check", "cached", "dismiss", "installedPublication" -> result.success(null)
                        else -> result.notImplemented()
                    }
                    return@setMethodCallHandler
                }
                if (call.method == "openUpdate") {
                    val requestedCode = call.argument<Number>("versionCode")?.toLong()
                    updateExecutor.execute {
                        // The worker can hold the repository lock during a network check.
                        // Even a download tap must wait off the Android UI thread.
                        val release = try { repository.available(ignoreDismissal = true) } catch (_: Exception) { null }
                        mainHandler.post {
                            if (release == null || release["versionCode"] != requestedCode) {
                                result.success(false)
                            } else {
                                try {
                                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(release["apkUrl"] as String)))
                                    result.success(true)
                                } catch (_: ActivityNotFoundException) {
                                    result.success(false)
                                }
                            }
                        }
                    }
                    return@setMethodCallHandler
                }
                if (call.method !in setOf("configure", "check", "cached", "dismiss", "loadDownloadAddress", "saveDownloadAddress", "installedVersion", "installedPublication")) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                updateExecutor.execute {
                    try {
                        val value: Any? = when (call.method) {
                            "installedVersion" -> repository.installedVersion()
                            "installedPublication" -> repository.installedPublication(requireNotNull(call.argument<String>("address")))
                            "loadDownloadAddress" -> {
                                val address = repository.loadDownloadAddress(requireNotNull(call.argument<String>("defaultAddress")))
                                UpdateWorker.schedule(applicationContext)
                                address
                            }
                            "saveDownloadAddress" -> {
                                repository.saveDownloadAddress(requireNotNull(call.argument<String>("address")))
                                UpdateWorker.schedule(applicationContext)
                                null
                            }
                            "configure" -> {
                                repository.configure(requireNotNull(call.argument<String>("feedUrl")))
                                UpdateWorker.schedule(applicationContext)
                                null
                            }
                            "check" -> {
                                if (call.argument<Boolean>("force") == true) {
                                    // An explicit check must fetch now, reveal deferred releases,
                                    // and report network/manifest failures to the settings page.
                                    repository.checkForUpdate(force = true, ignoreDismissal = true)
                                } else {
                                    try { repository.checkForUpdate() } catch (_: Exception) { repository.available() }
                                }
                            }
                            "cached" -> repository.available()
                            "dismiss" -> {
                                repository.dismiss(requireNotNull(call.argument<Number>("versionCode")).toLong())
                                null
                            }
                            else -> null
                        }
                        mainHandler.post { result.success(value) }
                    } catch (_: Exception) {
                        mainHandler.post { result.error("update_unavailable", null, null) }
                    }
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        translationBridge?.close()
        translationBridge = null
        contactImport?.close()
        contactImport = null
        memberSearch?.close()
        memberSearch = null
        localBluetooth?.close()
        localBluetooth = null
        locationBridge?.close()
        locationBridge = null
        memberVault?.close()
        memberVault = null
        updateChannel?.setMethodCallHandler(null)
        updateChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        updateExecutor.shutdown()
        super.onDestroy()
    }

    override fun onStop() {
        MemberSearchRuntime.uiVisible = false
        MemberSearchService.reconcileIfRunning()
        locationBridge?.stop()
        localBluetooth?.stop()
        super.onStop()
    }

    override fun onStart() {
        super.onStart()
        MemberSearchRuntime.uiVisible = true
        memberSearch?.resume()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        locationBridge?.onPermissionResult(requestCode)
        localBluetooth?.onPermissionResult(requestCode)
        memberSearch?.onPermissionResult(requestCode)
    }

    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?) {
        if(contactImport?.onActivityResult(requestCode,resultCode,data)==true)return
        super.onActivityResult(requestCode,resultCode,data)
    }
}
