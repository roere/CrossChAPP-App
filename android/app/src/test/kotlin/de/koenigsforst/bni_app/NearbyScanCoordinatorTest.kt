package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class NearbyScanCoordinatorTest {
    @Test fun firstGattAttemptKeepsDiscoveryAndOnlyFailedSetupUsesTheCompatibilityPause(){
        val policy=BleConnectionScanPolicy()
        assertFalse(policy.needsPause("a"));policy.failed("a")
        assertTrue(policy.needsPause("a"));assertFalse(policy.needsPause("b"))
        policy.connected("a");assertFalse(policy.needsPause("a"))
    }
    @Test fun anotherSavedWifiContactNeverPausesDiscoveryForNewPassersBy() {
        assertFalse(AutomaticScanPolicy.rest("automatic",emptySet(),35000))
        assertFalse(AutomaticScanPolicy.rest("automatic",setOf("bluetooth"),35000))
        assertFalse(AutomaticScanPolicy.rest("automatic",setOf("lan"),35000))
        assertFalse(AutomaticScanPolicy.rest("automatic",setOf("aware"),59999))
        assertFalse(AutomaticScanPolicy.rest("automatic",setOf("lan"),60000))
        assertFalse(AutomaticScanPolicy.rest("parallel",setOf("lan","aware"),35000))
    }
    @Test fun overlappingConnectionsShareOnePauseAndOnlyTheLastReleaseResumes() {
        val actions=mutableListOf<String>()
        val gate=NearbyScanCoordinator({actions.add("pause")},{actions.add("resume")})
        gate.enable(true)
        val first=gate.suspendScan();val second=gate.suspendScan()
        first.close();first.close()
        assertEquals(listOf("resume","pause"),actions)
        second.close();assertEquals(listOf("resume","pause","resume"),actions)
    }
    @Test fun policyRestAndDisabledIntentSurviveTheEndOfAConnection() {
        val actions=mutableListOf<String>()
        val gate=NearbyScanCoordinator({actions.add("pause")},{actions.add("resume")})
        gate.enable(true);val lease=gate.suspendScan();gate.rest(true);lease.close()
        assertEquals(listOf("resume","pause"),actions)
        gate.enable(false);gate.rest(false)
        assertEquals(2,actions.size)
        gate.enable(true);assertEquals("resume",actions.last())
    }
    @Test fun delayedReleaseFromAnOldRadioCannotAffectItsReplacement() {
        val actions=mutableListOf<String>()
        val gate=NearbyScanCoordinator({actions.add("pause")},{actions.add("resume")})
        gate.enable(true);val old=gate.suspendScan();gate.reset();gate.enable(true)
        val current=gate.suspendScan();old.close()
        assertEquals(listOf("resume","pause","resume","pause"),actions)
        current.close();assertEquals("resume",actions.last())
    }
    @Test fun rapidReconnectsWaitForTheAndroidScanBudgetWithoutBusyRetries() {
        val budget=BleScanStartBudget()
        repeat(4){assertEquals(0L,budget.delayMillis(0))}
        assertEquals(31000L,budget.delayMillis(0))
        assertEquals(1L,budget.delayMillis(30999))
        assertEquals(0L,budget.delayMillis(31000))
    }
}
