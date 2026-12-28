package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.*

class RadioWorkSignalTest {
    @Test fun inputBeforeWaitCannotBeLost() {
        val signal=RadioWorkSignal();val observed=signal.snapshot();signal.changed()
        val executor=Executors.newSingleThreadExecutor()
        try{assertTrue(executor.submit<Boolean>{signal.await(observed,TimeUnit.SECONDS.toNanos(30))}.get(2,TimeUnit.SECONDS))}
        finally{executor.shutdownNow()}
    }
    @Test fun inputOutputAndCloseSignalsWakeAnIdleConnection() {
        val signal=RadioWorkSignal();val executor=Executors.newSingleThreadExecutor()
        try{repeat(3){
            val observed=signal.snapshot();val entering=CountDownLatch(1)
            val waiting=executor.submit<Boolean>{entering.countDown();signal.await(observed,TimeUnit.SECONDS.toNanos(30))}
            assertTrue(entering.await(2,TimeUnit.SECONDS));signal.changed();assertTrue(waiting.get(2,TimeUnit.SECONDS))
        }}finally{executor.shutdownNow()}
    }
    @Test fun elapsedDeadlineDoesNotNeedPeriodicPolling() {
        val signal=RadioWorkSignal();assertFalse(signal.await(signal.snapshot(),TimeUnit.MILLISECONDS.toNanos(10)))
        assertFalse(signal.await(signal.snapshot(),0))
    }
}
