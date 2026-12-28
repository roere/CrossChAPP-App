package de.koenigsforst.bni_app

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x509.*
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.operator.jcajce.*
import org.bouncycastle.pkcs.jcajce.JcaPKCS10CertificationRequest
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.util.Date
import java.util.concurrent.*

/** Platform/Keystore interoperability, with an ephemeral synthetic CA. No production session or radio hardware. */
@RunWith(AndroidJUnit4::class)
class RadioKeystoreTest {
    @Test fun diagnosticsOmitContactAndLocationPayloads() {
        RadioDiagnostics.clear();RadioDiagnostics.event("bluetooth","authenticated","800000000000a5db")
        val json=RadioDiagnostics.export(mapOf("token" to "sensitive-token","running" to true,"markers" to listOf(mapOf("peer" to "deadbeef","channels" to listOf("server"),"measurementAgeMs" to 1000,"latitude" to 51.123456,"name" to "private-contact")),"peers" to listOf(mapOf(
            "id" to "800000000000a5db","channels" to listOf("bluetooth"),"status" to mapOf("bluetooth" to "authenticated"),
            "latitude" to 51.123456,"longitude" to 7.987654,"name" to "private-contact","gpsAgeMs" to 2000,"accuracy" to 20))))
        assertFalse(json.contains("sensitive-token"));assertFalse(json.contains("private-contact"))
        assertFalse(json.contains("latitude"));assertFalse(json.contains("longitude"))
        assertTrue(json.contains("measurementAgeMs"));assertTrue(json.contains("gpsAgeMs"));assertTrue(json.contains("authenticated"))
    }
    @Test fun androidKeystoreTls12()=androidKeystoreCsrAndMutualTls("TLSv1.2")
    @Test fun androidKeystoreTls13()=androidKeystoreCsrAndMutualTls("TLSv1.3")
    private fun androidKeystoreCsrAndMutualTls(protocol:String) {
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val caKey=KeyPairGenerator.getInstance("EC").also { it.initialize(256) }.generateKeyPair()
        val now=System.currentTimeMillis();val caName=X500Name("CN=Ephemeral instrumentation CA")
        val signer=JcaContentSignerBuilder("SHA256withECDSA").build(caKey.private)
        val ca=JcaX509CertificateConverter().getCertificate(JcaX509v3CertificateBuilder(caName,BigInteger.ONE,Date(now-60000),Date(now+86400000),caName,caKey.public)
            .addExtension(Extension.basicConstraints,true,BasicConstraints(true))
            .addExtension(Extension.keyUsage,true,KeyUsage(KeyUsage.keyCertSign)).build(signer))
        val source=LocalRadioCredentials(context,SearchSession("instrumentation",List(64){"a"}.joinToString("")),ca)
        val pem=source.csr();val der=android.util.Base64.decode(pem.lines().filter{!it.startsWith("-----")}.joinToString(""),android.util.Base64.DEFAULT)
        val csr=JcaPKCS10CertificationRequest(der)
        assertTrue(csr.isSignatureValid(JcaContentVerifierProviderBuilder().build(csr.publicKey)))
        val card=JSONObject().put("schema_version",1).put("name","Synthetic member").put("chapter","Synthetic chapter")
            .put("company",JSONObject.NULL).put("phone",JSONObject.NULL).put("email",JSONObject.NULL).put("website",JSONObject.NULL).toString()
        val identity=JSONObject().put("v",1).put("peer_id",LocalRadioCredentials.sha256("crosschapp-local-v1\u000012345\u0000synthetic-member"))
            .put("member_id","synthetic-member").put("chapter_id","12345").put("name","Synthetic member").put("chapter_name","Synthetic chapter")
            .put("card_sha256",LocalRadioCredentials.sha256(card))
        val uri="urn:crosschapp:identity:"+android.util.Base64.encodeToString(identity.toString().toByteArray(),android.util.Base64.URL_SAFE or android.util.Base64.NO_WRAP or android.util.Base64.NO_PADDING)
        val leaf=JcaX509CertificateConverter().getCertificate(JcaX509v3CertificateBuilder(caName,BigInteger.TWO,Date(now-1000),Date(now+3600000),csr.subject,csr.publicKey)
            .addExtension(Extension.basicConstraints,true,BasicConstraints(false))
            .addExtension(Extension.keyUsage,true,KeyUsage(KeyUsage.digitalSignature))
            .addExtension(Extension.extendedKeyUsage,false,ExtendedKeyUsage(arrayOf(KeyPurposeId.id_kp_serverAuth,KeyPurposeId.id_kp_clientAuth)))
            .addExtension(Extension.subjectAlternativeName,false,GeneralNames(GeneralName(GeneralName.uniformResourceIdentifier,uri)))
            .build(JcaContentSignerBuilder("SHA256withECDSA").build(caKey.private)))
        val certificate="-----BEGIN CERTIFICATE-----\n"+android.util.Base64.encodeToString(leaf.encoded,android.util.Base64.NO_WRAP)+"\n-----END CERTIFICATE-----\n"
        val material=source.create(JSONObject().put("certificate",certificate).put("card",card))
        val ready=CountDownLatch(2);val packets=LinkedBlockingQueue<String>()
        val clientEngine=material.tls.createSSLEngine().also { it.useClientMode=true;it.enabledProtocols=arrayOf(protocol) }
        val serverEngine=material.tls.createSSLEngine().also { it.useClientMode=false;it.needClientAuth=true;it.enabledProtocols=arrayOf(protocol) }
        lateinit var client:RadioTlsPipe;lateinit var server:RadioTlsPipe
        client=RadioTlsPipe(clientEngine,{ bytes->bytes.asList().chunked(244).forEach { server.receive(it.toByteArray()) } },{ready.countDown()},{packets.offer(String(it))},{})
        server=RadioTlsPipe(serverEngine,{ bytes->bytes.asList().chunked(244).forEach { client.receive(it.toByteArray()) } },{ready.countDown()},{packets.offer(String(it))},{})
        val first=Thread{client.run()};val second=Thread{server.run()};first.start();second.start()
        try {
            val completed=ready.await(20,TimeUnit.SECONDS)
            assertTrue("Android Keystore mutual TLS completes: client=${client.diagnostic()}, server=${server.diagnostic()}",completed)
            client.send("profile-request".toByteArray());server.send("real-fix-response".toByteArray())
            assertEquals(setOf("profile-request","real-fix-response"),setOf(packets.poll(5,TimeUnit.SECONDS),packets.poll(5,TimeUnit.SECONDS)))
        }finally{client.close();server.close();first.join(2000);second.join(2000)}
    }
}
