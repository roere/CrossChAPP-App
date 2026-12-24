package de.koenigsforst.bni_app

/** Keep the filtered background scan. A short foreground window works around
 * controller filter incompatibilities, without continually restarting Android scanning. */
internal class BleDiscoveryPolicy(private var nextWindow:Long) {
    private var until=0L
    fun matched(now:Long){nextWindow=now+300000;until=0}
    fun compatibility(now:Long,interactiveForeground:Boolean):Boolean {
        if(!interactiveForeground){until=0;nextWindow=maxOf(nextWindow,now+30000);return false}
        if(now<until)return true
        if(now<nextWindow)return false
        until=now+20000;nextWindow=now+300000;return true
    }
}
