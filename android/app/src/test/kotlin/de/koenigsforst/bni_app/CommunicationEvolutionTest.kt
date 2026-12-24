package de.koenigsforst.bni_app

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CommunicationEvolutionTest {
    @Test fun conflictingWifiChoicesKeepAwareAndDoNotAlterOtherSavedChoices() {
        for(strategy in listOf("automatic","parallel")) {
            val saved=SearchChoices(server=true,wifi=true,bluetooth=true,lan=true,aware=true,
                mesh=true,google=true,strategy=strategy)
            val root=JSONObject().put("accounts",JSONObject().put("existing",saved.json()))
            assertEquals(saved.copy(wifi=false),SearchChoices.forAccount(root,"existing"))
            assertEquals(saved.copy(wifi=false),saved.withoutWifiConflict())
            assertEquals(saved.copy(wifi=false),SearchChoices.parse(saved.json()))
        }
    }
    @Test fun nonconflictingWifiAndExplicitOptOutsStayUnchanged() {
        for(saved in listOf(SearchChoices(),SearchChoices(wifi=true),SearchChoices(aware=true),
            SearchChoices(wifi=true,available=false),SearchChoices(aware=true,available=false))) {
            assertEquals(saved,SearchChoices.parse(saved.json()))
            assertEquals(saved,saved.withoutWifiConflict())
        }
    }
    @Test fun freshAccountDefaultsAreDecentralizedAutomaticWithoutServerOrGoogleConsent() {
        val value=SearchChoices.forAccount(JSONObject(),"fresh")
        assertTrue(value.bluetooth && value.lan && value.aware && value.mesh)
        assertEquals("automatic",value.strategy)
        assertFalse(value.server || value.google || value.wifi)
    }
    @Test fun savedOptOutsAndStrategySurviveWhileAnotherAccountGetsDefaults() {
        val saved=SearchChoices(wifi=true,available=false,strategy="parallel")
        val root=JSONObject().put("accounts",JSONObject().put("saved",saved.json()))
        assertEquals(saved,SearchChoices.forAccount(root,"saved"))
        assertEquals(SearchChoices.fresh(),SearchChoices.forAccount(root,"new"))
        val allOff=SearchChoices()
        root.getJSONObject("accounts").put("off",allOff.json())
        assertEquals(allOff,SearchChoices.forAccount(root,"off"))
    }
    @Test fun damagedOrUnreadableStoredChoicesNeverBecomeImplicitNewConsent() {
        val invalid=listOf(null,JSONObject().put("accounts","broken"),
            JSONObject().put("accounts",JSONObject().put("existing","broken")))
        invalid.forEach {assertFalse(SearchChoices.forAccount(it,"existing").any)}
        val legacy=JSONObject().put("accounts",JSONObject().put("existing",JSONObject().put("server",true)))
        val restored=SearchChoices.forAccount(legacy,"existing")
        assertTrue(restored.server);assertFalse(restored.local);assertFalse(restored.mesh)
        assertEquals("parallel",restored.strategy)
    }
    @Test fun legacyChoicesKeepTheirExactMeaningAndDoNotEnableNewChannels() {
        val choice=SearchChoices.parse(JSONObject().put("server",true).put("wifi",true).put("bluetooth",true))
        assertTrue(choice.any);assertTrue(choice.available);assertEquals("parallel",choice.strategy)
        assertFalse(choice.lan);assertFalse(choice.aware);assertFalse(choice.google);assertFalse(choice.mesh)
        assertEquals(choice,SearchChoices.parse(choice.json()))
    }
    @Test fun unavailableStopsEveryChannelWithoutErasingIntent() {
        val selected=SearchChoices(true,true,true,true,true,true,true,false,"automatic")
        assertFalse(selected.any)
        for(channel in listOf("wifi","bluetooth","aware","lan","google","mesh"))assertFalse(selected.enabled(channel))
        val restored=selected.copy(available=true)
        assertTrue(restored.any);assertTrue(restored.enabled("mesh"));assertEquals("automatic",restored.strategy)
    }
    @Test fun malformedConsentNeverEnablesANewChannel() {
        val bad=JSONObject().put("lan","true").put("aware",1).put("google","true").put("mesh",1).put("available","true").put("bluetooth",true)
        val value=SearchChoices.parse(bad)
        assertFalse(value.any);assertFalse(value.lan);assertFalse(value.aware);assertFalse(value.google);assertFalse(value.mesh)
    }
    @Test fun api37LanExplicitSaveRequestsThePermissionObservedByNsdManager() {
        assertTrue(MemberSearchPermissionPolicy.required(SearchChoices(lan=true),37,36).contains("android.permission.ACCESS_LOCAL_NETWORK"))
        assertFalse(MemberSearchPermissionPolicy.required(SearchChoices(lan=true),36,36).contains("android.permission.ACCESS_LOCAL_NETWORK"))
    }
    @Test fun disablingAvailabilityNeverRequestsPermissionForRememberedChannels() {
        assertTrue(MemberSearchPermissionPolicy.required(SearchChoices(true,true,true,true,true,true,true,false),37,36).isEmpty())
    }
    @Test fun existingBluetoothSaveDoesNotAskForLocalNetworkAccess() {
        val permissions=MemberSearchPermissionPolicy.required(SearchChoices(bluetooth=true),37,36)
        assertTrue(permissions.contains("android.permission.BLUETOOTH_ADVERTISE"))
        assertFalse(permissions.contains("android.permission.ACCESS_LOCAL_NETWORK"))
    }
    @Test fun serverOnlySaveDoesNotEnableAnyRadioPermission() {
        val permissions=MemberSearchPermissionPolicy.required(SearchChoices(server=true),37,36)
        assertTrue(permissions.contains("android.permission.ACCESS_FINE_LOCATION"))
        assertFalse(permissions.any{it.contains("BLUETOOTH") || it.contains("NEARBY_WIFI") || it.contains("LOCAL_NETWORK")})
    }
    @Test fun meshAloneDoesNotStartARadioOrCreateAServerPresence() {
        val value=SearchChoices(mesh=true)
        assertFalse(value.any);assertFalse(value.enabled("mesh"));assertFalse(value.server)
    }
    @Test fun oldIngressCannotDeliverAfterTransportReplacement() {
        val old=Any();val replacement=Any();val links=mapOf("connection" to IngressLinkPolicy.Link("relay",old))
        assertNotNull(IngressLinkPolicy.resolve("connection","relay",links){old})
        assertNull(IngressLinkPolicy.resolve("connection","relay",links){replacement})
        assertNull(IngressLinkPolicy.resolve("connection","other-relay",links){old})
    }
    @Test fun receiveWindowPreservesAByteStreamAcrossReorderedPaths() {
        val result=mutableListOf<String>();val window=MeshReceiveWindow{result.add(String(it))}
        window.receive(2,"three".toByteArray());window.receive(1,"two".toByteArray())
        assertTrue(result.isEmpty());window.receive(0,"one".toByteArray())
        assertEquals(listOf("one","two","three"),result)
        window.receive(1,"two".toByteArray());assertEquals(3,result.size)
    }
    @Test fun receiveWindowRejectsUnboundedGaps() {
        try{MeshReceiveWindow{}.receive(129,byteArrayOf(1));fail("unbounded gap accepted")}catch(_:IllegalArgumentException){}
    }
    @Test fun automaticPrefersExistingLanAndLeavesMeshAsFallback() {
        assertTrue(RadioTransportPolicy.rank("lan")<RadioTransportPolicy.rank("aware"))
        assertTrue(RadioTransportPolicy.rank("bluetooth")<RadioTransportPolicy.rank("mesh"))
    }

    private class Network(val edges:Map<String,Set<String>>) {
        val nodes=linkedMapOf<String,MeshRelay>()
        val deliveries=mutableListOf<Pair<String,String>>()
        val discoveries=mutableSetOf<Pair<String,String>>()
        var sends=0;var clock=1L
        init { edges.keys.forEach {own->nodes[own]=MeshRelay(own,{edges[own]?:emptySet()},
            {next,packet->sends++;nodes[next]?.receive(own,JSONObject(packet.toString()))},
            {discoveries.add(own to it)},
            {_,_,_,bytes->deliveries.add(own to String(bytes))},{clock})} }
    }
    private val a="8000000000000001";private val b="8000000000000002";private val c="8000000000000003"
    @Test fun mixedTransportChainDeliversOnlyToTheDestination() {
        val network=Network(mapOf(a to setOf(b),b to setOf(a,c),c to setOf(b)))
        network.nodes.getValue(a).transmit(c,"a".repeat(32),0,"opaque-tls-record".toByteArray())
        assertEquals(listOf(c to "opaque-tls-record"),network.deliveries)
        network.nodes.getValue(c).tick();assertTrue(network.discoveries.contains(a to c))
    }
    @Test fun forwardingCycleTerminatesAndDeliversOnlyOnce() {
        val network=Network(mapOf(a to setOf(b,c),b to setOf(a,c),c to setOf(a,b)))
        network.nodes.getValue(a).transmit(c,"a".repeat(32),0,"record".toByteArray())
        assertEquals(1,network.deliveries.size);assertTrue(network.sends<=12)
    }
    @Test fun hopBudgetStopsLongChains() {
        val ids=(1..7).map {"%016x".format(it)}
        val edges=ids.mapIndexed {index,id->id to listOfNotNull(ids.getOrNull(index-1),ids.getOrNull(index+1)).toSet()}.toMap()
        val network=Network(edges)
        network.nodes.getValue(ids.first()).transmit(ids.last(),"a".repeat(32),0,"record".toByteArray())
        assertTrue(network.deliveries.isEmpty());assertTrue(network.sends<=4)
    }
    @Test fun departedRouteExpiresAndCanBeDiscoveredAgain() {
        val network=Network(mapOf(a to setOf(b),b to setOf(a,c),c to setOf(b)))
        network.nodes.getValue(c).tick();assertTrue(network.discoveries.contains(a to c))
        network.discoveries.clear();network.clock+=46000000000L
        network.nodes.getValue(c).tick();assertTrue(network.discoveries.contains(a to c))
    }
    @Test fun expiredDedupCacheDoesNotBecomeAnUnboundedHistory() {
        val network=Network(mapOf(a to setOf(b),b to setOf(a,c),c to setOf(b)))
        repeat(3000){network.nodes.getValue(a).transmit(c,"a".repeat(32),it,byteArrayOf(1))}
        assertEquals(3000,network.deliveries.size)
        network.clock+=61000000000L;network.nodes.values.forEach{it.tick()}
        network.nodes.getValue(a).transmit(c,"b".repeat(32),0,"after-prune".toByteArray())
        assertEquals(c to "after-prune",network.deliveries.last())
    }
    @Test fun lostAcknowledgementRetriesWithoutDeliveringTheByteStreamTwice() {
        var clock=1L;var dropped=false;var attempts=0
        val result=mutableListOf<String>();val window=MeshReceiveWindow{result.add(String(it))}
        lateinit var sender:MeshRelay;lateinit var receiver:MeshRelay
        sender=MeshRelay(a,{setOf(c)},{_,packet->if(packet.optString("kind")=="data")attempts++;receiver.receive(a,JSONObject(packet.toString()))},{},{_,_,_,_->},{clock})
        receiver=MeshRelay(c,{setOf(a)},{_,packet->if(packet.optString("kind")=="ack" && !dropped)dropped=true else sender.receive(c,JSONObject(packet.toString()))},{},{_,_,sequence,bytes->window.receive(sequence,bytes)},{clock})
        sender.transmit(c,"a".repeat(32),0,"one-record".toByteArray())
        clock+=2000000000L;sender.tick()
        assertEquals(2,attempts);assertEquals(listOf("one-record"),result)
        clock+=2000000000L;sender.tick();assertEquals(2,attempts)
    }
    @Test fun thirtySecondDeadlineDiscardsUndeliverableEncryptedRecords() {
        var clock=1L;val failed=mutableListOf<String>();var attempts=0
        val relay=MeshRelay(a,{setOf(c)},{_,packet->if(packet.optString("kind")=="data")attempts++},{},{_,_,_,_->},{clock},{failed.add(it)})
        relay.transmit(c,"a".repeat(32),0,"opaque-record".toByteArray())
        clock+=31000000000L;relay.tick()
        assertEquals(listOf("a".repeat(32)),failed);assertEquals(1,attempts)
    }
}
