package de.koenigsforst.bni_app

/** Persist timestamps only. Person keys remain bounded, ephemeral and local to this process. */
internal data class AlertStamp(val boot: Int, val elapsedMs: Long)
internal class NearbyAlertGate(private val load: () -> AlertStamp?, private val store: (AlertStamp) -> Unit) {
    private var account: String? = null
    private val seen = linkedMapOf<String, Long>()
    private var previousElapsed = 0L

    @Synchronized fun offer(accountId: String, people: Set<String>, now: AlertStamp,
        minimumMs: Long, post: () -> Unit): Boolean {
        require(minimumMs in 60000L..86400000L && now.elapsedMs >= 0)
        require(people.size <= 500 && people.all { it.matches(Regex("[A-Za-z0-9:_-]{1,160}")) })
        if (account != accountId || now.elapsedMs < previousElapsed) { seen.clear(); account = accountId }
        previousElapsed = now.elapsedMs
        val retention = maxOf(600000L, minimumMs)
        seen.entries.removeAll { now.elapsedMs - it.value > retention }
        val newPeople = people.filter { it !in seen }
        people.forEach { seen[it] = now.elapsedMs }
        while (seen.size > 4096) seen.remove(seen.keys.first())
        if (newPeople.isEmpty()) return false
        val last = load()
        if (last != null) {
            // Same boot: wall-clock changes cannot shorten the interval. After reboot,
            // wait at least the full interval since boot. Unknown boot IDs stay conservative.
            val sameBoot = last.boot >= 0 && last.boot == now.boot
            val unknownBoot = last.boot < 0 || now.boot < 0
            val elapsed = if (sameBoot || unknownBoot && now.elapsedMs >= last.elapsedMs)
                now.elapsedMs - last.elapsedMs else now.elapsedMs
            if (elapsed < minimumMs) return false
        }
        // Reserve durably before posting: restart/crash/concurrent channels cannot duplicate.
        try { store(now) } catch (error: Exception) {
            newPeople.forEach { seen.remove(it) }
            throw error
        }
        post()
        return true
    }
}
