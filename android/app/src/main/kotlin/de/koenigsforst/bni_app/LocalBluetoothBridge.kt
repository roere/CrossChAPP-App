@file:Suppress("MissingPermission", "DEPRECATION")
package de.koenigsforst.bni_app

import android.Manifest
import android.app.Activity
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.*
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.*
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** Foreground, one-peer BLE exchange. Android SMP + MITM-protected ATT attributes
 * provide authentication/encryption. Never downgrade to unprotected attributes.
 * All callbacks, queues and Flutter events are serialized on the UI looper.
 */
class LocalBluetoothBridge(private val activity: Activity, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val handler = Handler(Looper.getMainLooper())
    private val manager = activity.getSystemService(BluetoothManager::class.java)
    private val methods = MethodChannel(messenger, "de.koenigsforst.bni_app/local_bluetooth")
    private val events = EventChannel(messenger, "de.koenigsforst.bni_app/local_bluetooth_events")
    private var sink: EventChannel.EventSink? = null
    private var active = false
    private var generation = 0
    private var started = 0L
    private var discoveryReady = false
    private var localCard = byteArrayOf()
    private var server: BluetoothGattServer? = null
    private var pendingStart: MethodChannel.Result? = null
    private var scan: ScanCallback? = null
    private var advertise: AdvertiseCallback? = null
    private var link: Link? = null
    private val peers = linkedMapOf<String, Peer>()
    private var closed = false
    private data class Peer(val device: BluetoothDevice, val id: String, var seen: Long)
    private inner class Link(val device: BluetoothDevice, val id: String, val outgoing: Boolean, val run: Int) {
        var client: BluetoothGatt? = null
        var rx: BluetoothGattCharacteristic? = null
        var tx: BluetoothGattCharacteristic? = null
        var protocol: BleExchangeProtocol? = null
        var pendingHello: ByteArray? = null
        val frames = BleFrames()
        val queued = ArrayDeque<ByteArray>()
        var busy = false
        var mtu = 23
        var sequence = 0
        var subscribed = false
        var waitingBond = false
        var complete = false
        val created = SystemClock.elapsedRealtime()
    }
    private val bondReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val current = link ?: return
            if (!current.outgoing || !current.waitingBond || !valid(current)) return
            // Consult the real adapter state, never trust a broadcast's claimed bond state.
            when (current.device.bondState) {
                BluetoothDevice.BOND_BONDED -> { current.waitingBond = false; subscribe(current) }
                BluetoothDevice.BOND_NONE -> fail("pairing_failed")
            }
        }
    }
    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "status" -> result.success(status())
                    "start" -> {
                        if (active || pendingStart != null) { result.error("busy", null, null); return@setMethodCallHandler }
                        val card = requireNotNull(call.argument<String>("card")).toByteArray(Charsets.UTF_8)
                        require(card.size in 2..BleExchangeProtocol.MAX_CARD)
                        if (status() == "unsupported") { result.error("unsupported", null, null); return@setMethodCallHandler }
                        localCard = card.copyOf()
                        if (permissions().any { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }) {
                            pendingStart = result
                            activity.requestPermissions(permissions(), REQUEST)
                        } else { start(); result.success(null) }
                    }
                    "connect" -> {
                        val peer = peers[call.argument<String>("id")] ?: throw IllegalArgumentException("unknown_peer")
                        check(active && link == null)
                        stopDiscovery()
                        val current = Link(peer.device, peer.id, true, generation)
                        link = current; state("connecting")
                        current.client = peer.device.connectGatt(activity, false, clientCallback, BluetoothDevice.TRANSPORT_LE)
                        if (current.client == null) fail("connection_failed")
                        result.success(null)
                    }
                    "approve" -> { requireNotNull(link?.protocol).approve(); state("waiting"); result.success(null) }
                    "stop" -> { stop(); result.success(null) }
                    "settings" -> {
                        stop()
                        activity.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: SecurityException) { fail("permission"); result.error("permission", null, null) }
            catch (e: Exception) { fail(e.message?.takeIf { it in ERRORS } ?: "connection_failed"); result.error(e.message?.takeIf { it in ERRORS } ?: "connection_failed", null, null) }
        }
        if (Build.VERSION.SDK_INT >= 33) activity.registerReceiver(bondReceiver,
            IntentFilter(BluetoothDevice.ACTION_BOND_STATE_CHANGED), Context.RECEIVER_EXPORTED)
        else activity.registerReceiver(bondReceiver, IntentFilter(BluetoothDevice.ACTION_BOND_STATE_CHANGED))
    }
    private fun permissions() = if (Build.VERSION.SDK_INT >= 31) arrayOf(
        Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_ADVERTISE)
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
    private fun status(): String {
        if (!activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) || manager?.adapter == null) return "unsupported"
        if (permissions().any { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }) return "permission"
        val adapter = manager.adapter
        if (!adapter.isEnabled) return "bluetooth_off"
        if (!adapter.isMultipleAdvertisementSupported || adapter.bluetoothLeAdvertiser == null) return "unsupported"
        if (Build.VERSION.SDK_INT < 31) {
            val lm = activity.getSystemService(LocationManager::class.java)
            if (!lm.isProviderEnabled(LocationManager.GPS_PROVIDER) && !lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) return "location_off"
        }
        return "ready"
    }
    fun onPermissionResult(code: Int): Boolean {
        if (code != REQUEST) return false
        val result = pendingStart ?: return true
        pendingStart = null
        try {
            if (status() != "ready") { val reason = status(); fail(reason); result.error(reason, null, null) }
            else { start(); result.success(null) }
        } catch (_: Exception) { fail("connection_failed"); result.error("connection_failed", null, null) }
        return true
    }
    private fun start() {
        check(!closed && !activity.isFinishing)
        val readiness = status()
        if (readiness != "ready") throw IllegalStateException(readiness)
        active = true; generation++; started = SystemClock.elapsedRealtime(); peers.clear(); discoveryReady = false
        state("starting")
        val run = generation
        server = manager.openGattServer(activity, serverCallback(run)) ?: throw IllegalStateException("unsupported")
        val service = BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY)
        service.addCharacteristic(BluetoothGattCharacteristic(RX, BluetoothGattCharacteristic.PROPERTY_WRITE,
            BluetoothGattCharacteristic.PERMISSION_WRITE_ENCRYPTED_MITM))
        val tx = BluetoothGattCharacteristic(TX, BluetoothGattCharacteristic.PROPERTY_INDICATE,
            BluetoothGattCharacteristic.PERMISSION_READ_ENCRYPTED_MITM)
        tx.addDescriptor(BluetoothGattDescriptor(CCC,
            BluetoothGattDescriptor.PERMISSION_WRITE_ENCRYPTED_MITM or BluetoothGattDescriptor.PERMISSION_READ_ENCRYPTED_MITM))
        service.addCharacteristic(tx)
        check(server!!.addService(service))
        handler.postDelayed({ if (active && generation == run && !discoveryReady) fail("connection_failed") }, 10_000)
        handler.postDelayed(object : Runnable {
            override fun run() {
                if (!active || generation != run) return
                val now = SystemClock.elapsedRealtime()
                if (now - started > 300_000) { fail("session_timeout"); return }
                if (link?.let { now - it.created > 120_000 } == true) { fail("connection_timeout"); return }
                val stale = peers.filterValues { now - it.seen > 20_000 }.keys.toList()
                if (stale.isNotEmpty()) { stale.forEach(peers::remove); publishPeers() }
                handler.postDelayed(this, 1000)
            }
        }, 1000)
    }
    private fun discover(run: Int) {
        val adapter = manager.adapter
        val adv = object : AdvertiseCallback() {
            override fun onStartSuccess(settings: AdvertiseSettings?) { handler.post {
                if (!active || run != generation || link != null) return@post
                discoveryReady = true
                state("searching")
                val callback = object : ScanCallback() {
                    override fun onScanResult(callbackType: Int, result: ScanResult) { handler.post {
                        if (!active || run != generation || link != null) return@post
                        val address = result.device.address
                        val old = peers.values.firstOrNull { it.device.address == address }
                        if (old != null) old.seen = SystemClock.elapsedRealtime()
                        else if (peers.size < 24) {
                            val id = UUID.randomUUID().toString()
                            peers[id] = Peer(result.device, id, SystemClock.elapsedRealtime()); publishPeers()
                        }
                    } }
                    override fun onScanFailed(errorCode: Int) { handler.post { if (active && run == generation) fail("scan_failed") } }
                }
                scan = callback
                try {
                    adapter.bluetoothLeScanner.startScan(listOf(ScanFilter.Builder().setServiceUuid(ParcelUuid(SERVICE)).build()),
                        ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), callback)
                } catch (_: Exception) { fail("scan_failed") }
            } }
            override fun onStartFailure(errorCode: Int) { handler.post { if (active && run == generation) fail("advertise_failed") } }
        }
        advertise = adv
        adapter.bluetoothLeAdvertiser.startAdvertising(AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY).setConnectable(true)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM).build(),
            AdvertiseData.Builder().setIncludeDeviceName(false).addServiceUuid(ParcelUuid(SERVICE)).build(), adv)
    }
    private fun serverCallback(run: Int) = object : BluetoothGattServerCallback() {
        override fun onServiceAdded(status: Int, service: BluetoothGattService?) { handler.post {
            if (!active || run != generation) return@post
            if (status == BluetoothGatt.GATT_SUCCESS) try { discover(run) } catch (_: Exception) { fail("advertise_failed") }
            else fail("connection_failed")
        } }
        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) { handler.post {
            if (!active || run != generation) return@post
            if (newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                discoveryReady = true
                if (link != null) { if (link?.device?.address != device.address) server?.cancelConnection(device); return@post }
                stopDiscovery()
                val current = Link(device, UUID.randomUUID().toString(), false, run)
                current.tx = server?.getService(SERVICE)?.getCharacteristic(TX)
                link = current; state("connecting")
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED && link?.device?.address == device.address) {
                if (link?.complete == true) stop("complete") else fail("disconnected")
            }
        } }
        override fun onMtuChanged(device: BluetoothDevice, mtu: Int) { handler.post { link?.takeIf { it.device.address == device.address }?.mtu = mtu.coerceIn(23, 247) } }
        override fun onDescriptorWriteRequest(device: BluetoothDevice, requestId: Int, descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray) { val packet = value.copyOf(); handler.post {
            if (!active || run != generation) return@post
            val current = link
            val ok = current != null && !current.outgoing && current.device.address == device.address &&
                device.bondState == BluetoothDevice.BOND_BONDED && descriptor.uuid == CCC && !preparedWrite && offset == 0 &&
                packet.contentEquals(BluetoothGattDescriptor.ENABLE_INDICATION_VALUE) && !current.subscribed
            if (responseNeeded) server?.sendResponse(device, requestId, if (ok) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE, 0, null)
            if (ok) { current!!.subscribed = true; begin(current) }
        } }
        override fun onCharacteristicWriteRequest(device: BluetoothDevice, requestId: Int, characteristic: BluetoothGattCharacteristic,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray) { val packet = value.copyOf(); handler.post {
            if (!active || run != generation) return@post
            val current = link
            val ok = current != null && !current.outgoing && current.subscribed && current.device.address == device.address &&
                characteristic.uuid == RX && !preparedWrite && offset == 0 && packet.size in 7..244
            if (responseNeeded) server?.sendResponse(device, requestId, if (ok) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE, 0, null)
            if (ok) incoming(current!!, packet)
        } }
        override fun onNotificationSent(device: BluetoothDevice, status: Int) { handler.post {
            val current = link ?: return@post
            if (!valid(current) || current.outgoing || current.device.address != device.address) return@post
            if (status != BluetoothGatt.GATT_SUCCESS) fail("connection_failed") else { current.busy = false; flush(current) }
        } }
    }
    private val clientCallback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) { handler.post {
            val current = link
            if (current == null || !valid(current) || current.client !== gatt) { gatt.close(); return@post }
            if (status != BluetoothGatt.GATT_SUCCESS || newState == BluetoothProfile.STATE_DISCONNECTED) {
                if (current.complete) stop("complete") else fail("disconnected")
            } else if (newState == BluetoothProfile.STATE_CONNECTED) {
                if (!gatt.requestMtu(185)) { if (!gatt.discoverServices()) fail("connection_failed") }
            }
        } }
        override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) { handler.post {
            val current = link ?: return@post
            if (!valid(current) || current.client !== gatt) return@post
            if (status == BluetoothGatt.GATT_SUCCESS) current.mtu = mtu.coerceIn(23, 247)
            if (!gatt.discoverServices()) fail("connection_failed")
        } }
        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) { handler.post {
            val current = link ?: return@post
            if (!valid(current) || current.client !== gatt) return@post
            val service = gatt.getService(SERVICE)
            current.rx = service?.getCharacteristic(RX); current.tx = service?.getCharacteristic(TX)
            if (status != BluetoothGatt.GATT_SUCCESS || current.rx == null || current.tx?.getDescriptor(CCC) == null) { fail("protocol_failed"); return@post }
            if (current.device.bondState == BluetoothDevice.BOND_BONDED) subscribe(current)
            else { current.waitingBond = true; state("pairing"); if (!current.device.createBond()) fail("pairing_failed") }
        } }
        override fun onDescriptorWrite(gatt: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) { handler.post {
            val current = link ?: return@post
            if (!valid(current) || current.client !== gatt || descriptor.uuid != CCC) return@post
            if (status != BluetoothGatt.GATT_SUCCESS) fail("pairing_failed")
            else { current.subscribed = true; begin(current) }
        } }
        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) { changed(gatt, characteristic, value.copyOf()) }
        @Deprecated("Legacy callback below Android 13")
        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT < 33) changed(gatt, characteristic, characteristic.value?.copyOf() ?: byteArrayOf())
        }
        override fun onCharacteristicWrite(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) { handler.post {
            val current = link ?: return@post
            if (!valid(current) || current.client !== gatt || characteristic.uuid != RX) return@post
            if (status != BluetoothGatt.GATT_SUCCESS) fail("pairing_failed") else { current.busy = false; flush(current) }
        } }
    }
    private fun changed(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) { handler.post {
        val current = link ?: return@post
        if (valid(current) && current.client === gatt && characteristic.uuid == TX) incoming(current, value)
    } }
    private fun subscribe(current: Link) {
        if (!valid(current)) return
        val gatt = requireNotNull(current.client); val tx = requireNotNull(current.tx)
        if (!gatt.setCharacteristicNotification(tx, true)) { fail("connection_failed"); return }
        val ccc = requireNotNull(tx.getDescriptor(CCC))
        ccc.value = BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
        if (!gatt.writeDescriptor(ccc)) fail("pairing_failed")
    }
    private fun begin(current: Link) {
        if (!valid(current) || current.protocol != null) return
        current.protocol = BleExchangeProtocol(localCard.copyOf(),
            send = { message ->
                if (valid(current)) {
                    val frames = BleFrames.split(message, current.sequence, current.mtu)
                    current.sequence = (current.sequence + 1) and 255
                    if (current.queued.size + frames.size > 700) fail("protocol_failed")
                    else { current.queued.addAll(frames); flush(current) }
                }
            }, requestApproval = { if (valid(current)) state("approval") },
            received = { bytes -> if (valid(current)) sink?.success(mapOf("type" to "card", "card" to bytes)) },
            finished = { if (valid(current)) { current.complete = true; finishIfDrained(current) } })
        current.protocol!!.begin()
        current.pendingHello?.let { current.pendingHello = null; current.protocol!!.receive(it) }
    }
    private fun incoming(current: Link, bytes: ByteArray) {
        if (!valid(current)) return
        try { current.frames.receive(bytes)?.let {
            if (current.protocol == null) {
                require(current.outgoing && current.pendingHello == null && it.size == 17 && it[0] == 1.toByte())
                current.pendingHello = it
            } else current.protocol!!.receive(it)
        } }
        catch (_: Exception) { fail("protocol_failed") }
    }
    private fun flush(current: Link) {
        if (!valid(current) || current.busy) return
        val packet = current.queued.removeFirstOrNull()
        if (packet == null) { finishIfDrained(current); return }
        current.busy = true
        try {
            val ok = if (current.outgoing) {
                val rx = requireNotNull(current.rx); rx.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT; rx.value = packet
                current.client?.writeCharacteristic(rx) == true
            } else {
                val tx = requireNotNull(current.tx); tx.value = packet
                server?.notifyCharacteristicChanged(current.device, tx, true) == true
            }
            if (!ok) fail("connection_failed")
        } catch (_: Exception) { fail("connection_failed") }
    }
    private fun finishIfDrained(current: Link) {
        if (current.complete && !current.busy && current.queued.isEmpty()) handler.postDelayed({
            if (valid(current) && current.complete && !current.busy && current.queued.isEmpty()) stop("complete")
        }, 500)
    }
    private fun valid(current: Link) = active && !closed && link === current && current.run == generation
    private fun state(value: String, error: String? = null) {
        sink?.success(mapOf("type" to "state", "state" to value, "active" to active, "error" to error))
    }
    private fun publishPeers() { sink?.success(mapOf("type" to "peers", "peers" to peers.values.map { mapOf("id" to it.id) })) }
    private fun stopDiscovery() {
        scan?.let { try { manager.adapter.bluetoothLeScanner?.stopScan(it) } catch (_: Exception) {} }; scan = null
        advertise?.let { try { manager.adapter.bluetoothLeAdvertiser?.stopAdvertising(it) } catch (_: Exception) {} }; advertise = null
    }
    private fun fail(reason: String) { stop("error", reason) }
    fun stop(finalState: String = "idle", error: String? = null) {
        active = false; generation++
        pendingStart?.success(null); pendingStart = null
        stopDiscovery()
        val old = link; link = null
        old?.protocol?.close(); old?.frames?.close(); old?.pendingHello?.fill(0); old?.queued?.forEach { it.fill(0) }; old?.queued?.clear()
        try { old?.client?.disconnect(); old?.client?.close() } catch (_: Exception) {}
        try { old?.let { server?.cancelConnection(it.device) }; server?.close() } catch (_: Exception) {}
        server = null; localCard.fill(0); localCard = byteArrayOf(); peers.clear(); publishPeers(); state(finalState, error)
    }
    override fun onListen(arguments: Any?, events: EventChannel.EventSink) { sink = events; state("idle") }
    override fun onCancel(arguments: Any?) { stop(); sink = null }
    fun close() {
        stop(); closed = true; sink = null; handler.removeCallbacksAndMessages(null)
        try { activity.unregisterReceiver(bondReceiver) } catch (_: Exception) {}
        methods.setMethodCallHandler(null); events.setStreamHandler(null)
    }
    companion object {
        private const val REQUEST = 7316
        internal val SERVICE: UUID = UUID.fromString("24723591-f53e-4e31-bfce-01ea793f4288")
        internal val RX: UUID = UUID.fromString("24723592-f53e-4e31-bfce-01ea793f4288")
        internal val TX: UUID = UUID.fromString("24723593-f53e-4e31-bfce-01ea793f4288")
        private val CCC = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private val ERRORS = setOf("unsupported", "permission", "bluetooth_off", "location_off", "connection_failed")
    }
}
