package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test
import org.json.JSONObject
import org.json.JSONArray
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicInteger

class NearbyNotificationsTest {
    private var saved: AlertStamp? = null
    private var posts = 0
    private fun gate() = NearbyAlertGate({ saved }, { saved = it })
    private fun offer(gate: NearbyAlertGate, people: Set<String>, time: Long, boot: Int = 1, account: String = "one") =
        gate.offer(account, people, AlertStamp(boot, time), 600000) { posts++ }

    @Test fun hundredPeopleAndRepeatedChannelsCreateOnlyOneNotification() {
        val gate = gate(); val people = (1..100).map { "peer-$it" }.toSet()
        assertTrue(offer(gate, people, 1000)); assertEquals(1, posts)
        repeat(100) { assertFalse(offer(gate, people, 1001L + it)) }
        assertEquals(1, posts)
    }
    @Test fun concurrentSinglePersonCallbacksShareOneReservation() {
        var record: AlertStamp? = null; val count = AtomicInteger(); val start = CountDownLatch(1)
        val gate = NearbyAlertGate({ record }, { record = it })
        val threads = (1..100).map { id -> Thread { start.await(); gate.offer("one", setOf("p$id"), AlertStamp(1,1000),600000) { count.incrementAndGet() } } }
        threads.forEach { it.start() }; start.countDown(); threads.forEach { it.join() }
        assertEquals(1, count.get())
    }
    @Test fun suppressedPeopleAreNotQueuedAndStandingPeopleDoNotRepeat() {
        val gate = gate(); assertTrue(offer(gate,setOf("first"),1000))
        assertFalse(offer(gate,setOf("first","second"),600999))
        assertFalse(offer(gate,setOf("first","second"),601000))
        assertTrue(offer(gate,setOf("third"),601000)); assertEquals(2,posts)
    }
    @Test fun cooldownSurvivesProcessRestartAndAccountSwitch() {
        assertTrue(offer(gate(),setOf("first"),1000))
        assertFalse(offer(gate(),setOf("second"),600999))
        assertFalse(offer(gate(),setOf("second"),600999,account="two"))
        assertTrue(offer(gate(),setOf("third"),601000,account="two"));assertEquals(2,posts)
    }
    @Test fun rebootDoesNotAllowEarlyNotificationAndNeedsNoWallClock() {
        saved=AlertStamp(1,40000000)
        val gate=gate();assertFalse(offer(gate,setOf("first"),599999,boot=2))
        assertTrue(offer(gate,setOf("second"),600000,boot=2));assertEquals(1,posts)
    }
    @Test fun unknownBootIdAlsoCannotShortenPause() {
        saved=AlertStamp(-1,5000)
        assertFalse(offer(gate(),setOf("first"),10000,boot=-1))
        assertTrue(offer(gate(),setOf("second"),605000,boot=-1))
    }
    @Test fun temporarilyUnavailableBootIdCannotBypassAnExistingReservation() {
        saved=AlertStamp(1,10000000)
        assertFalse(offer(gate(),setOf("first"),10000001,boot=-1))
        assertTrue(offer(gate(),setOf("second"),10600000,boot=-1))
    }
    @Test fun emptyResultsAndDiskErrorsDoNotNotifyOrLoseRetry() {
        var failing=true
        val gate=NearbyAlertGate({saved},{if(failing)throw java.io.IOException("test");saved=it})
        assertFalse(offer(gate,emptySet(),1000));assertNull(saved)
        try {offer(gate,setOf("first"),1000);fail()} catch(_:java.io.IOException) { }
        assertEquals(0,posts);assertNull(saved);failing=false
        assertTrue(offer(gate,setOf("first"),1001));assertEquals(1,posts)
    }
    @Test fun malformedOptionsNeverGrantNotificationConsentAndRoundTripPreservesAllChoices() {
        assertFalse(SearchChoices.fresh().notifications)
        assertFalse(SearchChoices.parse(JSONObject().put("notifications","true")).notifications)
        val choices=SearchChoices.fresh().copy(notifications=true,server=true)
        assertEquals(choices,SearchChoices.parse(choices.json()))
    }
    @Test fun onlyAuthenticatedPeopleOnSelectedChannelsQualifyEvenWithoutCoordinates() {
        val id="a".repeat(64)
        fun peer(status:String,known:Boolean=true)=buildMap<String,Any> {
            put("channels",listOf("bluetooth"));put("status",mapOf("bluetooth" to status));if(known)put("peerId",id)
        }
        val choices=SearchChoices(bluetooth=true,notifications=true)
        assertTrue(NearbyAlertResults.localPeople(listOf(peer("discovered"),peer("authenticated",false)),choices).isEmpty())
        assertEquals(setOf(id),NearbyAlertResults.localPeople(listOf(peer("authenticated")),choices))
        assertTrue(NearbyAlertResults.localPeople(listOf(peer("authenticated")),choices.copy(bluetooth=false)).isEmpty())
    }
    private fun search():JSONObject {
        val row=JSONObject().put("id","opaque1").put("peer_id","a".repeat(64)).put("full_name","Synthetic")
            .put("chapter",JSONObject().put("id","test:one").put("name","Synthetic chapter"))
            .put("latitude",50.0).put("longitude",7.0).put("accuracy_m",10)
            .put("observed_at","2026-12-24T10:00:00.000000Z").put("expires_at","2026-12-24T10:01:00.000000Z")
        return JSONObject().put("ok",true).put("schema_version",2).put("generated_at","2026-12-24T10:00:00.000000Z")
            .put("radius_m",1000).put("search_id","search1").put("search_expires_at","2026-12-24T10:01:00.000000Z")
            .put("count",1).put("members",JSONArray().put(row))
    }
    @Test fun backgroundRowsHaveFreshBoundedAuthenticatedServerContext() {
        assertEquals(setOf("a".repeat(64)),NearbyAlertResults.parse(search(),1000,2000,1000))
        val stale=search().also { it.getJSONArray("members").getJSONObject(0).put("expires_at","2026-12-24T09:59:59.000000Z").put("observed_at","2026-12-24T09:59:00.000000Z") }
        assertTrue(NearbyAlertResults.parse(stale,1000,2000,1000).isEmpty())
        for (invalid in listOf(search().put("count",100),search().put("radius_m",5000),search().also {it.getJSONArray("members").getJSONObject(0).put("peer_id","not-verified") })) {
            try {NearbyAlertResults.parse(invalid,1000,2000,1000);fail()} catch(_:IllegalArgumentException) { }
        }
        try {NearbyAlertResults.parse(search(),1000,10000001001,1000);fail()} catch(_:IllegalArgumentException) { }
    }
}
