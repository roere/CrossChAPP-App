@file:Suppress("MissingPermission", "DEPRECATION")
package de.koenigsforst.bni_app

import android.Manifest
import android.bluetooth.BluetoothManager
import android.bluetooth.le.*
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.wifi.WifiManager
import android.net.wifi.p2p.WifiP2pManager
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceInfo
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceRequest
import android.os.*
import java.security.SecureRandom
import java.util.UUID

/** Discover app services, never broadcast profile data, tokens, MACs or coordinates.
 * One random session identifier joins Wi-Fi/BLE observations without identifying a person. */
internal class MemberSearchRadios(private val context: Context,private val exchange: LocalRadioExchange) {
    private val handler = Handler(Looper.getMainLooper())
    private var bleTransport: BleRadioTransport? = null
    private var wifiTransport: WifiRadioTransport? = null
    private var lanTransport: LanRadioTransport? = null
    private var awareTransport: AwareRadioTransport? = null
    private var googleTransport: OptionalRadioTransport? = null
    private var scan: ScanCallback? = null
    @Volatile private var scanWanted=false
    private var scanRunning=false
    private val scanBudget=BleScanStartBudget()
    private var discoveryPolicy=BleDiscoveryPolicy(SystemClock.elapsedRealtime()+30000)
    private var compatibility=false
    private var scanResults=0L
    private var appMatches=0L
    private var batchResults=0L
    private var advertising=false
    private var advertiseMode:Int?=null
    private var advertiseGeneration=0
    private var advertiseRetryAt=0L
    private var advertisePower=BleAdvertisingPowerPolicy()
    private val signalSeen=linkedSetOf<String>()
    private val scanPolicyTick=object:Runnable {
        override fun run(){if(scan==null)return;reconcileScanMode();reconcileAdvertising();bleDiagnosticState();handler.postDelayed(this,3000)}
    }
    private fun reconcileScanMode(){
        val active=MemberSearchRuntime.uiVisible && context.getSystemService(PowerManager::class.java).isInteractive && scanWanted
        val next=discoveryPolicy.compatibility(SystemClock.elapsedRealtime(),active)
        if(next==compatibility)return
        compatibility=next
        try {if(scanRunning)scan?.let{context.getSystemService(BluetoothManager::class.java)?.adapter?.bluetoothLeScanner?.stopScan(it)}}catch(_:Exception){}
        scanRunning=false
        RadioDiagnostics.event("bluetooth","scan_mode",reason=if(next)"foreground_compatibility" else "service_filter")
        bleDiagnosticState(5)
        handler.removeCallbacks(resumeScan);if(scanWanted)handler.post(resumeScan)
    }
    private fun bleDiagnosticState(reason:Int=0){RadioDiagnostics.state("bluetooth",mapOf("scanRunning" to scanRunning,"scanWanted" to scanWanted,
        "advertising" to advertising,"scanMode" to if(compatibility)"foreground_compatibility" else "service_filter",
        "advertiseMode" to when(advertiseMode){AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY->"fast";AdvertiseSettings.ADVERTISE_MODE_BALANCED->"balanced";else->"off"},
        "scanResults" to scanResults,"appMatches" to appMatches,"batchResults" to batchResults))
        BetaDiagnostics.raw("bluetooth","scan_state",listOf(if(scanWanted)1 else 0,if(scanRunning)1 else 0,ScanSettings.SCAN_MODE_LOW_LATENCY,if(compatibility)1 else 0,reason))
        BetaDiagnostics.raw("bluetooth","advertising_state",listOf(if(advertising)1 else 0,advertiseMode?:-1,AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM,reason))
    }
    private val resumeScan=object:Runnable {
        override fun run(){
            if(!scanWanted || scanRunning)return
            val callback=scan?:return
            val delay=scanBudget.delayMillis(SystemClock.elapsedRealtime())
            if(delay>0){handler.postDelayed(this,delay);return}
            try {
                val scanner=context.getSystemService(BluetoothManager::class.java)?.adapter?.bluetoothLeScanner?:error("scanner_unavailable")
                // Android pauses unfiltered scans when the display turns off. Recheck at the actual start.
                if(!MemberSearchRuntime.uiVisible || !context.getSystemService(PowerManager::class.java).isInteractive)compatibility=false
                val filters=if(compatibility)emptyList() else listOf(ScanFilter.Builder().setServiceUuid(ParcelUuid(UUID(PREFIX,0)),ParcelUuid(UUID(-1L,0))).build())
                scanner.startScan(filters,ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(),callback)
                scanRunning=true;RadioDiagnostics.event("bluetooth","scan_resumed");bleDiagnosticState(1)
            }catch(_:Exception){stopBle();MemberSearchRuntime.bluetoothStatus="retry"}
        }
    }
    private val scanCoordinator=NearbyScanCoordinator(
        suspendNative={
            scanWanted=false;handler.removeCallbacks(resumeScan)
            if(Looper.myLooper()==handler.looper)pauseNativeScan() else handler.post{pauseNativeScan()}
        },
        resumeNative={scanWanted=true;handler.removeCallbacks(resumeScan);handler.post(resumeScan)})
    private fun pauseNativeScan(){
        if(scanWanted)return
        try {if(scanRunning)scan?.let{context.getSystemService(BluetoothManager::class.java)?.adapter?.bluetoothLeScanner?.stopScan(it)}}catch(_:Exception){}
        scanRunning=false;RadioDiagnostics.event("bluetooth","scan_paused")
        bleDiagnosticState(4)
    }
    private var advertise: AdvertiseCallback? = null
    private var p2p: WifiP2pManager? = null
    private var channel: WifiP2pManager.Channel? = null
    private var local: WifiP2pDnsSdServiceInfo? = null
    private var request: WifiP2pDnsSdServiceRequest? = null
    private var wifiSince = 0L
    private var started = SystemClock.elapsedRealtime()
    private var id = randomId()
    private var bleGeneration = 0
    private var wifiGeneration = 0
    private fun granted(permission: String) = context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
    private fun locationOn(): Boolean = context.getSystemService(LocationManager::class.java).let {
        it.isProviderEnabled(LocationManager.GPS_PROVIDER) || it.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
    }
    fun reconcile(requested: SearchChoices) {
        val choices=requested.withoutWifiConflict()
        if(!choices.available){close();return}
        if (SystemClock.elapsedRealtime() - started > 1800000) {
            resetIdentity()
        }
        exchange.node(id)
        // Release the previous Wi-Fi mode before starting its replacement.
        if(!choices.wifi)stopWifi()
        if(!choices.aware || Build.VERSION.SDK_INT<29)stopAware()
        if (choices.bluetooth) {
            val rest=AutomaticScanPolicy.rest(choices.strategy,exchange.responsiveChannels(),SystemClock.elapsedRealtime())
            startBle()
            scanCoordinator.rest(rest)
            bleTransport?.retry()
        } else stopBle()
        if (choices.wifi) { startWifi();wifiTransport?.retry() }
        if(choices.lan) {
            try {if(lanTransport==null)lanTransport=LanRadioTransport(context,exchange,id);lanTransport?.reconcile()}
            catch(error:Exception){MemberSearchRuntime.lanStatus="retry";RadioDiagnostics.event("lan","reconcile_failed",reason=error.javaClass.simpleName)}
        }else {lanTransport?.close();lanTransport=null}
        if(choices.aware && Build.VERSION.SDK_INT>=29) {
            try {if(awareTransport==null)awareTransport=AwareRadioTransport(context,exchange,id);awareTransport?.reconcile()}
            catch(_:Exception){MemberSearchRuntime.awareStatus="retry"}
        }else {MemberSearchRuntime.awareStatus=if(choices.aware)"unsupported" else "off"}
        if(choices.google) {
            try {
                if(googleTransport==null)googleTransport=OptionalRadioTransportFactory.create(context,exchange,id)
                googleTransport?.reconcile()?:run{MemberSearchRuntime.googleStatus="unsupported"}
            }catch(_:Exception){MemberSearchRuntime.googleStatus="unsupported"}
        }else {googleTransport?.close();googleTransport=null;MemberSearchRuntime.googleStatus="off"}
    }
    private fun startBle() {
        try {
            val adapter = context.getSystemService(BluetoothManager::class.java)?.adapter
            if (adapter == null || !context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)) {
                stopBle(); MemberSearchRuntime.bluetoothStatus = "unsupported"; return
            }
            val allowed = if (Build.VERSION.SDK_INT >= 31) listOf(Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT,Manifest.permission.BLUETOOTH_ADVERTISE).all(::granted)
                else granted(Manifest.permission.ACCESS_FINE_LOCATION)
            if (!allowed) { stopBle(); MemberSearchRuntime.bluetoothStatus = "permission"; return }
            if (!adapter.isEnabled) { stopBle(); MemberSearchRuntime.bluetoothStatus = "disabled"; return }
            if (Build.VERSION.SDK_INT < 31 && !locationOn()) { stopBle(); MemberSearchRuntime.bluetoothStatus = "location_off"; return }
            if (scan != null) {reconcileScanMode();reconcileAdvertising();return}
            stopBle()
            val run = ++bleGeneration
            adapter.bluetoothLeScanner ?: throw IllegalStateException()
            if(adapter.bluetoothLeAdvertiser==null){MemberSearchRuntime.bluetoothStatus="unsupported";return}
            val callback = object : ScanCallback() {
                private fun received(result:ScanResult){
                    if(run!=bleGeneration)return
                    scanResults++
                    result.scanRecord?.serviceUuids?.forEach { parcel ->
                        if (parcel.uuid.mostSignificantBits == PREFIX) {
                            val other = "%016x".format(parcel.uuid.leastSignificantBits)
                            if (other != id) {
                                if(signalSeen.add(other)){
                                    while(signalSeen.size>128)signalSeen.remove(signalSeen.first())
                                    BetaDiagnostics.raw("bluetooth","signal_observed",listOf(result.rssi),other)
                                }
                                appMatches++;discoveryPolicy.matched(SystemClock.elapsedRealtime())
                                MemberSearchRuntime.seen(other,"bluetooth");bleTransport?.discovered(other,result.device)
                                reconcileAdvertising()
                            }
                        }
                    }
                }
                override fun onScanResult(type: Int, result: ScanResult) { handler.post {received(result)} }
                override fun onBatchScanResults(results:MutableList<ScanResult>){handler.post {if(run==bleGeneration){batchResults+=results.size;results.forEach(::received)}}}
                override fun onScanFailed(errorCode: Int) { handler.post {
                    if (run == bleGeneration) { RadioDiagnostics.event("bluetooth","scan_failed",reason="code_$errorCode",raw=listOf(errorCode));stopBle(); MemberSearchRuntime.bluetoothStatus = "retry" }
                } }
            }
            bleTransport = BleRadioTransport(context,exchange,id){scanCoordinator.suspendScan()}
            scan = callback
            discoveryPolicy=BleDiscoveryPolicy(SystemClock.elapsedRealtime()+30000)
            handler.postDelayed(scanPolicyTick,3000)
            scanCoordinator.enable(true)
            MemberSearchRuntime.bluetoothStatus = "starting"
            reconcileAdvertising()
        } catch (_: Exception) { stopBle(); MemberSearchRuntime.bluetoothStatus = "retry" }
    }
    private fun reconcileAdvertising() {
        if(scan==null)return
        val now=SystemClock.elapsedRealtime()
        if(now<advertiseRetryAt)return
        val foreground=MemberSearchRuntime.uiVisible && context.getSystemService(PowerManager::class.java).isInteractive
        val mode=if(advertisePower.fast(now,foreground,exchange.pendingContacts()))AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY else AdvertiseSettings.ADVERTISE_MODE_BALANCED
        if(advertise!=null && advertiseMode==mode)return
        val run=bleGeneration;val advertisingRun=++advertiseGeneration
        try {
            val advertiser=context.getSystemService(BluetoothManager::class.java)?.adapter?.bluetoothLeAdvertiser?:return
            advertise?.let{advertiser.stopAdvertising(it)}
            advertising=false;advertiseMode=mode
            bleDiagnosticState(5)
            val callback=object:AdvertiseCallback() {
                override fun onStartSuccess(settings:AdvertiseSettings?){handler.post{
                    if(run==bleGeneration && advertisingRun==advertiseGeneration){advertising=true;MemberSearchRuntime.bluetoothStatus="running";RadioDiagnostics.event("bluetooth","advertising_started");bleDiagnosticState(2)}
                }}
                override fun onStartFailure(code:Int){handler.post{
                    if(run==bleGeneration && advertisingRun==advertiseGeneration){advertising=false;advertise=null;advertiseMode=null;advertiseRetryAt=SystemClock.elapsedRealtime()+10000;RadioDiagnostics.event("bluetooth","advertising_failed",reason="code_$code",raw=listOf(code));bleDiagnosticState(7)}
                }}
            }
            advertise=callback
            // Restart advertising only. Preserve the scanner, GATT connections,
            // identity, service payload, connectability and transmit power.
            advertiser.startAdvertising(AdvertiseSettings.Builder().setConnectable(true)
                .setAdvertiseMode(mode).setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM).build(),
                AdvertiseData.Builder().setIncludeDeviceName(false).addServiceUuid(ParcelUuid(UUID(PREFIX,java.lang.Long.parseUnsignedLong(id,16)))).build(),callback)
        }catch(_:Exception){advertising=false;advertise=null;advertiseMode=null;advertiseRetryAt=now+10000}
    }
    private fun stopBle() {
        bleGeneration++
        advertiseGeneration++
        handler.removeCallbacks(scanPolicyTick);handler.removeCallbacks(resumeScan)
        scanCoordinator.reset()
        advertising=false;compatibility=false;advertiseMode=null;advertiseRetryAt=0;advertisePower=BleAdvertisingPowerPolicy()
        signalSeen.clear()
        bleTransport?.close();bleTransport=null
        try { val adapter = context.getSystemService(BluetoothManager::class.java)?.adapter
            advertise?.let { adapter?.bluetoothLeAdvertiser?.stopAdvertising(it) }
        } catch (_: Exception) { }
        scan = null; advertise = null; MemberSearchRuntime.bluetoothStatus = "off";bleDiagnosticState(9)
    }
    private fun startWifi() {
        try {
            if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_DIRECT)) {
                stopWifi(); MemberSearchRuntime.wifiStatus = "unsupported"; return
            }
            val allowed = if (Build.VERSION.SDK_INT >= 33) granted(Manifest.permission.NEARBY_WIFI_DEVICES)
                else granted(Manifest.permission.ACCESS_FINE_LOCATION)
            if (!allowed) { stopWifi(); MemberSearchRuntime.wifiStatus = "permission"; return }
            if (!context.applicationContext.getSystemService(WifiManager::class.java).isWifiEnabled) {
                stopWifi(); MemberSearchRuntime.wifiStatus = "disabled"; return
            }
            if (!locationOn()) { stopWifi(); MemberSearchRuntime.wifiStatus = "location_off"; return }
            if (channel != null) {
                wifiTransport?.refresh()
                if(SystemClock.elapsedRealtime()-wifiSince>=60000) {
                    wifiSince=SystemClock.elapsedRealtime()
                    p2p?.discoverServices(channel,object:WifiP2pManager.ActionListener {
                        override fun onSuccess()=Unit
                        override fun onFailure(reason:Int){RadioDiagnostics.event("wifi","discovery_retry","","p2p_$reason")}
                    })
                }
                return
            }
            val manager = context.getSystemService(WifiP2pManager::class.java) ?: throw IllegalStateException()
            val run = ++wifiGeneration
            val connection = manager.initialize(context,Looper.getMainLooper()) {
                if (run == wifiGeneration) { stopWifi(); MemberSearchRuntime.wifiStatus = "retry" }
            } ?: throw IllegalStateException()
            p2p = manager; channel = connection; wifiSince = SystemClock.elapsedRealtime()
            wifiTransport=WifiRadioTransport(context,exchange,id,manager,connection)
            manager.setDnsSdResponseListeners(connection, { instance, type, device ->
                if (run == wifiGeneration && type.startsWith("_bniapp._tcp") && instance.matches(Regex("bni-[a-f0-9]{16}"))) {
                    val other = instance.removePrefix("bni-")
                    if (other != id) { exchange.discovered(other);MemberSearchRuntime.seen(other,"wifi");wifiTransport?.discovered(other,device) }
                }
            }, { domain, values, device ->
                val other = values["id"]
                if (run == wifiGeneration && values["v"] == "1" && other != null && other != id &&
                    other.matches(Regex("[a-f0-9]{16}")) && domain.startsWith("bni-$other._bniapp._tcp")) { exchange.discovered(other);MemberSearchRuntime.seen(other,"wifi");wifiTransport?.discovered(other,device) }
            })
            val service = WifiP2pDnsSdServiceInfo.newInstance("bni-$id","_bniapp._tcp",mapOf("v" to "1", "id" to id))
            local = service
            fun failed() { if (run == wifiGeneration) { stopWifi(); MemberSearchRuntime.wifiStatus = "retry" } }
            manager.addLocalService(connection,service,object : WifiP2pManager.ActionListener {
                override fun onSuccess() {
                    if (run != wifiGeneration) return
                    val query = WifiP2pDnsSdServiceRequest.newInstance("_bniapp._tcp")
                    request = query
                    manager.addServiceRequest(connection,query,object : WifiP2pManager.ActionListener {
                        override fun onSuccess() {
                            if (run != wifiGeneration) return
                            manager.discoverServices(connection,object : WifiP2pManager.ActionListener {
                                override fun onSuccess() { if (run == wifiGeneration) MemberSearchRuntime.wifiStatus = "running" }
                                override fun onFailure(reason: Int) = failed()
                            })
                        }
                        override fun onFailure(reason: Int) = failed()
                    })
                }
                override fun onFailure(reason: Int) = failed()
            })
            MemberSearchRuntime.wifiStatus = "starting"
        } catch (_: Exception) { stopWifi(); MemberSearchRuntime.wifiStatus = "retry" }
    }
    private fun stopWifi() {
        wifiGeneration++
        wifiTransport?.close();wifiTransport=null
        val connection = channel
        if (connection != null) try {
            request?.let { p2p?.removeServiceRequest(connection,it,null) }
            local?.let { p2p?.removeLocalService(connection,it,null) }
            p2p?.stopPeerDiscovery(connection,null)
            if (Build.VERSION.SDK_INT >= 27) connection.close()
        } catch (_: Exception) { }
        request = null; local = null; p2p = null; channel = null; MemberSearchRuntime.wifiStatus = "off"
    }
    private fun stopAware(){awareTransport?.close();awareTransport=null;MemberSearchRuntime.awareStatus="off"}
    fun close() { stopBle(); stopWifi();lanTransport?.close();lanTransport=null;stopAware();googleTransport?.close();googleTransport=null }
    fun resetIdentity(){close();id=randomId();started=SystemClock.elapsedRealtime()}
    companion object {
        private const val PREFIX = 0x6b6e692d61704070L
        private fun randomId(): String = "%016x".format((SecureRandom().nextLong() and 0x3fffffffffffffffL) or Long.MIN_VALUE)
    }
}
