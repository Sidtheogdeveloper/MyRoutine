package com.example.myroutine

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onRequestPermissionsResult(requestCode:Int,permissions:Array<out String>,grantResults:IntArray){
        super.onRequestPermissionsResult(requestCode,permissions,grantResults)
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
