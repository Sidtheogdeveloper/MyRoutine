package com.example.myroutine

import android.app.Notification
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class WorkoutLiveNotificationTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val state = WorkoutLiveState(
        title = "Upper Body",
        startedAtMillis = System.currentTimeMillis() - 61000,
        elapsedSeconds = 61,
        completedSets = 3,
        totalSets = 10,
        paused = false,
    )

    @Test
    fun activeWorkoutShowsProgressAndKeepsDetailsPrivate() {
        val notification = WorkoutLiveNotification.build(context, state)

        assertEquals("Upper Body", notification.extras.getCharSequence(Notification.EXTRA_TITLE))
        assertEquals("3 of 10 sets completed", notification.extras.getCharSequence(Notification.EXTRA_TEXT))
        assertTrue(notification.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
        assertEquals(state.startedAtMillis, notification.`when`)
        assertEquals(Notification.VISIBILITY_PRIVATE, notification.visibility)
        assertEquals("MyRoutine", notification.publicVersion.extras.getCharSequence(Notification.EXTRA_TITLE))
        assertEquals("Workout in progress", notification.publicVersion.extras.getCharSequence(Notification.EXTRA_TEXT))
        assertNotNull(notification.contentIntent)
        assertTrue(notification.flags and Notification.FLAG_ONGOING_EVENT != 0)
        assertEquals(Build.VERSION.SDK_INT >= 36, notification.extras.getBoolean("android.requestPromotedOngoing"))
    }

    @Test
    fun pausedWorkoutShowsFixedTimeAndSkipsPromotion() {
        val notification = WorkoutLiveNotification.build(context, state.copy(paused = true))

        assertEquals("3 of 10 sets completed · Paused · 1:01", notification.extras.getCharSequence(Notification.EXTRA_TEXT))
        assertFalse(notification.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
        assertFalse(notification.extras.getBoolean("android.requestPromotedOngoing"))
    }
}
