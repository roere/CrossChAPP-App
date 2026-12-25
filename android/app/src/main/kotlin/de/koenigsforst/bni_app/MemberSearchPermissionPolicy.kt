package de.koenigsforst.bni_app

import android.Manifest

/** Permissions for selected features only. Reconciliation never opens dialogs. */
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
        if(choices.notifications && sdk>=33)add(Manifest.permission.POST_NOTIFICATIONS)
    }

    /** A denial is retried only by an explicit action, while Android permits it. */
    fun prompt(required:List<String>, granted:Set<String>, handled:Set<String>,
        rationale:Set<String>, automatic:Boolean):List<String> = required.filter {
        it !in granted && if(automatic)it !in handled && it !in rationale
        else it !in handled || it in rationale
    }
}
