package com.example.myroutine

import android.Manifest
import android.app.*
import android.content.*
import android.database.sqlite.SQLiteDatabase
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

class RoutinePlatform(private val activity: MainActivity, private val engine: FlutterEngine) {
    fun register() {
        CardioLiveBridge.register(activity,io.flutter.plugin.common.EventChannel(engine.dartExecutor.binaryMessenger,"com.example.myroutine/cardio_actions"))
        MethodChannel(engine.dartExecutor.binaryMessenger, "com.example.myroutine/platform").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "cardioLive" -> {
                        val state=JSONObject(call.arguments as Map<*,*>)
                        CardioLiveService.publish(activity,state,call.argument<Boolean>("start") ?: false,result)
                    }
                    "clearCardioLive" -> { CardioLiveService.clear(activity); result.success(null) }
                    "workoutLive" -> result.success(
                        WorkoutLiveNotification.publish(activity, WorkoutLiveState(
                            title = call.argument<String>("title").orEmpty(),
                            startedAtMillis = call.argument<Number>("startedAtMillis")?.toLong() ?: 0L,
                            elapsedSeconds = call.argument<Number>("elapsedSeconds")?.toInt() ?: 0,
                            completedSets = call.argument<Number>("completedSets")?.toInt() ?: 0,
                            totalSets = call.argument<Number>("totalSets")?.toInt() ?: 0,
                            paused = call.argument<Boolean>("paused") == true,
                        ))
                    )
                    "clearWorkoutLive" -> { WorkoutLiveNotification.clear(activity); result.success(null) }
                    "openMapCopyright" -> {
                        activity.startActivity(Intent(Intent.ACTION_VIEW,android.net.Uri.parse("https://www.openstreetmap.org/copyright")))
                        result.success(null)
                    }
                    "transcribeSet" -> activity.setDictation.start(result)
                    "cancelTranscription" -> { activity.setDictation.cancel(); result.success(null) }
                    "speak" -> activity.trainingSpeech.speak(call.argument<String>("text") ?: "",result)
                    "stopSpeech" -> { activity.trainingSpeech.stop(); result.success(null) }
                    "reminders" -> { ReminderControls.save(activity,call.argument<String>("json") ?: "[]"); result.success(null) }
                    "startCardioSteps" -> activity.cardioSteps.start(result)
                    "readCardioSteps" -> result.success(activity.cardioSteps.count())
                    "stopCardioSteps" -> result.success(activity.cardioSteps.stop())
                    "cardioNotifications" -> {
                        if (Build.VERSION.SDK_INT >= 33 && activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            if(activity.cardioPermissionResult!=null){result.error("permission_busy","A notification permission request is already open.",null)}
                            else {
                                activity.cardioPermissionResult=result
                                activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS),43)
                            }
                        } else result.success(true)
                    }
                    "legacyData" -> result.success(legacyData())
                    "rest" -> {
                        if (Build.VERSION.SDK_INT >= 33 && activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 42)
                        }
                        val seconds = call.argument<Int>("seconds") ?: 90
                        RestControls.schedule(activity, System.currentTimeMillis() + seconds.coerceIn(1,3600) * 1000L)
                        result.success(null)
                    }
                    "cancelRest" -> {
                        RestControls.cancel(activity)
                        result.success(null)
                    }
                    "restState" -> {
                        val prefs = activity.getSharedPreferences("flutter_rest", Context.MODE_PRIVATE)
                        result.success(if (prefs.contains("deadline")) mapOf("deadline" to prefs.getLong("deadline",0)) else null)
                    }
                    "requestPreciseRest" -> {
                        val alarm=activity.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                        if(Build.VERSION.SDK_INT>=31 && !alarm.canScheduleExactAlarms())activity.startActivity(Intent(android.provider.Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,android.net.Uri.parse("package:${activity.packageName}")))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("platform_error", e.message, null) }
        }
    }
    private fun legacyData(): String? {
        val path = activity.getDatabasePath("myroutine_database")
        if (!path.exists()) return null
        val root = JSONObject()
        // Never changes or deletes the original Room database.
        SQLiteDatabase.openDatabase(path.path, null, SQLiteDatabase.OPEN_READONLY).use { database ->
            for (table in listOf("exercises", "workouts", "workout_sets", "user_profile", "weekly_routines", "routine_exercises")) {
                val values = JSONArray()
                database.rawQuery("SELECT * FROM $table", null).use { cursor ->
                    while (cursor.moveToNext()) {
                        val row = JSONObject()
                        for (i in 0 until cursor.columnCount) {
                            val value: Any = when (cursor.getType(i)) {
                                android.database.Cursor.FIELD_TYPE_NULL -> JSONObject.NULL
                                android.database.Cursor.FIELD_TYPE_INTEGER -> cursor.getLong(i)
                                android.database.Cursor.FIELD_TYPE_FLOAT -> cursor.getDouble(i)
                                else -> cursor.getString(i)
                            }
                            row.put(cursor.getColumnName(i), value)
                        }
                        values.put(row)
                    }
                }
                root.put(table, values)
            }
        }
        val training = JSONObject()
        for ((key, value) in activity.getSharedPreferences("training", Context.MODE_PRIVATE).all) training.put(key, if (value is Set<*>) JSONArray(value.toList()) else value)
        root.put("training", training)
        root.put("draft", activity.getSharedPreferences("workout_draft", Context.MODE_PRIVATE).getString("session", null) ?: JSONObject.NULL)
        return root.toString()
    }
}
class RestReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val current = context.getSharedPreferences("flutter_rest",Context.MODE_PRIVATE).getLong("deadline",0)
        if(current != 0L && current == intent.getLongExtra("deadline",0)) RestControls.notify(context,current,true)
    }
}
class RestActionReceiver : BroadcastReceiver() {
    override fun onReceive(context:Context,intent:Intent) {
        val current = context.getSharedPreferences("flutter_rest",Context.MODE_PRIVATE).getLong("deadline",0)
        if(current == 0L || current != intent.getLongExtra("deadline",0)) return
        if(intent.action == "skip") RestControls.cancel(context)
        if(intent.action == "extend") RestControls.schedule(context, maxOf(System.currentTimeMillis(),current)+30000L)
    }
}
object RestControls {
    private const val channel = "workout_rest"
    private fun pending(context:Context,deadline:Long)=PendingIntent.getBroadcast(context,42,Intent(context,RestReceiver::class.java).putExtra("deadline",deadline),PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    fun schedule(context:Context,deadline:Long){
        context.getSharedPreferences("flutter_rest",Context.MODE_PRIVATE).edit().putLong("deadline",deadline).commit()
        val alarm=context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        if(Build.VERSION.SDK_INT<31 || alarm.canScheduleExactAlarms())alarm.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,deadline,pending(context,deadline))
        else alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,deadline,pending(context,deadline))
        notify(context,deadline,false)
    }
    fun cancel(context:Context){
        context.getSharedPreferences("flutter_rest",Context.MODE_PRIVATE).edit().putLong("deadline",0).commit()
        (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(pending(context,0))
        (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(42)
    }
    fun notify(context:Context,deadline:Long,complete:Boolean){
        val manager=context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if(Build.VERSION.SDK_INT>=26)manager.createNotificationChannel(NotificationChannel(channel,"Workout rest",NotificationManager.IMPORTANCE_HIGH).apply{lockscreenVisibility=Notification.VISIBILITY_PUBLIC})
        val open=PendingIntent.getActivity(context,42,Intent(context,MainActivity::class.java),PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        fun action(name:String,request:Int)=PendingIntent.getBroadcast(context,request,Intent(context,RestActionReceiver::class.java).setAction(name).putExtra("deadline",deadline),PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val builder=if(Build.VERSION.SDK_INT>=26)Notification.Builder(context,channel)else Notification.Builder(context)
        builder.setSmallIcon(android.R.drawable.ic_lock_idle_alarm).setContentTitle(if(complete)"Rest complete" else "Rest between sets").setContentText(if(complete)"Ready for your next set?" else "Your rest timer is running.").setContentIntent(open).setVisibility(Notification.VISIBILITY_PUBLIC).setOngoing(!complete).setOnlyAlertOnce(!complete)
            .addAction(Notification.Action.Builder(null,if(complete)"Dismiss" else "Skip",action("skip",43)).build())
            .addAction(Notification.Action.Builder(null,"+30 seconds",action("extend",44)).build())
        if(!complete)builder.setWhen(deadline).setShowWhen(true).setUsesChronometer(true).setChronometerCountDown(true)
        try{manager.notify(42,builder.build())}catch(_:SecurityException){ }
    }
}
