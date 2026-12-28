package de.koenigsforst.bni_app

import java.util.concurrent.TimeUnit

/** A generation prevents a signal arriving just before wait from being lost.
 * One monitor per connection; no timers, periodic polling or accumulating permits. */
internal class RadioWorkSignal {
    private val monitor = Object()
    private var generation = 0L
    fun snapshot(): Long = synchronized(monitor) { generation }
    fun changed() = synchronized(monitor) { generation++; monitor.notifyAll() }
    fun await(observed: Long, timeoutNanos: Long): Boolean = synchronized(monitor) {
        if (generation == observed && timeoutNanos > 0) {
            TimeUnit.NANOSECONDS.timedWait(monitor, timeoutNanos)
        }
        generation != observed
    }
}
