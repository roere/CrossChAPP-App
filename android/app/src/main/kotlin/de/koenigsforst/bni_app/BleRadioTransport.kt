@file:Suppress("MissingPermission","DEPRECATION")
package de.koenigsforst.bni_app

import android.bluetooth.*
import android.content.Context
import android.os.Build
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** Reliable GATT writes/indications carry TLS records; advertising contains only a random alias. */
internal class BleRadioTransport(private val context:Context,private val exchange:LocalRadioExchange,private val ownId:String,
    private val suspendScan:()->AutoCloseable={AutoCloseable{}}):AutoCloseable {
    private val peers=ConcurrentHashMap<String,Endpoint>()
    private val known=ConcurrentHashMap<String,Pair<BluetoothDevice,Long>>()
    private val retries=ConcurrentHashMap<String,Long>()
    private val negotiatedMtu=ConcurrentHashMap<String,Int>()
    private val notifyLock=Any()
    @Volatile private var closed=false
    private val tx=BluetoothGattCharacteristic(TX,BluetoothGattCharacteristic.PROPERTY_INDICATE,BluetoothGattCharacteristic.PERMISSION_READ)
        .also { it.addDescriptor(BluetoothGattDescriptor(CCCD,BluetoothGattDescriptor.PERMISSION_WRITE or BluetoothGattDescriptor.PERMISSION_READ)) }
    private val server:BluetoothGattServer=context.getSystemService(BluetoothManager::class.java).openGattServer(context,object:BluetoothGattServerCallback(){
        override fun onConnectionStateChange(device:BluetoothDevice,status:Int,newState:Int) {
            if(newState==BluetoothProfile.STATE_DISCONNECTED){negotiatedMtu.remove(device.address);peers.remove(device.address)?.close()}
        }
        override fun onMtuChanged(device:BluetoothDevice,mtu:Int){
            val value=mtu.coerceIn(23,517)
            if(negotiatedMtu.size<32 || negotiatedMtu.containsKey(device.address))negotiatedMtu[device.address]=value
            peers[device.address]?.mtu=value
        }
        override fun onDescriptorReadRequest(device:BluetoothDevice,requestId:Int,offset:Int,descriptor:BluetoothGattDescriptor) {
            server.sendResponse(device,requestId,if(offset==0)BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_INVALID_OFFSET,offset,
                if(peers[device.address]?.link!=null)BluetoothGattDescriptor.ENABLE_INDICATION_VALUE else BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE)
        }
        override fun onDescriptorWriteRequest(device:BluetoothDevice,requestId:Int,descriptor:BluetoothGattDescriptor,preparedWrite:Boolean,responseNeeded:Boolean,offset:Int,value:ByteArray) {
            val allowed=!closed && descriptor.uuid==CCCD && !preparedWrite && offset==0 && value.contentEquals(BluetoothGattDescriptor.ENABLE_INDICATION_VALUE) && exchange.hasValidCredentials() && peers.size<16
            if(responseNeeded)server.sendResponse(device,requestId,if(allowed)BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE,0,null)
            if(!allowed)return
            val endpoint=peers.computeIfAbsent(device.address){Endpoint(device,null)}
            if(endpoint.link!=null)return
            endpoint.link=exchange.open("bluetooth",ownId,null,false,endpoint::send,endpoint::close)
            endpoint.link?.start()
        }
        override fun onCharacteristicWriteRequest(device:BluetoothDevice,requestId:Int,characteristic:BluetoothGattCharacteristic,preparedWrite:Boolean,responseNeeded:Boolean,offset:Int,value:ByteArray) {
            val endpoint=peers[device.address]
            val allowed=characteristic.uuid==RX && !preparedWrite && offset==0 && value.isNotEmpty() && value.size<=512 && endpoint?.link!=null
            if(responseNeeded)server.sendResponse(device,requestId,if(allowed)BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE,0,null)
            if(allowed)endpoint!!.link!!.pipe.receive(value)
        }
        override fun onNotificationSent(device:BluetoothDevice,status:Int){peers[device.address]?.ack?.offer(status==BluetoothGatt.GATT_SUCCESS)}
    }) ?: error("ble_server_unavailable")
    init {
        val service=BluetoothGattService(SERVICE,BluetoothGattService.SERVICE_TYPE_PRIMARY)
        service.addCharacteristic(tx)
        service.addCharacteristic(BluetoothGattCharacteristic(RX,BluetoothGattCharacteristic.PROPERTY_WRITE,BluetoothGattCharacteristic.PERMISSION_WRITE))
        check(server.addService(service))
    }
    fun discovered(id:String,device:BluetoothDevice,remember:Boolean=true) {
        if(remember && (known.size<100 || known.containsKey(id)))known[id]=Pair(device,android.os.SystemClock.elapsedRealtime())
        // Exactly one initiator per pair. Legacy, nonconnectable advertisers remain unknown devices.
        if(closed)return
        if(ownId>=id){RadioDiagnostics.event("bluetooth","waiting_initiator",id);return}
        if(!exchange.hasValidCredentials()){RadioDiagnostics.event("bluetooth","waiting_identity",id);return}
        if(!exchange.wants("bluetooth",id)){RadioDiagnostics.event("bluetooth","strategy_wait",id);return}
        if(peers.containsKey(device.address)||peers.size>=16)return
        val now=android.os.SystemClock.elapsedRealtime()
        if(now<(retries[id]?:0))return
        retries[id]=now+30000
        val endpoint=Endpoint(device,id)
        if(peers.putIfAbsent(device.address,endpoint)!=null)return
        RadioDiagnostics.event("bluetooth","gatt_connect_requested",id)
        try { endpoint.scanLease=suspendScan();endpoint.gatt=device.connectGatt(context,false,endpoint.callback,BluetoothDevice.TRANSPORT_LE) }
        catch(_:Exception){peers.remove(device.address,endpoint);endpoint.close()}
    }
    fun retry() {
        val now=android.os.SystemClock.elapsedRealtime()
        known.entries.removeAll { now-it.value.second>120000 }
        known.toMap().forEach { (id,value)->discovered(id,value.first,false) }
    }
    private inner class Endpoint(val device:BluetoothDevice,val expected:String?) {
        @Volatile var gatt:BluetoothGatt?=null
        @Volatile var link:LocalRadioExchange.Link?=null
        @Volatile var mtu=negotiatedMtu[device.address]?:23
        @Volatile private var ended=false
        @Volatile var scanLease:AutoCloseable?=null
        private fun resumeScan(){scanLease?.close();scanLease=null}
        private var rx:BluetoothGattCharacteristic?=null
        val ack=LinkedBlockingQueue<Boolean>(8)
        private val deadline=android.os.Handler(android.os.Looper.getMainLooper())
        private val timeout=Runnable { if(link==null)close() }
        init {deadline.postDelayed(timeout,20000)}
        val callback=object:BluetoothGattCallback(){
            override fun onConnectionStateChange(g:BluetoothGatt,status:Int,newState:Int) {
                if(status!=BluetoothGatt.GATT_SUCCESS||newState==BluetoothProfile.STATE_DISCONNECTED){RadioDiagnostics.event("bluetooth","gatt_disconnected",expected?:"","status_$status");close();return}
                if(newState==BluetoothProfile.STATE_CONNECTED){RadioDiagnostics.event("bluetooth","gatt_connected",expected?:"");gatt=g;if(!g.requestMtu(247))g.discoverServices()}
            }
            override fun onMtuChanged(g:BluetoothGatt,value:Int,status:Int){RadioDiagnostics.event("bluetooth","gatt_mtu",expected?:"","status_${status}_mtu_$value");if(status==BluetoothGatt.GATT_SUCCESS)mtu=value.coerceIn(23,517);g.discoverServices()}
            override fun onServicesDiscovered(g:BluetoothGatt,status:Int) {
                RadioDiagnostics.event("bluetooth","gatt_services",expected?:"","status_$status")
                val service=g.getService(SERVICE);val receive=service?.getCharacteristic(TX);rx=service?.getCharacteristic(RX)
                if(status!=BluetoothGatt.GATT_SUCCESS||receive==null||rx==null){close();return}
                if(!g.setCharacteristicNotification(receive,true)){close();return}
                val descriptor=receive.getDescriptor(CCCD)?:run{close();return}
                val accepted=if(Build.VERSION.SDK_INT>=33)g.writeDescriptor(descriptor,BluetoothGattDescriptor.ENABLE_INDICATION_VALUE)==BluetoothStatusCodes.SUCCESS
                    else {descriptor.value=BluetoothGattDescriptor.ENABLE_INDICATION_VALUE;g.writeDescriptor(descriptor)}
                if(!accepted)close()
            }
            override fun onDescriptorWrite(g:BluetoothGatt,descriptor:BluetoothGattDescriptor,status:Int) {
                RadioDiagnostics.event("bluetooth","gatt_indications",expected?:"","status_$status")
                if(status!=BluetoothGatt.GATT_SUCCESS||descriptor.uuid!=CCCD){close();return}
                link=exchange.open("bluetooth",ownId,expected,true,::send,::close)
                if(link==null){close();return};deadline.removeCallbacks(timeout);link!!.start();resumeScan()
            }
            override fun onCharacteristicChanged(g:BluetoothGatt,c:BluetoothGattCharacteristic,value:ByteArray){if(c.uuid==TX)link?.pipe?.receive(value)}
            @Deprecated("Legacy callback") override fun onCharacteristicChanged(g:BluetoothGatt,c:BluetoothGattCharacteristic){if(c.uuid==TX)link?.pipe?.receive(c.value?:return)}
            override fun onCharacteristicWrite(g:BluetoothGatt,c:BluetoothGattCharacteristic,status:Int){if(c.uuid==RX)ack.offer(status==BluetoothGatt.GATT_SUCCESS)}
        }
        fun send(bytes:ByteArray) {
            // ATT MTU 517 still permits at most 512 bytes in an attribute value.
            // Android 14+ negotiates 517 even when our client requests 247.
            for(chunk in bytes.asList().chunked(minOf(mtu-3,512))) {
                check(!ended);val data=chunk.toByteArray();ack.clear()
                val g=gatt
                if(g!=null) {
                    val characteristic=requireNotNull(rx)
                    val accepted=if(Build.VERSION.SDK_INT>=33)g.writeCharacteristic(characteristic,data,BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT)==BluetoothStatusCodes.SUCCESS
                        else {characteristic.writeType=BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT;characteristic.value=data;g.writeCharacteristic(characteristic)}
                    if(!accepted){RadioDiagnostics.event("bluetooth","write_rejected",expected?:"");error("gatt_write")}
                    if(ack.poll(5,TimeUnit.SECONDS)!=true){RadioDiagnostics.event("bluetooth","write_timeout",expected?:"");error("gatt_ack")}
                }else synchronized(notifyLock) {
                    val accepted=if(Build.VERSION.SDK_INT>=33)server.notifyCharacteristicChanged(device,tx,true,data)==BluetoothStatusCodes.SUCCESS
                        else {tx.value=data;server.notifyCharacteristicChanged(device,tx,true)}
                    if(!accepted){RadioDiagnostics.event("bluetooth","indication_rejected",expected?:"");error("gatt_indication")}
                    if(ack.poll(5,TimeUnit.SECONDS)!=true){RadioDiagnostics.event("bluetooth","indication_timeout",expected?:"");error("gatt_ack")}
                }
            }
        }
        fun close() {
            if(ended)return;ended=true
            resumeScan()
            if(link!=null && expected!=null)retries.remove(expected)
            if(link==null && expected!=null){MemberSearchRuntime.disconnected(expected,"bluetooth","connection_failed");RadioDiagnostics.event("bluetooth","connection_failed",expected)}
            deadline.removeCallbacks(timeout);peers.remove(device.address,this)
            ack.offer(false);link?.pipe?.close()
            try {gatt?.disconnect();gatt?.close();if(gatt==null)server.cancelConnection(device)}catch(_:Exception){}
        }
    }
    override fun close(){closed=true;peers.values.toList().forEach { it.close() };peers.clear();negotiatedMtu.clear();try{server.close()}catch(_:Exception){}}
    companion object {
        val SERVICE:UUID=UUID.fromString("6b6e692d-6170-4070-8000-000000000002")
        private val RX:UUID=UUID.fromString("6b6e692d-6170-4070-8000-000000000003")
        private val TX:UUID=UUID.fromString("6b6e692d-6170-4070-8000-000000000004")
        private val CCCD:UUID=UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }
}
