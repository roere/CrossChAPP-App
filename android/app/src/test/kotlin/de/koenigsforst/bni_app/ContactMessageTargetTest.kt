package de.koenigsforst.bni_app

import org.junit.Assert.*
import org.junit.Test

class ContactMessageTargetTest {
    @Test fun messengerDestinationsAreExactAndExplicit() {
        val whatsapp=ContactMessageTarget.read("whatsapp",mapOf("phone" to "+4915123456789"))
        assertEquals("https://wa.me/4915123456789",whatsapp.chatUrl)
        assertEquals(listOf("com.whatsapp","com.whatsapp.w4b"),whatsapp.packages)
        val signal=ContactMessageTarget.read("signal",mapOf("phone" to "+33612345678"))
        assertEquals("https://signal.me/#p/+33612345678",signal.chatUrl)
        assertEquals(listOf("org.thoughtcrime.securesms"),signal.packages)
    }
    @Test fun singleMailboxAndNoMessageContent() {
        val email=ContactMessageTarget.read("email",mapOf("email" to " user+test@example.org "))
        assertEquals("user+test@example.org",email.address)
        assertNull(email.chatUrl)
        assertTrue(email.packages.isEmpty())
    }
    @Test fun invalidTargetsAndExtraFieldsAreRejected() {
        val cases=listOf(
            "whatsapp" to mapOf("phone" to "015123456789"),
            "signal" to mapOf("phone" to "+4915123456789?text=message"),
            "signal" to mapOf("phone" to "+0123456789"),
            "signal" to mapOf("phone" to "+1234567890123456"),
            "whatsapp" to mapOf("phone" to "+4915123456789","text" to "message"),
            "email" to mapOf("email" to "one@example.org\r\nBcc: other@example.org"),
            "email" to mapOf("email" to "one@example.org, other@example.org"),
            "email" to mapOf("email" to "not-email"),
            "email" to mapOf("email" to 123),
            "browse" to mapOf("phone" to "+4915123456789")
        )
        for((method,args) in cases) {
            try {ContactMessageTarget.read(method,args);fail("Invalid target accepted: $method")}
            catch(_:IllegalArgumentException){}
        }
    }
}
