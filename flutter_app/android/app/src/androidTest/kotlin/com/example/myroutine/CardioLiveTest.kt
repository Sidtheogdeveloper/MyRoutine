package com.example.myroutine

import android.app.Notification
import android.content.Context
import android.content.Intent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.flutter.plugin.common.EventChannel
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CardioLiveTest {
    private val context=InstrumentationRegistry.getInstrumentation().targetContext
    private fun state(phase:String="recording")=JSONObject().put("sessionKey","current")
        .put("activity","Running").put("phase",phase).put("elapsedMillis",123000)
        .put("distanceMeters",1000.0).put("monitoring",true)
    @Test fun notificationShowsPublicLiveMetricsAndPhaseSpecificControls() {
        val running=CardioLiveService.notification(context,state())
        assertEquals(Notification.VISIBILITY_PUBLIC,running.visibility)
        assertTrue(running.flags and Notification.FLAG_ONGOING_EVENT != 0)
        assertTrue(running.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
        assertTrue(running.extras.getCharSequence(Notification.EXTRA_TEXT).toString().contains("1.00 km"))
        assertEquals(listOf("Pause","Finish"),running.actions.map { it.title.toString() })
        val auto=CardioLiveService.notification(context,state("autoPaused"))
        assertFalse(auto.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
        assertEquals(listOf("Resume now","Pause GPS","Finish"),auto.actions.map { it.title.toString() })
        val paused=CardioLiveService.notification(context,state("paused"))
        assertEquals(listOf("Resume","Finish"),paused.actions.map { it.title.toString() })
    }
    @Test fun oldSessionAndOldPhaseNotificationActionsAreIgnored() {
        val prefs=context.getSharedPreferences("cardio_live",Context.MODE_PRIVATE)
        val previous=prefs.getString("state",null)
        val oldSink=CardioLiveBridge.sink
        val events=mutableListOf<Any?>()
        CardioLiveBridge.sink=object:EventChannel.EventSink {
            override fun success(event:Any?) { events.add(event) }
            override fun error(code:String,message:String?,details:Any?) {}
            override fun endOfStream() {}
        }
        fun action(key:String,phase:String)=Intent().putExtra("sessionKey",key).putExtra("phase",phase).putExtra("cardioAction","pause")
        try {
            prefs.edit().putString("state",state().toString()).commit()
            val receiver=CardioLiveActionReceiver()
            receiver.onReceive(context,action("old","recording"))
            receiver.onReceive(context,action("current","paused"))
            assertEquals(0,events.size)
            receiver.onReceive(context,action("current","recording"))
            assertEquals(1,events.size)
            prefs.edit().putString("state",state("autoPaused").toString()).commit()
            receiver.onReceive(context,action("current","recording"))
            assertEquals(1,events.size)
        } finally {
            CardioLiveBridge.sink=oldSink
            if(previous==null) prefs.edit().remove("state").commit() else prefs.edit().putString("state",previous).commit()
        }
    }
}
