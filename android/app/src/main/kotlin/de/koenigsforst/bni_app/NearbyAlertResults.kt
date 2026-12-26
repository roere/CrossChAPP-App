package de.koenigsforst.bni_app

import org.json.JSONObject

/** Validate ephemeral background search rows before they may cause an alert. */
internal object NearbyAlertResults {
    fun localPeople(peers: List<*>, choices: SearchChoices): Set<String> = peers.mapNotNull { item ->
        val peer = item as? Map<*, *> ?: return@mapNotNull null
        val statuses = peer["status"] as? Map<*, *> ?: return@mapNotNull null
        val channels = peer["channels"] as? List<*> ?: return@mapNotNull null
        if (!choices.available || !channels.any { it is String && choices.enabled(it) && statuses[it] == "authenticated" }) return@mapNotNull null
        (peer["peerId"] as? String)?.takeIf { it.matches(Regex("[a-f0-9]{64}")) }
    }.take(500).toSet()

    fun parse(json: JSONObject, startedNanos: Long, nowNanos: Long, radius: Int): Set<String> {
        require(nowNanos >= startedNanos && nowNanos - startedNanos <= 10000000000L)
        require(json.keys().asSequence().toSet() == setOf("ok", "schema_version", "generated_at", "radius_m", "search_id", "search_expires_at", "count", "members"))
        require(json.get("ok") == true && json.get("schema_version") == 2 && json.get("radius_m") == radius)
        PresenceWire.opaque(json.getString("search_id"))
        val generated = PresenceWire.utc(json.getString("generated_at"))
        val ttl = PresenceWire.utc(json.getString("search_expires_at")) - generated
        require(ttl in 1L..60000L)
        val rows = json.getJSONArray("members")
        require(rows.length() <= 500 && json.get("count") == rows.length())
        val people = linkedSetOf<String>()
        val ids = mutableSetOf<String>()
        for (i in 0 until rows.length()) {
            val row = rows.getJSONObject(i)
            val fields = setOf("id", "full_name", "chapter", "latitude", "longitude", "accuracy_m", "observed_at", "expires_at")
            require(row.keys().asSequence().toSet() == fields + (if (row.has("peer_id")) setOf("peer_id") else emptySet()) + (if (row.has("member_id")) setOf("member_id") else emptySet()))
            if (row.has("member_id")) require(SearchSession.validAccount(row.getString("member_id")))
            val id = PresenceWire.opaque(row.getString("id")); require(ids.add(id))
            require(row.get("full_name") is String && row.getString("full_name").length in 1..8192)
            val chapter = row.getJSONObject("chapter")
            require(chapter.keys().asSequence().toSet() == setOf("id", "name"))
            require(chapter.get("id") is String && chapter.getString("id").length in 1..128)
            require(chapter.get("name") is String && chapter.getString("name").length in 1..1024)
            val lat = row.get("latitude") as? Number ?: error("invalid_latitude")
            val lon = row.get("longitude") as? Number ?: error("invalid_longitude")
            val accuracy = row.get("accuracy_m") as? Number ?: error("invalid_accuracy")
            require(PresenceWire.freshFix(lat.toDouble(), lon.toDouble(), accuracy.toDouble(), 0))
            val observed = PresenceWire.utc(row.getString("observed_at"))
            val expires = PresenceWire.utc(row.getString("expires_at"))
            require(expires - observed in 1L..120000L && observed <= generated + 10000)
            val peer = if (row.has("peer_id") && !row.isNull("peer_id")) row.getString("peer_id").also {
                require(it.matches(Regex("[a-f0-9]{64}")))
            } else "server:$id"
            // Deadlines are based on request start, exactly as in the foreground client.
            if (startedNanos + minOf(expires - generated, ttl) * 1000000L > nowNanos) people.add(peer)
        }
        return people
    }
}
