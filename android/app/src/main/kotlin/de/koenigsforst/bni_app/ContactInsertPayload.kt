package de.koenigsforst.bni_app

/** Export only the explicitly released fields, never session/identity/location data. */
internal data class ContactInsertPayload(val fields:Map<String,String>,val photo:ByteArray?) {
    companion object {
        private val names=setOf("name","company","phone","email","website","profileUrl","street","postalCode","city","country","notes")
        fun read(raw:Map<*,*>):ContactInsertPayload {
            require(raw.keys.all{it in names || it=="photo"})
            val fields=names.mapNotNull { name ->
                val value=raw[name]?:return@mapNotNull null
                require(value is String && value.toByteArray(Charsets.UTF_8).size<=32768)
                require(value.none {it=='\u0000' || (it.code<32 && it!='\n' && it!='\r' && it!='\t')})
                value.trim().takeIf{it.isNotEmpty()}?.let{name to it}
            }.toMap()
            require(!fields["name"].isNullOrBlank())
            val photo=raw["photo"]
            require(photo==null || photo is ByteArray && photo.size<=2*1024*1024)
            return ContactInsertPayload(fields,(photo as? ByteArray)?.copyOf())
        }
    }
}
