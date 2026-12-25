package de.koenigsforst.bni_app

/** Fixed destinations only; no arbitrary links, headers, text, or send actions. */
internal data class ContactMessageTarget(val method:String,val address:String) {
    val packages:List<String> get() = when(method) {
        "whatsapp" -> listOf("com.whatsapp","com.whatsapp.w4b")
        "signal" -> listOf("org.thoughtcrime.securesms")
        else -> emptyList()
    }
    val chatUrl:String? get() = when(method) {
        "whatsapp" -> "https://wa.me/"+address.removePrefix("+")
        "signal" -> "https://signal.me/#p/"+address
        else -> null
    }
    companion object {
        fun read(method:String,args:Map<*,*>):ContactMessageTarget {
            require(method in setOf("email","whatsapp","signal"))
            val key=if(method=="email") "email" else "phone"
            require(args.keys==setOf(key))
            val raw=requireNotNull(args[key] as? String)
            require(raw.none{it.code<32 || it.code==127})
            val address=raw.trim()
            if(method=="email") {
                require(address.length<=254 && Regex("^[^@\\s<>,;:]+@[^@\\s<>,;:]+$").matches(address))
            } else {
                require(Regex("^\\+[1-9][0-9]{5,14}$").matches(address))
            }
            return ContactMessageTarget(method,address)
        }
    }
}
