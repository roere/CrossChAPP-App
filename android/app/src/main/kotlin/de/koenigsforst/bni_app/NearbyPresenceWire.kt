package de.koenigsforst.bni_app

import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

internal data class PresenceWire(val control: String, val owned: Boolean, val lease: String?,
    val deadlineNanos: Long?, val canPublish: Boolean, val canSearch: Boolean) {
    companion object {
        fun utc(value: String): Long {
            require(value.matches(Regex("\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}\\.\\d{6}Z")))
            val shortened = value.take(23) + "Z"
            val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.ROOT).also {
                it.timeZone = TimeZone.getTimeZone("UTC"); it.isLenient = false
            }
            val date = requireNotNull(format.parse(shortened))
            require(format.format(date) == shortened)
            return date.time
        }
        fun wireTime(millis: Long): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS", Locale.ROOT).run {
            timeZone = TimeZone.getTimeZone("UTC"); format(Date(millis)) + "000Z"
        }
        fun opaque(value: String): String { require(value.matches(Regex("[A-Za-z0-9_-]{1,128}"))); return value }
        fun parse(json: JSONObject, startedNanos: Long, nowNanos: Long): PresenceWire {
            require(json.keys().asSequence().toSet() == setOf("ok","schema_version","generated_at","visible","owns_lease","control_version","lease_id","expires_at","capabilities"))
            require(json.get("ok") == true && json.get("schema_version") == 2)
            val generated = utc(json.getString("generated_at"))
            val owned = json.get("owns_lease").also { require(it is Boolean) } as Boolean
            require(json.get("visible") == owned)
            val caps = json.getJSONObject("capabilities")
            val limits = mapOf("default_radius_m" to 1000, "maximum_radius_m" to 5000,
                "minimum_publish_interval_s" to 30, "search_interval_s" to 30, "presence_ttl_s" to 120,
                "maximum_fix_age_s" to 60, "maximum_future_skew_s" to 10, "maximum_accuracy_m" to 100,
                "maximum_members" to 500, "maximum_search_response_bytes" to 1048576,
                "search_context_ttl_s" to 60, "maximum_request_body_bytes" to 4096, "client_timeout_s" to 10)
            require(caps.keys().asSequence().toSet() == limits.keys + setOf("can_search","can_publish","publication_block_reason","radius_values_m"))
            require(limits.all { caps.get(it.key) == it.value })
            require(caps.get("can_publish") is Boolean && caps.get("can_search") is Boolean)
            val radius = caps.getJSONArray("radius_values_m")
            require(radius.length() == 3 && (0..2).map { radius.get(it) } == listOf(500,1000,5000))
            val lease = if (owned) opaque(json.getString("lease_id")) else null
            val deadline = if (owned) {
                val ttl = utc(json.getString("expires_at")) - generated
                require(ttl in 1..120000)
                startedNanos + ttl * 1000000
            } else { require(json.isNull("lease_id") && json.isNull("expires_at")); null }
            require(nowNanos >= startedNanos && nowNanos - startedNanos <= 10000000000L)
            return PresenceWire(opaque(json.getString("control_version")), owned, lease, deadline,
                caps.getBoolean("can_publish"), caps.getBoolean("can_search"))
        }
        fun freshFix(latitude: Double, longitude: Double, accuracy: Double, ageNanos: Long): Boolean =
            latitude.isFinite() && longitude.isFinite() && accuracy.isFinite() && latitude in -90.0..90.0 &&
                longitude in -180.0..180.0 && accuracy > 0 && accuracy <= 100 && ageNanos in 0..60000000000L
    }
}
