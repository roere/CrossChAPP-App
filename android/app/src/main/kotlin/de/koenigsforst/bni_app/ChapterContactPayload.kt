package de.koenigsforst.bni_app

import java.io.ByteArrayOutputStream

/** A bounded batch of the same released fields accepted for a single contact. */
internal data class ChapterContactPayload(val chapterName:String,val mode:String,
    val contacts:List<ContactInsertPayload>) {
    fun encode(thumbnail:(ByteArray)->ByteArray?):ByteArray {
        val output=ByteArrayOutputStream()
        for(contact in contacts) {
            val card=ContactVCard.encode(contact,contact.photo?.let(thumbnail))
            require(output.size()+card.size<=MAX_BYTES)
            output.write(card)
        }
        return output.toByteArray()
    }
    val filename:String get() = chapterName.replace(Regex("[\\p{Cntrl}/\\\\:*?\"<>|]")," ")
        .trim().take(100).ifEmpty{"CrossChAPP-Chapter"}+".vcf"
    companion object {
        const val MAX_BYTES=16*1024*1024
        const val MAX_CONTACTS=2000
        fun read(raw:Map<*,*>):ChapterContactPayload {
            require(raw.keys==setOf("chapterName","mode","contacts"))
            val name=requireNotNull(raw["chapterName"] as? String).trim()
            require(name.isNotEmpty() && name.toByteArray(Charsets.UTF_8).size<=512 && name.none{it.code<32})
            val mode=raw["mode"] as? String;require(mode in setOf("import","save"))
            val values=requireNotNull(raw["contacts"] as? List<*>)
            require(values.isNotEmpty() && values.size<=MAX_CONTACTS)
            var bytes=0L
            val contacts=values.map {
                val contact=ContactInsertPayload.read(requireNotNull(it as? Map<*,*>))
                bytes+=contact.fields.values.sumOf { value->value.toByteArray(Charsets.UTF_8).size.toLong() }+(contact.photo?.size?:0)
                require(bytes<=MAX_BYTES)
                contact
            }
            return ChapterContactPayload(name,requireNotNull(mode),contacts)
        }
    }
}
