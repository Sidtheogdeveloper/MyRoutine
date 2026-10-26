package com.example.myroutine

import android.content.Context
import android.content.Intent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RestActionsTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private fun deadline() = context.getSharedPreferences("flutter_rest",Context.MODE_PRIVATE).getLong("deadline",0)
    @After fun cleanUp(){RestControls.cancel(context)}
    @Test fun extendAndSkipPersistAcrossReceiverInstances(){
        val original = System.currentTimeMillis()+180000
        RestControls.schedule(context,original)
        RestActionReceiver().onReceive(context,Intent("extend").putExtra("deadline",original))
        assertEquals(original+30000,deadline())
        RestActionReceiver().onReceive(context,Intent("skip").putExtra("deadline",original+30000))
        assertEquals(0L,deadline())
    }
    @Test fun staleNotificationCannotCancelANewerRest(){
        val old=System.currentTimeMillis()+180000
        RestControls.schedule(context,old)
        RestControls.schedule(context,old+60000)
        RestActionReceiver().onReceive(context,Intent("skip").putExtra("deadline",old))
        assertEquals(old+60000,deadline())
        RestActionReceiver().onReceive(context,Intent("extend").putExtra("deadline",old))
        assertEquals(old+60000,deadline())
    }
}
