package de.koenigsforst.bni_app
import org.junit.Assert.*
import org.junit.Test

class LocalRadioFreshnessTest {
    @Test fun requestAndRoundTripReduceRemainingLifetime(){assertEquals(51000000000L,LocalRadioFreshness.deadline(1000000000L,3000000000L,10000))}
    @Test fun oldQueuedAndInvalidRepliesAreRejected(){
        for(args in listOf(longArrayOf(1,10000000002,0),longArrayOf(1,2,60000),longArrayOf(1,2,-1),longArrayOf(2,1,0))) {
            try{LocalRadioFreshness.deadline(args[0],args[1],args[2]);fail("invalid reply accepted")}catch(_:IllegalArgumentException){}
        }
    }
}
