package de.koenigsforst.bni_app

import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test

class NsdEndpointPlatformTest {
    private val instrumentation get()=InstrumentationRegistry.getInstrumentation()
    private val own="0".repeat(16)
    private val peer="1".repeat(16)
    private fun service(port:Int)=NsdServiceInfo().also{
        it.serviceName="crosschapp-$peer";it.serviceType=LocalNsdDiscovery.TYPE;it.port=port
        it.setAttribute("id",peer);it.setAttribute("v","1")
    }
    private class Api:LocalNsdApi {
        lateinit var discovery:NsdManager.DiscoveryListener
        val requests=mutableListOf<Pair<NsdServiceInfo,NsdManager.ResolveListener>>()
        override fun registerService(info:NsdServiceInfo,listener:NsdManager.RegistrationListener)=Unit
        override fun unregisterService(listener:NsdManager.RegistrationListener)=Unit
        override fun discoverServices(type:String,listener:NsdManager.DiscoveryListener){discovery=listener}
        override fun stopServiceDiscovery(listener:NsdManager.DiscoveryListener)=Unit
        override fun resolveService(info:NsdServiceInfo,listener:NsdManager.ResolveListener){requests.add(info to listener)}
    }
    private fun idle()=instrumentation.waitForIdleSync()
    @Test fun refreshResolvesAgainAndReplacesTheOldPortWithoutGlobalRestart(){
        val api=Api();val found=mutableListOf<NsdServiceInfo>();lateinit var discovery:LocalNsdDiscovery
        instrumentation.runOnMainSync{discovery=LocalNsdDiscovery(instrumentation.targetContext,own,1234,{_,info->found.add(info)},{},{},api)}
        try{
            api.discovery.onServiceFound(service(5555));api.discovery.onServiceFound(service(5555));idle()
            assertEquals(1,api.requests.size)
            api.requests[0].second.onServiceResolved(service(5555));idle();assertEquals(5555,found.single().port)
            discovery.refresh(peer,found.single());discovery.refresh(peer,found.single());idle()
            assertEquals(2,api.requests.size)
            api.requests[1].second.onServiceResolved(service(6666));idle()
            assertEquals(listOf(5555,6666),found.map{it.port});assertTrue(discovery.healthy)
        }finally{instrumentation.runOnMainSync{discovery.close()}}
    }
    @Test fun lostOrClosedServiceCannotBeRevivedByAnOutstandingResolve(){
        val api=Api();var count=0;lateinit var discovery:LocalNsdDiscovery
        instrumentation.runOnMainSync{discovery=LocalNsdDiscovery(instrumentation.targetContext,own,1234,{_,_->count++},{},{},api)}
        try{
            api.discovery.onServiceFound(service(5555));idle();assertEquals(1,api.requests.size)
            api.discovery.onServiceLost(service(5555));idle()
            api.requests[0].second.onServiceResolved(service(5555));idle();assertEquals(0,count)
            api.discovery.onServiceFound(service(6666));idle()
            instrumentation.runOnMainSync{discovery.close()}
            api.requests[1].second.onServiceResolved(service(6666));idle();assertEquals(0,count)
        }finally{instrumentation.runOnMainSync{discovery.close()}}
    }
}
