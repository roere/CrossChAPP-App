package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class ChapterContactPayloadTest {
    private fun raw(vararg contacts:Map<String,Any?>)=mapOf(
        "chapterName" to "Beispielchapter", "mode" to "save", "contacts" to contacts.toList())
    private fun reject(value:Map<*,*>) {
        try {ChapterContactPayload.read(value);fail("Invalid batch accepted")}
        catch(_:IllegalArgumentException){}
    }
    @Test fun oneFileContainsEveryReleasedMemberAsItsOwnVCard() {
        val payload=ChapterContactPayload.read(raw(
            mapOf("name" to "Alex Beispiel","phone" to "+4915123456789"),
            mapOf("name" to "Kim Muster","email" to "kim@example.org")))
        val text=String(payload.encode{null},Charsets.UTF_8)
        assertEquals(2,Regex("(?m)^BEGIN:VCARD\\r?$").findAll(text).count())
        assertEquals(2,Regex("(?m)^END:VCARD\\r?$").findAll(text).count())
        assertTrue(text.contains("FN:Alex Beispiel\r\n"));assertTrue(text.contains("FN:Kim Muster\r\n"))
        assertTrue(text.contains("kim@example.org"));assertTrue(text.contains("+4915123456789"))
    }
    @Test fun textCannotInjectAnotherContactOrContactProperty() {
        val text=String(ChapterContactPayload.read(raw(mapOf("name" to "Alex\r\nBEGIN:VCARD")))
            .encode{null},Charsets.UTF_8)
        assertEquals(1,Regex("(?m)^BEGIN:VCARD\\r?$").findAll(text).count())
        assertTrue(text.contains("Alex\\nBEGIN:VCARD"))
    }
    @Test fun anUnknownCredentialOrLocationFieldIsRejected() {
        for(name in listOf("token","account_id","member_id","latitude","longitude"))
            reject(raw(mapOf("name" to "Alex",name to "private")))
        reject(raw(mapOf("name" to "Alex"))+mapOf("token" to "private"))
    }
    @Test fun batchesAreNonemptyAndHaveABoundedMemberCount() {
        reject(raw())
        reject(mapOf("chapterName" to "Test","mode" to "import",
            "contacts" to List(ChapterContactPayload.MAX_CONTACTS+1){mapOf("name" to "Alex")}))
    }
    @Test fun modesAndNamesMustBeValid() {
        reject(raw(mapOf("name" to "Alex"))+mapOf("mode" to "send"))
        reject(raw(mapOf("name" to "Alex"))+mapOf("chapterName" to ""))
        reject(raw(mapOf("name" to "Alex"))+mapOf("chapterName" to "Bad\nname"))
    }
    @Test fun suggestedFileNameCannotContainAPathOrControlCharacters() {
        val payload=ChapterContactPayload.read(raw(mapOf("name" to "Alex"))+
            mapOf("chapterName" to "Chapter/../Koeln\\Test:*?"))
        assertTrue(payload.filename.endsWith(".vcf"))
        assertFalse(payload.filename.contains('/'));assertFalse(payload.filename.contains('\\'))
        assertFalse(payload.filename.contains(':'));assertFalse(payload.filename.contains('*'))
    }
    @Test fun photosUseTheSameBoundedThumbnailPathAsSingleContacts() {
        var calls=0
        val payload=ChapterContactPayload.read(raw(mapOf("name" to "Alex","photo" to byteArrayOf(1,2,3))))
        val text=String(payload.encode{calls++;assertArrayEquals(byteArrayOf(1,2,3),it);byteArrayOf(4,5)},Charsets.UTF_8)
        assertEquals(1,calls);assertTrue(text.contains("PHOTO;ENCODING=b;TYPE=JPEG:"))
    }
    @Test fun aggregateInputIsBoundedWithoutSilentlyDroppingMembers() {
        reject(mapOf("chapterName" to "Test","mode" to "save", "contacts" to
            List(600){mapOf("name" to "Alex","notes" to "n".repeat(32768))}))
    }
}
