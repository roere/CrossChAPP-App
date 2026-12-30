package de.koenigsforst.bni_app

/** Fixed raw readings only. Definitions match the shared V4 schema. */
internal object BetaRawWire {
    val radioStates=listOf("unknown","off","starting","running","permission","disabled","unsupported","retry",
        "waiting","location_off","paused","error","other","waiting_for_network","unavailable")
    fun radioStateCode(status:String):Int = radioStates.indexOf(status).takeIf{it>=0}?:12
    val bounds = mapOf(
        "connection_failed" to listOf(0..3,0..12,0..4095,0..100,0..100),
        "power_sample" to listOf(-1..100,-1..5,-1..15,-1..1,-1..1,-1..1),
        "radio_state" to listOf(0..14,0..1),
        "scan_state" to listOf(0..1,0..1,0..2,0..1,0..12),
        "advertising_state" to listOf(0..1,-1..2,-1..3,0..12),
        "scan_failed" to listOf(0..2147483647),
        "advertising_failed" to listOf(0..2147483647),
        "signal_observed" to listOf(-127..20),
        "location_listener" to listOf(0..2,0..1,0..120000,0..12,0..1),
        "fix_usable" to listOf(0..2,0..120000,-1..10000000,0..1,0..1),
        "fix_inaccurate" to listOf(0..2,0..120000,-1..10000000,0..1,0..1),
        "service_state" to listOf(0..3,0..12),
        "retry_decision" to listOf(0..1,0..120000,0..12),
        "coverage_started" to listOf(0..12),
        "coverage_stopped" to listOf(0..12),
        "recording_gap" to listOf(0..6)
    )
    private val extended = mapOf(
        "upload_rejected" to listOf(0L..599L,0L..8L,1L..5L,1L..80L,1L..3584L),
        "endpoint_refreshed" to listOf(0L..1L,0L..1L,0L..100L,0L..120000L),
        "app_usage_sample" to listOf(0L..3L,-1L..9007199254740991L,-1L..9007199254740991L,-1L..9007199254740991L,-1L..9007199254740991L,-1L..9007199254740991L,-1L..9007199254740991L,-1L..9007199254740991L,-1L..9007199254740991L,-1L..9007199254740991L,-1L..9007199254740991L,-1L..9007199254740991L)
    )
    val states = setOf("app_usage_sample","power_sample","radio_state","scan_state","advertising_state","location_listener","service_state","coverage_started","coverage_stopped","recording_gap")
    fun valid(stage:String,values:List<Number>):Boolean {
        val limits=extended[stage]?:bounds[stage]?.map{it.first.toLong()..it.last.toLong()}?:return false
        return values.size==limits.size && values.indices.all{(values[it] is Int || values[it] is Long) && values[it].toLong() in limits[it]}
    }
    fun signature(stage:String,values:List<Number>):List<Long> = when(stage){
        "scan_state"->values.take(4).map{it.toLong()}
        "advertising_state"->values.take(3).map{it.toLong()}
        "location_listener"->values.filterIndexed{i,_->i!=3}.map{it.toLong()}
        "service_state"->values.take(1).map{it.toLong()}
        else->values.map{it.toLong()}
    }
}
