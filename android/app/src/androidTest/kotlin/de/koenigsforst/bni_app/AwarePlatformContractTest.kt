package de.koenigsforst.bni_app

import android.net.wifi.aware.Characteristics
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Actual Android security-config validation. The emulator has no Aware radio;
 * full discovery-session / NetworkSpecifier construction needs supported hardware. */
@RunWith(AndroidJUnit4::class)
class AwarePlatformContractTest {
    @Test fun bothPeersProduceAndroidAcceptedProtectedDataPathConfiguration(){
        assumeTrue(Build.VERSION.SDK_INT>=33)
        val left=AwareLinkSecurity();val right=AwareLinkSecurity()
        val a="8000000000000001";val b="9000000000000002"
        val serverKey=right.passphrase(b,requireNotNull(AwareLinkSecurity.parse(left.message("open2",a))))
        val clientKey=left.passphrase(a,requireNotNull(AwareLinkSecurity.parse(right.message("ready2",b))))
        assertEquals(clientKey,serverKey)
        val server=awareSecurityConfig(serverKey)
        val client=awareSecurityConfig(clientKey)
        assertEquals(Characteristics.WIFI_AWARE_CIPHER_SUITE_NCS_SK_128,server.cipherSuite)
        assertEquals(server.cipherSuite,client.cipherSuite)
        assertEquals(server.pskPassphrase,client.pskPassphrase)
        assertEquals(serverKey,server.pskPassphrase)
        assertNull(server.pmk)
        try{awareSecurityConfig("short");fail("Android must reject an invalid passphrase")}
        catch(expected:IllegalArgumentException){}
    }
}
