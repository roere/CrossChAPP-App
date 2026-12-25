package de.koenigsforst.bni_app
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
class ProfileStatusWireTest {
    private val card="{\"schema_version\":1,\"name\":\"Synthetic\"}"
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
