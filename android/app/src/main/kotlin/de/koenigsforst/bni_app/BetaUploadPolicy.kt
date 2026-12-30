package de.koenigsforst.bni_app

import java.text.ParsePosition
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import org.json.JSONObject

/** Protocol scheduling and quota accounting, never local usage statistics. */
internal object BetaUploadPolicy {
    const val CONFIG_VERSION=5
    const val STATE_REPORTS=4
    const val MAX_DEFER_MS=7*86400000L
    fun retryAfterMillis(value:String?,now:Long):Long? {
        val text=value?.trim()?.takeIf{it.length in 1..96}?:return null
        if(text.all{it in '0'..'9'}){
            val seconds=text.toLongOrNull()?:return MAX_DEFER_MS
            return if(seconds>=MAX_DEFER_MS/1000)MAX_DEFER_MS else seconds*1000
        }
        val format=SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss 'GMT'",Locale.US)
        format.timeZone=TimeZone.getTimeZone("GMT");format.isLenient=false
        val position=ParsePosition(0);val date=format.parse(text,position)?:return null
        if(position.index!=text.length)return null
        return (date.time-now).coerceIn(0,MAX_DEFER_MS)
    }
    /** A reset never rotates the diagnostic pseudonym or rewrites frozen requests. */
    fun applyQuotaReset(state:JSONObject,epoch:Long,now:Long):Boolean {
        if(epoch<=0 || epoch>now+300000L || epoch<=state.optLong("quotaResetMs",0))return false
        state.put("quotaResetMs",epoch)
        if(epoch/86400000L!=now/86400000L)return false
        state.put("day",now/86400000L).put("count",0).put("stateReports",0)
        state.remove("stateSlot")
        if(state.optInt("deferStatus")==429)state.remove("uploadNotBefore")
        if(state.optInt("deferStatus")==429)state.remove("deferAttempts")
        return true
    }
    fun canQueue(state:JSONObject,trigger:String):Boolean {
        val total=state.optInt("count")
        return total<20 && if(trigger=="state")state.optInt("stateReports")<STATE_REPORTS
            else trigger !in setOf("error","sample") || total-state.optInt("stateReports")<20-STATE_REPORTS
    }
    fun canFlushState(state:JSONObject,now:Long):Boolean =
        canQueue(state,"state") && state.optLong("stateSlot",Long.MIN_VALUE)!=now/(6*3600000L)
    fun prescribedDelay(status:Int,header:Long?,previousFailures:Int):Long? {
        val prescribed=when{
            status==429->header?:60000L
            status in setOf(401,403)->6*3600000L
            status>=500&&header!=null->header
            else->return null
        }
        val backoff=(30000L shl previousFailures.coerceIn(0,10)).coerceAtMost(6*3600000L)
        return maxOf(prescribed,backoff).coerceAtMost(MAX_DEFER_MS)
    }
}

/** Only status and prescribed delay survive; no response body or exception text. */
internal class BetaUploadFailure(val status:Int,val retryAfterMillis:Long?,val errorCode:Int=0):java.io.IOException()
