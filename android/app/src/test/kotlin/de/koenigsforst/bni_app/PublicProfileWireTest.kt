package de.koenigsforst.bni_app

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class PublicProfileWireTest {
    private val id="a".repeat(64)
    private fun profile()=JSONObject().put("id",id).put("full_name","Synthetic Person")
        .put("category","Synthetic profession").put("email","contact@example.test")
        .put("business_description","Synthetic business").put("street","Synthetic Street 1")
    @Test fun negotiatedPublicFieldsRetainAllEstablishedDetails(){
        val result=ProfileStatusWire.read(JSONObject().put("card","legacy").put("profile_fields",profile()),false,true,id)
        val data=JSONObject(requireNotNull(result.fields))
        assertEquals("Synthetic profession",data.getString("category"))
        assertEquals("contact@example.test",data.getString("email"))
        assertEquals("Synthetic business",data.getString("business_description"))
        assertEquals("legacy",result.card)
    }
    @Test fun absentOrUnnegotiatedFieldsKeepLegacyCard(){
        assertNull(ProfileStatusWire.read(JSONObject().put("card","legacy"),true,true,id).fields)
        assertNull(ProfileStatusWire.read(JSONObject().put("card","legacy").put("profile_fields",profile()),true,false,id).fields)
    }
    @Test fun ownerPrivateAndAccountFieldsAreNeverAccepted(){
        for(key in listOf("birth_date","mobile_phone","private_profile","password_hash","login_email","member_custom_abc")){
            try{PublicProfileWire.read(profile().put(key,"private"),id);fail("accepted $key")}catch(_:IllegalArgumentException){}
        }
    }
    @Test fun anotherMembersProfileCannotUseAnAuthenticatedPeer(){
        try{PublicProfileWire.read(profile(),"b".repeat(64));fail("foreign member accepted")}catch(_:IllegalArgumentException){}
    }
    @Test fun malformedAndOversizedFieldsAreRejected(){
        for(value in listOf(profile().put("email",true),profile().put("category","x".repeat(32769)),
            profile().put("company","x".repeat(32000)).put("business_description","x".repeat(32000)))){
            try{PublicProfileWire.read(value,id);fail("malformed profile accepted")}catch(_:IllegalArgumentException){}
        }
    }
}
