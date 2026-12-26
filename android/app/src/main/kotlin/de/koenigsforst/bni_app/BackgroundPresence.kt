package de.koenigsforst.bni_app

import android.content.Context
import android.location.Location
import android.os.SystemClock
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL

/** Same V2 wire contract as the UI, with fresh GET/control before each mutation.
 * Runs on one executor. No coordinates/results/tokens are written to disk. */
internal class BackgroundPresence(private val context: Context, private val session: SearchSession) {
    private val prefs = MemberSearchPrefs(context)
    private var nextTry = 0L
    private var hadPresence = false
    private data class Reply(val json: JSONObject, val started: Long)
    private class Failure(val status: Int, val retrySeconds: Int = 30) : Exception()
    private fun current(): Boolean = SearchSession.read(context)?.token == session.token && !prefs.blocked(session)

    private fun request(method: String, path: String, body: JSONObject? = null, control: String? = null, max: Int = 16384): Reply {
        require(path in setOf("presence", "search"))
        val started = SystemClock.elapsedRealtimeNanos()
        val connection = URL("https://it.roederstein.de/api/bni-app/v2/nearby/$path").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = method; connection.instanceFollowRedirects = false
            connection.connectTimeout = 4000; connection.readTimeout = 5000; connection.useCaches = false
            connection.setRequestProperty("X-CrossChAPP-Encounters","1")
            connection.setRequestProperty("Authorization", "Bearer ${session.token}")
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty("Cache-Control", "no-store")
            if (path == "search") connection.setRequestProperty("X-BNI-Nearby-Peer-Ids", "1")
            control?.let { connection.setRequestProperty("X-BNI-Nearby-Control", PresenceWire.opaque(it)) }
            body?.let {
                val bytes = it.toString().toByteArray(Charsets.UTF_8); require(bytes.size <= 4096)
                connection.doOutput = true; connection.setRequestProperty("Content-Type", "application/json")
                connection.setFixedLengthStreamingMode(bytes.size)
                connection.outputStream.use { stream -> stream.write(bytes) }
            }
            if (connection.responseCode != 200) throw Failure(connection.responseCode,
                connection.getHeaderField("Retry-After")?.toIntOrNull()?.coerceIn(1,86400) ?: 30)
            require(connection.contentType?.substringBefore(';')?.trim() == "application/json")
            require(connection.getHeaderField("Cache-Control")?.lowercase()?.split(',')?.map { it.trim() }?.containsAll(listOf("private","no-store")) == true)
            require(connection.contentLengthLong <= max)
            val output = ByteArrayOutputStream()
            connection.inputStream.use { input ->
                val buffer = ByteArray(4096)
                while (true) {
                    val count = input.read(buffer); if (count < 0) break
                    require(output.size() + count <= max)
                    require(SystemClock.elapsedRealtimeNanos() - started <= 10000000000L)
                    output.write(buffer,0,count)
                }
            }
            return Reply(JSONObject(output.toString("UTF-8")), started)
        } finally { connection.disconnect() }
    }
    private fun presence(reply: Reply) = PresenceWire.parse(reply.json, reply.started, SystemClock.elapsedRealtimeNanos())
    private fun fix(location: Location): JSONObject = JSONObject()
        .put("latitude",location.latitude).put("longitude",location.longitude)
        .put("accuracy_m",location.accuracy.toDouble()).put("observed_at",PresenceWire.wireTime(location.time))

    fun step(location: Location?) {
        val now = SystemClock.elapsedRealtimeNanos()
        if (MemberSearchRuntime.uiVisible || !current() || now < nextTry) return
        if(!prefs.choices(session.account).enabled("server")){close();return}
        try {
            if (location == null || !PresenceWire.freshFix(location.latitude, location.longitude,
                    location.accuracy.toDouble(), now - location.elapsedRealtimeNanos)) {
                MemberSearchRuntime.serverRunning = false
                if (hadPresence) hide()
                return
            }
            val needPublish = now - MemberSearchRuntime.lastPublishNanos >= 30000000000L
            if (needPublish) {
                val state = presence(request("GET","presence"))
                if (!current() || MemberSearchRuntime.uiVisible || !prefs.choices(session.account).enabled("server")) return
                if (!PresenceWire.freshFix(location.latitude, location.longitude, location.accuracy.toDouble(),
                    SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos)) return
                if (!state.canPublish) { MemberSearchRuntime.error = "publication_blocked"; return }
                val renew = state.owned && (state.deadlineNanos ?: 0) > SystemClock.elapsedRealtimeNanos()
                val body = fix(location).put("operation", if (renew) "renew" else "activate")
                    .put("lease_id", if (renew) state.lease else JSONObject.NULL)
                MemberSearchRuntime.lastPublishNanos = SystemClock.elapsedRealtimeNanos()
                val result = presence(request("PUT","presence",body,state.control))
                hadPresence = result.owned
                MemberSearchRuntime.serverRunning = result.owned && (result.deadlineNanos ?: 0) > SystemClock.elapsedRealtimeNanos()
            }
            if (current() && !MemberSearchRuntime.uiVisible && prefs.choices(session.account).enabled("server") &&
                SystemClock.elapsedRealtimeNanos() - MemberSearchRuntime.lastSearchNanos >= 30000000000L) {
                MemberSearchRuntime.lastSearchNanos = SystemClock.elapsedRealtimeNanos()
                val radius = prefs.radius()
                val reply = request("POST","search",fix(location).put("radius_m",radius),max=1048576)
                val json = reply.json
                require(json.get("ok") == true && json.get("schema_version") == 2)
                require(json.getJSONArray("members").length() <= 500)
                runCatching {
                    val people = NearbyAlertResults.parse(json, reply.started, SystemClock.elapsedRealtimeNanos(), radius)
                    if (current() && !MemberSearchRuntime.uiVisible && prefs.choices(session.account).enabled("server")) {
                        val rows = org.json.JSONArray()
                        val members = json.getJSONArray("members")
                        for (i in 0 until members.length()) {
                            val p = members.getJSONObject(i)
                            if (!people.contains(p.optString("peer_id")) || !p.has("member_id")) continue
                            rows.put(JSONObject().put("peerId",p.getString("peer_id")).put("memberId",p.getString("member_id"))
                                .put("name",p.getString("full_name")).put("chapterId",p.getJSONObject("chapter").getString("id"))
                                .put("chapterName",p.getJSONObject("chapter").getString("name")))
                        }
                        runCatching { EncounterJournal.command(context,session.account,"observe",JSONObject().put("people",rows).put("expectedFingerprint",session.fingerprint)) }
                        if (prefs.choices(session.account).notifications) NearbyNotifications.get(context).offer(session, people)
                    }
                }
                // The foreground map loads its own short-lived search context.
                // Only identified encounter summaries are retained in the encrypted journal.
            }
            MemberSearchRuntime.error = null
        } catch (failure: Failure) {
            MemberSearchRuntime.serverRunning = false
            if (failure.status in setOf(401,403)) {
                if (current()) {
                    prefs.block(session)
                    MemberSearchRuntime.failureFingerprint = session.fingerprint
                    MemberSearchRuntime.failureAccount = session.account
                    MemberSearchRuntime.authFailure = if (failure.status == 401) "expired" else "forbidden"
                }
            }
            nextTry = SystemClock.elapsedRealtimeNanos() + failure.retrySeconds * 1000000000L
            MemberSearchRuntime.error = if (failure.status == 429) "rate_limited" else "server_unavailable"
        } catch (_: Exception) {
            MemberSearchRuntime.serverRunning = false
            MemberSearchRuntime.error = "server_unavailable"
            nextTry = SystemClock.elapsedRealtimeNanos() + 30000000000L
        }
    }
    private fun hide() {
        val state = presence(request("GET","presence"))
        if (state.owned) presence(request("DELETE","presence",control=state.control))
        hadPresence = false; MemberSearchRuntime.serverRunning = false
    }
    fun close() {
        val current = SearchSession.read(context)
        if (current?.token == session.token && prefs.choices(session.account).server) return
        try { hide() } catch (_: Exception) { /* Server's maximum 120 s lease remains authoritative. */ }
    }
}
