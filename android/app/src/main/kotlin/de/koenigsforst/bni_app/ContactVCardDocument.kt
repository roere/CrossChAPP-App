package de.koenigsforst.bni_app

/** Bounded contact document, only handed to the explicit system save picker. */
internal object ContactVCardDocument {
    fun read(raw:Map<*,*>):ByteArray {
        require(raw.keys==setOf("document"))
        val value=requireNotNull(raw["document"] as? String)
        require(value.startsWith("BEGIN:VCARD\r\nVERSION:3.0\r\n") && value.endsWith("END:VCARD\r\n"))
        require(!value.contains('\u0000'))
        val bytes=value.toByteArray(Charsets.UTF_8)
        require(bytes.size<=1024*1024)
        return bytes
    }
}
