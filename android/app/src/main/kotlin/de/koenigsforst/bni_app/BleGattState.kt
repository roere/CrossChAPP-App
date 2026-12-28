package de.koenigsforst.bni_app

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** Android requires a notification callback before the next submission. Fair
 * packet-level serialization prevents a bulk sender from starving other peers.
 * Confirmation callbacks take no gate lock and closure wakes their own waiter. */
internal class BleIndicationGate {
    private val lock=ReentrantLock(true)
    fun send(confirmation:BleWriteConfirmation,submit:()->Unit,await:(BleWriteConfirmation.Pending)->Unit) {
        lock.withLock{val operation=confirmation.begin();submit();await(operation)}
    }
    internal fun queued()=lock.queueLength
}

/** An endpoint owns one GATT handle for its entire lifetime, including late callbacks. */
internal class BleGattLifetime<T : Any> {
    private var handle: T? = null
    var closed: Boolean = false; private set
    @Synchronized fun accepts(candidate: T): Boolean {
        if (closed) return false
        if (handle == null) handle = candidate
        return handle === candidate
    }
    @Synchronized fun end(): Boolean {
        if (closed) return false
        closed = true
        return true
    }
}

/** One outstanding ATT operation; disconnect is neither a rejection nor a timeout. */
internal class BleWriteConfirmation {
    sealed class Result {
        data object Success : Result()
        data class Rejected(val status: Int) : Result()
        data object TimedOut : Result()
        data object Closed : Result()
    }
    internal class Pending {
        val ready = CountDownLatch(1)
        var result: Result? = null
    }
    private var pending: Pending? = null
    private var closed = false
    @Synchronized fun begin(): Pending {
        if (closed) throw java.util.concurrent.CancellationException("gatt_closed")
        if(pending != null)throw RadioPipeStateFault("gatt_operation_pending")
        return Pending().also { pending = it }
    }
    @Synchronized fun complete(status: Int) {
        val operation = pending ?: return
        if (closed || operation.result != null) return
        operation.result = if (status == 0) Result.Success else Result.Rejected(status)
        operation.ready.countDown()
    }
    fun await(operation: Pending, milliseconds: Long = 5000): Result {
        operation.ready.await(milliseconds, TimeUnit.MILLISECONDS)
        return synchronized(this) {
            val result = operation.result ?: if (closed) Result.Closed else Result.TimedOut
            if (pending === operation) pending = null
            // A late confirmation can never be reused for another operation after timeout.
            if (result == Result.TimedOut) closed = true
            result
        }
    }
    @Synchronized fun close() {
        closed = true
        pending?.let {
            // Closure wins over a concurrently queued success for the terminated link.
            it.result = Result.Closed
            it.ready.countDown()
        }
    }
}
