/* Native port of the nested scan suspension / ownership model from nearby 0.2.2,
 * lib/src/transport/ble/ble_scan_dispatcher.dart.
 * Copyright (c) 2026, Navideck. BSD-3-Clause; see assets/third_party_licenses/nearby.txt.
 * CrossChAPP keeps this maintained port independent of a running Flutter engine.
 * Added explicit policy rest, stale-lease isolation and bounded Android scan starts.
 */
package de.koenigsforst.bni_app

internal class NearbyScanCoordinator(private val suspendNative:()->Unit,private val resumeNative:()->Unit) {
    private var enabled=false
    private var resting=false
    private var depth=0
    private var epoch=0L
    private var scanning=false
    @Synchronized fun enable(value:Boolean){enabled=value;apply()}
    @Synchronized fun rest(value:Boolean){resting=value;apply()}
    @Synchronized fun suspendScan():AutoCloseable {
        val ownEpoch=epoch;depth++;apply()
        val released=java.util.concurrent.atomic.AtomicBoolean()
        return AutoCloseable {
            if(released.compareAndSet(false,true))synchronized(this){
                if(ownEpoch==epoch){depth--;apply()}
            }
        }
    }
    @Synchronized fun reset(){enabled=false;resting=false;depth=0;epoch++;apply()}
    private fun apply(){
        val wanted=enabled && !resting && depth==0
        if(wanted==scanning)return
        scanning=wanted
        if(wanted)resumeNative() else suspendNative()
    }
}

/** Leave headroom below Android's scan-start quota, including failed attempts. */
internal class BleScanStartBudget {
    private val starts=java.util.ArrayDeque<Long>()
    @Synchronized fun delayMillis(now:Long):Long {
        while(starts.isNotEmpty() && now-starts.first>=31000)starts.removeFirst()
        if(starts.size>=4)return (31000-(now-starts.first)).coerceAtLeast(1)
        starts.addLast(now);return 0
    }
}

/** First contact must not blind discovery. Retain the proven pause workaround only
 * for a failed controller setup; a successful GATT connection clears that hint. */
internal class BleConnectionScanPolicy {
    private val retry=linkedSetOf<String>()
    @Synchronized fun needsPause(peer:String)=peer in retry
    @Synchronized fun failed(peer:String){if(retry.size>=100)retry.remove(retry.first());retry.add(peer)}
    @Synchronized fun connected(peer:String){retry.remove(peer)}
}
