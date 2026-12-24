package de.koenigsforst.bni_app

import java.net.URI
import org.json.JSONObject

/** The small, versioned manifest shared by the publisher and the Android worker. */
data class CloudRelease(
    val versionCode: Long,
    val versionName: String,
    val fileName: String,
    val sha256: String,
    val bytes: Long,
    val publishedAt: String? = null,
) {
    fun toJson(): String = JSONObject()
        .put("schemaVersion", 1)
        .put("packageName", PACKAGE_NAME)
        .put("versionCode", versionCode)
        .put("versionName", versionName)
        .put("fileName", fileName)
        .put("sha256", sha256)
        .put("bytes", bytes)
        .apply { publishedAt?.let { put("publishedAt", it) } }
        .toString()

    fun downloadUri(feed: URI): URI = feed.resolve(fileName)

    companion object {
        const val PACKAGE_NAME = "de.koenigsforst.bni_app"
        const val MANIFEST_NAME = "bni-app-update.json"

        fun feedForAddress(value: String): URI {
            val uri = URI(value.trim())
            require(uri.scheme == "https" && uri.host == "cloud.roederstein.de")
            require(uri.port == -1 || uri.port == 443)
            require(uri.userInfo == null && uri.query == null && uri.fragment == null)
            require(uri.rawPath == uri.path && uri.normalize() == uri && !uri.path.contains(".."))
            val share = Regex("/(?:index\\.php/)?s/([A-Za-z0-9]{10,})/?").matchEntire(uri.path)
            val dav = Regex("/public\\.php/dav/files/([A-Za-z0-9]{10,})/(?:[A-Za-z0-9][A-Za-z0-9._-]*\\.apk)?").matchEntire(uri.path)
            val token = requireNotNull(share ?: dav).groupValues[1]
            return validateFeed("https://cloud.roederstein.de/public.php/dav/files/$token/$MANIFEST_NAME")
        }

        fun validateFeed(value: String): URI {
            val uri = URI(value)
            require(uri.scheme == "https" && uri.host == "cloud.roederstein.de")
            require(uri.port == -1 || uri.port == 443)
            require(uri.userInfo == null && uri.query == null && uri.fragment == null)
            require(Regex("/public\\.php/dav/files/[A-Za-z0-9]{10,}/" + Regex.escape(MANIFEST_NAME)).matches(uri.path))
            // Reject encoded slashes, dot segments and any alternate spelling of the path.
            require(uri.rawPath == uri.path && uri.normalize() == uri)
            return uri
        }

        fun parse(source: String): CloudRelease {
            require(source.toByteArray(Charsets.UTF_8).size <= 16_384)
            val json = JSONObject(source)
            require(json.getInt("schemaVersion") == 1)
            require(json.getString("packageName") == PACKAGE_NAME)
            val code = positiveInteger(json, "versionCode", 2_100_000_000L)
            val version = json.getString("versionName")
            require(version.length <= 64 && Regex("[0-9]+\\.[0-9]+\\.[0-9]+(?:[-.][A-Za-z0-9.-]+)?").matches(version))
            val file = json.getString("fileName")
            require(file == "BNI-App-$version-build$code.apk" && !file.contains(".."))
            val hash = json.getString("sha256")
            require(Regex("[a-f0-9]{64}").matches(hash))
            val bytes = positiveInteger(json, "bytes", 2_147_483_647L)
            val published = if (json.has("publishedAt")) json.getString("publishedAt").also {
                PublicationTime.parse(it)
            } else null
            return CloudRelease(code, version, file, hash, bytes, published)
        }

        private fun positiveInteger(json: JSONObject, key: String, max: Long): Long {
            val value = json.get(key)
            require(value is Number)
            val result = value.toLong()
            require(result in 1..max && value.toDouble() == result.toDouble())
            return result
        }
    }
}
