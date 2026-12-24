package de.koenigsforst.bni_app

import android.content.Context

/** Independent build: no Google Nearby code or binary dependency. */
internal object OptionalRadioTransportFactory {
    @Suppress("UNUSED_PARAMETER")
    fun create(context:Context,exchange:LocalRadioExchange,id:String):OptionalRadioTransport? = null
}
