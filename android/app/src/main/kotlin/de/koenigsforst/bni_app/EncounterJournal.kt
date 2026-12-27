package de.koenigsforst.bni_app

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** Local, account-bound history. Uses the member vault's device-bound key and lock.
 * Commands never fetch a profile; only an explicit profile selection can cache one. */
internal object EncounterJournal {
    private const val DOCUMENT = "encounters.bin"
    fun command(context: Context, account: String, operation: String, arguments: JSONObject): String = synchronized(MemberVault.accessLock) {
        require(SearchSession.validAccount(account))
        val session = SearchSession.read(context)
        // Clear is also needed after logout. Other commands require the exact owner.
        require(operation == "clear" || session?.account == account)
        if (arguments.has("expectedFingerprint")) require(session?.fingerprint == arguments.getString("expectedFingerprint"))
        val vault = MemberVault(context)
        val previous = runCatching { vault.readDocument(DOCUMENT) }.getOrNull()
        val old = previous?.let { runCatching { JSONObject(it) }.getOrNull() }
        // A delayed logout cleanup must never overwrite another account's journal.
        if (operation == "clear" && old != null && old.optString("account") != account) return@synchronized old.toString()
        val state = if (old?.optString("account") == account) old else JSONObject()
            .put("account", account).put("enabled", false).put("retention_days", 10)
            .put("repeat_after_absence_minutes", 10).put("maximum_people", 1000).put("entries", JSONObject())
        apply(state, operation, arguments, System.currentTimeMillis())
        if (state.toString() != previous) vault.writeDocument(DOCUMENT, state.toString())
        // AtomicFile.finishWrite can report some rename/sync failures only to logcat.
        // Never acknowledge a contact unless the actual encrypted file reads back.
        if(operation=="contact")check(vault.readDocument(DOCUMENT)==state.toString())
        state.toString()
    }

    /** Testable bounded journal reducer, shared by foreground and background. */
    fun apply(state: JSONObject, operation: String, args: JSONObject, now: Long) {
        val entries = state.getJSONObject("entries")
        val receipts=state.optJSONObject("contactReceipts")?:JSONObject().also{state.put("contactReceipts",it)}
        receipts.keys().asSequence().toList().forEach { key ->
            val last=receipts.getJSONObject(key).getLong("lastSeen")
            if(last<now-86400000L || last>now+10000L)receipts.remove(key)
        }
        if (operation == "configure") {
            for ((key, maximum) in listOf("retention_days" to 365, "repeat_after_absence_minutes" to 1440, "maximum_people" to 2000)) {
                val n = args.get(key); require(n is Int && n in 1..maximum); state.put(key, n)
            }
            state.put("enabled", args.opt("enabled") == true)
            if (!state.getBoolean("enabled")) entries.keys().asSequence().toList().forEach(entries::remove)
        }
        if (operation == "clear") { state.put("enabled", false); entries.keys().asSequence().toList().forEach(entries::remove);state.put("contactReceipts",JSONObject()) }
        if(operation=="contact") {
            val row=args.getJSONObject("person");val id=row.getString("memberId")
            require(SearchSession.validAccount(id))
            val contactTime=args.optLong("observedAt",now)
            require(contactTime in (now-86400000L)..(now+10000L))
            val old=receipts.optJSONObject(id)
            if(old!=null && contactTime<old.getLong("lastSeen"))return
            val repeat=old==null || contactTime-old.getLong("lastSeen")>=state.getLong("repeat_after_absence_minutes")*60000L
            receipts.put(id,JSONObject().put("metAt",if(repeat)contactTime else old!!.getLong("metAt")).put("lastSeen",contactTime))
            while(receipts.length()>1000){val oldest=receipts.keys().asSequence().minByOrNull{receipts.getJSONObject(it).getLong("lastSeen")}?:break;receipts.remove(oldest)}
            // Only the existing separately granted history receives names/chapter data.
            if(state.optBoolean("enabled"))apply(state,"observe",JSONObject().put("people",JSONArray().put(row)),contactTime)
        }
        val cutoff = now - state.getLong("retention_days") * 86400000L
        entries.keys().asSequence().toList().forEach { key ->
            val last = entries.getJSONObject(key).getLong("lastSeen")
            if (last < cutoff || last > now + 10000L) entries.remove(key)
        }
        if (state.opt("enabled") == true) when (operation) {
            "observe" -> {
                val rows = args.getJSONArray("people"); require(rows.length() <= 1000)
                for (i in 0 until rows.length()) {
                    val row = rows.getJSONObject(i)
                    fun text(key: String, maximum: Int): String? = row.opt(key).let { value ->
                        if (value == null || value === JSONObject.NULL) null else {
                            require(value is String && value.isNotBlank() && value.length <= maximum); value
                        }
                    }
                    val id = text("memberId", 128); val peer = text("peerId", 64)
                    require(id == null || SearchSession.validAccount(id))
                    require(peer == null || peer.matches(Regex("[a-f0-9]{64}")))
                    if (id == null && peer == null) continue
                    val name = text("name", 8192) ?: continue
                    val chapter = text("chapterId", 128) ?: continue
                    val chapterName = text("chapterName", 1024) ?: continue
                    val key = if (id != null) "member:$id" else "peer:$peer"
                    val oldKey = entries.keys().asSequence().firstOrNull { k -> val e = entries.getJSONObject(k)
                        (id != null && e.optString("memberId") == id) || (peer != null && e.optString("peerId") == peer)
                    }
                    val old = oldKey?.let { entries.remove(it) as JSONObject }
                    val repeat = old == null || now - old.getLong("lastSeen") >= state.getLong("repeat_after_absence_minutes") * 60000L
                    val entry = old ?: JSONObject().put("seenAt", 0)
                    entry.put("key", key).put("memberId", id ?: JSONObject.NULL).put("peerId", peer ?: JSONObject.NULL)
                        .put("name", name).put("chapterId", chapter).put("chapterName", chapterName)
                        .put("metAt", if (repeat) now else entry.getLong("metAt"))
                        .put("lastSeen", if (repeat || now - entry.optLong("lastSeen") >= 30000L) now else entry.getLong("lastSeen"))
                    entries.put(key, entry)
                }
            }
            "ack" -> {
                val rows = args.getJSONArray("entries"); require(rows.length() <= 2000)
                for (i in 0 until rows.length()) {
                    val row = rows.getJSONObject(i); val e = entries.optJSONObject(row.getString("key")) ?: continue
                    if (e.getLong("metAt") == row.getLong("metAt")) e.put("seenAt", row.getLong("metAt"))
                }
            }
            "profile" -> {
                val e = entries.optJSONObject(args.getString("key"))
                val profile = args.getJSONObject("profile")
                require(profile.toString().toByteArray().size <= 512 * 1024)
                if (e != null && profile.optString("id") == e.optString("memberId")) e.put("profile", profile)
            }
            "forgetProfile" -> entries.optJSONObject(args.getString("key"))?.remove("profile")
            "read", "configure", "clear", "contact" -> Unit
            else -> error("invalid_encounter_operation")
        }
        while (entries.length() > state.getInt("maximum_people")) {
            val oldest = entries.keys().asSequence().minByOrNull { entries.getJSONObject(it).getLong("lastSeen") } ?: break
            entries.remove(oldest)
        }
        // Contact projections are dispensable; timeline identities are bounded.
        if (state.toString().toByteArray().size > 5 * 1024 * 1024) {
            entries.keys().asSequence().toList().forEach { entries.getJSONObject(it).remove("profile") }
        }
    }

    /** Returns only after the actual encrypted write. No GPS, UI, notification or profile fetch. */
    fun contact(context:Context,session:SearchSession,identity:JSONObject,observedAt:Long=System.currentTimeMillis()) {
        val row=JSONObject().put("memberId",identity.getString("member_id")).put("peerId",identity.getString("peer_id"))
            .put("name",identity.getString("name")).put("chapterId",identity.getString("chapter_id"))
            .put("chapterName",identity.getString("chapter_name"))
        val result=JSONObject(command(context,session.account,"contact",JSONObject().put("person",row).put("observedAt",observedAt).put("expectedFingerprint",session.fingerprint)))
        check(result.getJSONObject("contactReceipts").has(row.getString("memberId")))
    }

    fun local(context: Context, session: SearchSession, peers: List<*>, choices: SearchChoices) {
        if (!choices.available || !choices.local || MemberSearchPrefs(context).blocked(session)) return
        val rows = JSONArray()
        for (raw in peers) {
            val p = raw as? Map<*, *> ?: continue
            val statuses = p["status"] as? Map<*, *> ?: continue
            val channels = p["channels"] as? List<*> ?: continue
            if (!channels.any { it is String && choices.enabled(it) && statuses[it] == "authenticated" }) continue
            val peer = p["peerId"] as? String ?: continue
            val id = p["memberId"] as? String ?: continue
            rows.put(JSONObject().put("peerId", peer).put("memberId", id).put("name", p["name"])
                .put("chapterId", p["chapterId"]).put("chapterName", p["chapterName"]))
        }
        if (rows.length() > 0) runCatching { command(context, session.account, "observe", JSONObject().put("people", rows).put("expectedFingerprint",session.fingerprint)) }
    }
}
