package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.TimeUnit

class BleGattStateTest {
    @Test fun rejectionIsNotTimeoutAndCarriesStatus() {
        val ack=BleWriteConfirmation();val op=ack.begin();ack.complete(133)
        assertEquals(BleWriteConfirmation.Result.Rejected(133),ack.await(op,0))
    }
    @Test fun noCallbackIsARealTimeoutAndLateSuccessCannotBeReused() {
        val ack=BleWriteConfirmation();val op=ack.begin()
        assertEquals(BleWriteConfirmation.Result.TimedOut,ack.await(op,0));ack.complete(0)
        try {ack.begin();fail("timed out transport reused")}catch(_:java.util.concurrent.CancellationException){}
    }
    @Test fun disconnectedOperationWakesImmediatelyWithoutTimeout() {
        val ack=BleWriteConfirmation();val op=ack.begin()
        val pool=java.util.concurrent.Executors.newSingleThreadExecutor()
        try {
            val result=pool.submit<BleWriteConfirmation.Result>{ack.await(op,60000)}
            ack.close()
            assertEquals(BleWriteConfirmation.Result.Closed,result.get(1,TimeUnit.SECONDS))
        }finally{pool.shutdownNow()}
    }
    @Test fun eachSuccessfulChunkNeedsItsOwnConfirmation() {
        val ack=BleWriteConfirmation()
        repeat(3){val op=ack.begin();ack.complete(0);assertEquals(BleWriteConfirmation.Result.Success,ack.await(op,0))}
        assertEquals(BleWriteConfirmation.Result.TimedOut,ack.await(ack.begin(),0))
    }
    @Test fun closingWinsOverQueuedSuccessAndCannotReportNewSuccess() {
        val ack=BleWriteConfirmation();val op=ack.begin();ack.complete(0);ack.close();ack.complete(0)
        assertEquals(BleWriteConfirmation.Result.Closed,ack.await(op,0))
    }
    @Test fun lateOldGattCallbacksCannotRebindOrTerminateReplacement() {
        val old=BleGattLifetime<Any>();val oldGatt=Any();assertTrue(old.accepts(oldGatt));assertFalse(old.accepts(Any()))
        assertTrue(old.end());assertFalse(old.accepts(oldGatt));assertFalse(old.accepts(Any()));assertFalse(old.end())
        val fresh=BleGattLifetime<Any>();val newGatt=Any();assertTrue(fresh.accepts(newGatt))
        old.end();assertTrue(fresh.accepts(newGatt));assertFalse(fresh.closed)
    }
}
