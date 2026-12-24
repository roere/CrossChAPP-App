package de.koenigsforst.bni_app

/* Bitchat Android, MIT, Copyright (c) 2025.
 * Package changed; algorithm retained. assets/third_party_licenses/bitchat.txt. */
internal object IngressLinkPolicy {
    data class Link<T : Any>(val relayAddress:String,val transport:T)
    fun <T : Any> resolve(ingressLinkID:String?,relayAddress:String?,links:Map<String,Link<T>>,
        currentTransportForRelay:(String)->T?):Link<T>? {
        val linkID=ingressLinkID?:return null
        val address=relayAddress?:return null
        val link=links[linkID]?:return null
        if(link.relayAddress!=address)return null
        return link.takeIf{currentTransportForRelay(address)===it.transport}
    }
}
