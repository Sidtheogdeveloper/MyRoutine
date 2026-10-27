package com.example.myroutine

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.Calendar

@RunWith(AndroidJUnit4::class)
class TrainingRemindersTest {
    @Test fun nextReminderUsesLocalWeekdayAndRollsForwardAfterTime() {
        val monday = Calendar.getInstance().apply { set(2026,Calendar.OCTOBER,26,17,0,0); set(Calendar.MILLISECOND,0) }
        val row=JSONObject("""{"day":1,"hour":18,"minute":30,"enabled":true}""")
        val first=Calendar.getInstance().apply { timeInMillis=ReminderControls.next(row,monday.timeInMillis) }
        assertEquals(Calendar.MONDAY,first.get(Calendar.DAY_OF_WEEK))
        assertEquals(18,first.get(Calendar.HOUR_OF_DAY)); assertEquals(30,first.get(Calendar.MINUTE))
        assertEquals(26,first.get(Calendar.DAY_OF_MONTH))
        val next=Calendar.getInstance().apply { timeInMillis=ReminderControls.next(row,first.timeInMillis) }
        assertEquals(Calendar.MONDAY,next.get(Calendar.DAY_OF_WEEK))
        assertTrue(next.timeInMillis>first.timeInMillis)
        assertEquals(18,next.get(Calendar.HOUR_OF_DAY))
    }
    @Test fun scheduleSettingsPersistAndCanBeDisabled() {
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val original=ReminderControls.rows(context).toString()
        try {
            ReminderControls.save(context,"""[{"day":2,"hour":7,"minute":15,"enabled":true}]""")
            assertEquals(7,ReminderControls.rows(context).getJSONObject(0).getInt("hour"))
            ReminderControls.save(context,"[]")
            assertEquals(0,ReminderControls.rows(context).length())
        } finally { ReminderControls.save(context,original) }
    }
}
