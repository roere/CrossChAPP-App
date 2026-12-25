package de.koenigsforst.bni_app
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
class ProfileStatusWireTest {
    private val card="{\"schema_version\":1,\"name\":\"Synthetic\"}"
    @Test fun legacyFixDoesNotAcquireStatusFromProfileCapability(){
        val fix=JSONObject().put("type","fix").put("request",7)
        assertEquals(setOf("type","request"),ProfileStatusWire.marker(fix,"coffee",false).keys().asSequence().toSet())
        assertNull(ProfileStatusWire.markerStatus(JSONObject().put("availability_status","coffee"),false))
    }
    @Test fun negotiatedFixCarriesCurrentStatusWithoutRequiringAProfile(){
        for(status in listOf("available","coffee","one_to_one","later")){
            val fix=ProfileStatusWire.marker(JSONObject().put("request",7),status,true)
            assertEquals(7,fix.getInt("request"));assertEquals(status,ProfileStatusWire.markerStatus(fix,true))
        }
    }
    @Test fun absentOrMalformedMarkerStatusCannotBecomeAnInventedValue(){
        assertNull(ProfileStatusWire.markerStatus(JSONObject(),true))
        assertNull(ProfileStatusWire.markerStatus(ProfileStatusWire.marker(JSONObject(),null,true),true))
        assertNull(ProfileStatusWire.markerStatus(ProfileStatusWire.marker(JSONObject(),"coffee\n",true),true))
        assertNull(ProfileStatusWire.markerStatus(JSONObject().put("availability_status",true),true))
    }
    @Test fun legacyResponseHasExactlyThePreviousFields(){
        val json=ProfileStatusWire.response(card,"coffee",false)
        assertEquals(setOf("type","card"),json.keys().asSequence().toSet())
        assertEquals(card,json.getString("card"))
    }
    @Test fun capablePeersReceiveSeparateMetadataWithoutChangingTheCard(){
        val json=ProfileStatusWire.response(card,"one_to_one",true)
        val result=ProfileStatusWire.read(json,true)
        assertEquals(card,result.card);assertEquals("one_to_one",result.status)
    }
    @Test fun legacyPeerWithoutStatusStillReturnsItsContact(){
        val result=ProfileStatusWire.read(JSONObject().put("card",card),false)
        assertEquals(card,result.card);assertNull(result.status)
    }
    @Test fun unnegotiatedStatusIsIgnored(){
        assertNull(ProfileStatusWire.read(ProfileStatusWire.response(card,"later",true),false).status)
    }
    @Test fun malformedMetadataNeverBecomesVisibleText(){
        for(value in listOf("","Coffee","coffee\n","x".repeat(65),"<script>")){
            assertNull(ProfileStatusWire.valid(value))
        }
        assertEquals("future_status",ProfileStatusWire.valid("future_status"))
    }
}
