package de.koenigsforst.bni_app

import android.content.Context

internal object OptionalRadioTransportFactory {
    fun create(context:Context,exchange:LocalRadioExchange,id:String):OptionalRadioTransport? = GoogleRadioTransport(context,exchange,id)
}
