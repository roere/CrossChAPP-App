package de.koenigsforst.bni_app

import android.location.Location
import android.os.*
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x509.*
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import org.bouncycastle.pkcs.jcajce.JcaPKCS10CertificationRequest
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.math.BigInteger
import java.security.KeyFactory
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.spec.PKCS8EncodedKeySpec
import java.util.Date

/** Run concurrently on two isolated emulators. Ephemeral fixture CA is pushed by the runner.
 * No production account, issuer, profile or presence service is contacted. */
@RunWith(AndroidJUnit4::class)
class CommunicationTransportTest {
    @Test fun cachedValidIdentitySurvivesRenewalFailureAndBecomesReady(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val session=SearchSession("instrumentation","b".repeat(64))
        val cached=material("a",session)
        val failed=java.util.concurrent.CountDownLatch(1)
        val exchange=LocalRadioExchange(context){object:RadioCredentialSource {
            override fun load()=cached
            override fun refresh():RadioCredentials {failed.countDown();throw RadioCredentialFailure("http_503")}
        }}
        try {
            exchange.reconcile(session,SearchChoices(bluetooth=true,aware=true))
            assertTrue(failed.await(10,java.util.concurrent.TimeUnit.SECONDS))
            assertTrue(exchange.hasValidCredentials());assertSame(cached,exchange.credentials)
            val deadline=SystemClock.elapsedRealtime()+5000
            while(!RadioDiagnostics.export(emptyMap()).contains("certificate_refresh_failed") && SystemClock.elapsedRealtime()<deadline)Thread.sleep(25)
            assertTrue(RadioDiagnostics.export(emptyMap()).contains("certificate_refresh_failed"))
            assertTrue(RadioDiagnostics.export(emptyMap()).contains("http_503"))
        }finally{exchange.close();RadioDiagnostics.clear()}
    }

    @Test fun conflictingWifiSettingsMigrateAndRemainExclusiveAcrossRestarts() {
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val file=File(context.noBackupFilesDir,"member-search-v1.json")
        val backup=File(file.path+".bak");val pending=File(file.path+".new")
        fun clear(){listOf(file,backup,pending).forEach{it.delete()}}
        clear()
        try {
            val conflict=SearchChoices(server=true,wifi=true,bluetooth=true,lan=true,aware=true,mesh=true,strategy="automatic")
            val direct=SearchChoices(wifi=true,strategy="parallel")
            val other=JSONObject().put("accounts",JSONObject().put("conflict",conflict.json()).put("direct",direct.json()))
                .put("radius",5000).put("blocked","preserved-block")
            // A raw legacy file bypasses the new save validation on purpose.
            file.writeText(other.toString())
            val prefs=MemberSearchPrefs(context)
            assertEquals(conflict.copy(wifi=false),prefs.choices("conflict"))
            val migrated=JSONObject(file.readText())
            assertFalse(migrated.getJSONObject("accounts").getJSONObject("conflict").getBoolean("wifi"))
            assertEquals(5000,migrated.getInt("radius"))
            assertEquals("preserved-block",migrated.getString("blocked"))
            assertEquals(direct,MemberSearchPrefs(context).choices("direct"))
            assertEquals(conflict.copy(wifi=false),MemberSearchPrefs(context).choices("conflict"))
            prefs.save("conflict",conflict)
            assertEquals(conflict.copy(wifi=false),MemberSearchPrefs(context).choices("conflict"))
            prefs.save("conflict",direct)
            assertEquals(direct,MemberSearchPrefs(context).choices("conflict"))
            prefs.save("conflict",SearchChoices())
            assertFalse(MemberSearchPrefs(context).choices("conflict").any)
        }finally{clear()}
    }
    @Test fun savedSettingsRecoverAtomicBackupAndNeverEnableRadiosAfterCorruption() {
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val file=File(context.noBackupFilesDir,"member-search-v1.json")
        val backup=File(file.path+".bak");val pending=File(file.path+".new")
        fun clear(){listOf(file,backup,pending).forEach{it.delete()}}
        clear()
        try {
            val prefs=MemberSearchPrefs(context)
            assertEquals(SearchChoices.fresh(),prefs.choices("new"))
            val off=SearchChoices(wifi=true,available=false,strategy="parallel")
            prefs.save("saved",off)
            file.copyTo(backup);assertTrue(file.delete())
            assertEquals(off,prefs.choices("saved"))
            assertTrue(file.exists());assertFalse(backup.exists())
            file.writeText("broken settings")
            assertFalse(prefs.choices("saved").any)
            clear();pending.writeText("interrupted first save")
            assertFalse(prefs.choices("saved").any)
        }finally{clear()}
    }
    @Test fun threeEmulatedDevicesRelayAcrossBleAndLanAndRecover() {
        val instrumentation=InstrumentationRegistry.getInstrumentation()
        val context=instrumentation.targetContext
        val args=InstrumentationRegistry.getArguments()
        val node=requireNotNull(args.getString("node"));require(node in setOf("a","b","c"))
        val initial=SearchChoices(bluetooth=node!="c",lan=node!="a",mesh=true,
            strategy=args.getString("strategy")?:"parallel")
        val current=java.util.concurrent.atomic.AtomicReference(initial)
        val session=SearchSession("instrumentation","b".repeat(64))
        MemberVault(context).write(JSONObject().put("version",1).put("server","https://it.roederstein.de")
            .put("session",JSONObject().put("account_id",session.account).put("token",session.token)).toString(),emptyList())
        val prefs=MemberSearchPrefs(context);prefs.save(session.account,initial)
        val ownMaterial=material(node,session)
        val exchange=LocalRadioExchange(context){object:RadioCredentialSource {
            override fun load()=ownMaterial
            override fun refresh()=ownMaterial
        }}
        fun peerId(role:String)=LocalRadioCredentials.sha256("crosschapp-local-v1\u000012345\u0000synthetic-$role")
        val command=File(context.filesDir,"hybrid-command.txt")
        val state=File(context.filesDir,"hybrid-state.json")
        command.delete();state.delete()
        MemberSearchRuntime.clearPeers();MemberSearchRuntime.runningFingerprint=session.fingerprint;MemberSearchRuntime.running=true
        lateinit var radios:MemberSearchRadios
        val handler=Handler(Looper.getMainLooper())
        val closed=java.util.concurrent.atomic.AtomicBoolean()
        val tick=object:Runnable {
            override fun run(){
                if(closed.get())return
                exchange.location=Location("synthetic-test").also {
                    it.latitude=50.95;it.longitude=7.12;it.accuracy=10f
                    it.time=System.currentTimeMillis();it.elapsedRealtimeNanos=SystemClock.elapsedRealtimeNanos()
                }
                exchange.reconcile(session,current.get());radios.reconcile(current.get())
                File(context.filesDir,"transport-test-diagnostics.json").writeText(RadioDiagnostics.export(MemberSearchRuntime.snapshot(session)))
                handler.postDelayed(this,1000)
            }
        }
        fun peers()=(MemberSearchRuntime.snapshot(session)["peers"] as? List<*>)?.filterIsInstance<Map<*,*>>()?:emptyList()
        fun authenticated(role:String,channel:String)=peers().any {
            it["peerId"]==peerId(role) && (it["status"] as? Map<*,*>)?.get(channel)=="authenticated"
        }
        fun fresh(role:String,channel:String)=peers().any {
            it["peerId"]==peerId(role) && (it["status"] as? Map<*,*>)?.get(channel)=="authenticated" &&
                it["latitude"] is Double && (it["expiresNanos"] as? Long?:0)>SystemClock.elapsedRealtimeNanos()
        }
        fun await(label:String,timeout:Long=90000,predicate:()->Boolean){
            val deadline=SystemClock.elapsedRealtime()+timeout
            while(!predicate() && SystemClock.elapsedRealtime()<deadline)Thread.sleep(200)
            assertTrue(label,predicate())
        }
        fun mark(phase:String){
            val output=JSONObject().put("node",node).put("phase",phase).put("strategy",initial.strategy)
                .put("localChannels",JSONObject(initial.map())).put("responsiveChannels",org.json.JSONArray(exchange.responsiveChannels().toList()))
                .put("peers",org.json.JSONArray(peers().map{JSONObject(it)})).put("elapsedMillis",SystemClock.elapsedRealtime())
            val temporary=File(state.path+".new");temporary.writeText(output.toString());check(temporary.renameTo(state))
        }
        fun topologyReady()=when(node){
            "b"->fresh("a","bluetooth") && fresh("c","lan")
            "a"->fresh("b","bluetooth") && fresh("c","mesh")
            else->fresh("b","lan") && fresh("a","mesh")
        }
        val remote=if(node=="a")"c" else "a"
        fun assertEndToEnd(){
            if(node=="b")return
            val entries=peers().filter{it["peerId"]==peerId(remote)}
            assertEquals("the distant member appears once",1,entries.size)
            val states=entries.single()["status"] as Map<*,*>
            assertTrue("the distant member is reached only through Mesh",states.filterValues{it=="authenticated"}.keys==setOf("mesh"))
            // This call is the explicit profile selection; discovery never invokes it.
            assertEquals("Synthetic $remote",JSONObject(exchange.profile(peerId(remote))).getString("name"))
        }
        instrumentation.runOnMainSync{radios=MemberSearchRadios(context,exchange);handler.post(tick)}
        try {
            await("mixed BLE/LAN topology authenticates and receives fresh positions"){topologyReady()}
            assertEndToEnd();mark("ready")
            await("runner requests path interruption",120000){command.takeIf{it.exists()}?.readText()?.trim()=="drop"}
            if(node=="b"){
                current.set(initial.copy(lan=false));prefs.save(session.account,current.get())
                await("middle device keeps BLE while closing LAN"){authenticated("a","bluetooth") && !authenticated("c","lan")}
            }else await("the broken Mesh stream is released",60000){!authenticated(remote,"mesh")}
            mark("down")
            await("runner requests path restoration",120000){command.readText().trim()=="recover"}
            if(node=="b"){current.set(initial);prefs.save(session.account,initial)}
            await("mixed topology recovers with unchanged canonical identities",120000){topologyReady()}
            assertEndToEnd();mark("recovered")
            await("runner completes the coordinated test",120000){command.readText().trim()=="finish"}
            mark("complete")
        }finally {
            closed.set(true)
            instrumentation.runOnMainSync{handler.removeCallbacks(tick);radios.close();exchange.close()}
            File(context.filesDir,"transport-test-diagnostics-final.json").writeText(RadioDiagnostics.export(MemberSearchRuntime.snapshot(session)))
            MemberSearchRuntime.clearPeers();MemberSearchRuntime.running=false;MemberVault(context).clear()
        }
    }
    @Test fun automaticSwitchesAuthenticatedTransportAndRetainsTheMember() {
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val session=SearchSession("instrumentation","b".repeat(64))
        val settings=SearchChoices(lan=true,bluetooth=true,strategy="automatic")
        MemberVault(context).write(JSONObject().put("version",1).put("server","https://it.roederstein.de")
            .put("session",JSONObject().put("account_id",session.account).put("token",session.token)).toString(),emptyList())
        MemberSearchPrefs(context).save(session.account,settings)
        val values=listOf("a","b").map{material(it,session)}
        val nodes=values.map{value->LocalRadioExchange(context){object:RadioCredentialSource {
            override fun load()=value
            override fun refresh()=value
        }}}
        val ids=listOf("8000000000000001","8000000000000002")
        nodes.forEachIndexed{index,node->node.reconcile(session,settings);node.node(ids[index])}
        try {
            val credentialDeadline=SystemClock.elapsedRealtime()+10000
            while(nodes.any{it.credentials==null} && SystemClock.elapsedRealtime()<credentialDeadline)Thread.sleep(25)
            assertTrue(nodes.all{it.credentials!=null})
            // 1 delays bytes once both LAN hellos completed; 2 simulates a dead carrier.
            val lanMode=java.util.concurrent.atomic.AtomicInteger(1)
            val releaseDelayed=mutableListOf<()->Unit>()
            fun wire(channel:String) {
                lateinit var outgoing:LocalRadioExchange.Link;lateinit var incoming:LocalRadioExchange.Link
                fun blocked()=channel=="lan" && (lanMode.get()==2 || (lanMode.get()==1 && outgoing.hello && incoming.hello))
                val toClient=java.util.ArrayDeque<ByteArray>();val toServer=java.util.ArrayDeque<ByteArray>()
                fun deliver(pending:java.util.ArrayDeque<ByteArray>,receive:(ByteArray)->Unit,bytes:ByteArray?)=synchronized(pending){
                    if(blocked()){
                        if(lanMode.get()==1 && bytes!=null)pending.add(bytes.copyOf())
                    }else {
                        while(pending.isNotEmpty())receive(pending.removeFirst())
                        if(bytes!=null)receive(bytes)
                    }
                }
                outgoing=requireNotNull(nodes[0].open(channel,ids[0],ids[1],true,{deliver(toServer,incoming.pipe::receive,it)},{}))
                incoming=requireNotNull(nodes[1].open(channel,ids[1],ids[0],false,{deliver(toClient,outgoing.pipe::receive,it)},{}))
                releaseDelayed.add{deliver(toServer,incoming.pipe::receive,null);deliver(toClient,outgoing.pipe::receive,null)}
                outgoing.start();incoming.start()
            }
            fun await(label:String,timeout:Long=15000,predicate:()->Boolean) {
                val deadline=SystemClock.elapsedRealtime()+timeout
                while(!predicate() && SystemClock.elapsedRealtime()<deadline){nodes.forEach{it.reconcile(session,settings)};Thread.sleep(25)}
                assertTrue(label,predicate())
            }
            wire("bluetooth");await("both BLE paths answer"){nodes.all{"bluetooth" in it.responsiveChannels()}}
            wire("lan");await("LAN authenticates but its application responses are interrupted"){
                nodes[0].connected("lan",ids[1]) && nodes[1].connected("lan",ids[0])
            }
            Thread.sleep(500)
            assertTrue("the working BLE path survives an unresponsive preferred candidate",nodes.all{"bluetooth" in it.responsiveChannels()})
            assertTrue(nodes.none{"lan" in it.responsiveChannels()})
            assertEquals("Synthetic b",JSONObject(nodes[0].profile(values[1].identity.getString("peer_id"))).getString("name"))
            lanMode.set(0)
            releaseDelayed.forEach{it()}
            await("LAN answers before BLE is retired",25000){nodes.all{"lan" in it.responsiveChannels()} && nodes.none{"bluetooth" in it.responsiveChannels()}}
            assertFalse(nodes[0].connected("bluetooth",ids[1]));assertFalse(nodes[1].connected("bluetooth",ids[0]))
            assertEquals("Synthetic b",JSONObject(nodes[0].profile(values[1].identity.getString("peer_id"))).getString("name"))
            lanMode.set(2)
            await("a blackholed LAN path releases the fallback within the application deadline",45000){
                !nodes[0].connected("lan",ids[1]) && !nodes[1].connected("lan",ids[0])
            }
            assertFalse("failed preferred path enters cooldown",nodes[0].wants("lan",ids[1]))
            assertTrue("independent BLE fallback is immediately eligible",nodes[0].wants("bluetooth",ids[1]))
            wire("bluetooth");await("both BLE fallbacks answer"){nodes.all{"bluetooth" in it.responsiveChannels()}}
            assertEquals("Synthetic b",JSONObject(nodes[0].profile(values[1].identity.getString("peer_id"))).getString("name"))
        }finally{nodes.forEach{it.close()};MemberSearchRuntime.clearPeers();MemberVault(context).clear()}
    }
    @Test fun threeVirtualEndpointsRelayTheExistingAuthenticatedProtocol() {
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val session=SearchSession("instrumentation","b".repeat(64))
        val settings=SearchChoices(bluetooth=true,mesh=true)
        MemberVault(context).write(JSONObject().put("version",1).put("server","https://it.roederstein.de")
            .put("session",JSONObject().put("account_id",session.account).put("token",session.token)).toString(),emptyList())
        MemberSearchPrefs(context).save(session.account,settings)
        val values=listOf("a","b","c").map{material(it,session)}
        val nodes=values.map{value->LocalRadioExchange(context){object:RadioCredentialSource {
            override fun load()=value
            override fun refresh()=value
        }}}
        val ids=listOf("8000000000000001","8000000000000002","8000000000000003")
        nodes.forEachIndexed{index,node->node.reconcile(session,settings);node.node(ids[index])}
        try {
            val credentialDeadline=SystemClock.elapsedRealtime()+10000
            while(nodes.any{it.credentials==null} && SystemClock.elapsedRealtime()<credentialDeadline)Thread.sleep(25)
            assertTrue(nodes.all{it.credentials!=null})
            fun wire(first:Int,second:Int) {
                lateinit var outgoing:LocalRadioExchange.Link;lateinit var incoming:LocalRadioExchange.Link
                outgoing=requireNotNull(nodes[first].open("bluetooth",ids[first],ids[second],true,
                    {bytes->bytes.asList().chunked(244).forEach{incoming.pipe.receive(it.toByteArray())}},{}))
                incoming=requireNotNull(nodes[second].open("bluetooth",ids[second],ids[first],false,
                    {bytes->bytes.asList().chunked(244).forEach{outgoing.pipe.receive(it.toByteArray())}},{}))
                outgoing.start();incoming.start()
            }
            wire(0,1);wire(1,2)
            val deadline=SystemClock.elapsedRealtime()+90000
            while(!nodes[0].connected("mesh",ids[2]) && SystemClock.elapsedRealtime()<deadline){
                nodes.forEachIndexed{index,node->
                    node.location=Location("synthetic-test").also{it.latitude=50.95+index*0.00001;it.longitude=7.12;it.accuracy=10f;it.time=System.currentTimeMillis();it.elapsedRealtimeNanos=SystemClock.elapsedRealtimeNanos()}
                    node.reconcile(session,settings)
                }
                Thread.sleep(100)
            }
            assertTrue("first and last endpoints establish nested mutual TLS through the middle endpoint",nodes[0].connected("mesh",ids[2]))
            assertFalse("no direct first-to-last link exists",nodes[0].connected("bluetooth",ids[2]))
            assertEquals("Synthetic c",JSONObject(nodes[0].profile(values[2].identity.getString("peer_id"))).getString("name"))
        }finally{nodes.forEach{it.close()};MemberSearchRuntime.clearPeers();MemberVault(context).clear()}
    }
    @Test fun twoVirtualDevicesDiscoverAuthenticateAndLoadProfileOnSelection() {
        val instrumentation=InstrumentationRegistry.getInstrumentation()
        val context=instrumentation.targetContext
        val args=InstrumentationRegistry.getArguments()
        val node=args.getString("node")?:"a"
        require(node in setOf("a","b"))
        val other=if(node=="a")"b" else "a"
        val channels=(args.getString("channels")?:"lan").split(',').toSet()
        val requiredChannels=channels.intersect(setOf("lan","bluetooth","wifi","google")).toMutableSet()
        if("aware" in channels && context.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_WIFI_AWARE))requiredChannels.add("aware")
        val settings=SearchChoices(lan="lan" in channels,bluetooth="bluetooth" in channels,
            aware="aware" in channels,wifi="wifi" in channels,mesh="mesh" in channels,
            google="google" in channels,strategy=args.getString("strategy")?:"parallel")
        val session=SearchSession("instrumentation","b".repeat(64))
        MemberVault(context).write(JSONObject().put("version",1).put("server","https://it.roederstein.de")
            .put("session",JSONObject().put("account_id",session.account).put("token",session.token)).toString(),emptyList())
        MemberSearchPrefs(context).save(session.account,settings)
        val material=material(node,session)
        val testPhotos=args.getString("photos")=="true"
        val photoReads=java.util.concurrent.atomic.AtomicInteger()
        val photoBytes=if(testPhotos){
            val bitmap=android.graphics.Bitmap.createBitmap(128,128,android.graphics.Bitmap.Config.ARGB_8888)
            try{bitmap.eraseColor(android.graphics.Color.BLUE);val out=java.io.ByteArrayOutputStream();bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG,85,out);out.toByteArray()}
            finally{bitmap.recycle()}
        }else null
        val exchange=LocalRadioExchange(context,photoSource={_,_->
            photoReads.incrementAndGet();LocalProfilePhoto("https://example.org/$node.jpg",photoBytes)
        }){object:RadioCredentialSource {
            override fun load()=material
            override fun refresh()=material
        }}
        MemberSearchRuntime.clearPeers();MemberSearchRuntime.runningFingerprint=session.fingerprint;MemberSearchRuntime.running=true
        lateinit var radios:MemberSearchRadios
        val handler=Handler(Looper.getMainLooper())
        var closed=false
        val tick=object:Runnable {
            override fun run(){
                if(closed)return
                exchange.location=Location("synthetic-test").also {
                    it.latitude=50.95;it.longitude=7.12;it.accuracy=10f;it.time=System.currentTimeMillis();it.elapsedRealtimeNanos=SystemClock.elapsedRealtimeNanos()
                }
                exchange.reconcile(session,settings);radios.reconcile(settings)
                File(context.filesDir,"transport-test-diagnostics.json").writeText(RadioDiagnostics.export(MemberSearchRuntime.snapshot(session)))
                handler.postDelayed(this,1000)
            }
        }
        instrumentation.runOnMainSync {radios=MemberSearchRadios(context,exchange);handler.post(tick)}
        val expected=LocalRadioCredentials.sha256("crosschapp-local-v1\u000012345\u0000synthetic-$other")
        try {
            val deadline=SystemClock.elapsedRealtime()+90000
            var positioned=false
            while(SystemClock.elapsedRealtime()<deadline && !positioned){
                val peers=MemberSearchRuntime.snapshot(session)["peers"] as? List<*>?:emptyList<Any>()
                positioned=peers.filterIsInstance<Map<*,*>>().any {
                    val states=it["status"] as? Map<*,*>?:emptyMap<Any,Any>()
                    it["peerId"]==expected && it["latitude"] is Double && (it["expiresNanos"] as? Long?:0)>SystemClock.elapsedRealtimeNanos() &&
                        (settings.strategy!="parallel" || requiredChannels.all{channel->states[channel]=="authenticated"})
                }
                if(!positioned)Thread.sleep(250)
            }
            assertTrue("verified peer receives an actual synthetic fix through the selected transport",positioned)
            val card=JSONObject(exchange.profile(expected))
            assertEquals("Synthetic $other",card.getString("name"))
            if(testPhotos){
                val photo=exchange.photo(expected)
                assertEquals("https://example.org/$other.jpg",photo.url)
                assertTrue(LocalProfilePhotoSource.validImage(requireNotNull(photo.bytes)))
            }else {
                // A contact-only peer must never stall or lose its established link.
                assertNull(exchange.photo(expected).bytes)
            }
            Thread.sleep(1000)
        }finally {
            File(context.filesDir,"transport-test-diagnostics.json").writeText(RadioDiagnostics.export(MemberSearchRuntime.snapshot(session)))
            closed=true
            instrumentation.runOnMainSync {handler.removeCallbacks(tick);radios.close();exchange.close()}
            MemberSearchRuntime.clearPeers();MemberSearchRuntime.running=false;MemberVault(context).clear()
        }
    }
    private fun material(node:String,session:SearchSession):RadioCredentials {
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val ca=CertificateFactory.getInstance("X.509").generateCertificate(File(context.filesDir,"crosschapp-fixture-ca.der").inputStream()) as X509Certificate
        val key=KeyFactory.getInstance("EC").generatePrivate(PKCS8EncodedKeySpec(File(context.filesDir,"crosschapp-fixture-ca.pk8").readBytes()))
        val source=LocalRadioCredentials(context,session,ca)
        val pem=source.csr();val der=android.util.Base64.decode(pem.lines().filter{!it.startsWith("-----")}.joinToString(""),android.util.Base64.DEFAULT)
        val csr=JcaPKCS10CertificationRequest(der)
        val card=JSONObject().put("schema_version",1).put("name","Synthetic $node").put("chapter","Synthetic chapter")
            .put("company",JSONObject.NULL).put("phone",JSONObject.NULL).put("email",JSONObject.NULL).put("website",JSONObject.NULL).toString()
        val identity=JSONObject().put("v",1).put("peer_id",LocalRadioCredentials.sha256("crosschapp-local-v1\u000012345\u0000synthetic-$node"))
            .put("member_id","synthetic-$node").put("chapter_id","12345").put("name","Synthetic $node").put("chapter_name","Synthetic chapter")
            .put("card_sha256",LocalRadioCredentials.sha256(card))
        val uri="urn:crosschapp:identity:"+android.util.Base64.encodeToString(identity.toString().toByteArray(),android.util.Base64.URL_SAFE or android.util.Base64.NO_WRAP or android.util.Base64.NO_PADDING)
        val now=System.currentTimeMillis()
        val certificate=JcaX509CertificateConverter().getCertificate(JcaX509v3CertificateBuilder(X500Name.getInstance(ca.subjectX500Principal.encoded),
            BigInteger(80,java.security.SecureRandom()),Date(now-1000),Date(now+3600000),csr.subject,csr.publicKey)
            .addExtension(Extension.basicConstraints,true,BasicConstraints(false))
            .addExtension(Extension.keyUsage,true,KeyUsage(KeyUsage.digitalSignature))
            .addExtension(Extension.extendedKeyUsage,false,ExtendedKeyUsage(arrayOf(KeyPurposeId.id_kp_serverAuth,KeyPurposeId.id_kp_clientAuth)))
            .addExtension(Extension.subjectAlternativeName,false,GeneralNames(GeneralName(GeneralName.uniformResourceIdentifier,uri)))
            .build(JcaContentSignerBuilder("SHA256withECDSA").build(key)))
        val encoded="-----BEGIN CERTIFICATE-----\n"+android.util.Base64.encodeToString(certificate.encoded,android.util.Base64.NO_WRAP)+"\n-----END CERTIFICATE-----\n"
        return source.create(JSONObject().put("certificate",encoded).put("card",card))
    }
}
