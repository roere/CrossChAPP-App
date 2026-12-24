package de.koenigsforst.bni_app

import android.Manifest

/** Explicit-save permission plan. Reconciliation never presents permission dialogs. */
internal object MemberSearchPermissionPolicy {
    fun required(choices:SearchChoices,sdk:Int,targetSdk:Int):List<String> = buildList {
        if(!choices.any)return@buildList
        add(Manifest.permission.ACCESS_FINE_LOCATION);add(Manifest.permission.ACCESS_COARSE_LOCATION)
        if((choices.wifi || choices.aware || choices.google) && sdk>=33)add(Manifest.permission.NEARBY_WIFI_DEVICES)
        // API 37's NsdManager enforces this even for our target-36 integration test.
        val local=choices.lan || choices.google || (targetSdk>=37 && (choices.wifi || choices.aware))
        if(local && sdk>=37)add("android.permission.ACCESS_LOCAL_NETWORK")
        if((choices.bluetooth || choices.google) && sdk>=31){
            add(Manifest.permission.BLUETOOTH_SCAN);add(Manifest.permission.BLUETOOTH_CONNECT);add(Manifest.permission.BLUETOOTH_ADVERTISE)
        }
        if(sdk>=33)add(Manifest.permission.POST_NOTIFICATIONS)
    }
}
