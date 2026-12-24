package de.koenigsforst.bni_app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import org.bouncycastle.util.encoders.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream

/** Small optional portrait attachment; the signed contact card stays unchanged. */
internal data class LocalProfilePhoto(val url:String?=null,val bytes:ByteArray?=null) {
    fun map():Map<String,Any?> = mapOf("url" to url,"bytes" to bytes)
}

internal object ProfilePhotoWire {
    const val MAX_BYTES=8192
    fun response(request:String,value:LocalProfilePhoto):JSONObject = JSONObject()
        .put("type","photo").put("request",request).put("url",value.url?.takeIf{it.toByteArray(Charsets.UTF_8).size<=2048}?:JSONObject.NULL)
        .put("bytes",value.bytes?.takeIf{it.size in 1..MAX_BYTES}?.let(Base64::toBase64String)?:JSONObject.NULL)
    fun read(json:JSONObject,validImage:(ByteArray)->Boolean):LocalProfilePhoto {
        val url=if(json.isNull("url"))null else json.optString("url").takeIf {
            it.toByteArray(Charsets.UTF_8).size<=2048 && !it.any {c->c.code<32 || c.code==127}
        }
        val encoded=if(json.isNull("bytes"))null else json.optString("bytes")
        val bytes=if(encoded==null || encoded.length !in 4..10924)null else runCatching {
            Base64.decode(encoded).takeIf {it.size in 1..MAX_BYTES && validImage(it)}
        }.getOrNull()
        return LocalProfilePhoto(url,bytes)
    }
}

/** Never obtains a foreign portrait by name. Read only the current account's
 * canonical released row and its already encrypted, revision-bound photo cache. */
internal class LocalProfilePhotoSource(private val context:Context) {
    fun read(session:SearchSession,identity:JSONObject):LocalProfilePhoto = synchronized(MemberVault.accessLock) {
        if(SearchSession.read(context)?.token!=session.token)return@synchronized LocalProfilePhoto()
        val vault=MemberVault(context)
        val raw=vault.read()?:return@synchronized LocalProfilePhoto()
        val state=JSONObject(raw)
        if(state.getJSONObject("session").optString("account_id")!=session.account ||
            state.getJSONObject("session").optString("token")!=session.token)return@synchronized LocalProfilePhoto()
        val snapshot=state.optJSONObject("snapshot")?:return@synchronized LocalProfilePhoto()
        val id=identity.getString("member_id")
        val chapter=identity.getString("chapter_id")
        if(snapshot.optString("account_id")!=session.account || snapshot.getJSONObject("chapter").optString("id")!=chapter)return@synchronized LocalProfilePhoto()
        val rows=snapshot.getJSONArray("upserts")
        val row=(0 until rows.length()).map{rows.getJSONObject(it)}.singleOrNull{it.optString("id")==id}
            ?:return@synchronized LocalProfilePhoto()
        val url=if(row.isNull("photo_url"))null else row.optString("photo_url").takeIf{it.isNotBlank()}
        if(url==null)return@synchronized LocalProfilePhoto()
        val key=vault.photoKeys().firstOrNull { key -> runCatching {
            val parts=JSONArray(key)
            parts.length()==6 && parts.getString(0)=="https://it.roederstein.de" &&
                parts.getString(1)==session.account && parts.getString(2)==chapter &&
                parts.getString(3)==id && parts.getString(4)==row.optString("updated_at") && parts.getString(5)==url
        }.getOrDefault(false) }
        val bytes=key?.let(vault::readPhoto)
        LocalProfilePhoto(url,bytes?.let(::thumbnail))
    }
    companion object {
        fun validImage(bytes:ByteArray):Boolean {
            if(bytes.size !in 1..ProfilePhotoWire.MAX_BYTES)return false
            val options=BitmapFactory.Options().also{it.inJustDecodeBounds=true}
            BitmapFactory.decodeByteArray(bytes,0,bytes.size,options)
            if(options.outWidth !in 1..512 || options.outHeight !in 1..512 ||
                options.outMimeType !in setOf("image/jpeg","image/png","image/webp"))return false
            val decoded=BitmapFactory.decodeByteArray(bytes,0,bytes.size)?:return false
            decoded.recycle();return true
        }
        fun thumbnail(bytes:ByteArray):ByteArray? {
            if(bytes.size !in 1..2*1024*1024)return null
            val bounds=BitmapFactory.Options().also{it.inJustDecodeBounds=true}
            BitmapFactory.decodeByteArray(bytes,0,bytes.size,bounds)
            if(bounds.outWidth !in 1..8192 || bounds.outHeight !in 1..8192 || bounds.outWidth.toLong()*bounds.outHeight>16777216)return null
            val options=BitmapFactory.Options().also {
                var sample=1
                while(maxOf(bounds.outWidth,bounds.outHeight)/sample>512)sample*=2
                it.inSampleSize=sample
            }
            val decoded=BitmapFactory.decodeByteArray(bytes,0,bytes.size,options)?:return null
            try {
                for(limit in listOf(256,192,128)) {
                    val ratio=minOf(1.0,limit.toDouble()/maxOf(decoded.width,decoded.height))
                    val width=maxOf(1,(decoded.width*ratio).toInt());val height=maxOf(1,(decoded.height*ratio).toInt())
                    val image=Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888)
                    try {
                        val canvas=Canvas(image);canvas.drawColor(Color.WHITE)
                        canvas.drawBitmap(decoded,null,android.graphics.Rect(0,0,width,height),android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG))
                        for(quality in listOf(85,65,45)) {
                            val output=ByteArrayOutputStream()
                            if(image.compress(Bitmap.CompressFormat.JPEG,quality,output)) {
                                val result=output.toByteArray()
                                if(result.size<=ProfilePhotoWire.MAX_BYTES)return result
                            }
                        }
                    }finally{image.recycle()}
                }
                return null
            }finally{decoded.recycle()}
        }
    }
}
