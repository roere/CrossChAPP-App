@file:Suppress("MissingPermission", "DEPRECATION")
package de.koenigsforst.bni_app

import android.Manifest
import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.*
import android.os.*
import android.os.SystemClock
import androidx.work.*
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** A user-selected, visible foreground service. Intent survives interruption;
 * Android restrictions are respected rather than hidden behind fake enabled state. */
class MemberSearchService : Service(), LocationListener {
    private val handler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private lateinit var radios: MemberSearchRadios
    private lateinit var exchange: LocalRadioExchange
    private lateinit var prefs: MemberSearchPrefs
    private lateinit var locationManager: LocationManager
    private var session: SearchSession? = null
    private var publisher: BackgroundPresence? = null
    private var publishing = false
    private var location: Location? = null
    private var tracking = false
    private var trackingInterval=0L
    private val locationPower=LocationPowerPolicy(SystemClock::elapsedRealtime)
    private var processing = false
    private var closed = false
    private var foundPending = false
    private var contactTickScheduled=false
    private val powerChanges=object:BroadcastReceiver(){
        override fun onReceive(context:Context,intent:Intent){BetaDiagnostics.samplePower(true)}
    }
    private val contactTick=object:Runnable {
        override fun run(){
            if(closed){contactTickScheduled=false;return}
            val current=SearchSession.read(this@MemberSearchService)
            if(current==null || current.fingerprint!=session?.fingerprint){contactTickScheduled=false;return}
            val selected=prefs.choices(current.account)
            val allowed=selected.available && selected.local && !prefs.blocked(current)
            if(allowed){
                exchange.tickContacts();radios.reconcile(selected)
                if(tracking)updateLocationTracking(true)
            }
            if(allowed && exchange.pendingContacts())handler.postDelayed(this,1000)
            else contactTickScheduled=false
        }
    }
    private val foundPeers = Runnable { foundPending = false; notifyLocalPeople() }
    private val tick = object : Runnable {
        override fun run() {
            if (closed) return
            refresh()
            if (!closed) handler.postDelayed(this,15000)
        }
    }
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onCreate() {
        super.onCreate()
        BetaDiagnostics.reconcile(this)
        BetaDiagnostics.raw("device","service_state",listOf(0,0))
        BetaDiagnostics.offer("device","coverage_started",raw=listOf(1))
        val filter=IntentFilter().apply{
            addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED);addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
            addAction(Intent.ACTION_POWER_CONNECTED);addAction(Intent.ACTION_POWER_DISCONNECTED)
            addAction(Intent.ACTION_SCREEN_ON);addAction(Intent.ACTION_SCREEN_OFF)
        }
        runCatching{if(Build.VERSION.SDK_INT>=33)registerReceiver(powerChanges,filter,Context.RECEIVER_NOT_EXPORTED)else registerReceiver(powerChanges,filter)}
        exchange = LocalRadioExchange(this); radios = MemberSearchRadios(this,exchange); prefs = MemberSearchPrefs(this)
        exchange.contactWork={handler.post{if(!closed && !contactTickScheduled){contactTickScheduled=true;handler.post(contactTick)}}}
        locationManager = getSystemService(LocationManager::class.java)
        instance = this
        MemberSearchRuntime.peerChanged = {
            handler.post {
                if (!closed && !foundPending) {
                    foundPending = true
                    handler.postDelayed(foundPeers, 400)
                }
            }
        }
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (closed) return START_NOT_STICKY
        refresh()
        BetaDiagnostics.raw("device","service_state",listOf(1,1))
        handler.removeCallbacks(tick); handler.postDelayed(tick,15000)
        return START_STICKY
    }
    private fun notification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel(CHANNEL,
            TranslationBridge.title(this),NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this,0,Intent(this,MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this,CHANNEL) else Notification.Builder(this)
        return builder.setSmallIcon(android.R.drawable.ic_menu_search)
            .setContentTitle(TranslationBridge.title(this))
            .setContentText(TranslationBridge.text(this))
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true).build()
    }
    private fun refresh() {
        if (closed) return
        val next = SearchSession.read(this)
        val choices = next?.let { prefs.choices(it.account) } ?: SearchChoices()
        BetaDiagnostics.reconcile(this)
        if (next == null || !choices.any || prefs.blocked(next)) { stopSelf(); return }
        if (session?.token != next.token) {
            publisher?.let { old -> executor.execute { old.close() } }
            radios.resetIdentity(); MemberSearchRuntime.clearPeers()
            session = next; publisher = BackgroundPresence(applicationContext,next)
            MemberSearchRuntime.runningFingerprint = next.fingerprint
            MemberSearchRuntime.authFailure = null
            publishing = false
            locationPower.clear()
        }
        if (publishing && !choices.server) {
            publisher?.let { old -> executor.execute { old.close() } }
        }
        publishing = choices.server
        val radio = ((choices.wifi || choices.aware || choices.google) && wifiPermission(this)) ||
            ((choices.bluetooth || choices.google) && blePermission(this)) || choices.lan
        val gps = choices.any && locationPermission(this) &&
            (tracking || MemberSearchRuntime.uiVisible || Build.VERSION.SDK_INT < 29 ||
                checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED)
        var types = 0
        if (radio) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
        if (gps) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
        if (types == 0) { MemberSearchRuntime.error = "permission"; stopSelf(); return }
        try {
            if (Build.VERSION.SDK_INT >= 29) startForeground(NOTIFICATION,notification(),types)
            else startForeground(NOTIFICATION,notification())
        } catch (_: Exception) { MemberSearchRuntime.error = "waiting_for_app"; stopSelf(); return }
        MemberSearchRuntime.running = true
        exchange.reconcile(next,choices)
        radios.reconcile(choices)
        val strategy=if(choices.strategy=="automatic")0 else 1
        for((channel,status)in mapOf("bluetooth" to MemberSearchRuntime.bluetoothStatus,"wifi" to MemberSearchRuntime.wifiStatus,
            "lan" to MemberSearchRuntime.lanStatus,"aware" to MemberSearchRuntime.awareStatus,"google" to MemberSearchRuntime.googleStatus,
            "mesh" to MemberSearchRuntime.meshStatus,"server" to if(MemberSearchRuntime.serverRunning)"running"else"off")){
            val code=listOf("unknown","off","starting","running","permission","disabled","unsupported","retry","waiting","location_off","paused","error").indexOf(status).takeIf{it>=0}?:12
            BetaDiagnostics.raw(channel,"radio_state",listOf(code,strategy))
        }
        notifyLocalPeople()
        updateLocationTracking(gps)
        exchange.location=location?.let(::Location)
        if (!choices.server) MemberSearchRuntime.serverRunning = false
        if (choices.server && gps && !processing) {
            processing = true
            val current = publisher
            val point = location?.let(::Location)
            executor.execute {
                try { current?.step(point) }
                finally { handler.post { processing = false } }
            }
        }
    }
    private fun updateLocationTracking(gps:Boolean) {
        val foreground=MemberSearchRuntime.uiVisible && getSystemService(PowerManager::class.java).isInteractive
        val interval=locationPower.intervalMillis(foreground,exchange.pendingContacts())
        if (gps && (!tracking || trackingInterval!=interval)) {
            var registered = false
            for (provider in locationManager.allProviders.filter { it in setOf(LocationManager.GPS_PROVIDER,LocationManager.NETWORK_PROVIDER) }) {
                try {
                    locationManager.requestLocationUpdates(provider,interval,0f,this,Looper.getMainLooper())
                    BetaDiagnostics.raw("gps","location_listener",listOf(if(provider==LocationManager.GPS_PROVIDER)1 else 2,1,interval.toInt(),1,0))
                    registered = true
                    val fix = locationManager.getLastKnownLocation(provider)
                    if (fix != null && (location == null || fix.elapsedRealtimeNanos > location!!.elapsedRealtimeNanos)) location = fix
                } catch (_: Exception) { }
            }
            if(registered){tracking=true;trackingInterval=interval}
        } else if (!gps && tracking) {
            locationManager.removeUpdates(this)
            for(provider in locationManager.allProviders.filter{it in setOf(LocationManager.GPS_PROVIDER,LocationManager.NETWORK_PROVIDER)})
                BetaDiagnostics.raw("gps","location_listener",listOf(if(provider==LocationManager.GPS_PROVIDER)1 else 2,0,trackingInterval.toInt(),3,0))
            tracking = false;trackingInterval=0;locationPower.clear();location = null
        }
    }
    override fun onLocationChanged(value: Location) {
        val now=SystemClock.elapsedRealtimeNanos();val previous=location
        val valid=PresenceWire.freshFix(value.latitude,value.longitude,value.accuracy.toDouble(),now-value.elapsedRealtimeNanos)
        val oldValid=previous?.let { PresenceWire.freshFix(it.latitude,it.longitude,it.accuracy.toDouble(),now-it.elapsedRealtimeNanos) }?:false
        val accepted=(previous==null || value.elapsedRealtimeNanos>previous.elapsedRealtimeNanos) && (valid || !oldValid)
        if(accepted) {
            location=Location(value);exchange.location=Location(value)
            locationPower.observe(value.elapsedRealtimeNanos/1000000,valid && value.accuracy<=25f,
                value.speed.toDouble().takeIf{value.hasSpeed()},
                if(Build.VERSION.SDK_INT>=26 && value.hasSpeedAccuracy())value.speedAccuracyMetersPerSecond.toDouble()else null)
            if(tracking)updateLocationTracking(true)
        }
        val provider=when(value.provider){LocationManager.GPS_PROVIDER->1;LocationManager.NETWORK_PROVIDER->2;else->0}
        val age=((now-value.elapsedRealtimeNanos)/1000000L).coerceIn(0,120000).toInt()
        val accuracy=if(value.hasAccuracy()&&value.accuracy.isFinite())(value.accuracy.toDouble()*100).coerceIn(0.0,10000000.0).toInt()else -1
        RadioDiagnostics.event("gps",if(valid)"fix_usable" else "fix_inaccurate",raw=listOf(provider,age,accuracy,if(accepted)1 else 0,0))
    }
    private fun notifyLocalPeople() {
        if (closed) return
        val current = SearchSession.read(this) ?: return
        val choices = prefs.choices(current.account)
        if (!choices.local || !choices.available) return
        val peers = MemberSearchRuntime.snapshot(current)["peers"] as? List<*> ?: return
        // LocalRadioExchange writes authenticated encounters directly on its dedicated
        // writer. Notification batching and server presence cannot delay that write.
        if (!choices.notifications) return
        val people = NearbyAlertResults.localPeople(peers, choices)
        NearbyNotifications.get(this).offer(current, people)
    }
    override fun onProviderDisabled(provider: String) {
        locationPower.clear()
        if (!locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER) && !locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) { location = null;exchange.location=null }
    }
    override fun onProviderEnabled(provider: String) { handler.post { refresh() } }
    @Deprecated("Legacy callback") override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
    override fun onDestroy() {
        BetaDiagnostics.raw("device","service_state",listOf(3,9))
        BetaDiagnostics.offer("device","coverage_stopped",raw=listOf(9))
        runCatching{unregisterReceiver(powerChanges)}
        if(tracking)for(provider in locationManager.allProviders.filter{it in setOf(LocationManager.GPS_PROVIDER,LocationManager.NETWORK_PROVIDER)})
            BetaDiagnostics.raw("gps","location_listener",listOf(if(provider==LocationManager.GPS_PROVIDER)1 else 2,0,trackingInterval.toInt(),9,0))
        BetaDiagnostics.flushRaw()
        closed = true; handler.removeCallbacksAndMessages(null)
        locationManager.removeUpdates(this); radios.close(); exchange.close(); MemberSearchRuntime.clearPeers()
        publisher?.let { old -> executor.execute { old.close() } }
        executor.shutdown()
        if(SearchSession.read(this)==null)LocalRadioCredentials.clear(this)
        MemberSearchRuntime.running = false; MemberSearchRuntime.serverRunning = false
        if (instance === this) { instance = null; MemberSearchRuntime.peerChanged = null }
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
    companion object {
        private const val CHANNEL = "bni-member-search"
        private const val NOTIFICATION = 4207
        @Volatile private var instance: MemberSearchService? = null
        fun locationPermission(context: Context) = context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        fun wifiPermission(context: Context) = context.checkSelfPermission(if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES else Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        fun blePermission(context: Context) = if (Build.VERSION.SDK_INT >= 31) arrayOf(Manifest.permission.BLUETOOTH_SCAN,Manifest.permission.BLUETOOTH_CONNECT,Manifest.permission.BLUETOOTH_ADVERTISE)
            .all { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED } else context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        fun updateDiagnostics(){instance?.let{RadioDiagnostics.state("identity",it.exchange.diagnosticState())}}
        fun localPhoto(peerId:String):Map<String,Any?> = requireNotNull(instance).exchange.photo(peerId).map()
        fun localProfile(peerId:String):String = requireNotNull(instance).exchange.profile(peerId)
        fun localProfileDetails(peerId:String):Map<String,Any?> = requireNotNull(instance).exchange.profileDetails(peerId).map()
        fun reconcileIfRunning() { instance?.let { service -> service.handler.post { service.refresh() } } }
        fun ensure(context: Context) {
            instance?.let { it.handler.post { it.refresh() }; return }
            val session = SearchSession.read(context) ?: return
            val prefs = MemberSearchPrefs(context); val choices = prefs.choices(session.account)
            if (!choices.any || prefs.blocked(session)) return
            val radio = (choices.wifi || choices.aware || choices.google) && wifiPermission(context) ||
                (choices.bluetooth || choices.google) && blePermission(context) || choices.lan
            val location = choices.any && locationPermission(context) && (MemberSearchRuntime.uiVisible || Build.VERSION.SDK_INT < 29 ||
                context.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED)
            if (!radio && !location) { MemberSearchRuntime.error = "permission"; return }
            try {
                val intent = Intent(context,MemberSearchService::class.java)
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
            } catch (_: Exception) { MemberSearchRuntime.error = "waiting_for_app" }
        }
    }
}

class MemberSearchRecovery(context: Context, params: WorkerParameters) : Worker(context,params) {
    override fun doWork(): Result { MemberSearchService.ensure(applicationContext); return Result.success() }
    companion object {
        private const val NAME = "bni-member-search-recovery"
        fun schedule(context: Context, enabled: Boolean) {
            val manager = WorkManager.getInstance(context)
            if (!enabled) { manager.cancelUniqueWork(NAME); return }
            val work = PeriodicWorkRequestBuilder<MemberSearchRecovery>(15,TimeUnit.MINUTES).build()
            manager.enqueueUniquePeriodicWork(NAME,ExistingPeriodicWorkPolicy.KEEP,work)
        }
    }
}

class MemberSearchBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in setOf(Intent.ACTION_BOOT_COMPLETED,Intent.ACTION_MY_PACKAGE_REPLACED)) return
        val pending = goAsync()
        Thread {
            try {
                val session = SearchSession.read(context)
                val enabled = session?.let { MemberSearchPrefs(context).choices(it.account).any } == true
                MemberSearchRecovery.schedule(context,enabled)
                if (enabled) MemberSearchService.ensure(context)
            } finally { pending.finish() }
        }.start()
    }
}
