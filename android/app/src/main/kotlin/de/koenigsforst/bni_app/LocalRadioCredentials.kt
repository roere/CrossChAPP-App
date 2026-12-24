package de.koenigsforst.bni_app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import org.bouncycastle.pkcs.jcajce.JcaPKCS10CertificationRequestBuilder
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.*
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.net.ssl.*

internal data class RadioCredentials(val tls: SSLContext, val certificate: X509Certificate,
    val identity: JSONObject, val card: String)

internal interface RadioCredentialSource {
    fun load():RadioCredentials?
    fun refresh():RadioCredentials
}

/** Platform TLS, pinned issuing CA, Android Keystore private key, account-bound encrypted cache. */
internal class LocalRadioCredentials(private val context: Context, private val session: SearchSession, trustedRoot:X509Certificate?=null) : RadioCredentialSource {
    private val store = KeyStore.getInstance("AndroidKeyStore").also { it.load(null) }
    private val alias = "crosschapp-radio-device-v1-${session.fingerprint}"
    private val file = AtomicFile(File(context.noBackupFilesDir,"local-radio.bin"))
    private val root = trustedRoot ?: context.resources.openRawResource(R.raw.local_radio_ca).use {
        CertificateFactory.getInstance("X.509").generateCertificate(it) as X509Certificate
    }
    private fun cacheKey(): SecretKey {
        (store.getKey("crosschapp-radio-cache",null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance("AES","AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder("crosschapp-radio-cache",KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }
    private fun deviceKey(): PrivateKey {
        (store.getKey(alias,null) as? PrivateKey)?.let { return it }
        // A replaced login cannot keep an earlier login's offline credential.
        store.aliases().toList().filter { it.startsWith("crosschapp-radio-device-") && it != alias }.forEach(store::deleteEntry)
        return KeyPairGenerator.getInstance("EC","AndroidKeyStore").run {
            initialize(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                // Android TLS hashes the handshake itself and asks Keystore to sign that digest.
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_NONE,KeyProperties.DIGEST_SHA256,KeyProperties.DIGEST_SHA384,KeyProperties.DIGEST_SHA512).build())
            generateKeyPair().private
        }
    }
    override fun load(): RadioCredentials? = try {
        val saved=JSONObject(String(MemberVaultCrypto.decrypt(file.readFully(),cacheKey(),session.fingerprint),Charsets.UTF_8))
        create(saved).takeIf { it.certificate.notAfter.time > System.currentTimeMillis() }
    } catch (error: Exception) {
        RadioDiagnostics.event("identity","cache_unavailable",reason=RadioCredentialFailure.reason(error));null
    }

    fun csr():String {
        val key=deviceKey()
        val csr=JcaPKCS10CertificationRequestBuilder(X500Name("CN=CrossChAPP device"),store.getCertificate(alias).publicKey)
            .build(JcaContentSignerBuilder("SHA256withECDSA").build(key)).encoded
        val pem="-----BEGIN CERTIFICATE REQUEST-----\n"+android.util.Base64.encodeToString(csr,android.util.Base64.NO_WRAP)
            .chunked(64).joinToString("\n")+"\n-----END CERTIFICATE REQUEST-----\n"
        return pem
    }
    override fun refresh(): RadioCredentials {
        val pem=credentialStep("csr"){csr()}
        val connection=URL("https://it.roederstein.de/api/bni-app/v1/local-identity").openConnection() as HttpURLConnection
        var phase="http_connect"
        try {
            connection.requestMethod="POST";connection.instanceFollowRedirects=false;connection.useCaches=false
            connection.connectTimeout=5000;connection.readTimeout=5000
            connection.setRequestProperty("Authorization","Bearer ${session.token}")
            connection.setRequestProperty("Content-Type","application/json");connection.setRequestProperty("Accept","application/json")
            val bytes=JSONObject().put("csr",pem).toString().toByteArray(Charsets.UTF_8)
            connection.doOutput=true;connection.setFixedLengthStreamingMode(bytes.size)
            connection.outputStream.use { it.write(bytes) }
            if(connection.responseCode in setOf(401,403)) {
                if(SearchSession.read(context)?.token==session.token) {
                    MemberSearchPrefs(context).block(session)
                    MemberSearchRuntime.failureFingerprint=session.fingerprint;MemberSearchRuntime.failureAccount=session.account
                    MemberSearchRuntime.authFailure=if(connection.responseCode==401) "expired" else "forbidden"
                    file.delete();store.deleteEntry(alias)
                }
            }
            if(connection.responseCode!=200)throw RadioCredentialFailure("http_${connection.responseCode}")
            phase="response_headers"
            require(connection.contentType?.substringBefore(';')?.trim()=="application/json")
            require(connection.getHeaderField("Cache-Control")?.lowercase()?.contains("no-store")==true)
            val output=java.io.ByteArrayOutputStream()
            connection.inputStream.use { input ->
                val buffer=ByteArray(4096)
                while(true){val count=input.read(buffer);if(count<0)break;require(output.size()+count<=16384);output.write(buffer,0,count)}
            }
            phase="response_json"
            val raw=output.toByteArray()
            val json=JSONObject(String(raw,Charsets.UTF_8));require(json.getBoolean("ok") && json.getInt("schema_version")==1)
            val credentials=create(json)
            require(SearchSession.read(context)?.token==session.token && !MemberSearchPrefs(context).blocked(session))
            phase="cache_write"
            val stream=file.startWrite()
            try { stream.write(MemberVaultCrypto.encrypt(json.toString().toByteArray(Charsets.UTF_8),cacheKey(),session.fingerprint));file.finishWrite(stream) }
            catch(error:Exception){file.failWrite(stream);throw error}
            return credentials
        } catch(error:Exception){throw if(error is RadioCredentialFailure)error else RadioCredentialFailure("${phase}_${RadioCredentialFailure.reason(error)}",error)}
        finally { connection.disconnect() }
    }
    internal fun create(json:JSONObject):RadioCredentials {
        val cert=credentialStep("certificate_parse"){CertificateFactory.getInstance("X.509").generateCertificate(json.getString("certificate").byteInputStream()) as X509Certificate}
        credentialStep("certificate_validity"){cert.checkValidity()}
        credentialStep("certificate_signature"){cert.verify(root.publicKey)}
        credentialStep("certificate_key_binding"){require(cert.publicKey.encoded.contentEquals(store.getCertificate(alias)?.publicKey?.encoded))}
        require(cert.basicConstraints<0 && cert.notAfter.time-cert.notBefore.time<=86401000)
        val identity=credentialStep("certificate_identity"){identity(cert)};val card=json.getString("card")
        credentialStep("card_binding"){require(card.toByteArray(Charsets.UTF_8).size<=4096 && sha256(card)==identity.getString("card_sha256"))}
        val privateKey=store.getKey(alias,null) as PrivateKey
        val km=object:X509ExtendedKeyManager(){
            override fun getClientAliases(keyType:String?,issuers:Array<out java.security.Principal>?)=if(keyType=="EC")arrayOf("radio") else null
            override fun getServerAliases(keyType:String?,issuers:Array<out java.security.Principal>?)=getClientAliases(keyType,issuers)
            override fun chooseClientAlias(types:Array<out String>?,issuers:Array<out java.security.Principal>?,socket:java.net.Socket?)=if(types?.contains("EC")==true)"radio" else null
            override fun chooseServerAlias(type:String?,issuers:Array<out java.security.Principal>?,socket:java.net.Socket?)=if(type=="EC")"radio" else null
            override fun chooseEngineClientAlias(types:Array<out String>?,issuers:Array<out java.security.Principal>?,engine:SSLEngine?)=chooseClientAlias(types,issuers,null)
            override fun chooseEngineServerAlias(type:String?,issuers:Array<out java.security.Principal>?,engine:SSLEngine?)=chooseServerAlias(type,issuers,null)
            override fun getCertificateChain(alias:String?)=arrayOf(cert,root)
            override fun getPrivateKey(alias:String?)=privateKey
        }
        val trust=KeyStore.getInstance(KeyStore.getDefaultType()).also { it.load(null);it.setCertificateEntry("root",root) }
        val tm=TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).also { it.init(trust) }
        val tls=credentialStep("tls_init"){SSLContext.getInstance("TLS").also { it.init(arrayOf(km),tm.trustManagers,SecureRandom()) }}
        return RadioCredentials(tls,cert,identity,card)
    }
    companion object {
        fun clear(context:Context) {
            AtomicFile(File(context.noBackupFilesDir,"local-radio.bin")).delete()
            val store=KeyStore.getInstance("AndroidKeyStore").also { it.load(null) }
            store.aliases().toList().filter { it.startsWith("crosschapp-radio-device-") || it=="crosschapp-radio-cache" }.forEach(store::deleteEntry)
        }
        fun sha256(value:String)=MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8)).joinToString(""){"%02x".format(it)}
        fun identity(cert:X509Certificate):JSONObject {
            cert.checkValidity();require(cert.basicConstraints<0)
            val uri=cert.subjectAlternativeNames?.singleOrNull { it[0]==6 && (it[1] as? String)?.startsWith("urn:crosschapp:identity:")==true }?.get(1) as? String ?: error("identity_missing")
            val bytes=android.util.Base64.decode(uri.removePrefix("urn:crosschapp:identity:"),android.util.Base64.URL_SAFE or android.util.Base64.NO_WRAP);require(bytes.size<=4096)
            val json=JSONObject(String(bytes,Charsets.UTF_8));require(json.getInt("v")==1)
            for(field in listOf("peer_id","card_sha256"))require(json.getString(field).matches(Regex("[a-f0-9]{64}")))
            for(field in listOf("name","chapter_name","chapter_id","member_id"))require(json.getString(field).isNotBlank() && json.getString(field).toByteArray().size<=512)
            require(sha256("crosschapp-local-v1\u0000${json.getString("chapter_id")}\u0000${json.getString("member_id")}")==json.getString("peer_id"))
            return json
        }
    }
}

/** Export only fixed stage names / exception classes; never response bodies or exception messages. */
internal class RadioCredentialFailure(val stage:String,cause:Exception?=null):Exception(stage,cause) {
    companion object {
        fun reason(error:Exception):String = if(error is RadioCredentialFailure)error.stage.take(64)
            else error.javaClass.simpleName.replace(Regex("[^A-Za-z0-9_]"),"").take(40)
    }
}
internal inline fun <T> credentialStep(stage:String,block:()->T):T = try{block()}catch(error:Exception){
    throw RadioCredentialFailure(stage+"_"+RadioCredentialFailure.reason(error),error)
}
