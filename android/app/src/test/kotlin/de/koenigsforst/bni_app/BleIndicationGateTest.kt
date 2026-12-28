package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.*

class BleIndicationGateTest {
    @Test fun sendingWaitsForTheRequiredCallbackAndClosingTheOldPeerReleasesANewPeer() {
        val gate=BleIndicationGate();val stalled=BleWriteConfirmation();val newcomer=BleWriteConfirmation()
        val submitted=CountDownLatch(1);val executor=Executors.newFixedThreadPool(2)
        try {
            val first=executor.submit<BleWriteConfirmation.Result>{
                var result:BleWriteConfirmation.Result?=null
                gate.send(stalled,{submitted.countDown()},{result=stalled.await(it,30000)})
                requireNotNull(result)
            }
            assertTrue(submitted.await(2,TimeUnit.SECONDS))
            val second=executor.submit<BleWriteConfirmation.Result>{
                var result:BleWriteConfirmation.Result?=null
                gate.send(newcomer,{newcomer.complete(0)},{result=newcomer.await(it,30000)})
                requireNotNull(result)
            }
            val until=System.nanoTime()+TimeUnit.SECONDS.toNanos(2)
            while(gate.queued()==0 && System.nanoTime()<until)Thread.yield()
            assertEquals(1,gate.queued());assertFalse(second.isDone)
            assertFalse(first.isDone);stalled.close()
            assertEquals(BleWriteConfirmation.Result.Closed,first.get(2,TimeUnit.SECONDS))
            assertEquals(BleWriteConfirmation.Result.Success,second.get(2,TimeUnit.SECONDS))
        }finally{stalled.close();newcomer.close();executor.shutdownNow()}
    }
    @Test fun aBulkSenderCannotJumpAheadOfAnAlreadyQueuedNewPeer() {
        val gate=BleIndicationGate();val bulk=BleWriteConfirmation();val newcomer=BleWriteConfirmation()
        val submitted=CountDownLatch(1);val order=java.util.Collections.synchronizedList(mutableListOf<String>())
        val executor=Executors.newFixedThreadPool(2)
        try {
            val first=executor.submit{
                gate.send(bulk,{submitted.countDown()},{assertEquals(BleWriteConfirmation.Result.Success,bulk.await(it,30000))})
                gate.send(bulk,{order.add("bulk-next");bulk.complete(0)},{assertEquals(BleWriteConfirmation.Result.Success,bulk.await(it,30000))})
            }
            assertTrue(submitted.await(2,TimeUnit.SECONDS))
            val second=executor.submit{gate.send(newcomer,{order.add("new");newcomer.complete(0)},{assertEquals(BleWriteConfirmation.Result.Success,newcomer.await(it,30000))})}
            val until=System.nanoTime()+TimeUnit.SECONDS.toNanos(2)
            while(gate.queued()==0 && System.nanoTime()<until)Thread.yield()
            assertEquals(1,gate.queued());bulk.complete(0)
            first.get(2,TimeUnit.SECONDS);second.get(2,TimeUnit.SECONDS)
            assertEquals(listOf("new","bulk-next"),order.toList())
        }finally{bulk.close();newcomer.close();executor.shutdownNow()}
    }
    @Test fun immediateFailureDoesNotLeaveTheSharedGateLocked() {
        val gate=BleIndicationGate();val rejected=BleWriteConfirmation();val other=BleWriteConfirmation()
        try{gate.send(rejected,{throw RadioPipeStateFault("gatt_indication_rejected")},{fail("must not await a rejected submission")});fail("expected rejection")}
        catch(_:RadioPipeStateFault){}
        gate.send(other,{other.complete(0)},{assertEquals(BleWriteConfirmation.Result.Success,other.await(it,10))})
        rejected.close();other.close()
    }
}
