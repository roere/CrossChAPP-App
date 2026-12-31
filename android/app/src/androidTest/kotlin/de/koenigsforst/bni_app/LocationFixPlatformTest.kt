package de.koenigsforst.bni_app

import android.location.Location
import android.os.SystemClock
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test

/** Regression fixtures use only in-memory positions, never real users or radios. */
class LocationFixPlatformTest {
    private fun fix(ageMs:Long=0,accuracy:Float=45f)=Location("gps").also {
        it.latitude=50.95;it.longitude=7.12;it.accuracy=accuracy
        it.time=System.currentTimeMillis()-ageMs
        it.elapsedRealtimeNanos=SystemClock.elapsedRealtimeNanos()-ageMs*1000000
    }
    private fun withService(action:(MemberSearchService,LocalRadioExchange)->Unit) {
        val exchange=LocalRadioExchange(InstrumentationRegistry.getInstrumentation().targetContext)
        val service=MemberSearchService()
        MemberSearchService::class.java.getDeclaredField("exchange").also{it.isAccessible=true}.set(service,exchange)
        try{action(service,exchange)}finally{exchange.close()}
    }
    private fun cached(service:MemberSearchService,value:Location,source:Int=0) {
        MemberSearchService::class.java.getDeclaredMethod("receiveLocation",Location::class.java,Int::class.javaPrimitiveType,Boolean::class.javaPrimitiveType)
            .also{it.isAccessible=true}.invoke(service,value,source,false)
    }
    @Test fun intervalReregistrationCannotReplaceUsableFixWithNewerCoarseCache()=withService { service,exchange->
        val precise=fix(1000);service.onLocationChanged(precise)
        cached(service,fix(0,200f))
        assertEquals(precise.elapsedRealtimeNanos,exchange.location!!.elapsedRealtimeNanos)
        assertEquals(45f,exchange.location!!.accuracy,0f)
    }
    @Test fun unusableNewerCacheCannotBlockAnOlderStillFreshGpsFix()=withService { service,exchange->
        cached(service,fix(0,300f))
        val precise=fix(1000);service.onLocationChanged(precise)
        assertEquals(precise.elapsedRealtimeNanos,exchange.location!!.elapsedRealtimeNanos)
        assertTrue(LocationFixSelection.usable(exchange.location!!,SystemClock.elapsedRealtimeNanos()))
    }
    @Test fun mapProviderFixCanRecoverTheLocalExchangeWithoutChangingMeasurementTime()=withService { service,exchange->
        service.onLocationChanged(fix(0,200f))
        val precise=fix(1000);cached(service,precise,source=1)
        assertEquals(precise.elapsedRealtimeNanos,exchange.location!!.elapsedRealtimeNanos)
        assertEquals(precise.time,exchange.location!!.time)
        assertNotSame(precise,exchange.location)
    }
    @Test fun repeatedCachedFixCannotRenewItsFreshness()=withService { service,exchange->
        val old=fix(59000);cached(service,old);cached(service,old)
        assertEquals(old.elapsedRealtimeNanos,exchange.location!!.elapsedRealtimeNanos)
        assertFalse(LocationFixSelection.usable(exchange.location!!,old.elapsedRealtimeNanos+60000000001))
    }
    @Test fun expiredFixDoesNotBlockFreshRecovery() {
        val old=fix(61000);val fresh=fix()
        assertFalse(LocationFixSelection.usable(old,SystemClock.elapsedRealtimeNanos()))
        assertTrue(LocationFixSelection.accepts(old,fresh,SystemClock.elapsedRealtimeNanos()))
    }
    @Test fun validFixRejectsInvalidCoordinatesAndMissingAccuracy() {
        val good=fix(1000)
        for(bad in listOf(fix().also{it.latitude=91.0},fix().also{it.longitude=181.0},fix(0,Float.NaN),fix().also{it.removeAccuracy()},fix(-1000))) {
            val now=SystemClock.elapsedRealtimeNanos()
            assertFalse(LocationFixSelection.usable(bad,now))
            assertFalse(LocationFixSelection.accepts(good,bad,now))
        }
    }
    @Test fun sameLocationAndPoorAccuracyDoNotIntroduceADistanceExclusion() {
        val own=fix();val other=Location(own).also{it.accuracy=99f}
        assertEquals(0f,own.distanceTo(other),0f)
        assertTrue(LocationFixSelection.usable(other,SystemClock.elapsedRealtimeNanos()))
    }
    @Test fun newerUsableMeasurementStillMovesThePin()=withService { service,exchange->
        service.onLocationChanged(fix(1000))
        val moved=fix().also{it.longitude=7.121}
        service.onLocationChanged(moved)
        assertEquals(moved.longitude,exchange.location!!.longitude,0.0)
        assertEquals(moved.elapsedRealtimeNanos,exchange.location!!.elapsedRealtimeNanos)
    }
}
