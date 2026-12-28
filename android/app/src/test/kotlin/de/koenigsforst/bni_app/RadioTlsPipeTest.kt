package de.koenigsforst.bni_app

import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x509.*
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import org.junit.Assert.*
import org.junit.Test
import java.math.BigInteger
import java.nio.ByteBuffer
import java.security.*
import java.security.cert.X509Certificate
import java.util.Date
import java.util.concurrent.*
import javax.net.ssl.*

class RadioTlsPipeTest {
    private class CountingEngine(private val base:SSLEngine,private val finishOnEmptyWrap:Boolean=false):SSLEngine() {
        val wraps=java.util.concurrent.atomic.AtomicInteger()
        private var emptyWrapFinished=false
        override fun beginHandshake()=base.beginHandshake()
        override fun getHandshakeStatus()=if(finishOnEmptyWrap && !emptyWrapFinished && base.handshakeStatus==SSLEngineResult.HandshakeStatus.NOT_HANDSHAKING)
            SSLEngineResult.HandshakeStatus.NEED_WRAP else base.handshakeStatus
        override fun wrap(srcs:Array<out ByteBuffer>,offset:Int,length:Int,dst:ByteBuffer):SSLEngineResult {
            wraps.incrementAndGet();val result=base.wrap(srcs,offset,length,dst)
            if(finishOnEmptyWrap && result.bytesConsumed()==0 && result.bytesProduced()==0 && base.handshakeStatus==SSLEngineResult.HandshakeStatus.NOT_HANDSHAKING)emptyWrapFinished=true
            return result
        }
        override fun unwrap(src:ByteBuffer,dsts:Array<out ByteBuffer>,offset:Int,length:Int)=base.unwrap(src,dsts,offset,length)
        override fun getDelegatedTask():Runnable?=base.delegatedTask
        override fun closeInbound()=base.closeInbound();override fun closeOutbound()=base.closeOutbound()
        override fun isInboundDone()=base.isInboundDone;override fun isOutboundDone()=base.isOutboundDone
        override fun getSupportedCipherSuites()=base.supportedCipherSuites
        override fun getEnabledCipherSuites()=base.enabledCipherSuites
        override fun setEnabledCipherSuites(value:Array<out String>){base.enabledCipherSuites=value}
        override fun getSupportedProtocols()=base.supportedProtocols
        override fun getEnabledProtocols()=base.enabledProtocols
        override fun setEnabledProtocols(value:Array<out String>){base.enabledProtocols=value}
        override fun getSession()=base.session
        override fun getUseClientMode()=base.useClientMode;override fun setUseClientMode(value:Boolean){base.useClientMode=value}
        override fun getNeedClientAuth()=base.needClientAuth;override fun setNeedClientAuth(value:Boolean){base.needClientAuth=value}
        override fun getWantClientAuth()=base.wantClientAuth;override fun setWantClientAuth(value:Boolean){base.wantClientAuth=value}
        override fun getEnableSessionCreation()=base.enableSessionCreation;override fun setEnableSessionCreation(value:Boolean){base.enableSessionCreation=value}
    }
    @Test fun anIdleAuthenticatedConnectionDoesNotPollAndWakesForOutputAndClose() {
        val ready=CountDownLatch(2);val received=LinkedBlockingQueue<String>()
        val a=CountingEngine(context().createSSLEngine().also{it.useClientMode=true;it.enabledProtocols=arrayOf("TLSv1.3")})
        val b=CountingEngine(context().createSSLEngine().also{it.useClientMode=false;it.needClientAuth=true;it.enabledProtocols=arrayOf("TLSv1.3")})
        lateinit var client:RadioTlsPipe;lateinit var server:RadioTlsPipe
        client=RadioTlsPipe(a,{server.receive(it)},{ready.countDown()},{received.offer("client:"+String(it))},{})
        server=RadioTlsPipe(b,{client.receive(it)},{ready.countDown()},{received.offer("server:"+String(it))},{})
        val one=Thread{client.run()};val two=Thread{server.run()};one.start();two.start()
        try {
            assertTrue(ready.await(10,TimeUnit.SECONDS))
            client.send("warmup".toByteArray());server.send("ready".toByteArray())
            assertEquals(setOf("server:warmup","client:ready"),setOf(received.poll(2,TimeUnit.SECONDS),received.poll(2,TimeUnit.SECONDS)))
            Thread.sleep(100);val first=a.wraps.get();val second=b.wraps.get();Thread.sleep(300)
            assertTrue("client must not run a 50 ms idle loop",a.wraps.get()-first<=1)
            assertTrue("server must not run a 50 ms idle loop",b.wraps.get()-second<=1)
            client.send("after-idle".toByteArray());assertEquals("server:after-idle",received.poll(2,TimeUnit.SECONDS))
        }finally{client.close();server.close();one.join(1000);two.join(1000)}
        assertFalse("close must wake the client",one.isAlive);assertFalse("close must wake the server",two.isAlive)
    }
    private fun key()=KeyPairGenerator.getInstance("EC").also { it.initialize(256) }.generateKeyPair()
    private val caKey=key()
    private fun cert(keys:KeyPair,root:Boolean):X509Certificate {
        val now=System.currentTimeMillis();val name=X500Name(if(root)"CN=Test CA" else "CN=Test device")
        val builder=JcaX509v3CertificateBuilder(X500Name("CN=Test CA"),BigInteger(80,SecureRandom()),Date(now-60000),Date(now+3600000),name,keys.public)
            .addExtension(Extension.basicConstraints,true,BasicConstraints(root))
            .addExtension(Extension.keyUsage,true,KeyUsage(if(root)KeyUsage.keyCertSign else KeyUsage.digitalSignature))
        if(!root)builder.addExtension(Extension.extendedKeyUsage,false,ExtendedKeyUsage(arrayOf(KeyPurposeId.id_kp_serverAuth,KeyPurposeId.id_kp_clientAuth)))
        return JcaX509CertificateConverter().getCertificate(builder.build(JcaContentSignerBuilder("SHA256withECDSA").build(caKey.private)))
    }
    private val ca by lazy { cert(caKey,true) }
    private fun context():SSLContext {
        val keys=key();val leaf=cert(keys,false)
        val store=KeyStore.getInstance("PKCS12").also { it.load(null);it.setKeyEntry("device",keys.private,"fixture".toCharArray(),arrayOf(leaf,ca)) }
        val km=KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).also { it.init(store,"fixture".toCharArray()) }
        val trust=KeyStore.getInstance("PKCS12").also { it.load(null);it.setCertificateEntry("ca",ca) }
        val tm=TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).also { it.init(trust) }
        return SSLContext.getInstance("TLS").also { it.init(km.keyManagers,tm.trustManagers,SecureRandom()) }
    }
    private fun exchange(fragment:Int,protocol:String,payload:String="profile-request",finishOnEmptyWrap:Boolean=false) {
        val ready=CountDownLatch(2);val received=LinkedBlockingQueue<String>()
        val a=CountingEngine(context().createSSLEngine().also { it.useClientMode=true;it.enabledProtocols=arrayOf(protocol) },finishOnEmptyWrap)
        val b=CountingEngine(context().createSSLEngine().also { it.useClientMode=false;it.needClientAuth=true;it.enabledProtocols=arrayOf(protocol) },finishOnEmptyWrap)
        lateinit var client:RadioTlsPipe;lateinit var server:RadioTlsPipe
        client=RadioTlsPipe(a,{ bytes->bytes.asList().chunked(fragment).forEach { server.receive(it.toByteArray()) } },{ready.countDown()},{received.offer("client:"+String(it))},{})
        server=RadioTlsPipe(b,{ bytes->bytes.asList().chunked(fragment).forEach { client.receive(it.toByteArray()) } },{ready.countDown()},{received.offer("server:"+String(it))},{})
        val one=Thread{client.run()};val two=Thread{server.run()};one.start();two.start()
        try {
            assertTrue("both peers authenticate",ready.await(10,TimeUnit.SECONDS))
            client.send(payload.toByteArray());server.send("measured-position".toByteArray())
            assertEquals(setOf("server:"+payload,"client:measured-position"),setOf(received.poll(5,TimeUnit.SECONDS),received.poll(5,TimeUnit.SECONDS)))
        }finally{client.close();server.close();one.join(2000);two.join(2000)}
        assertFalse(one.isAlive);assertFalse(two.isAlive)
    }
    @Test fun reliableGattFragmentsTls12()=exchange(20,"TLSv1.2")
    @Test fun reliableGattFragmentsTls13()=exchange(244,"TLSv1.3")
    @Test fun tls12ReadinessAfterAnEmptyWrapDoesNotAwaitAnotherPacket()=exchange(244,"TLSv1.2",finishOnEmptyWrap=true)
    @Test fun tls13ReadinessAfterAnEmptyWrapDoesNotAwaitAnotherPacket()=exchange(244,"TLSv1.3",finishOnEmptyWrap=true)
    @Test fun completePublicProfileCrossesMultipleTlsRecords()=exchange(244,"TLSv1.3",org.json.JSONObject().put("business_description","ä".repeat(16000)).toString())
    @Test fun tcpRecordsTls13()=exchange(16384,"TLSv1.3")
    @Test fun cancelledTransportDoesNotProduceStreamFailure() {
        val engine=context().createSSLEngine().also{it.useClientMode=true}
        val failures=mutableListOf<RadioStreamFailure>();var ended=false
        RadioTlsPipe(engine,{throw CancellationException("transport closed")},{},{},{ended=true},failure={failures.add(it)}).run()
        assertTrue(ended);assertTrue(failures.isEmpty())
    }
    @Test fun actualTransportFailureRemainsDiagnosable() {
        val engine=context().createSSLEngine().also{it.useClientMode=true}
        val failures=mutableListOf<RadioStreamFailure>()
        RadioTlsPipe(engine,{throw java.io.IOException("synthetic")},{},{},{},failure={failures.add(it)}).run()
        assertEquals(listOf("transport_write_failed"),failures.map{it.reason});assertEquals("IOException",failures.single().connection.cause)
    }
    @Test fun endToEndTls13ThroughAnOpaqueIntermediateRelay() {
        val first="8000000000000001";val middle="8000000000000002";val last="8000000000000003"
        val stream="f".repeat(32);val ready=CountDownLatch(2);val received=LinkedBlockingQueue<String>()
        val packets=java.util.Collections.synchronizedList(mutableListOf<String>())
        val network=Executors.newSingleThreadExecutor()
        val nodes=linkedMapOf<String,MeshRelay>()
        val adjacency=mapOf(first to setOf(middle),middle to setOf(first,last),last to setOf(middle))
        lateinit var client:RadioTlsPipe;lateinit var server:RadioTlsPipe
        val clientWindow=MeshReceiveWindow{client.receive(it)};val serverWindow=MeshReceiveWindow{server.receive(it)}
        for(id in adjacency.keys)nodes[id]=MeshRelay(id,{adjacency.getValue(id)},
            {next,packet->val wire=packet.toString();packets.add(wire);network.execute{nodes.getValue(next).receive(id,org.json.JSONObject(wire))}},{},
            {origin,_,sequence,bytes->if(id==first && origin==last)clientWindow.receive(sequence,bytes) else if(id==last && origin==first)serverWindow.receive(sequence,bytes)})
        val firstSequence=java.util.concurrent.atomic.AtomicInteger();val lastSequence=java.util.concurrent.atomic.AtomicInteger()
        val a=context().createSSLEngine().also{it.useClientMode=true;it.enabledProtocols=arrayOf("TLSv1.3")}
        val b=context().createSSLEngine().also{it.useClientMode=false;it.needClientAuth=true;it.enabledProtocols=arrayOf("TLSv1.3")}
        client=RadioTlsPipe(a,{bytes->bytes.asList().chunked(244).forEach{nodes.getValue(first).transmit(last,stream,firstSequence.getAndIncrement(),it.toByteArray())}},{ready.countDown()},{received.offer("first:"+String(it))},{})
        server=RadioTlsPipe(b,{bytes->bytes.asList().chunked(244).forEach{nodes.getValue(last).transmit(first,stream,lastSequence.getAndIncrement(),it.toByteArray())}},{ready.countDown()},{received.offer("last:"+String(it))},{})
        val one=Thread{client.run()};val two=Thread{server.run()};one.start();two.start()
        try {
            assertTrue("end devices authenticate through the relay",ready.await(15,TimeUnit.SECONDS))
            client.send("profile-request-fixture".toByteArray());server.send("measured-position-fixture".toByteArray())
            assertEquals(setOf("last:profile-request-fixture","first:measured-position-fixture"),setOf(received.poll(5,TimeUnit.SECONDS),received.poll(5,TimeUnit.SECONDS)))
            val captured=synchronized(packets){packets.toList()}
            assertTrue(captured.isNotEmpty());assertFalse(captured.any{it.contains("profile-request-fixture") || it.contains("measured-position-fixture")})
        }finally{client.close();server.close();one.join(3000);two.join(3000);network.shutdownNow()}
        assertFalse(one.isAlive);assertFalse(two.isAlive)
    }
    @Test fun untrustedPeerIsRejected() {
        val other=RadioTlsPipeTest()
        val engine=context().createSSLEngine().also { it.useClientMode=true }
        val foreign=other.context().createSSLEngine().also { it.useClientMode=false;it.needClientAuth=true }
        val rejected=CountDownLatch(1);var authenticated=false
        lateinit var a:RadioTlsPipe;lateinit var b:RadioTlsPipe
        a=RadioTlsPipe(engine,{b.receive(it)},{authenticated=true},{},{rejected.countDown()})
        b=RadioTlsPipe(foreign,{a.receive(it)},{authenticated=true},{},{rejected.countDown()})
        val one=Thread{a.run()};val two=Thread{b.run()};one.start();two.start()
        try{assertTrue(rejected.await(10,TimeUnit.SECONDS));assertFalse(authenticated)}finally{a.close();b.close();one.join(2000);two.join(2000)}
    }
}
