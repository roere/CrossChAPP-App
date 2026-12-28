@file:Suppress("MissingPermission","DEPRECATION")
package de.koenigsforst.bni_app

import android.bluetooth.*
import android.content.Context
import android.os.Build
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/** Reliable GATT writes/indications carry TLS records; advertising contains only a random alias. */
internal class BleRadioTransport(private val context:Context,private val exchange:LocalRadioExchange,private val ownId:String,
    private val suspendScan:()->AutoCloseable={AutoCloseable{}}):AutoCloseable {
    private val peers=ConcurrentHashMap<String,Endpoint>()
    // Android server callbacks have no client GATT handle. Never let them mutate an
    // outgoing connection to the same address during a simultaneous reconnect.
    private val incoming=ConcurrentHashMap<String,Endpoint>()
    private val known=ConcurrentHashMap<String,Pair<BluetoothDevice,Long>>()
    private val retries=ConcurrentHashMap<String,Long>()
    private val connectionScan=BleConnectionScanPolicy()
    private val negotiatedMtu=ConcurrentHashMap<String,Int>()
    private val notifyLock=Any()
    @Volatile private var closed=false
    private val tx=BluetoothGattCharacteristic(TX,BluetoothGattCharacteristic.PROPERTY_INDICATE,BluetoothGattCharacteristic.PERMISSION_READ)
        .also { it.addDescriptor(BluetoothGattDescriptor(CCCD,BluetoothGattDescriptor.PERMISSION_WRITE or BluetoothGattDescriptor.PERMISSION_READ)) }
    private val server:BluetoothGattServer=context.getSystemService(BluetoothManager::class.java).openGattServer(context,object:BluetoothGattServerCallback(){
        override fun onConnectionStateChange(device:BluetoothDevice,status:Int,newState:Int) {
            if(newState==BluetoothProfile.STATE_DISCONNECTED){negotiatedMtu.remove(device.address);incoming[device.address]?.close()}
        }
        override fun onMtuChanged(device:BluetoothDevice,mtu:Int){
            val value=mtu.coerceIn(23,517)
            if(negotiatedMtu.size<32 || negotiatedMtu.containsKey(device.address))negotiatedMtu[device.address]=value
            incoming[device.address]?.updateMtu(value)
        }
        override fun onDescriptorReadRequest(device:BluetoothDevice,requestId:Int,offset:Int,descriptor:BluetoothGattDescriptor) {
            server.sendResponse(device,requestId,if(offset==0)BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_INVALID_OFFSET,offset,
                if(incoming[device.address]?.link!=null)BluetoothGattDescriptor.ENABLE_INDICATION_VALUE else BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE)
        }
        override fun onDescriptorWriteRequest(device:BluetoothDevice,requestId:Int,descriptor:BluetoothGattDescriptor,preparedWrite:Boolean,responseNeeded:Boolean,offset:Int,value:ByteArray) {
            val allowed=!closed && descriptor.uuid==CCCD && !preparedWrite && offset==0 && value.contentEquals(BluetoothGattDescriptor.ENABLE_INDICATION_VALUE) && exchange.hasValidCredentials() && (incoming.containsKey(device.address)||peers.size+incoming.size<16)
            if(responseNeeded)server.sendResponse(device,requestId,if(allowed)BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE,0,null)
            if(!allowed)return
            incoming.computeIfAbsent(device.address){Endpoint(device,null)}.openServer()
        }
        override fun onCharacteristicWriteRequest(device:BluetoothDevice,requestId:Int,characteristic:BluetoothGattCharacteristic,preparedWrite:Boolean,responseNeeded:Boolean,offset:Int,value:ByteArray) {
            val endpoint=incoming[device.address]
            val allowed=!closed && characteristic.uuid==RX && !preparedWrite && offset==0 && value.isNotEmpty() && value.size<=512 && endpoint?.active()==true && endpoint.link!=null
            if(responseNeeded)server.sendResponse(device,requestId,if(allowed)BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE,0,null)
            if(allowed)endpoint!!.link!!.pipe.receive(value)
        }
        override fun onNotificationSent(device:BluetoothDevice,status:Int){incoming[device.address]?.confirm(status)}
    }) ?: error("ble_server_unavailable")
    init {
        val service=BluetoothGattService(SERVICE,BluetoothGattService.SERVICE_TYPE_PRIMARY)
        service.addCharacteristic(tx)
        service.addCharacteristic(BluetoothGattCharacteristic(RX,BluetoothGattCharacteristic.PROPERTY_WRITE,BluetoothGattCharacteristic.PERMISSION_WRITE))
        check(server.addService(service))
    }
    fun discovered(id:String,device:BluetoothDevice,remember:Boolean=true) {
        if(remember)exchange.discovered(id)
        if(remember && (known.size<100 || known.containsKey(id)))known[id]=Pair(device,android.os.SystemClock.elapsedRealtime())
        // Exactly one initiator per pair. Legacy, nonconnectable advertisers remain unknown devices.
        if(closed)return
        if(ownId>=id){RadioDiagnostics.event("bluetooth","waiting_initiator",id);return}
        if(!exchange.hasValidCredentials()){RadioDiagnostics.event("bluetooth","waiting_identity",id);return}
        if(!exchange.wants("bluetooth",id)){RadioDiagnostics.event("bluetooth","strategy_wait",id);return}
        if(peers.containsKey(device.address)||peers.size+incoming.size>=16)return
        val now=android.os.SystemClock.elapsedRealtime()
        if(now<(retries[id]?:0))return
        retries[id]=now+exchange.retryMillis("bluetooth",id)
        val endpoint=Endpoint(device,id)
        if(peers.putIfAbsent(device.address,endpoint)!=null){endpoint.close();return}
        RadioDiagnostics.event("bluetooth","gatt_connect_requested",id)
        try {if(connectionScan.needsPause(id))endpoint.scanLease=suspendScan();endpoint.attach(device.connectGatt(context,false,endpoint.callback,BluetoothDevice.TRANSPORT_LE)) }
        catch(_:Exception){endpoint.close()}
    }
    fun retry() {
        val now=android.os.SystemClock.elapsedRealtime()
        known.entries.removeAll { now-it.value.second>120000 }
        known.toMap().forEach { (id,value)->discovered(id,value.first,false) }
    }
    private inner class Endpoint(val device:BluetoothDevice,val expected:String?) {
        @Volatile private var gatt:BluetoothGatt?=null
        @Volatile var link:LocalRadioExchange.Link?=null
        @Volatile private var mtu=if(expected==null)negotiatedMtu[device.address]?:23 else 23
        private val lifetime=BleGattLifetime<BluetoothGatt>()
        @Volatile var scanLease:AutoCloseable?=null
        private fun resumeScan(){synchronized(lifetime){scanLease?.close();scanLease=null}}
        private var rx:BluetoothGattCharacteristic?=null
        private val confirmation=BleWriteConfirmation()
        private val owners get()=if(expected==null)incoming else peers
        fun active()=synchronized(lifetime){!closed&&!lifetime.closed&&owners[device.address]===this}
        fun updateMtu(value:Int){synchronized(lifetime){if(active())mtu=value}}
        fun confirm(status:Int){synchronized(lifetime){if(active())confirmation.complete(status)}}
        fun attach(g:BluetoothGatt){onGatt(g){}}
        private fun onGatt(g:BluetoothGatt,action:()->Unit){
            synchronized(lifetime){
                if(!active()||!lifetime.accepts(g)){runCatching{g.close()};return}
                gatt=g
                action()
            }
        }
        fun openServer(){synchronized(lifetime){
            if(!active()||link!=null)return
            link=exchange.open("bluetooth",ownId,null,false,::send,::close)
            if(link==null){close();return}
            deadline.removeCallbacks(timeout);link!!.start()
        }}
        private val deadline=android.os.Handler(android.os.Looper.getMainLooper())
        private val timeout=Runnable { if(link==null)close() }
        init {deadline.postDelayed(timeout,20000)}
        val callback=object:BluetoothGattCallback(){
            override fun onConnectionStateChange(g:BluetoothGatt,status:Int,newState:Int)=onGatt(g) {
                if(status!=BluetoothGatt.GATT_SUCCESS||newState==BluetoothProfile.STATE_DISCONNECTED){RadioDiagnostics.event("bluetooth","gatt_disconnected",expected?:"","status_$status");close();return@onGatt}
                if(newState==BluetoothProfile.STATE_CONNECTED){expected?.let(connectionScan::connected);resumeScan();RadioDiagnostics.event("bluetooth","gatt_connected",expected?:"");gatt=g;if(!g.requestMtu(247))g.discoverServices()}
            }
            override fun onMtuChanged(g:BluetoothGatt,value:Int,status:Int)=onGatt(g){RadioDiagnostics.event("bluetooth","gatt_mtu",expected?:"","status_${status}_mtu_$value");if(status==BluetoothGatt.GATT_SUCCESS)mtu=value.coerceIn(23,517);g.discoverServices()}
            override fun onServicesDiscovered(g:BluetoothGatt,status:Int)=onGatt(g) {
                RadioDiagnostics.event("bluetooth","gatt_services",expected?:"","status_$status")
                val service=g.getService(SERVICE);val receive=service?.getCharacteristic(TX);rx=service?.getCharacteristic(RX)
                if(status!=BluetoothGatt.GATT_SUCCESS||receive==null||rx==null){close();return@onGatt}
                if(!g.setCharacteristicNotification(receive,true)){close();return@onGatt}
                val descriptor=receive.getDescriptor(CCCD)?:run{close();return@onGatt}
                val accepted=if(Build.VERSION.SDK_INT>=33)g.writeDescriptor(descriptor,BluetoothGattDescriptor.ENABLE_INDICATION_VALUE)==BluetoothStatusCodes.SUCCESS
                    else {descriptor.value=BluetoothGattDescriptor.ENABLE_INDICATION_VALUE;g.writeDescriptor(descriptor)}
                if(!accepted)close()
            }
            override fun onDescriptorWrite(g:BluetoothGatt,descriptor:BluetoothGattDescriptor,status:Int)=onGatt(g) {
                RadioDiagnostics.event("bluetooth","gatt_indications",expected?:"","status_$status")
                if(status!=BluetoothGatt.GATT_SUCCESS||descriptor.uuid!=CCCD){close();return@onGatt}
                if(link!=null)return@onGatt
                link=exchange.open("bluetooth",ownId,expected,true,::send,::close)
                if(link==null){close();return@onGatt};deadline.removeCallbacks(timeout);link!!.start();resumeScan()
            }
            override fun onCharacteristicChanged(g:BluetoothGatt,c:BluetoothGattCharacteristic,value:ByteArray)=onGatt(g){if(c.uuid==TX)link?.pipe?.receive(value)}
            @Deprecated("Legacy callback") override fun onCharacteristicChanged(g:BluetoothGatt,c:BluetoothGattCharacteristic)=onGatt(g){if(c.uuid==TX)c.value?.let{link?.pipe?.receive(it)}}
            override fun onCharacteristicWrite(g:BluetoothGatt,c:BluetoothGattCharacteristic,status:Int)=onGatt(g){if(c.uuid==RX)confirmation.complete(status)}
        }
        fun send(bytes:ByteArray) {
            // ATT MTU 517 still permits at most 512 bytes in an attribute value.
            // Android 14+ negotiates 517 even when our client requests 247.
            for(chunk in bytes.asList().chunked(minOf(mtu-3,512))) {
                if(!active())throw java.util.concurrent.CancellationException("gatt_closed")
                val data=chunk.toByteArray()
                val g=gatt
                if(g!=null) {
                    val characteristic=rx?:throw RadioPipeArgumentFault("gatt_rx_missing")
                    val operation=confirmation.begin()
                    val accepted=if(Build.VERSION.SDK_INT>=33)g.writeCharacteristic(characteristic,data,BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT)==BluetoothStatusCodes.SUCCESS
                        else {characteristic.writeType=BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT;characteristic.value=data;g.writeCharacteristic(characteristic)}
                    if(!accepted){RadioDiagnostics.event("bluetooth","write_rejected",expected?:"");throw RadioPipeStateFault("gatt_write_rejected")}
                    awaitConfirmation(operation,"write")
                }else synchronized(notifyLock) {
                    val operation=confirmation.begin()
                    val accepted=if(Build.VERSION.SDK_INT>=33)server.notifyCharacteristicChanged(device,tx,true,data)==BluetoothStatusCodes.SUCCESS
                        else {tx.value=data;server.notifyCharacteristicChanged(device,tx,true)}
                    if(!accepted){RadioDiagnostics.event("bluetooth","indication_rejected",expected?:"");throw RadioPipeStateFault("gatt_indication_rejected")}
                    awaitConfirmation(operation,"indication")
                }
            }
        }
        private fun awaitConfirmation(operation:BleWriteConfirmation.Pending,kind:String){
            when(val result=confirmation.await(operation)){
                BleWriteConfirmation.Result.Success->Unit
                is BleWriteConfirmation.Result.Rejected->{RadioDiagnostics.event("bluetooth","${kind}_rejected",expected?:"","status_${result.status}");throw RadioPipeStateFault("gatt_${kind}_rejected")}
                BleWriteConfirmation.Result.TimedOut->{RadioDiagnostics.event("bluetooth","${kind}_timeout",expected?:"","TimeoutException");throw RadioPipeStateFault("gatt_${kind}_timeout")}
                BleWriteConfirmation.Result.Closed->throw java.util.concurrent.CancellationException("gatt_closed")
            }
        }
        fun close() {
            if(!lifetime.end())return
            resumeScan()
            val removed=owners.remove(device.address,this)
            if(removed&&link!=null && expected!=null)retries.remove(expected)
            if(removed&&link==null && expected!=null){
                if(!closed){connectionScan.failed(expected);exchange.attemptFailed("bluetooth",expected);retries[expected]=android.os.SystemClock.elapsedRealtime()+exchange.retryMillis("bluetooth",expected)}
                MemberSearchRuntime.disconnected(expected,"bluetooth","connection_failed");RadioDiagnostics.event("bluetooth","connection_failed",expected)
            }
            deadline.removeCallbacks(timeout)
            link?.pipe?.close();confirmation.close()
            try {gatt?.disconnect();gatt?.close();if(expected==null&&removed)server.cancelConnection(device)}catch(_:Exception){}
        }
    }
    override fun close(){closed=true;(peers.values+incoming.values).toList().forEach { it.close() };peers.clear();incoming.clear();negotiatedMtu.clear();try{server.close()}catch(_:Exception){}}
    companion object {
        val SERVICE:UUID=UUID.fromString("6b6e692d-6170-4070-8000-000000000002")
        private val RX:UUID=UUID.fromString("6b6e692d-6170-4070-8000-000000000003")
        private val TX:UUID=UUID.fromString("6b6e692d-6170-4070-8000-000000000004")
        private val CCCD:UUID=UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }
}
