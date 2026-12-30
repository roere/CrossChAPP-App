package de.koenigsforst.bni_app

import android.content.Context
import android.os.Process
import android.os.SystemClock
import android.os.health.SystemHealthManager
import android.os.health.UidHealthStats

/** Platform counters for this UID only. No local attribution, deltas or other-app data. */
internal object AppUsageDiagnostics {
    private var lastSample=Long.MIN_VALUE
    const val MAX_COUNTER=9007199254740991L
    fun counter(value:Long?):Long=if(value!=null && value in 0..MAX_COUNTER)value else -1L
    @Synchronized private fun claim(now:Long):Boolean {
        if(lastSample!=Long.MIN_VALUE && now>=lastSample && now-lastSample<30*60000L)return false
        lastSample=now;return true
    }
    /** Called only by existing opted-in upload work, outside the UI/vault locks. */
    fun sample(context:Context):List<Long>?=if(claim(SystemClock.elapsedRealtime()))read(context)else null
    fun read(context:Context):List<Long> {
        var status=0L
        val stats=try {
            val service=context.getSystemService(SystemHealthManager::class.java)
            if(service==null){status=1L;null}else service.takeMyUidSnapshot()
        }catch(_:SecurityException){status=2L;null}catch(_:Exception){status=3L;null}
        fun measurement(key:Int)=counter(runCatching{stats?.takeIf{it.hasMeasurement(key)}?.getMeasurement(key)}.getOrNull())
        fun timer(key:Int)=counter(runCatching{stats?.takeIf{it.hasTimer(key)}?.getTimerTime(key)}.getOrNull())
        return listOf(status,counter(SystemClock.elapsedRealtime()),counter(Process.getElapsedCpuTime()),
            measurement(UidHealthStats.MEASUREMENT_REALTIME_BATTERY_MS),
            measurement(UidHealthStats.MEASUREMENT_UPTIME_BATTERY_MS),
            measurement(UidHealthStats.MEASUREMENT_USER_CPU_TIME_MS),
            measurement(UidHealthStats.MEASUREMENT_SYSTEM_CPU_TIME_MS),
            measurement(UidHealthStats.MEASUREMENT_WIFI_RUNNING_MS),timer(UidHealthStats.TIMER_WIFI_SCAN),
            measurement(UidHealthStats.MEASUREMENT_BLUETOOTH_POWER_MAMS),
            measurement(UidHealthStats.MEASUREMENT_WIFI_POWER_MAMS),
            measurement(UidHealthStats.MEASUREMENT_MOBILE_POWER_MAMS))
    }
}
