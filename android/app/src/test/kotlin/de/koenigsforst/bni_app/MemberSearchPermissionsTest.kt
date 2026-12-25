package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class MemberSearchPermissionsTest {
    private val ble="android.permission.BLUETOOTH_SCAN"
    private val wifi="android.permission.NEARBY_WIFI_DEVICES"
    private fun prompt(required:List<String>,granted:Set<String> = emptySet(),
        handled:Set<String> = emptySet(),rationale:Set<String> = emptySet(),automatic:Boolean=true)=
        MemberSearchPermissionPolicy.prompt(required,granted,handled,rationale,automatic)

    @Test fun firstMapAndOldInstallationAskOnlyForMissingSelectedPermissions() {
        assertEquals(listOf(wifi),prompt(listOf(ble,wifi),granted=setOf(ble)))
        assertTrue(prompt(emptyList()).isEmpty())
    }
    @Test fun denialDoesNotRepeatOnMapResumeOrAnUpdate() {
        assertTrue(prompt(listOf(ble),handled=setOf(ble),rationale=setOf(ble)).isEmpty())
        assertTrue(prompt(listOf(ble),handled=setOf(ble)).isEmpty())
    }
    @Test fun anExistingDenialFromAnOlderRequestDoesNotPromptAutomatically() {
        assertTrue(prompt(listOf(ble),rationale=setOf(ble)).isEmpty())
    }
    @Test fun anExplicitActionCanRetryAnOrdinaryDenial() {
        assertEquals(listOf(ble),prompt(listOf(ble),handled=setOf(ble),rationale=setOf(ble),automatic=false))
    }
    @Test fun aBlockedPermissionNeedsSettingsInsteadOfAnotherSystemRequest() {
        assertTrue(prompt(listOf(ble),handled=setOf(ble),automatic=false).isEmpty())
    }
    @Test fun aNewChannelCanRequestItsNewPermissionWithoutRepeatingOldDenials() {
        assertEquals(listOf(wifi),prompt(listOf(ble,wifi),handled=setOf(ble)))
    }
    @Test fun revokedObservedGrantsDoNotCauseAutomaticRequests() {
        assertTrue(prompt(listOf(ble),handled=setOf(ble)).isEmpty())
        assertTrue(prompt(listOf(ble),granted=setOf(ble),automatic=false).isEmpty())
    }
    @Test fun notificationPermissionIsRequestedOnlyForEnabledNotificationsOnSupportedAndroid() {
        val name="android.permission.POST_NOTIFICATIONS"
        for(sdk in listOf(32,33,37)) {
            assertFalse(MemberSearchPermissionPolicy.required(SearchChoices(bluetooth=true),sdk,36).contains(name))
            assertEquals(sdk>=33,MemberSearchPermissionPolicy.required(
                SearchChoices(bluetooth=true,notifications=true),sdk,36).contains(name))
        }
        assertTrue(MemberSearchPermissionPolicy.required(
            SearchChoices(bluetooth=true,notifications=true,available=false),37,36).isEmpty())
    }
}
