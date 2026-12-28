package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class ContactFirstPolicyTest {
    @Test fun savedContactsBackOffPerChannelWithoutSlowingANewPasserBy(){
        val policy=ContactFirstPolicy{0L};policy.observed("saved");policy.saved("saved");policy.observed("new")
        for(delay in listOf(30000L,60000L,120000L,120000L)){
            policy.failed("bluetooth","saved");assertEquals(delay,policy.retryMillis("bluetooth","saved"))
            assertEquals(2000L,policy.retryMillis("bluetooth","new"));assertEquals(30000L,policy.retryMillis("lan","saved"))
        }
        assertTrue(policy.pendingAny())
    }
    @Test fun aDeviceAndAnAuthenticatedButUnwrittenContactRemainPending(){
        var now=100L;val policy=ContactFirstPolicy{now}
        policy.observed("a");now=1100
        assertTrue(policy.pending("a"));assertEquals(1000,policy.elapsed("a"))
        policy.failed("bluetooth","a");assertTrue(policy.pending("a"))
        policy.saved("a");assertFalse(policy.pending("a"));assertFalse(policy.pendingAny())
    }
    @Test fun savingOnePersonDoesNotReducePriorityOfAnother(){
        val policy=ContactFirstPolicy{0L};policy.observed("a");policy.observed("b");policy.saved("a")
        assertTrue(policy.pendingAny());assertTrue(policy.pending("b"));assertFalse(policy.pending("a"))
    }
    @Test fun oldAndRotatedAliasesNeedANewSuccessfulWrite(){
        var now=0L;val policy=ContactFirstPolicy{now};policy.observed("old");policy.saved("old")
        policy.observed("rotated");assertTrue(policy.pending("rotated"))
        now=120000;assertTrue(policy.pending("old"));assertFalse(policy.pendingAny())
        policy.observed("old");assertTrue(policy.pendingAny())
        policy.saved("old");policy.clear();assertTrue(policy.pending("old"))
    }
    @Test fun fastRetryIsBoundedAndIndependentForEachPeerAndTransport(){
        val policy=ContactFirstPolicy{0L};policy.observed("a");policy.observed("b")
        assertEquals(2000L,policy.retryMillis("bluetooth","a"))
        policy.failed("bluetooth","a");assertEquals(2000L,policy.retryMillis("bluetooth","a"))
        policy.failed("bluetooth","a");assertEquals(5000L,policy.retryMillis("bluetooth","a"))
        repeat(30){policy.failed("bluetooth","a")};assertEquals(10000L,policy.retryMillis("bluetooth","a"))
        assertEquals(2000L,policy.retryMillis("aware","a"));assertEquals(2000L,policy.retryMillis("bluetooth","b"))
        policy.saved("a");assertEquals(30000L,policy.retryMillis("bluetooth","a"))
    }
    @Test fun pendingConnectionFailuresDoNotEnterTheOldFortyFiveSecondCooldown(){
        var now=0L;val health=RadioLinkHealth{now}
        repeat(8){index->health.failed("bluetooth","a",true);val delay=when(index){0->2000000000L;1->5000000000L;else->10000000000L};now+=delay-1;assertFalse(health.canAttempt("bluetooth","a"));now++;assertTrue(health.canAttempt("bluetooth","a"))}
    }
    @Test fun awareUnknownContactsNeverEnterFiveMinuteCooldown(){
        val attempts=AwarePeerAttempts<String>("8000000000000001");val id="8000000000000002";attempts.observe(id,"match")
        var now=0L
        repeat(12){i->assertEquals(1,attempts.due(now){true}.size);attempts.attempted(id,now,true);val wait=when(i){0->2000L;1->5000L;else->10000L};assertTrue(attempts.due(now+wait-1){true}.isEmpty());now+=wait}
    }
}
