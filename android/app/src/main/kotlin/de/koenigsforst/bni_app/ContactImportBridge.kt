package de.koenigsforst.bni_app

import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.ActivityNotFoundException
import android.os.Handler
import android.os.Looper
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** A narrow, temporary grant for exactly the contact explicitly exported by the user. */
internal object ContactImportIntent {
    fun create(context:Context,payload:ContactInsertPayload):Intent {
        val folder=File(context.cacheDir,"contact-import").also{check(it.isDirectory||it.mkdirs())}
        val oldest=System.currentTimeMillis()-30*60*1000
        folder.listFiles()?.filter{it.lastModified()<oldest}?.forEach{it.delete()}
        folder.listFiles()?.sortedByDescending{it.lastModified()}?.drop(15)?.forEach{it.delete()}
        val jpeg=payload.photo?.let(LocalProfilePhotoSource.Companion::thumbnail)
        val file=File(folder,UUID.randomUUID().toString()+".vcf")
        file.outputStream().use{it.write(ContactVCard.encode(payload,jpeg))}
        val uri=FileProvider.getUriForFile(context,context.packageName+".contact-import",file)
        val app=context.applicationContext
        Handler(Looper.getMainLooper()).postDelayed({
            app.revokeUriPermission(uri,Intent.FLAG_GRANT_READ_URI_PERMISSION)
            file.delete()
        },30*60*1000L)
        return Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri,"text/x-vcard")
            clipData=ClipData.newRawUri("contact",uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }
}

internal object ContactDialIntent {
    fun create(phone:String):Intent {
        val number=phone.trim()
        require(number.isNotEmpty() && number.length<=512 && number.any{it.isDigit()})
        require(number.none{it.code<32 || it.code==127})
        return Intent(Intent.ACTION_DIAL,Uri.fromParts("tel",number,null))
    }
}

internal object ContactMessageIntents {
    fun create(target:ContactMessageTarget):List<Intent> {
        if(target.method=="email") {
            // fromParts encodes mailbox punctuation; it cannot inject mail headers.
            return listOf(Intent(Intent.ACTION_SENDTO,Uri.fromParts("mailto",target.address,null)))
        }
        return target.packages.map { app ->
            Intent(Intent.ACTION_VIEW,Uri.parse(requireNotNull(target.chatUrl))).setPackage(app)
        }
    }
}

internal class ContactImportBridge(private val activity:Activity,messenger:BinaryMessenger) {
    private val channel=MethodChannel(messenger,"de.koenigsforst.bni_app/contacts")
    private val executor=Executors.newSingleThreadExecutor()
    private val handler=Handler(Looper.getMainLooper())
    @Volatile private var closed=false
    init {
        channel.setMethodCallHandler { call,result ->
            if(call.method in setOf("email","whatsapp","signal")){
                try {
                    val session=requireNotNull(SearchSession.read(activity))
                    require(!closed && !activity.isFinishing && !MemberSearchPrefs(activity).blocked(session))
                    val target=ContactMessageTarget.read(call.method,requireNotNull(call.arguments as? Map<*,*>))
                    var opened=false
                    for(intent in ContactMessageIntents.create(target)) {
                        try {activity.startActivity(intent);opened=true;break}
                        catch(_:ActivityNotFoundException){/* Try the alternative WhatsApp client. */}
                    }
                    result.success(opened)
                }catch(_:Exception){result.success(false)}
                return@setMethodCallHandler
            }
            if(call.method=="dial"){
                try {
                    val session=requireNotNull(SearchSession.read(activity))
                    require(!closed && !activity.isFinishing && !MemberSearchPrefs(activity).blocked(session))
                    val raw=requireNotNull(call.arguments as? Map<*,*>)
                    require(raw.keys==setOf("phone"))
                    activity.startActivity(ContactDialIntent.create(requireNotNull(raw["phone"] as? String)))
                    result.success(true)
                }catch(_:Exception){result.success(false)}
                return@setMethodCallHandler
            }
            if(call.method!="insert"){result.notImplemented();return@setMethodCallHandler}
            executor.execute {
                try {
                    val session=requireNotNull(SearchSession.read(activity))
                    require(!MemberSearchPrefs(activity).blocked(session))
                    val intent=ContactImportIntent.create(activity,ContactInsertPayload.read(requireNotNull(call.arguments as? Map<*,*>)))
                    handler.post {
                        if(closed || activity.isFinishing || SearchSession.read(activity)?.token!=session.token || MemberSearchPrefs(activity).blocked(session)){result.success(false);return@post}
                        try {activity.startActivity(intent);result.success(true)}
                        catch(_:Exception){result.success(false)}
                    }
                }catch(_:Exception){handler.post{result.error("contact_import_unavailable",null,null)}}
            }
        }
    }
    fun close(){closed=true;channel.setMethodCallHandler(null);executor.shutdown()}
}
