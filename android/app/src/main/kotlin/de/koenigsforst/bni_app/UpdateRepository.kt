package de.koenigsforst.bni_app

import android.content.Context
import android.os.Build
import java.io.IOException
import java.net.HttpURLConnection
import java.util.concurrent.TimeUnit
import java.io.File
import java.net.URI
import java.security.MessageDigest

/** Shared by the foreground channel and WorkManager, without starting Flutter in the background. */
class UpdateRepository(private val context: Context) {
    private val prefs = context.getSharedPreferences("bni_cloud_updates", Context.MODE_PRIVATE)

    fun loadDownloadAddress(defaultAddress: String): String = synchronized(lock) {
        prefs.getString("downloadAddress", null) ?: defaultAddress.also { saveDownloadAddress(it) }
    }

    fun saveDownloadAddress(address: String) = synchronized(lock) {
        val normalized = address.trim()
        val feed = CloudRelease.feedForAddress(normalized).toString()
        val edit = prefs.edit().putString("downloadAddress", normalized).putString("feed", feed)
        if (prefs.getString("feed", null) != feed) {
            edit.remove("release").remove("lastAttempt").remove("lastSuccess")
                .remove("dismissedCode").remove("dismissedUntil")
        }
        check(edit.commit())
    }

    fun configure(feed: String) = synchronized(lock) {
        CloudRelease.validateFeed(feed)
        if (prefs.getString("feed", null) != feed) {
            check(prefs.edit().putString("feed", feed).remove("release")
                .remove("lastAttempt").remove("lastSuccess")
                .remove("dismissedCode").remove("dismissedUntil").commit())
        }
    }

    @Suppress("DEPRECATION")
    private fun installedCode(): Long {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
    }

    fun installedVersion(): Map<String, Any> {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return mapOf("versionName" to (info.versionName ?: ""), "versionCode" to installedCode())
    }

    /** Read this installed APK's own metadata even while the automatic channel
     * still points at another release. A timestamp is used only after matching
     * package, version, size and digest against the installed base APK. */
    fun installedPublication(address: String): String? {
        val version = installedVersion()
        val code = installedCode()
        val apk = File(context.applicationInfo.sourceDir)
        val feed = CloudRelease.feedForAddress(address)
        val cacheKey = "installedPublication:$code:${apk.length()}"
        prefs.getString(cacheKey, null)?.let { return it }
        var release: CloudRelease? = null
        for (uri in listOf(feed.resolve("bni-app-update-build$code.json"), feed)) {
            try {
                val connection = connection(uri)
                try {
                    if (connection.responseCode != 200) continue
                    val candidate = CloudRelease.parse(connection.inputStream.use { it.readBytesLimited(16_384) }.toString(Charsets.UTF_8))
                    if (candidate.versionCode == code && candidate.versionName == version["versionName"] && candidate.bytes == apk.length()) {
                        release = candidate; break
                    }
                } finally { connection.disconnect() }
            } catch (_: Exception) { /* Try the current feed for older APKs. */ }
        }
        val own = release ?: return null
        val digest = MessageDigest.getInstance("SHA-256")
        apk.inputStream().use { input ->
            val buffer = ByteArray(65536)
            while (true) { val n = input.read(buffer); if (n < 0) break; digest.update(buffer, 0, n) }
        }
        if (digest.digest().joinToString("") { "%02x".format(it) } != own.sha256) return null
        var published = own.publishedAt
        if (published == null) {
            // Older versioned manifests had no publishedAt. The immutable APK's
            // Last-Modified header supplies its actual publication time.
            val connection = connection(own.downloadUri(feed))
            try {
                connection.requestMethod = "HEAD"
                if (connection.responseCode == 200 && connection.contentLengthLong == own.bytes && connection.lastModified > 0) {
                    published = PublicationTime.format(connection.lastModified)
                }
            } finally { connection.disconnect() }
        }
        published?.let {
            val time = PublicationTime.parse(it)
            if (time > System.currentTimeMillis() + 300_000) return null
            prefs.edit().putString(cacheKey, it).apply()
        }
        return published
    }

    private fun connection(uri: URI): HttpURLConnection = (uri.toURL().openConnection() as HttpURLConnection).apply {
        connectTimeout = 5_000; readTimeout = 8_000
        instanceFollowRedirects = false; useCaches = false
        setRequestProperty("Accept", "application/json")
        setRequestProperty("Cache-Control", "no-cache")
    }

    fun available(ignoreDismissal: Boolean = false): Map<String, Any>? = synchronized(lock) {
        val feed = prefs.getString("feed", null) ?: return null
        val source = prefs.getString("release", null) ?: return null
        val release = try { CloudRelease.parse(source) } catch (_: Exception) {
            prefs.edit().remove("release").apply()
            return null
        }
        if (release.versionCode <= installedCode()) {
            prefs.edit().remove("release").apply()
            return null
        }
        if (!ignoreDismissal && prefs.getLong("dismissedCode", 0) == release.versionCode &&
            prefs.getLong("dismissedUntil", 0) > System.currentTimeMillis()) return null
        val uri = release.downloadUri(CloudRelease.validateFeed(feed))
        mapOf("versionCode" to release.versionCode, "versionName" to release.versionName,
            "apkUrl" to uri.toString())
    }

    /** A later reminder is suppressed for 24 hours, only for this exact version. */
    fun dismiss(code: Long) = synchronized(lock) {
        check(prefs.edit().putLong("dismissedCode", code)
            .putLong("dismissedUntil", System.currentTimeMillis() + TimeUnit.DAYS.toMillis(1))
            .commit())
    }

    @Throws(IOException::class)
    fun checkForUpdate(force: Boolean = false, ignoreDismissal: Boolean = false): Map<String, Any>? = synchronized(lock) {
        if (BuildConfig.F_DROID_VARIANT) return null
        val feed = prefs.getString("feed", null) ?: return null
        val now = System.currentTimeMillis()
        val elapsed = now - prefs.getLong("lastAttempt", 0)
        if (!force && elapsed >= 0 && elapsed < TimeUnit.HOURS.toMillis(1)) return available(ignoreDismissal)
        check(prefs.edit().putLong("lastAttempt", now).commit())
        val connection = CloudRelease.validateFeed(feed).toURL().openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 5_000
            connection.readTimeout = 8_000
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty("Cache-Control", "no-cache")
            if (connection.responseCode != HttpURLConnection.HTTP_OK) {
                throw IOException("Update feed returned HTTP ${connection.responseCode}")
            }
            val bytes = connection.inputStream.use { it.readBytesLimited(16_384) }
            val release = CloudRelease.parse(bytes.toString(Charsets.UTF_8))
            check(prefs.edit().putString("release", release.toJson())
                .putLong("lastSuccess", now).commit())
            available(ignoreDismissal)
        } finally {
            connection.disconnect()
        }
    }

    private fun java.io.InputStream.readBytesLimited(limit: Int): ByteArray {
        val output = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(4096)
        while (true) {
            val length = read(buffer)
            if (length < 0) break
            require(output.size() + length <= limit) { "Update manifest is too large" }
            output.write(buffer, 0, length)
        }
        return output.toByteArray()
    }

    companion object {
        private val lock = Any()
    }
}
