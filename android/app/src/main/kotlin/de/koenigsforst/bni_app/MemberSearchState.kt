package de.koenigsforst.bni_app

import android.content.Context
import android.os.SystemClock
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

internal data class SearchChoices(val server: Boolean = false, val wifi: Boolean = false, val bluetooth: Boolean = false,
    val lan:Boolean=false, val aware:Boolean=false, val mesh:Boolean=false, val google:Boolean=false,
    val available:Boolean=true, val strategy:String="parallel", val notifications:Boolean=false,
    val betaTest:Boolean=false, val betaConsentVersion:String="") {
    /** NAN and P2P may share one radio; existing conflicts keep Aware. */
    fun withoutWifiConflict() = if(wifi && aware)copy(wifi=false) else this
    val local get() = wifi || bluetooth || lan || aware || google
    val any get() = available && (server || local)
    fun enabled(channel:String) = available && when(channel) {
        "server"->server
        "wifi"->wifi;"bluetooth"->bluetooth;"lan"->lan;"aware"->aware;"google"->google;"mesh"->mesh && local;else->false
    }
    fun map(): Map<String, Any> = mapOf("server" to server, "wifi" to wifi, "bluetooth" to bluetooth,
        "lan" to lan,"aware" to aware,"mesh" to mesh,"google" to google,"available" to available,"strategy" to strategy,"notifications" to notifications,"betaTest" to betaTest,"betaConsentVersion" to betaConsentVersion)
    fun json() = JSONObject(map())
    companion object {
        /** Only accounts without a saved choice receive the new defaults. */
        fun fresh() = SearchChoices(bluetooth=true,lan=true,aware=true,mesh=true,strategy="automatic")
        fun forAccount(root:JSONObject?,account:String):SearchChoices {
            if(root==null)return SearchChoices(available=false,betaTest=false)
            val accounts=root.optJSONObject("accounts")
            if(root.has("accounts") && accounts==null)return SearchChoices(available=false,betaTest=false)
            if(accounts==null || !accounts.has(account))return fresh()
            val saved=accounts.optJSONObject(account)?:return SearchChoices(available=false,betaTest=false)
            return parse(saved)
        }
        fun parse(json: JSONObject) = SearchChoices(
            json.opt("server") == true, json.opt("wifi") == true, json.opt("bluetooth") == true,
            json.opt("lan")==true,json.opt("aware")==true,json.opt("mesh")==true,json.opt("google")==true,
            if(json.has("available"))json.opt("available")==true else true,
            if(json.opt("strategy")=="automatic")"automatic" else "parallel",json.opt("notifications")==true,
            json.opt("betaTest")==true && json.optString("betaConsentVersion")==PrivacyAcknowledgement.POLICY_ID,
            json.optString("betaConsentVersion").takeIf{it==PrivacyAcknowledgement.POLICY_ID}?:"").withoutWifiConflict()
    }
}

internal data class SearchSession(val account: String, val token: String) {
    val fingerprint: String get() = MessageDigest.getInstance("SHA-256").digest(token.toByteArray()).joinToString("") { "%02x".format(it) }
    companion object {
        fun read(context: Context): SearchSession? = synchronized(MemberVault.accessLock) {
            try {
                val raw = MemberVault(context).read() ?: return@synchronized null
                val state = JSONObject(raw)
                require(state.getInt("version") == 1 && state.getString("server") == "https://it.roederstein.de")
                val session = state.getJSONObject("session")
                val account = session.getString("account_id")
                val token = session.getString("token")
                require(validAccount(account) && token.matches(Regex("[a-f0-9]{64}")))
                SearchSession(account, token)
            } catch (_: Exception) { null }
        }
        fun validAccount(value: String) = value.matches(Regex("[A-Za-z0-9_-]{1,128}"))
    }
}

/** Choices contain no tokens, coordinates, profile or peer data; excluded from backup. */
internal class MemberSearchPrefs(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "member-search-v1.json"))
    private fun readOrNull(): JSONObject? = try {
        val backup=File(file.baseFile.path+".bak")
        if (!file.baseFile.exists() && !backup.exists()) {
            // An interrupted first save is not evidence that the account is new.
            if(File(file.baseFile.path+".new").exists())null else JSONObject()
        }else {
            require(file.baseFile.length() <= 131072 && backup.length()<=131072)
            JSONObject(String(file.readFully(), Charsets.UTF_8))
        }
    } catch (_: Exception) { null }
    private fun read():JSONObject = readOrNull()?:JSONObject()
    fun choices(account: String): SearchChoices = synchronized(lock) {
        val root=readOrNull()
        val choices=SearchChoices.forAccount(root,account)
        val saved=root?.optJSONObject("accounts")?.optJSONObject(account)
        if(saved?.opt("wifi")==true && saved.opt("aware")==true) {
            // Migrate only this conflict; retain other accounts and all other fields.
            saved.put("wifi",false)
            // Even a full/unwritable disk must not reactivate the conflicting mode.
            runCatching{write(requireNotNull(root))}
        }
        if(choices.betaTest && !PrivacyAcknowledgement.valid(account,root?.optJSONObject("privacyAcknowledgements")?.optJSONObject(account)))
            choices.copy(betaTest=false,betaConsentVersion="") else choices
    }
    fun save(account: String, choices: SearchChoices) = synchronized(lock) {
        require(SearchSession.validAccount(account))
        val json = read()
        require(!choices.betaTest || choices.betaConsentVersion==PrivacyAcknowledgement.POLICY_ID &&
            PrivacyAcknowledgement.valid(account,json.optJSONObject("privacyAcknowledgements")?.optJSONObject(account)))
        val accounts = json.optJSONObject("accounts") ?: JSONObject()
        require(accounts.has(account) || accounts.length() < 100)
        accounts.put(account, choices.withoutWifiConflict().json())
        json.put("accounts", accounts)
        write(json)
    }
    fun privacyAcknowledged(account:String):Boolean = synchronized(lock) {
        require(SearchSession.validAccount(account))
        PrivacyAcknowledgement.valid(account,readOrNull()?.optJSONObject("privacyAcknowledgements")?.optJSONObject(account))
    }
    fun acknowledgePrivacy(account:String,receipt:JSONObject) = synchronized(lock) {
        require(SearchSession.validAccount(account) && PrivacyAcknowledgement.valid(account,receipt))
        require(receipt.length()==7)
        val json=requireNotNull(readOrNull())
        val acknowledgements=json.optJSONObject("privacyAcknowledgements")?:JSONObject()
        require(acknowledgements.has(account)||acknowledgements.length()<100)
        acknowledgements.put(account,receipt);json.put("privacyAcknowledgements",acknowledgements);write(json)
    }
    fun radius(): Int = synchronized(lock) { read().optInt("radius", 1000).takeIf { it in setOf(500,1000,5000) } ?: 1000 }
    fun radius(value: Int) = synchronized(lock) { require(value in setOf(500,1000,5000)); write(read().put("radius", value)) }
    fun blocked(session: SearchSession): Boolean = synchronized(lock) { read().optString("blocked") == session.fingerprint }
    fun block(session: SearchSession) = synchronized(lock) { write(read().put("blocked", session.fingerprint)) }
    private fun write(json: JSONObject) {
        val stream = file.startWrite()
        try { stream.write(json.toString().toByteArray(Charsets.UTF_8)); file.finishWrite(stream) }
        catch (error: Exception) { file.failWrite(stream); throw error }
    }
    companion object { private val lock = Any() }
}

internal object MemberSearchRuntime {
    @Volatile var peerChanged: (() -> Unit)? = null
    @Volatile var uiVisible = false
    @Volatile var lastPublishNanos = 0L
    @Volatile var lastSearchNanos = 0L
    @Volatile var serverRunning = false
    @Volatile var wifiStatus = "off"
    @Volatile var bluetoothStatus = "off"
    @Volatile var lanStatus = "off"
    @Volatile var awareStatus = "off"
    @Volatile var googleStatus = "off"
    @Volatile var meshStatus = "off"
    @Volatile var authFailure: String? = null
    @Volatile var failureFingerprint: String? = null
    @Volatile var failureAccount: String? = null
    @Volatile var runningFingerprint: String? = null
    @Volatile var error: String? = null
    @Volatile var running = false
    private data class Peer(val channels: MutableSet<String>, var seen: Long,
        var identity: JSONObject?=null, val statuses: MutableMap<String,String> = mutableMapOf(),
        val fixes: MutableMap<String,Map<String,Any>> = mutableMapOf(),
        val connected: MutableMap<String,Long> = mutableMapOf(),val owners:MutableMap<String,String> = mutableMapOf())
    private val peers = linkedMapOf<String, Peer>()
    @Synchronized fun seen(id: String, channel: String) {
        if (!id.matches(Regex("[a-f0-9]{16}")) || channel !in setOf("wifi", "bluetooth", "lan", "aware", "google", "mesh")) return
        val now = SystemClock.elapsedRealtime()
        peers.entries.removeAll { now - it.value.seen > 120000 }
        expireFixes()
        val old = peers[id]
        if (old != null) {
            if(old.channels.add(channel))RadioDiagnostics.event(channel,"discovered",id)
            old.seen = now;old.statuses.putIfAbsent(channel,"discovered")
        }else if (peers.size < 100) {
            peers[id] = Peer(mutableSetOf(channel), now,statuses=mutableMapOf(channel to "discovered"))
            RadioDiagnostics.event(channel,"discovered",id)
        }
    }
    @Synchronized fun verified(id:String,channel:String,identity:JSONObject,owner:String="") {
        seen(id,channel);val peer=peers[id]?:return
        require(peer.identity==null || peer.identity!!.getString("peer_id")==identity.getString("peer_id"))
        peer.identity=identity;peer.statuses[channel]="authenticated";peer.connected[channel]=SystemClock.elapsedRealtime();peer.owners[channel]=owner
        peerChanged?.invoke()
    }
    @Synchronized fun position(id:String,channel:String,latitude:Double,longitude:Double,accuracy:Double,observed:String,expiry:Long,owner:String?=null,availabilityStatus:String?=null) {
        val peer=peers[id]?:return
        if(peer.statuses[channel]!="authenticated")return
        if(owner!=null && peer.owners[channel]!=owner)return
        peer.fixes[channel]=buildMap {
            put("latitude",latitude);put("longitude",longitude);put("accuracy",accuracy)
            put("observedAt",observed);put("expiresNanos",expiry)
            ProfileStatusWire.valid(availabilityStatus)?.let {put("availabilityStatus",it)}
        }
    }
    @Synchronized fun stage(id:String,channel:String,status:String) {
        peers[id]?.let { if(it.statuses[channel]!="authenticated")it.statuses[channel]=status }
    }
    @Synchronized fun disconnected(id:String,channel:String,status:String="disconnected",owner:String?=null) {
        peers[id]?.let { if(owner==null || it.owners[channel]==owner){it.statuses[channel]=status;it.fixes.remove(channel);it.owners.remove(channel)} }
    }
    @Synchronized fun clearPeers() { peers.clear();RadioDiagnostics.clear() }
    private fun expireFixes(){val now=SystemClock.elapsedRealtimeNanos();peers.values.forEach {peer->peer.fixes.entries.removeAll{(it.value["expiresNanos"] as Long)<=now}}}
    @Synchronized fun snapshot(session: SearchSession?): Map<String, Any?> {
        val now = SystemClock.elapsedRealtime()
        peers.entries.removeAll { now - it.value.seen > 120000 }
        expireFixes()
        val owned = session != null && runningFingerprint == session.fingerprint
        val failure = if (session != null && failureFingerprint == session.fingerprint && failureAccount == session.account) authFailure else null
        return mapOf("running" to (owned && running), "serverRunning" to (owned && serverRunning), "wifiStatus" to if (owned) wifiStatus else "off",
            "bluetoothStatus" to if (owned) bluetoothStatus else "off", "authFailure" to failure, "error" to if (owned) error else null,
            "lanStatus" to if(owned)lanStatus else "off", "awareStatus" to if(owned)awareStatus else "off",
            "googleStatus" to if(owned)googleStatus else "off", "meshStatus" to if(owned)meshStatus else "off",
            "lastPublishNanos" to lastPublishNanos, "lastSearchNanos" to lastSearchNanos,
            "peers" to if (owned) peers.map { (id,peer) ->
                val fix=peer.fixes.values.filter { (it["expiresNanos"] as Long)>SystemClock.elapsedRealtimeNanos() }.maxByOrNull { it["expiresNanos"] as Long }
                buildMap<String,Any> {
                    put("id",id);put("channels",peer.channels.toList());put("status",peer.statuses.toMap());put("seenAgeMs",now-peer.seen);put("connectionAgeMs",peer.connected.mapValues { now-it.value })
                    peer.identity?.let { identity ->
                        put("peerId",identity.getString("peer_id"));put("memberId",identity.getString("member_id"))
                        put("chapterId",identity.getString("chapter_id"));put("name",identity.getString("name"));put("chapterName",identity.getString("chapter_name"))
                    }
                    if(fix!=null){putAll(fix);put("gpsAgeMs",60000-((fix["expiresNanos"] as Long)-SystemClock.elapsedRealtimeNanos())/1000000)}
                }
            } else emptyList<Map<String,Any>>())
    }
}
