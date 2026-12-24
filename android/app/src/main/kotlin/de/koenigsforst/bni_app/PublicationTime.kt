package de.koenigsforst.bni_app

import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** Publication time belongs to the APK, never the phone's installation date. */
internal object PublicationTime {
    private fun formatter() = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.ROOT).apply {
        timeZone = TimeZone.getTimeZone("UTC"); isLenient = false
    }
    fun parse(value: String): Long {
        require(Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z").matches(value))
        val date = requireNotNull(formatter().parse(value))
        require(formatter().format(date) == value)
        return date.time
    }
    fun format(millis: Long): String = formatter().format(Date(millis))
}
