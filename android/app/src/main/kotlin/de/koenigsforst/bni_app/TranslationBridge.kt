package de.koenigsforst.bni_app

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Public UI text only; account settings and discovery state stay in their own stores. */
class TranslationBridge(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "de.koenigsforst.bni_app/translations")
    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "notification") {
                result.notImplemented()
            } else {
                val title = call.argument<String>("title")
                val text = call.argument<String>("text")
                val foundTitle = call.argument<String>("foundTitle")
                val foundText = call.argument<String>("foundText")
                if (title == null || text == null || title.length > 8192 || text.length > 8192 ||
                    (foundTitle?.length ?: 0) > 8192 || (foundText?.length ?: 0) > 8192) {
                    result.error("translation_invalid", null, null)
                } else {
                    val edit = context.getSharedPreferences(STORE, Context.MODE_PRIVATE).edit()
                        .putString("title", title).putString("text", text)
                    if (foundTitle != null && foundText != null) edit.putString("foundTitle", foundTitle).putString("foundText", foundText)
                    edit.apply()
                    result.success(null)
                }
            }
        }
    }
    fun close() { channel.setMethodCallHandler(null) }
    companion object {
        private const val STORE = "crosschapp_ui_translations"
        fun title(context: Context): String = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
            .getString("title", null) ?: context.getString(R.string.member_search_notification_title)
        fun text(context: Context): String = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
            .getString("text", null) ?: context.getString(R.string.member_search_notification_text)
        fun foundTitle(context: Context): String = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
            .getString("foundTitle", null) ?: context.getString(R.string.nearby_found_notification_title)
        fun foundText(context: Context): String = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
            .getString("foundText", null) ?: context.getString(R.string.nearby_found_notification_text)
    }
}
