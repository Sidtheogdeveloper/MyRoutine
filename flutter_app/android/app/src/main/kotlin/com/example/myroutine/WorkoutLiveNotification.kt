package com.example.myroutine

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import java.util.Locale

internal data class WorkoutLiveState(
    val title: String,
    val startedAtMillis: Long,
    val elapsedSeconds: Int,
    val completedSets: Int,
    val totalSets: Int,
    val paused: Boolean,
)

internal object WorkoutLiveNotification {
    private const val channelId = "strength_workout_live"
    private const val notificationId = 4243
    private const val timeoutMillis = 8 * 60 * 60 * 1000L
    private const val promotionExtra = "android.requestPromotedOngoing"

    fun publish(context: Context, state: WorkoutLiveState): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return false
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false

        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(
                channelId,
                "Live workouts",
                NotificationManager.IMPORTANCE_LOW,
            ).apply { lockscreenVisibility = Notification.VISIBILITY_PRIVATE })
            if (manager.getNotificationChannel(channelId)?.importance == NotificationManager.IMPORTANCE_NONE) {
                return false
            }
        }

        return try {
            manager.notify(notificationId, build(context, state))
            true
        } catch (_: SecurityException) {
            false
        }
    }

    fun clear(context: Context) {
        context.getSystemService(NotificationManager::class.java)?.cancel(notificationId)
    }

    internal fun build(context: Context, state: WorkoutLiveState): Notification {
        val elapsed = state.elapsedSeconds.coerceAtLeast(0)
        val total = state.totalSets.coerceAtLeast(0)
        val completed = state.completedSets.coerceIn(0, total)
        val sets = if (total == 0) "Add exercises to track sets" else "$completed of $total sets completed"
        val time = String.format(Locale.ROOT, "%d:%02d", elapsed / 60, elapsed % 60)
        val status = if (state.paused) "Paused" else "Workout in progress"
        val launch = PendingIntent.getActivity(
            context,
            notificationId,
            Intent(context, MainActivity::class.java).addFlags(
                Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP,
            ),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val redacted = builder(context)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle("MyRoutine")
            .setContentText(status)
            .setShowWhen(false)
            .setContentIntent(launch)
            .build()

        val now = System.currentTimeMillis()
        val timerBase = state.startedAtMillis.takeIf { it in 1..now } ?: (now - elapsed * 1000L)
        val notification = builder(context)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle(state.title.trim().take(84).ifBlank { "Workout" })
            .setContentText(if (state.paused) "$sets · $status · $time" else sets)
            .setContentIntent(launch)
            .setPublicVersion(redacted)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setShowWhen(!state.paused)
            .setUsesChronometer(!state.paused)
            .setWhen(timerBase)

        if (Build.VERSION.SDK_INT >= 26) notification.setTimeoutAfter(timeoutMillis)
        if (Build.VERSION.SDK_INT >= 36) {
            if (!state.paused) {
                // The notification extra also works on Android 16 builds without the builder setter.
                notification.addExtras(Bundle().apply { putBoolean(promotionExtra, true) })
                if (total in 1..99) notification.setShortCriticalText("$completed/$total")
            }
            if (total > 0) notification.setStyle(Notification.ProgressStyle()
                .setProgressSegments(listOf(Notification.ProgressStyle.Segment(total).setColor(Color.rgb(143, 184, 39))))
                .setProgress(completed))
        } else if (total > 0) {
            notification.setProgress(total, completed, false)
        }
        return notification.build()
    }

    @Suppress("DEPRECATION")
    private fun builder(context: Context): Notification.Builder = if (Build.VERSION.SDK_INT >= 26) {
        Notification.Builder(context, channelId)
    } else {
        Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
    }
}
