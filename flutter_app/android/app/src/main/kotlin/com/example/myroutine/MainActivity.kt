package com.example.myroutine

import android.app.NotificationChannel
import android.app.NotificationManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import android.content.Intent
import android.os.Build
import android.os.Bundle

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("myroutine_community", "Community activity", NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
        CardioLiveBridge.open(this, intent)
    }
    override fun onNewIntent(intent:Intent) { super.onNewIntent(intent); CardioLiveBridge.open(this,intent) }
    val setDictation by lazy { SetDictation(this) }
    val trainingSpeech by lazy { TrainingSpeech(this) }
    internal val cardioSteps by lazy { CardioSteps(this) }
    override fun onDestroy() { CardioLiveService.clear(this); trainingSpeech.close(); setDictation.cancel(); cardioSteps.close(); super.onDestroy() }
    var cardioPermissionResult: io.flutter.plugin.common.MethodChannel.Result? = null
    override fun onRequestPermissionsResult(requestCode:Int,permissions:Array<out String>,grantResults:IntArray){
        super.onRequestPermissionsResult(requestCode,permissions,grantResults)
        if (requestCode == CardioSteps.permissionRequest) {
            cardioSteps.permission(grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED)
        }
        if (requestCode == 44) setDictation.permission(grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED)
        if(requestCode==43){
            cardioPermissionResult?.success(grantResults.firstOrNull()==android.content.pm.PackageManager.PERMISSION_GRANTED)
            cardioPermissionResult=null
        }
        if(requestCode==42 && grantResults.firstOrNull()==android.content.pm.PackageManager.PERMISSION_GRANTED){
            val deadline=getSharedPreferences("flutter_rest",android.content.Context.MODE_PRIVATE).getLong("deadline",0)
            if(deadline>System.currentTimeMillis())RestControls.notify(this,deadline,false)
        }
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        RoutinePlatform(this, flutterEngine).register()
    }
}
