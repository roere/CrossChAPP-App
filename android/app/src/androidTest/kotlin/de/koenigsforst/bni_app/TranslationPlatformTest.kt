package de.koenigsforst.bni_app

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Inspects only this owned test installation's public UI catalog; no account data. */
@RunWith(AndroidJUnit4::class)
class TranslationPlatformTest {
    @Test fun completedCatalogAndNativeNotificationUseCentralSnapshot() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val file = File(context.filesDir, "crosschapp-translations.json")
        assertTrue("Complete catalog saved in app-private storage", file.isFile)
        val saved = JSONObject(file.readText())
        @Suppress("DEPRECATION")
        val version = context.packageManager.getPackageInfo(context.packageName, 0).versionCode
        assertEquals(version, saved.getInt("release"))
        val catalog = saved.getJSONObject("catalog")
        assertEquals("crosschapp", catalog.getString("scope"))
        val languages = catalog.getJSONObject("languages")
        assertTrue(languages.has("de")); assertTrue(languages.has("en"))
        val titles = mutableSetOf<String>(); val texts = mutableSetOf<String>()
        languages.keys().forEach { code ->
            val messages = languages.getJSONObject(code).getJSONObject("messages")
            assertTrue(messages.length() >= 265)
            assertTrue(messages.has("crosschapp.discovery.found_notification.title"))
            assertTrue(messages.has("crosschapp.discovery.found_notification.text"))
            titles.add(messages.getString("crosschapp.discovery.notification.title"))
            texts.add(messages.getString("crosschapp.discovery.notification.text"))
        }
        assertTrue(titles.contains(context.getSharedPreferences("crosschapp_ui_translations", 0).getString("title", null)))
        assertTrue(texts.contains(context.getSharedPreferences("crosschapp_ui_translations", 0).getString("text", null)))
        assertFalse(File(context.filesDir, "crosschapp-translations.json.pending").exists())
    }
}
