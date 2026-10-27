package com.example.myroutine

import android.Manifest
import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.os.Build
import android.speech.tts.TextToSpeech
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

object ReminderControls {
    private const val prefs = "myroutine_reminders"
    fun rows(context: Context): JSONArray = JSONArray(context.getSharedPreferences(prefs, Context.MODE_PRIVATE).getString("rows", "[]"))
    fun save(context: Context, json: String) {
        val values = JSONArray(json)
        require(values.length() <= 7)
        val days = mutableSetOf<Int>()
        for(i in 0 until values.length()) {
            val r=values.getJSONObject(i)
            require(r.getInt("day") in 1..7 && days.add(r.getInt("day")))
            require(r.getInt("hour") in 0..23 && r.getInt("minute") in 0..59 && r.get("enabled") is Boolean)
        }
        context.getSharedPreferences(prefs, Context.MODE_PRIVATE).edit().putString("rows", values.toString()).apply()
        reschedule(context)
    }
    fun next(r: JSONObject, now: Long = System.currentTimeMillis()): Long {
        val c=Calendar.getInstance().apply {
            timeInMillis=now
            set(Calendar.DAY_OF_WEEK, r.getInt("day") % 7 + 1)
            set(Calendar.HOUR_OF_DAY, r.getInt("hour")); set(Calendar.MINUTE, r.getInt("minute"))
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            if(timeInMillis <= now) add(Calendar.WEEK_OF_YEAR, 1)
        }
        return c.timeInMillis
    }
    private fun pending(context: Context, day: Int) = PendingIntent.getBroadcast(context, 4000+day,
        Intent(context, TrainingReminderReceiver::class.java).putExtra("day", day),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    fun reschedule(context: Context) {
        val manager=context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        for(day in 1..7) manager.cancel(pending(context,day))
        val values=rows(context)
        for(i in 0 until values.length()) {
            val r=values.getJSONObject(i)
            if(r.getBoolean("enabled")) manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,next(r),pending(context,r.getInt("day")))
        }
    }
    fun deliver(context: Context, day: Int) {
        val values=rows(context)
        if(!(0 until values.length()).any { val r=values.getJSONObject(it); r.getInt("day")==day && r.getBoolean("enabled") }) return
        val manager=context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if(Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel("training_reminders", "Training reminders", NotificationManager.IMPORTANCE_DEFAULT))
        val launch=PendingIntent.getActivity(context,4100,Intent(context,MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val builder=if(Build.VERSION.SDK_INT>=26) Notification.Builder(context,"training_reminders") else Notification.Builder(context)
        val notification=builder.setSmallIcon(R.drawable.ic_launcher_monochrome).setContentTitle("Time for your workout")
            .setContentText("Your next session starts with showing up. Open MyRoutine to train.")
            .setContentIntent(launch).setAutoCancel(true).build()
        if(Build.VERSION.SDK_INT<33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)==PackageManager.PERMISSION_GRANTED) manager.notify(4000+day,notification)
        reschedule(context)
    }
}
class TrainingReminderReceiver: BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) { ReminderControls.deliver(context,intent.getIntExtra("day",0)) }
}
class ReminderRescheduleReceiver: BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) { ReminderControls.reschedule(context) }
}

class TrainingSpeech(private val context: Context) {
    private var engine: TextToSpeech? = null
    private var ready=false
    private var pending: Pair<String,MethodChannel.Result>?=null
    fun speak(text: String,result: MethodChannel.Result) {
        if(engine==null) {
            pending?.second?.success(false)
            pending=Pair(text,result)
            engine=TextToSpeech(context.applicationContext) { status ->
                ready=status==TextToSpeech.SUCCESS
                if(ready) {
                    engine?.setLanguage(Locale.getDefault())
                    engine?.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                }
                val request=pending; pending=null
                if(request!=null) {
                    if(ready) request.second.success(engine?.speak(request.first,TextToSpeech.QUEUE_FLUSH,null,"cardio_cue")!=TextToSpeech.ERROR)
                    else request.second.error("speech_unavailable","Install a text-to-speech voice in Android settings.",null)
                }
                if(!ready) { engine?.shutdown(); engine=null }
            }
        } else if(!ready) { pending?.second?.success(false); pending=Pair(text,result) }
        else result.success(engine?.speak(text,TextToSpeech.QUEUE_FLUSH,null,"cardio_cue")!=TextToSpeech.ERROR)
    }
    fun stop() { pending?.second?.success(false); pending=null; engine?.stop() }
    fun close() { stop(); engine?.shutdown(); engine=null }
}
