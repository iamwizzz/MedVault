package com.medvault.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build
import androidx.work.Data
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.util.concurrent.TimeUnit

object PlannerReminderSettings {
    private const val PREFS = "planner_reminder_settings"
    const val SESSION = "session_enabled"
    const val TASK = "task_enabled"
    const val TASK_ADVANCE = "task_advance_enabled"
    const val EXAM = "exam_enabled"
    fun enabled(context: Context, key: String, default: Boolean = true): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(key, default)
    fun set(context: Context, key: String, value: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(key, value).apply()
    }
}

object PlannerReminderScheduler {
    private const val TAG = "planner_reminder"
    private val zone: ZoneId get() = ZoneId.systemDefault()

    fun reschedule(context: Context, tasks: List<PlannerTaskEntity>, sessions: List<PlannerSessionEntity>, exams: List<PlannerExamEntity>) {
        val app = context.applicationContext
        val work = WorkManager.getInstance(app)
        work.cancelAllWorkByTag(TAG)
        val now = System.currentTimeMillis()
        if (PlannerReminderSettings.enabled(app, PlannerReminderSettings.SESSION)) {
            sessions.filter { it.status == "PLANNED" }.forEach { session ->
                enqueue(app, "session:${session.id}", session.title, "Your study session starts in 15 minutes", session.startAt - TimeUnit.MINUTES.toMillis(15), now)
            }
        }
        val taskDueEnabled = PlannerReminderSettings.enabled(app, PlannerReminderSettings.TASK)
        val taskAdvanceEnabled = PlannerReminderSettings.enabled(app, PlannerReminderSettings.TASK_ADVANCE, false)
        if (taskDueEnabled || taskAdvanceEnabled) {
            tasks.filter { it.status != "COMPLETED" && it.dueDate.isNotBlank() }.forEach { task ->
                val date = runCatching { LocalDate.parse(task.dueDate) }.getOrNull() ?: return@forEach
                if (taskDueEnabled) {
                    val dueAt = date.atTime(9, 0).atZone(zone).toInstant().toEpochMilli()
                    enqueue(app, "task:${task.id}:due", task.title, "This task is due today", dueAt, now)
                }
                if (taskAdvanceEnabled) {
                    enqueue(app, "task:${task.id}:advance", task.title, "This task is due tomorrow", date.minusDays(1).atTime(9, 0).atZone(zone).toInstant().toEpochMilli(), now)
                }
            }
        }
        if (PlannerReminderSettings.enabled(app, PlannerReminderSettings.EXAM)) {
            exams.forEach { exam ->
                val examDate = Instant.ofEpochMilli(exam.examDate).atZone(zone).toLocalDate()
                listOf(7, 3, 1).forEach { days ->
                    val at = examDate.minusDays(days.toLong()).atTime(9, 0).atZone(zone).toInstant().toEpochMilli()
                    enqueue(app, "exam:${exam.id}:$days", exam.name, "${days} day(s) until this exam", at, now)
                }
            }
        }
    }

    private fun enqueue(context: Context, key: String, title: String, message: String, at: Long, now: Long) {
        if (at <= now) return
        val data: Data = workDataOf("title" to title, "message" to message, "key" to key)
        val request = OneTimeWorkRequestBuilder<PlannerReminderWorker>()
            .setInputData(data)
            .setInitialDelay(at - now, TimeUnit.MILLISECONDS)
            .addTag(TAG)
            .build()
        WorkManager.getInstance(context).enqueueUniqueWork("planner:$key", androidx.work.ExistingWorkPolicy.REPLACE, request)
    }
}

class PlannerReminderWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    @Suppress("DEPRECATION")
    override fun doWork(): Result {
        val title = inputData.getString("title") ?: "Study Planner"
        val message = inputData.getString("message") ?: "You have a planned study activity"
        val key = inputData.getString("key") ?: id.toString()
        val manager = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!manager.areNotificationsEnabled()) return Result.success()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL_ID, "Study Planner reminders", NotificationManager.IMPORTANCE_DEFAULT).apply { description = "Reminders for study sessions, tasks and exams" })
        }
        val launchIntent = applicationContext.packageManager.getLaunchIntentForPackage(applicationContext.packageName)
        val pendingIntent = launchIntent?.let {
            PendingIntent.getActivity(applicationContext, key.hashCode(), it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val notification = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            android.app.Notification.Builder(applicationContext, CHANNEL_ID)
        } else {
            android.app.Notification.Builder(applicationContext)
        }.setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(message)
            .setAutoCancel(true)
            .apply { if (pendingIntent != null) setContentIntent(pendingIntent) }
            .build()
        manager.notify(key.hashCode(), notification)
        return Result.success()
    }

    companion object { const val CHANNEL_ID = "planner_reminders" }
}