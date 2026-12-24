package de.koenigsforst.bni_app

import org.bouncycastle.util.encoders.Base64

/** vCard 3.0 with UTF-8 byte folding and escaped text; no IDs or app credentials. */
internal object ContactVCard {
    private fun escape(value:String)=value.replace("\\","\\\\").replace("\r\n","\n").replace("\r","\n").replace("\n","\\n").replace(";","\\;").replace(",","\\,")
    fun encode(payload:ContactInsertPayload,jpeg:ByteArray?):ByteArray {
        val f=payload.fields
        val lines=mutableListOf("BEGIN:VCARD","VERSION:3.0")
        jpeg?.let{require(it.size<=8192);lines.add("PHOTO;ENCODING=b;TYPE=JPEG:"+Base64.toBase64String(it))}
        lines.add("FN:"+escape(f.getValue("name")))
        for((key,tag) in mapOf("phone" to "TEL;TYPE=WORK,VOICE","email" to "EMAIL;TYPE=WORK","website" to "URL;TYPE=WORK","profileUrl" to "URL;TYPE=PROFILE","notes" to "NOTE"))f[key]?.let{lines.add(tag+":"+escape(it))}
        // Android's structured-field parser peeks past its cached next header and
        // consumes that next property's folded continuation as an address/name.
        // Keep structured properties last and on one bounded physical line.
        // RFC 2425's 75-octet folding is a SHOULD, waived here for interoperability.
        lines.add("N:;"+escape(f.getValue("name"))+";;;")
        f["company"]?.let{lines.add("ORG:"+escape(it))}
        if(listOf("street","city","postalCode","country").any{f[it]!=null})lines.add("ADR;TYPE=WORK:;;"+listOf(f["street"],f["city"],null,f["postalCode"],f["country"]).joinToString(";"){escape(it?:"")})
        lines.add("END:VCARD")
        val result=buildString {
            for(line in lines){
                if(line.startsWith("N:")||line.startsWith("ORG:")||line.startsWith("ADR;")){
                    append(line);append("\r\n");continue
                }
                var length=0
                val iterator=line.codePoints().iterator()
                while(iterator.hasNext()){
                    val text=String(Character.toChars(iterator.nextInt()));val size=text.toByteArray(Charsets.UTF_8).size
                    if(length+size>75){append("\r\n ");length=1}
                    append(text);length+=size
                }
                append("\r\n")
            }
        }.toByteArray(Charsets.UTF_8)
        require(result.size<=1024*1024)
        return result
    }
}
