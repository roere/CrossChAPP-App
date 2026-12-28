package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class RadioLinkHealthTest {
    @Test fun aNewUnconfirmedEncounterNeverInheritsASavedEncounterCooldown() {
        var now=0L;val health=RadioLinkHealth{now}
        repeat(5){health.failed("bluetooth","a",false)}
        assertFalse(health.canAttempt("bluetooth","a"))
        assertTrue(health.canAttempt("bluetooth","a",true))
        health.failed("bluetooth","a",true)
        now=1999999999L;assertFalse(health.canAttempt("bluetooth","a",true))
        now++;assertTrue(health.canAttempt("bluetooth","a",true))
    }
    @Test fun failedPathDoesNotSuppressAnIndependentFallbackOrAnotherMember() {
        var now=0L;val health=RadioLinkHealth{now}
        health.failed("lan","a")
        assertFalse(health.canAttempt("lan","a"))
        assertTrue(health.canAttempt("bluetooth","a"));assertTrue(health.canAttempt("lan","b"))
        now=30000000000L;assertTrue(health.canAttempt("lan","a"))
    }
    @Test fun shortSuccessDoesNotResetFlappingBackoffButStableSuccessDoes() {
        var now=0L;val health=RadioLinkHealth{now}
        health.failed("lan","a");now+=30000000000L
        health.responsive("lan","a");health.failed("lan","a")
        now+=30000000000L;assertFalse(health.canAttempt("lan","a"))
        now+=30000000000L;assertTrue(health.canAttempt("lan","a"))
        health.responsive("lan","a");now+=30000000000L;health.responsive("lan","a")
        health.failed("lan","a");now+=30000000000L
        assertTrue(health.canAttempt("lan","a"))
    }
    @Test fun expiredHistoryAndAccountResetNeverCarryAPreviousFailureForever() {
        var now=0L;val health=RadioLinkHealth{now}
        repeat(30){health.failed("lan","a")}
        now=119000000000L;assertFalse(health.canAttempt("lan","a"))
        now=120000000000L;assertTrue(health.canAttempt("lan","a"))
        health.failed("lan","a");health.clear();assertTrue(health.canAttempt("lan","a"))
        health.failed("lan","a");now+=300000000000L;assertTrue(health.canAttempt("lan","a"))
    }
}
