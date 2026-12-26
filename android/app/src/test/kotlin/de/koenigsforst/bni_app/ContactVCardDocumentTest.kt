package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class ContactVCardDocumentTest {
    private val card="BEGIN:VCARD\r\nVERSION:3.0\r\nFN:María Röder\r\nEND:VCARD\r\n"
    @Test fun preservesUtf8AndEveryField() {
        assertEquals(card,String(ContactVCardDocument.read(mapOf("document" to card)),Charsets.UTF_8))
    }
    @Test fun rejectsExtraArgumentsInvalidDocumentsAndOversize() {
        for(raw in listOf(mapOf("document" to card,"path" to "/tmp/a"),mapOf("document" to "not a contact"),mapOf("document" to card.replace("María","\u0000")),mapOf("document" to card.replace("María","é".repeat(524288))))) {
            try {ContactVCardDocument.read(raw);fail("invalid document accepted")}catch(_:IllegalArgumentException){}
        }
    }
}
