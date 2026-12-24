package de.koenigsforst.bni_app

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ProfilePhotoWireTest {
    private val request="a".repeat(32)
    @Test fun bytesAndRedundantUrlRoundTrip(){
        val data=ByteArray(ProfilePhotoWire.MAX_BYTES){(it%251).toByte()}
        val wire=ProfilePhotoWire.response(request,LocalProfilePhoto("https://example.org/photo.jpg",data))
        assertTrue(wire.toString().toByteArray().size<16384)
        val read=ProfilePhotoWire.read(wire){true}
        assertEquals("https://example.org/photo.jpg",read.url);assertArrayEquals(data,read.bytes)
    }
    @Test fun missingBytesRetainTheUrl(){
        val read=ProfilePhotoWire.read(ProfilePhotoWire.response(request,LocalProfilePhoto("https://example.org/photo.jpg"))){true}
        assertEquals("https://example.org/photo.jpg",read.url);assertNull(read.bytes)
    }
    @Test fun receivedBytesDoNotRequireAUrl(){
        val read=ProfilePhotoWire.read(ProfilePhotoWire.response(request,LocalProfilePhoto(bytes=byteArrayOf(1,2)))){true}
        assertArrayEquals(byteArrayOf(1,2),read.bytes);assertNull(read.url)
    }
    @Test fun oversizedOutboundImagesAreOmitted(){
        val wire=ProfilePhotoWire.response(request,LocalProfilePhoto("https://example.org/photo.jpg",ByteArray(8193)))
        assertTrue(wire.isNull("bytes"));assertFalse(wire.isNull("url"))
    }
    @Test fun malformedOrInvalidImagesPreserveTheFallback(){
        for(value in listOf("!!!!", "A".repeat(10928), "AQID")){
            val read=ProfilePhotoWire.read(JSONObject().put("url","https://example.org/photo.jpg").put("bytes",value)){false}
            assertNull(read.bytes);assertEquals("https://example.org/photo.jpg",read.url)
        }
    }
    @Test fun oversizedUrlCannotOverflowTheExistingTransportFrame(){
        val wire=ProfilePhotoWire.response(request,LocalProfilePhoto("https://example.org/"+"a".repeat(32768),ByteArray(8192)))
        assertTrue(wire.isNull("url"));assertTrue(wire.toString().toByteArray().size<16384)
    }
    @Test fun emptyResponseIsSupported(){
        val read=ProfilePhotoWire.read(ProfilePhotoWire.response(request,LocalProfilePhoto())){true}
        assertNull(read.bytes);assertNull(read.url)
    }
}
