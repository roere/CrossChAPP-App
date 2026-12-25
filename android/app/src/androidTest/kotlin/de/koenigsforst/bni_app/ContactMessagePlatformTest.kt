package de.koenigsforst.bni_app

import android.content.Intent
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ContactMessagePlatformTest {
    @Test fun emailOnlyOpensTheComposerAndEncodesPunctuation() {
        val email="user?bcc=other%40example.org#part@example.org"
        val intent=ContactMessageIntents.create(ContactMessageTarget.read("email",mapOf("email" to email))).single()
        assertEquals(Intent.ACTION_SENDTO,intent.action)
        assertEquals("mailto",intent.data!!.scheme)
        assertEquals(email,intent.data!!.schemeSpecificPart)
        assertNull(intent.data!!.fragment)
        assertTrue(intent.data.toString().contains("%3F"))
        assertTrue(intent.data.toString().contains("%23"))
        assertNull(intent.extras)
    }
    @Test fun messengerIntentsHaveOnlyTheSelectedNumberAndExplicitApp() {
        for(method in listOf("whatsapp","signal")) {
            val target=ContactMessageTarget.read(method,mapOf("phone" to "+4915123456789"))
            val intents=ContactMessageIntents.create(target)
            assertEquals(target.packages,intents.map{it.`package`})
            for(intent in intents) {
                assertEquals(Intent.ACTION_VIEW,intent.action)
                assertEquals(target.chatUrl,intent.data.toString())
                assertNull(intent.extras)
            }
        }
    }
}
