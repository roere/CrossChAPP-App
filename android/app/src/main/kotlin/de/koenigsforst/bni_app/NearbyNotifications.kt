package de.koenigsforst.bni_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File

/** One installation-wide notification slot and cooldown, shared by every discovery path. */
internal class NearbyNotifications(context: Context) {
    private val context = context.applicationContext
    private val manager = context.getSystemService(NotificationManager::class.java)
    val minimumSeconds: Long = runCatching {
        JSONObject(context.assets.open("crosschapp-config.json").bufferedReader().use { it.readText() })
            .getJSONObject("nearby_notifications").getLong("minimum_interval_seconds")
            .also { require(it in 60L..86400L) }
    }.getOrDefault(600L)
    private val file = AtomicFile(File(context.noBackupFilesDir, "nearby-notification-cooldown-v1.json"))
    private val gate = NearbyAlertGate(::read, ::write)

    private fun read(): AlertStamp? {
        if (!file.baseFile.exists() && !File(file.baseFile.path + ".bak").exists()) return null
        val value = JSONObject(String(file.readFully(), Charsets.UTF_8))
        return AlertStamp(value.getInt("boot"), value.getLong("elapsed_ms").also { require(it >= 0) })
    }
    private fun write(stamp: AlertStamp) {
        val stream = file.startWrite()
        try {
            stream.write(JSONObject().put("boot", stamp.boot).put("elapsed_ms", stamp.elapsedMs).toString().toByteArray())
            file.finishWrite(stream)
        } catch (error: Exception) { file.failWrite(stream); throw error }
    }
    fun permitted(): Boolean = manager.areNotificationsEnabled() &&
        (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
        (Build.VERSION.SDK_INT < 26 || manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE)
    fun cancel() { manager.cancel(NOTIFICATION) }

    fun offer(session: SearchSession, people: Set<String>) {
        try {
            val current = SearchSession.read(context) ?: return
            if (current.token != session.token || current.account != session.account) return
            val prefs = MemberSearchPrefs(context)
            val choices = prefs.choices(session.account)
            if (!choices.available || !choices.notifications || !choices.any || prefs.blocked(session) || !permitted()) return
            gate.offer(session.account, people, AlertStamp(
                runCatching { Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT) }.getOrDefault(-1),
                SystemClock.elapsedRealtime()), minimumSeconds * 1000, ::post)
        } catch (_: Exception) { /* No persisted cooldown means no alert, never an alert storm. */ }
    }
    private fun post() {
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel(
            CHANNEL, TranslationBridge.foundTitle(context), NotificationManager.IMPORTANCE_DEFAULT))
        val open = PendingIntent.getActivity(context, NOTIFICATION, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL) else Notification.Builder(context)
        val notification = builder.setSmallIcon(android.R.drawable.ic_menu_myplaces)
            .setContentTitle(TranslationBridge.foundTitle(context)).setContentText(TranslationBridge.foundText(context))
            .setContentIntent(open).setAutoCancel(true).setCategory(Notification.CATEGORY_SOCIAL)
            .setVisibility(Notification.VISIBILITY_PRIVATE).build()
        manager.notify(NOTIFICATION, notification)
    }
    companion object {
        const val CHANNEL = "crosschapp-nearby-found"
        const val NOTIFICATION = 4208
        @Volatile private var instance: NearbyNotifications? = null
        fun get(context: Context): NearbyNotifications = instance ?: synchronized(this) {
            instance ?: NearbyNotifications(context).also { instance = it }
        }
    }
}
