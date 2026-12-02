package com.example.myroutine

import android.app.*
import android.content.*
import android.os.*
import android.graphics.Color
import android.graphics.drawable.Icon
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

object CardioLiveBridge {
    var sink: EventChannel.EventSink? = null
    private var context: Context? = null
    fun register(activity: MainActivity, channel: EventChannel) {
        context=activity.applicationContext
        channel.setStreamHandler(object: EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                sink=events
                val prefs=activity.getSharedPreferences("cardio_live",Context.MODE_PRIVATE)
                val pending=JSONArray(prefs.getString("pending","[]"))
                prefs.edit().remove("pending").apply()
                for(i in 0 until pending.length()) {
                    val e=pending.getJSONObject(i)
                    events.success(mapOf("action" to e.optString("action"),"sessionKey" to e.optString("sessionKey"),"phase" to e.optString("phase")))
                }
            }
            override fun onCancel(arguments: Any?) { sink=null }
        })
    }
    fun event(context: Context, action: String, key: String, phase: String) {
        val event=mapOf("action" to action,"sessionKey" to key,"phase" to phase)
        val target=sink
        if(target!=null) target.success(event)
        else {
            val prefs=context.getSharedPreferences("cardio_live",Context.MODE_PRIVATE)
            val list=JSONArray(prefs.getString("pending","[]"))
            if(list.length()<8) list.put(JSONObject(event))
            prefs.edit().putString("pending",list.toString()).apply()
        }
    }
    fun open(activity: MainActivity, intent: Intent?) {
        if(intent?.getBooleanExtra("cardioOpen",false)!=true) return
        event(activity,"open",intent.getStringExtra("sessionKey") ?: "","")
        val action=intent.getStringExtra("cardioAction")
        if(action!=null) event(activity,action,intent.getStringExtra("sessionKey") ?: "",intent.getStringExtra("phase") ?: "")
        intent.removeExtra("cardioOpen"); intent.removeExtra("cardioAction")
    }
}

class CardioLiveService: Service() {
    companion object {
        const val notificationId=6033
        const val channelId="cardio_live_stats"
        var instance: CardioLiveService?=null
        private var ready: MethodChannel.Result?=null
        fun publish(context: Context, state: JSONObject, start: Boolean, result: MethodChannel.Result) {
            val active=instance
            if(active!=null) { active.applyState(state); result.success(visible(context)); return }
            if(!start) {
                // A recovered paused session is a regular notification until explicitly resumed.
                store(context,state)
                (context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager).notify(notificationId,notification(context,state))
                result.success(visible(context)); return
            }
            if(ready!=null) { result.error("live_busy","Live cardio is starting.",null); return }
            ready=result
            try {
                val intent=Intent(context,CardioLiveService::class.java).putExtra("state",state.toString())
                if(Build.VERSION.SDK_INT>=26) context.startForegroundService(intent) else context.startService(intent)
            } catch(e:Exception) { ready=null; result.error("live_start",e.message,null) }
        }
        private fun store(context: Context,state: JSONObject) {
            context.getSharedPreferences("cardio_live",MODE_PRIVATE).edit().putString("state",state.toString()).apply()
        }
        fun state(context: Context): JSONObject? = context.getSharedPreferences("cardio_live",MODE_PRIVATE).getString("state",null)?.let { JSONObject(it) }
        fun clear(context: Context) {
            ready?.error("live_stopped","Cardio display stopped.",null); ready=null
            instance?.stopSelf()
            context.stopService(Intent(context,CardioLiveService::class.java))
            context.getSharedPreferences("cardio_live",MODE_PRIVATE).edit().remove("state").apply()
            (context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager).cancel(notificationId)
        }
        fun visible(context: Context): Boolean {
            val manager=context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            return manager.areNotificationsEnabled() && (Build.VERSION.SDK_INT<26 || manager.getNotificationChannel(channelId)?.importance!=NotificationManager.IMPORTANCE_NONE)
        }
        private fun action(context: Context,s:JSONObject,name:String): PendingIntent {
            val key=s.optString("sessionKey"); val phase=s.optString("phase")
            val flags=PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            return if(name=="resume" || name=="open") {
                val intent=Intent(context,MainActivity::class.java).setAction("myroutine.cardio.$key.$name.$phase")
                    .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra("cardioOpen",true).putExtra("sessionKey",key).putExtra("phase",phase)
                if(name!="open") intent.putExtra("cardioAction",name)
                PendingIntent.getActivity(context,6034,intent,flags)
            } else {
                val intent=Intent(context,CardioLiveActionReceiver::class.java).setAction("myroutine.cardio.$key.$name.$phase")
                    .putExtra("sessionKey",key).putExtra("phase",phase).putExtra("cardioAction",name)
                PendingIntent.getBroadcast(context,6035,intent,flags)
            }
        }
        fun notification(context: Context,s: JSONObject): Notification {
            val manager=context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            if(Build.VERSION.SDK_INT>=26) {
                val channel=NotificationChannel(channelId,"Live cardio",NotificationManager.IMPORTANCE_LOW)
                channel.description="Live workout stats and controls on the lock screen"
                channel.lockscreenVisibility=Notification.VISIBILITY_PUBLIC
                manager.createNotificationChannel(channel)
            }
            val elapsed=s.optLong("elapsedMillis").coerceAtLeast(0); val sec=elapsed/1000
            val duration=String.format(Locale.US,"%02d:%02d",sec/60,sec%60)
            val distance=s.optDouble("distanceMeters",0.0)
            val km=String.format(Locale.US,"%.2f km",distance/1000)
            val phase=s.optString("phase")
            val status=when(phase){"autoPaused" -> "Auto-paused · move to resume"; "paused" -> "Paused"; else -> "Recording"}
            val pace=if(distance<20 || elapsed<=0) "—" else if(s.optString("activity")=="Cycling")
                String.format(Locale.US,"%.1f km/h",distance*3600/elapsed)
            else { val seconds=(elapsed/distance).toLong(); String.format(Locale.US,"%d:%02d /km",seconds/60,seconds%60) }
            val builder=if(Build.VERSION.SDK_INT>=26) Notification.Builder(context,channelId) else Notification.Builder(context)
            builder.setSmallIcon(R.drawable.ic_launcher_monochrome).setColor(Color.rgb(143,184,39))
                .setContentTitle("${s.optString("activity")} · $status").setContentText("$km  ·  $pace")
                .setStyle(Notification.BigTextStyle().bigText("$km  ·  $pace\nTime $duration\n$status"))
                .setWhen(System.currentTimeMillis()-elapsed).setUsesChronometer(phase=="recording")
                .setShowWhen(phase=="recording").setVisibility(Notification.VISIBILITY_PUBLIC)
                .setOngoing(true).setOnlyAlertOnce(true).setCategory(Notification.CATEGORY_SERVICE)
                .setContentIntent(action(context,s,"open"))
            if(Build.VERSION.SDK_INT>=31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            fun button(name:String,label:String,icon:Int) {
                builder.addAction(Notification.Action.Builder(Icon.createWithResource(context,icon),label,action(context,s,name)).build())
            }
            when(phase) {
                "recording" -> button("pause","Pause",android.R.drawable.ic_media_pause)
                "autoPaused" -> { button("resume","Resume now",android.R.drawable.ic_media_play); button("pause","Pause GPS",android.R.drawable.ic_media_pause) }
                else -> button("resume","Resume",android.R.drawable.ic_media_play)
            }
            button("finish","Finish",android.R.drawable.ic_menu_save)
            return builder.build()
        }
    }
    private var wake: PowerManager.WakeLock?=null
    override fun onCreate() { super.onCreate(); instance=this }
    override fun onBind(intent:Intent?): IBinder?=null
    override fun onStartCommand(intent:Intent?,flags:Int,startId:Int):Int {
        val json=intent?.getStringExtra("state")
        if(json==null) { stopSelf(); return START_NOT_STICKY }
        try { applyState(JSONObject(json)); ready?.success(visible(this)) }
        catch(e:Exception) { ready?.error("live_start",e.message,null); stopSelf() }
        finally { ready=null }
        return START_NOT_STICKY
    }
    private fun applyState(state:JSONObject) {
        store(this,state)
        startForeground(notificationId,notification(this,state))
        if(state.optBoolean("monitoring")) {
            if(wake?.isHeld!=true) {
                wake=(getSystemService(POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"MyRoutine:Cardio")
                wake?.acquire(24*60*60*1000L)
            }
        } else if(wake?.isHeld==true) wake?.release()
    }
    override fun onTaskRemoved(rootIntent:Intent?) { clear(this); super.onTaskRemoved(rootIntent) }
    override fun onDestroy() {
        if(wake?.isHeld==true) wake?.release()
        stopForeground(STOP_FOREGROUND_REMOVE)
        instance=null
        getSharedPreferences("cardio_live",MODE_PRIVATE).edit().remove("state").apply()
        super.onDestroy()
    }
}
class CardioLiveActionReceiver: BroadcastReceiver() {
    override fun onReceive(context:Context,intent:Intent) {
        val state=CardioLiveService.state(context) ?: return
        val key=intent.getStringExtra("sessionKey") ?: return
        val phase=intent.getStringExtra("phase") ?: return
        val action=intent.getStringExtra("cardioAction") ?: return
        if(key!=state.optString("sessionKey") || phase!=state.optString("phase") || action !in listOf("pause","finish")) return
        CardioLiveBridge.event(context,action,key,phase)
    }
}
