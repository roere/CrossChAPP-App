package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class RadioLinkHealthTest {
    @Test fun failedPathDoesNotSuppressAnIndependentFallbackOrAnotherMember() {
        var now=0L;val health=RadioLinkHealth{now}
        health.failed("lan","a")
        assertFalse(health.canAttempt("lan","a"))
        assertTrue(health.canAttempt("bluetooth","a"));assertTrue(health.canAttempt("lan","b"))
        now=2000000000L;assertTrue(health.canAttempt("lan","a"))
    }
    @Test fun shortSuccessDoesNotResetFlappingBackoffButStableSuccessDoes() {
        var now=0L;val health=RadioLinkHealth{now}
        health.failed("lan","a");now+=2000000000L
        health.responsive("lan","a");health.failed("lan","a")
        now+=2000000000L;assertFalse(health.canAttempt("lan","a"))
        now+=2000000000L;assertTrue(health.canAttempt("lan","a"))
        health.responsive("lan","a");now+=30000000000L;health.responsive("lan","a")
        health.failed("lan","a");now+=2000000000L
        assertTrue(health.canAttempt("lan","a"))
    }
    @Test fun expiredHistoryAndAccountResetNeverCarryAPreviousFailureForever() {
        var now=0L;val health=RadioLinkHealth{now}
        repeat(30){health.failed("lan","a")}
        now=44000000000L;assertFalse(health.canAttempt("lan","a"))
        now=45000000000L;assertTrue(health.canAttempt("lan","a"))
        health.failed("lan","a");health.clear();assertTrue(health.canAttempt("lan","a"))
        health.failed("lan","a");now+=300000000000L;assertTrue(health.canAttempt("lan","a"))
    }
}
