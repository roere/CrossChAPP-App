package de.koenigsforst.bni_app

import android.Manifest
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.os.SystemClock
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds.*
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream

class ContactImportPlatformTest {
    private val instrumentation=InstrumentationRegistry.getInstrumentation()
    private val context=instrumentation.targetContext
    private val automation get()=instrumentation.uiAutomation
    private fun photo():ByteArray {
        val image=Bitmap.createBitmap(64,64,Bitmap.Config.ARGB_8888)
        return try {image.eraseColor(Color.BLUE);ByteArrayOutputStream().also{image.compress(Bitmap.CompressFormat.JPEG,90,it)}.toByteArray()}finally{image.recycle()}
    }
    private fun payload(name:String)=ContactInsertPayload.read(mapOf("name" to name,"company" to "Synthetic Company","phone" to "+49 123 4567","email" to "synthetic@example.org","website" to "https://example.org","profileUrl" to "https://example.org/profile","street" to "Synthetic Street 1","postalCode" to "12345","city" to "Teststadt","country" to "DE","notes" to "Synthetic released note","photo" to photo()))
    @Test fun sharingGrantsOnlyTheCompleteVcardWithoutCreatingContacts(){
        val name="CrossChAPP Share Test 20261226"
        val document=ContactVCard.encode(payload(name),null)
        assertTrue(ids(name).isEmpty())
        val intent=ContactImportIntent.createDocument(context,document,true)
        assertEquals(Intent.ACTION_SEND,intent.action)
        assertEquals("text/x-vcard",intent.type)
        val uri=requireNotNull(intent.getParcelableExtra(Intent.EXTRA_STREAM,android.net.Uri::class.java))
        assertEquals(context.packageName+".contact-import",uri.authority)
        assertEquals(uri,intent.clipData!!.getItemAt(0).uri)
        assertTrue(intent.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION !=0)
        assertEquals(0,intent.flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        assertArrayEquals(document,context.contentResolver.openInputStream(uri)!!.use{it.readBytes()})
        assertTrue(ids(name).isEmpty())
        val chooser=Intent.createChooser(intent,null)
        assertEquals(Intent.ACTION_CHOOSER,chooser.action)
        assertTrue(chooser.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION !=0)
        assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(Manifest.permission.READ_CONTACTS))
        assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(Manifest.permission.WRITE_CONTACTS))
    }
    @Test fun intentContainsReleasedStructuredFieldsAndBoundedPhotoWithoutPermissions(){
        val intent=ContactImportIntent.create(context,payload("Synthetic Contact"))
        assertEquals(Intent.ACTION_VIEW,intent.action);assertEquals("text/x-vcard",intent.type)
        assertEquals(context.packageName+".contact-import",intent.data!!.authority)
        assertTrue(intent.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION !=0)
        val text=context.contentResolver.openInputStream(intent.data!!)!!.use{String(it.readBytes(),Charsets.UTF_8)}.replace("\r\n ","")
        assertTrue(text.contains("FN:Synthetic Contact\r\n"))
        assertTrue(text.contains("EMAIL;TYPE=WORK:synthetic@example.org"))
        assertTrue(text.contains("PHOTO;ENCODING=b;TYPE=JPEG:"))
        assertTrue(text.contains("ADR;TYPE=WORK:;;Synthetic Street 1;Teststadt;;12345;DE"))
        assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(Manifest.permission.READ_CONTACTS))
        assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(Manifest.permission.WRITE_CONTACTS))
    }
    @Test fun invalidPhotoDoesNotBlockTheContactImport(){
        val intent=ContactImportIntent.create(context,ContactInsertPayload.read(mapOf("name" to "Name only","photo" to byteArrayOf(1,2,3))))
        val text=context.contentResolver.openInputStream(intent.data!!)!!.use{String(it.readBytes(),Charsets.UTF_8)}
        assertFalse(text.contains("PHOTO;"));assertTrue(text.contains("FN:Name only"))
    }
    private fun <T> provider(action:()->T):T {
        automation.adoptShellPermissionIdentity(Manifest.permission.READ_CONTACTS,Manifest.permission.WRITE_CONTACTS)
        return try{action()}finally{automation.dropShellPermissionIdentity()}
    }
    private fun ids(name:String):List<Long> = provider {
        context.contentResolver.query(ContactsContract.Contacts.CONTENT_URI,arrayOf(ContactsContract.Contacts._ID),ContactsContract.Contacts.DISPLAY_NAME+"=?",arrayOf(name),null)!!.use{cursor->buildList{while(cursor.moveToNext())add(cursor.getLong(0))}}
    }
    private fun click(vararg labels:String,activate:Boolean=true):Boolean {
        fun walk(node:AccessibilityNodeInfo?):Boolean {
            if(node==null)return false
            if(labels.any{it.equals(node.text?.toString(),true)||it.equals(node.contentDescription?.toString(),true)}) {
                if(!activate)return true
                var target:AccessibilityNodeInfo?=node
                while(target!=null){if(target.isClickable && target.performAction(AccessibilityNodeInfo.ACTION_CLICK))return true;target=target.parent}
            }
            for(i in 0 until node.childCount)if(walk(node.getChild(i)))return true
            return false
        }
        return walk(automation.rootInActiveWindow)
    }
    private fun waitFor(message:String,condition:()->Boolean){
        val deadline=SystemClock.elapsedRealtime()+20000
        while(SystemClock.elapsedRealtime()<deadline){if(condition())return;SystemClock.sleep(250)}
        fail(message)
    }
    private fun launch(name:String){
        assertTrue("Only a previously absent synthetic contact is used",ids(name).isEmpty())
        context.startActivity(ContactImportIntent.create(context,payload(name)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
    private fun back(){
        automation.injectInputEvent(KeyEvent(KeyEvent.ACTION_DOWN,KeyEvent.KEYCODE_BACK),true)
        automation.injectInputEvent(KeyEvent(KeyEvent.ACTION_UP,KeyEvent.KEYCODE_BACK),true)
    }
    @Test fun systemImporterSavesContactWithPhotoAndReleasedFields(){
        val name="CrossChAPP Import Test 20261223 Save"
        launch(name)
        try {
            var saveRequested=false
            waitFor("System importer writes the synthetic contact"){
                if(!saveRequested){
                    click("Device only","Nur auf dem Gerät","Device","Gerät")
                    saveRequested=click("Import","Importieren","Save","Speichern","Save contact","Kontakt speichern")
                }
                ids(name).isNotEmpty()
            }
            val id=ids(name).single()
            provider {
                val rows=mutableMapOf<String,MutableList<String>>()
                var savedPhoto:ByteArray?=null
                context.contentResolver.query(ContactsContract.Data.CONTENT_URI,null,ContactsContract.Data.CONTACT_ID+"=?",arrayOf(id.toString()),null)!!.use { cursor->
                    while(cursor.moveToNext()) {
                        val mime=cursor.getString(cursor.getColumnIndexOrThrow(ContactsContract.Data.MIMETYPE))
                        if(mime==Photo.CONTENT_ITEM_TYPE)savedPhoto=cursor.getBlob(cursor.getColumnIndexOrThrow(Photo.PHOTO))
                        else rows.getOrPut(mime){mutableListOf()}.add(cursor.getString(cursor.getColumnIndexOrThrow(ContactsContract.Data.DATA1))?:"")
                        if(mime==StructuredPostal.CONTENT_ITEM_TYPE){
                            assertEquals("Synthetic Street 1",cursor.getString(cursor.getColumnIndexOrThrow(StructuredPostal.STREET)))
                            assertEquals("Teststadt",cursor.getString(cursor.getColumnIndexOrThrow(StructuredPostal.CITY)))
                            assertEquals("12345",cursor.getString(cursor.getColumnIndexOrThrow(StructuredPostal.POSTCODE)))
                            assertEquals("DE",cursor.getString(cursor.getColumnIndexOrThrow(StructuredPostal.COUNTRY)))
                        }
                    }
                }
                assertTrue(rows[Phone.CONTENT_ITEM_TYPE].orEmpty().any{it.filter{c->c.isDigit()||c=='+'}=="+491234567"})
                assertTrue(rows[Email.CONTENT_ITEM_TYPE].orEmpty().contains("synthetic@example.org"))
                assertTrue(rows[Organization.CONTENT_ITEM_TYPE].orEmpty().contains("Synthetic Company"))
                assertTrue(rows[Website.CONTENT_ITEM_TYPE].orEmpty().containsAll(listOf("https://example.org","https://example.org/profile")))
                assertTrue(rows[StructuredPostal.CONTENT_ITEM_TYPE].orEmpty().any{it.contains("Teststadt")})
                assertTrue(rows[Note.CONTENT_ITEM_TYPE].orEmpty().contains("Synthetic released note"))
                val bytes=requireNotNull(savedPhoto){"Contacts importer must keep the actual photo"}
                val bitmap=requireNotNull(BitmapFactory.decodeByteArray(bytes,0,bytes.size))
                try{val pixel=bitmap.getPixel(bitmap.width/2,bitmap.height/2);assertTrue(Color.blue(pixel)>Color.red(pixel)+60)}finally{bitmap.recycle()}
            }
        }finally {
            back()
            for(id in ids(name))provider{context.contentResolver.delete(ContentUris.withAppendedId(ContactsContract.Contacts.CONTENT_URI,id),null,null)}
            waitFor("Synthetic test contact removed"){ids(name).isEmpty()}
        }
    }
    @Test fun preparingContactImportDoesNotCreateAContact(){
        val name="CrossChAPP Import Test 20261223 Not Started"
        assertTrue(ids(name).isEmpty())
        ContactImportIntent.create(context,payload(name))
        assertTrue(ids(name).isEmpty())
    }
    @Test fun systemImporterSavesAllChapterContactsFromOneFile(){
        val names=listOf("CrossChAPP Batch Test 20261225 Alex","CrossChAPP Batch Test 20261225 Kim")
        assertTrue(names.all{ids(it).isEmpty()})
        // Distinct contact details keep Android's unrelated duplicate aggregation out of this check.
        val batch=ChapterContactPayload("Synthetic Chapter","import",names.mapIndexed{index,name->
            val contact=payload(name)
            contact.copy(fields=contact.fields+mapOf("phone" to "+49 123 100${index+1}","email" to "batch-$index@example.org"))
        })
        val document=batch.encode(LocalProfilePhotoSource.Companion::thumbnail)
        context.startActivity(ContactImportIntent.createDocument(context,document).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        try {
            waitFor("System importer writes every chapter contact") {
                click("Device only","Nur auf dem Gerät","Device","Gerät")
                click("Import all vCard files","Alle vCard-Dateien importieren")
                click("Import","Importieren","Save","Speichern","OK")
                names.all{ids(it).size==1}
            }
        } finally {
            back()
            for(name in names)for(id in ids(name))provider{context.contentResolver.delete(ContentUris.withAppendedId(ContactsContract.Contacts.CONTENT_URI,id),null,null)}
            waitFor("Synthetic batch contacts removed"){names.all{ids(it).isEmpty()}}
        }
    }
    @Test fun phoneActionOnlyOpensDialerAndNeedsNoCallPermission(){
        val intent=ContactDialIntent.create(" +49 (123) 4567 ")
        assertEquals(Intent.ACTION_DIAL,intent.action)
        assertEquals("tel",intent.data!!.scheme)
        assertEquals("+49 (123) 4567",intent.data!!.schemeSpecificPart)
        assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(Manifest.permission.CALL_PHONE))
        for(invalid in listOf("","not a number","123\n456")){
            try{ContactDialIntent.create(invalid);fail("Invalid dial payload accepted")}catch(_:IllegalArgumentException){}
        }
    }
    @Test fun systemImporterReadsTheUtf8QrVcard() {
        val name="María Röderstein"
        assertTrue("Only a previously absent synthetic contact is used",ids(name).isEmpty())
        val document=ContactVCardDocument.read(mapOf("document" to "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:María Röderstein\r\nTEL;TYPE=WORK,VOICE:+34910000001\r\nEMAIL;TYPE=INTERNET,WORK:maria@example.org\r\nURL;TYPE=WORK:https://example.org/\r\nURL;TYPE=PROFILE:https://example.org/maria\r\nPHOTO;VALUE=uri:https://example.org/maria.jpg\r\nCATEGORIES:Diseño\r\nNOTE:Un café\\nSegunda línea 😀\r\nGEO:36.72;-4.42\r\nN:Röderstein;María;;;\r\nORG:Diseño\\; Café\\, SL\r\nADR;TYPE=WORK:;;Calle del Café 1;Málaga;;29001;ES\r\nEND:VCARD\r\n"))
        context.startActivity(ContactImportIntent.createDocument(context,document).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        try {
            waitFor("System importer writes UTF-8 QR contact") {
                click("Device only","Nur auf dem Gerät","Device","Gerät")
                click("Import","Importieren","Save","Speichern","OK")
                ids(name).size==1
            }
            val contactId=ids(name).single()
            provider {
                val found=mutableMapOf<String,MutableList<String>>()
                context.contentResolver.query(ContactsContract.Data.CONTENT_URI,null,ContactsContract.Data.CONTACT_ID+"=?",arrayOf(contactId.toString()),null)!!.use { cursor->
                    while(cursor.moveToNext()) {
                        val mime=cursor.getString(cursor.getColumnIndexOrThrow(ContactsContract.Data.MIMETYPE))
                        found.getOrPut(mime){mutableListOf()}.add(cursor.getString(cursor.getColumnIndexOrThrow(ContactsContract.Data.DATA1))?:"")
                    }
                }
                assertTrue(found[Email.CONTENT_ITEM_TYPE].orEmpty().contains("maria@example.org"))
                assertTrue(found[Organization.CONTENT_ITEM_TYPE].orEmpty().contains("Diseño; Café, SL"))
                assertTrue(found[StructuredPostal.CONTENT_ITEM_TYPE].orEmpty().any{it.contains("Málaga")})
                assertTrue(found[Note.CONTENT_ITEM_TYPE].orEmpty().contains("Un café\nSegunda línea 😀"))
            }
        }finally {
            back()
            for(id in ids(name))provider{context.contentResolver.delete(ContentUris.withAppendedId(ContactsContract.Contacts.CONTENT_URI,id),null,null)}
            waitFor("Synthetic QR contact removed"){ids(name).isEmpty()}
        }
    }

}
