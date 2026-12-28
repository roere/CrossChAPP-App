package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class DiscoveryPowerPolicyTest {
    @Test fun backgroundAdvertisingKeepsFastModeForUnknownContactsAndHoldsItAfterSaving() {
        val policy=BleAdvertisingPowerPolicy()
        assertFalse(policy.fast(0,false,false))
        assertTrue(policy.fast(1,false,true))
        assertTrue(policy.fast(30000,false,false))
        assertFalse(policy.fast(60001,false,false))
        assertTrue(policy.fast(60002,false,true))
    }
    @Test fun foregroundStaysFastAndRepeatedSightingsDoNotOscillateAdvertising() {
        val policy=BleAdvertisingPowerPolicy()
        repeat(100){assertTrue(policy.fast(it*1000L,true,false))}
        assertTrue(policy.fast(150000,false,false))
        assertFalse(policy.fast(160000,false,false))
    }
    @Test fun gpsNeedsAFullMinuteOfPreciseStationaryMeasurements() {
        var now=0L;val policy=LocationPowerPolicy{now}
        for(i in 0..5){now=i*10000L;policy.observe(now,true,0.0,0.1);assertEquals(10000L,policy.intervalMillis(false,false))}
        now=60000;policy.observe(now,true,0.2,0.1)
        assertEquals(30000L,policy.intervalMillis(false,false))
        assertEquals(10000L,policy.intervalMillis(true,false))
        assertEquals(10000L,policy.intervalMillis(false,true))
    }
    @Test fun movementUncertainSpeedAndStaleOrFutureFixesRemainFast() {
        var now=0L;val policy=LocationPowerPolicy{now}
        fun stationary(){repeat(7){policy.observe(now,true,0.0,0.1);if(it<6)now+=10000};assertEquals(30000L,policy.intervalMillis(false,false))}
        stationary();policy.observe(now,true,1.0,0.1);assertEquals(10000L,policy.intervalMillis(false,false))
        now+=10000;stationary();policy.observe(now,true,0.0,null);assertEquals(10000L,policy.intervalMillis(false,false))
        now+=10000;stationary();policy.observe(now,false,0.0,0.1);assertEquals(10000L,policy.intervalMillis(false,false))
        now+=10000;stationary();now+=45001;assertEquals(10000L,policy.intervalMillis(false,false))
        policy.observe(now+1,true,0.0,0.1);assertEquals(10000L,policy.intervalMillis(false,false))
    }
    @Test fun aLongGapCannotEstablishStillnessAndResetForgetsThePreviousAccount() {
        var now=0L;val policy=LocationPowerPolicy{now};policy.observe(0,true,0.0,0.1)
        now=60000;policy.observe(now,true,0.0,0.1);assertEquals(10000L,policy.intervalMillis(false,false))
        repeat(6){now+=10000;policy.observe(now,true,0.0,0.1)}
        assertEquals(30000L,policy.intervalMillis(false,false));policy.clear()
        assertEquals(10000L,policy.intervalMillis(false,false))
    }
}
