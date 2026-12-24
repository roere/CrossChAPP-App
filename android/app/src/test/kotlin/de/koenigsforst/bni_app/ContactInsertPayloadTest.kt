package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class ContactInsertPayloadTest {
    @Test fun releasedFieldsAndBinaryPhotoPreservedWithoutIdentityData(){
        val image=byteArrayOf(1,2,3)
        val value=ContactInsertPayload.read(mapOf("name" to " René Muster ","phone" to "+49 123","email" to "test@example.org","photo" to image))
        image[0]=4
        assertEquals("René Muster",value.fields["name"])
        assertEquals("test@example.org",value.fields["email"])
        assertArrayEquals(byteArrayOf(1,2,3),value.photo)
    }
    @Test fun emptyOptionalFieldsAreOmittedAndMultilineNotesPreserved(){
        val value=ContactInsertPayload.read(mapOf("name" to "Test","company" to "  ","notes" to "A\nB"))
        assertNull(value.fields["company"]);assertEquals("A\nB",value.fields["notes"])
    }
    @Test fun rejectsUnexpectedPrivateFieldsMalformedOrOversizedValues(){
        for(value in listOf(mapOf("name" to "Test","token" to "never export"),mapOf("name" to " "),mapOf("name" to 42),mapOf("name" to "Test\u0000"),mapOf("name" to "x".repeat(32769)),mapOf("name" to "Test","photo" to ByteArray(2097153)))) {
            try{ContactInsertPayload.read(value);fail("invalid export accepted")}catch(_:IllegalArgumentException){}
        }
    }
    @Test fun vcardEscapesTextInsteadOfInjectingFields(){
        val value=ContactInsertPayload.read(mapOf("name" to "René; Muster, Test", "notes" to "Line 1\nTEL:injected"))
        val text=String(ContactVCard.encode(value,null),Charsets.UTF_8).replace("\r\n ","")
        assertTrue(text.contains("FN:René\\; Muster\\, Test\r\n"))
        assertTrue(text.contains("NOTE:Line 1\\nTEL:injected"));assertFalse(text.contains("\r\nTEL:injected"))
    }
    @Test fun vcardFoldsUtf8WithoutSplittingCodePoints(){
        val value=ContactInsertPayload.read(mapOf("name" to "Ö😀".repeat(60)))
        val bytes=ContactVCard.encode(value,null)
        val decoder=Charsets.UTF_8.newDecoder().onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
        val text=decoder.decode(java.nio.ByteBuffer.wrap(bytes)).toString()
        assertTrue(text.split("\r\n").filterNot{it.startsWith("N:")}.all{it.toByteArray(Charsets.UTF_8).size<=75})
        assertTrue(text.replace("\r\n ","").contains("FN:"+value.fields.getValue("name")))
    }
    @Test fun vcardIncludesStructuredAddressAndEmbeddedPhoto(){
        val value=ContactInsertPayload.read(mapOf("name" to "Name","street" to "Street 1","postalCode" to "12345","city" to "Town","country" to "DE"))
        val image=byteArrayOf(1,2,3)
        val text=String(ContactVCard.encode(value,image),Charsets.UTF_8).replace("\r\n ","")
        assertTrue(text.contains("ADR;TYPE=WORK:;;Street 1;Town;;12345;DE"))
        assertTrue(text.contains("PHOTO;ENCODING=b;TYPE=JPEG:AQID"))
        assertTrue(text.indexOf("PHOTO;")<text.indexOf("\r\nN:"))
        assertTrue(text.endsWith("END:VCARD\r\n"))
    }
}
