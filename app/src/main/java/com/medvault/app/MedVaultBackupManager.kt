package com.medvault.app

import android.content.Context
import android.net.Uri
import androidx.room.withTransaction
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.InputStreamReader
import java.io.OutputStreamWriter

/**
 * Zero-cloud local JSON backup & restore for MedVault study progress:
 * - Study Planner (subjects, topics, tasks, sessions, exams, exam-subject links)
 * - Video timestamps & tags
 * - Bookmarks & PDF page bookmarks / last-read pages
 * - Telegram watch history & exact resume positions
 * - QBank & Daily Dose stats, mistakes, bookmarks
 * - User preferences (profile name, edition, playback speed, auto-play, reminders)
 */
object MedVaultBackupManager {
    private const val BACKUP_SCHEMA_VERSION = 1

    suspend fun exportToUri(context: Context, uri: Uri): Result<String> = withContext(Dispatchers.IO) {
        runCatching {
            val db = PlannerDatabase.get(context)
            val subjects = db.subjects().observeAll().first()
            val topics = db.topics().observeAllActive().first()
            val tasks = db.tasks().observeAll().first()
            val sessions = db.sessions().observeAll().first()
            val exams = db.exams().observeAll().first()

            val plannerJson = JSONObject().apply {
                put("subjects", JSONArray().apply {
                    subjects.forEach {
                        put(
                            JSONObject()
                                .put("id", it.id)
                                .put("name", it.name)
                                .put("shortName", it.shortName)
                                .put("colorArgb", it.colorArgb)
                                .put("icon", it.icon)
                                .put("sortOrder", it.sortOrder)
                                .put("isArchived", it.isArchived)
                                .put("createdAt", it.createdAt)
                        )
                    }
                })
                put("topics", JSONArray().apply {
                    topics.forEach {
                        put(
                            JSONObject()
                                .put("id", it.id)
                                .put("subjectId", it.subjectId)
                                .put("name", it.name)
                                .put("parentTopicId", it.parentTopicId ?: JSONObject.NULL)
                                .put("sortOrder", it.sortOrder)
                                .put("isArchived", it.isArchived)
                                .put("createdAt", it.createdAt)
                        )
                    }
                })
                put("tasks", JSONArray().apply {
                    tasks.forEach {
                        put(
                            JSONObject()
                                .put("id", it.id)
                                .put("title", it.title)
                                .put("subjectName", it.subjectName)
                                .put("dueDate", it.dueDate)
                                .put("status", it.status)
                                .put("type", it.type)
                                .put("priority", it.priority)
                                .put("durationMinutes", it.durationMinutes)
                                .put("notes", it.notes)
                                .put("subjectId", it.subjectId ?: JSONObject.NULL)
                                .put("topicId", it.topicId ?: JSONObject.NULL)
                                .put("createdAt", it.createdAt)
                                .put("completedAt", it.completedAt ?: JSONObject.NULL)
                        )
                    }
                })
                put("sessions", JSONArray().apply {
                    sessions.forEach {
                        put(
                            JSONObject()
                                .put("id", it.id)
                                .put("title", it.title)
                                .put("taskId", it.taskId ?: JSONObject.NULL)
                                .put("subjectId", it.subjectId ?: JSONObject.NULL)
                                .put("topicId", it.topicId ?: JSONObject.NULL)
                                .put("startAt", it.startAt)
                                .put("endAt", it.endAt)
                                .put("status", it.status)
                                .put("actualDurationMinutes", it.actualDurationMinutes ?: JSONObject.NULL)
                                .put("notes", it.notes)
                                .put("createdAt", it.createdAt)
                        )
                    }
                })
                put("exams", JSONArray().apply {
                    exams.forEach { exam ->
                        val subjectIds = db.exams().subjectIdsForExam(exam.id)
                        put(
                            JSONObject()
                                .put("id", exam.id)
                                .put("name", exam.name)
                                .put("type", exam.type)
                                .put("examDate", exam.examDate)
                                .put("notes", exam.notes)
                                .put("createdAt", exam.createdAt)
                                .put("subjectIds", JSONArray(subjectIds))
                        )
                    }
                })
            }

            val bookmarksPrefs = context.getSharedPreferences("medvault_bookmarks", Context.MODE_PRIVATE)
            val bookmarksJson = JSONObject()
            bookmarksPrefs.all.forEach { (k, v) -> if (v is String) bookmarksJson.put(k, v) }

            val historyPrefs = context.getSharedPreferences("telegram_watch_history", Context.MODE_PRIVATE)
            val historyJson = JSONObject()
            historyPrefs.all.forEach { (k, v) -> if (v is String) historyJson.put(k, v) }

            val positionsPrefs = context.getSharedPreferences("telegram_playback_local", Context.MODE_PRIVATE)
            val positionsJson = JSONObject()
            positionsPrefs.all.forEach { (k, v) -> if (v is Long) positionsJson.put(k, v) }

            val appPrefs = context.getSharedPreferences("medvault_app_settings", Context.MODE_PRIVATE)
            val profilePrefs = context.getSharedPreferences("medvault_profile", Context.MODE_PRIVATE)
            val prefsJson = JSONObject()
                .put("activeEdition", appPrefs.getString("active_edition", "M"))
                .put("playbackSpeed", appPrefs.getFloat("playback_speed", 1f).toDouble())
                .put("autoPlayNext", appPrefs.getBoolean("auto_play_next", true))
                .put("displayName", profilePrefs.getString("display_name", "Medical student"))
                .put("reminderSession", PlannerReminderSettings.enabled(context, PlannerReminderSettings.SESSION))
                .put("reminderTask", PlannerReminderSettings.enabled(context, PlannerReminderSettings.TASK))
                .put("reminderTaskAdvance", PlannerReminderSettings.enabled(context, PlannerReminderSettings.TASK_ADVANCE, false))
                .put("reminderExam", PlannerReminderSettings.enabled(context, PlannerReminderSettings.EXAM))

            val backup = JSONObject()
                .put("schemaVersion", BACKUP_SCHEMA_VERSION)
                .put("exportedAt", System.currentTimeMillis())
                .put("planner", plannerJson)
                .put("timestamps", TimestampStore.toBackupJson(context))
                .put("bookmarks", bookmarksJson)
                .put("pdfReader", PdfReaderStore.toBackupJson(context))
                .put("watchHistory", historyJson)
                .put("playbackPositions", positionsJson)
                .put("qbank", QBankStore.toBackupJson(context))
                .put("preferences", prefsJson)

            val output = context.contentResolver.openOutputStream(uri)
                ?: throw IllegalStateException("Could not open backup destination.")
            OutputStreamWriter(output, Charsets.UTF_8).use { writer ->
                writer.write(backup.toString(2))
            }
            "Exported backup (${tasks.size} tasks, ${exams.size} exams, ${historyJson.length()} watch records)"
        }
    }

    suspend fun importFromUri(context: Context, uri: Uri): Result<String> = withContext(Dispatchers.IO) {
        runCatching {
            val input = context.contentResolver.openInputStream(uri)
                ?: throw IllegalStateException("Could not open selected backup file.")
            val raw = InputStreamReader(input, Charsets.UTF_8).use { it.readText() }
            val backup = JSONObject(raw)
            require(backup.optInt("schemaVersion", 0) in 1..BACKUP_SCHEMA_VERSION) {
                "Unsupported backup format version."
            }

            var restoredTasks = 0
            backup.optJSONObject("planner")?.let { planner ->
                val db = PlannerDatabase.get(context)
                db.withTransaction {
                    planner.optJSONArray("subjects")?.let { arr ->
                        for (i in 0 until arr.length()) {
                            val o = arr.optJSONObject(i) ?: continue
                            db.subjects().upsert(
                                PlannerSubjectEntity(
                                    id = o.getString("id"),
                                    name = o.getString("name"),
                                    shortName = o.optString("shortName"),
                                    colorArgb = o.optLong("colorArgb", 0L),
                                    icon = o.optString("icon"),
                                    sortOrder = o.optInt("sortOrder", 0),
                                    isArchived = o.optBoolean("isArchived", false),
                                    createdAt = o.optLong("createdAt", System.currentTimeMillis())
                                )
                            )
                        }
                    }
                    planner.optJSONArray("topics")?.let { arr ->
                        for (i in 0 until arr.length()) {
                            val o = arr.optJSONObject(i) ?: continue
                            db.topics().upsert(
                                PlannerTopicEntity(
                                    id = o.getString("id"),
                                    subjectId = o.getString("subjectId"),
                                    name = o.getString("name"),
                                    parentTopicId = o.optString("parentTopicId").takeIf { it.isNotBlank() && it != "null" },
                                    sortOrder = o.optInt("sortOrder", 0),
                                    isArchived = o.optBoolean("isArchived", false),
                                    createdAt = o.optLong("createdAt", System.currentTimeMillis())
                                )
                            )
                        }
                    }
                    planner.optJSONArray("tasks")?.let { arr ->
                        for (i in 0 until arr.length()) {
                            val o = arr.optJSONObject(i) ?: continue
                            db.tasks().upsert(
                                PlannerTaskEntity(
                                    id = o.getLong("id"),
                                    title = o.getString("title"),
                                    subjectName = o.optString("subjectName"),
                                    dueDate = o.optString("dueDate"),
                                    status = o.optString("status", "PENDING"),
                                    type = o.optString("type", "Study"),
                                    priority = o.optString("priority", "Normal"),
                                    durationMinutes = o.optInt("durationMinutes", 0),
                                    notes = o.optString("notes"),
                                    subjectId = o.optString("subjectId").takeIf { it.isNotBlank() && it != "null" },
                                    topicId = o.optString("topicId").takeIf { it.isNotBlank() && it != "null" },
                                    createdAt = o.optLong("createdAt", System.currentTimeMillis()),
                                    completedAt = if (o.isNull("completedAt")) null else o.optLong("completedAt")
                                )
                            )
                            restoredTasks++
                        }
                    }
                    planner.optJSONArray("sessions")?.let { arr ->
                        for (i in 0 until arr.length()) {
                            val o = arr.optJSONObject(i) ?: continue
                            db.sessions().upsert(
                                PlannerSessionEntity(
                                    id = o.getString("id"),
                                    title = o.getString("title"),
                                    taskId = if (o.isNull("taskId")) null else o.optLong("taskId"),
                                    subjectId = o.optString("subjectId").takeIf { it.isNotBlank() && it != "null" },
                                    topicId = o.optString("topicId").takeIf { it.isNotBlank() && it != "null" },
                                    startAt = o.getLong("startAt"),
                                    endAt = o.getLong("endAt"),
                                    status = o.optString("status", "PLANNED"),
                                    actualDurationMinutes = if (o.isNull("actualDurationMinutes")) null else o.optInt("actualDurationMinutes"),
                                    notes = o.optString("notes"),
                                    createdAt = o.optLong("createdAt", System.currentTimeMillis())
                                )
                            )
                        }
                    }
                    planner.optJSONArray("exams")?.let { arr ->
                        for (i in 0 until arr.length()) {
                            val o = arr.optJSONObject(i) ?: continue
                            val examId = o.getString("id")
                            db.exams().upsert(
                                PlannerExamEntity(
                                    id = examId,
                                    name = o.getString("name"),
                                    type = o.optString("type", "Internal"),
                                    examDate = o.getLong("examDate"),
                                    notes = o.optString("notes"),
                                    createdAt = o.optLong("createdAt", System.currentTimeMillis())
                                )
                            )
                            o.optJSONArray("subjectIds")?.let { sIds ->
                                db.exams().clearExamSubjects(examId)
                                val refs = buildList {
                                    for (j in 0 until sIds.length()) {
                                        val sid = sIds.optString(j)
                                        if (sid.isNotBlank()) add(PlannerExamSubjectCrossRef(examId, sid))
                                    }
                                }
                                if (refs.isNotEmpty()) db.exams().setExamSubjects(refs)
                            }
                        }
                    }
                }
            }

            backup.optJSONObject("timestamps")?.let { TimestampStore.restoreFromBackupJson(context, it) }
            backup.optJSONObject("bookmarks")?.let { bm ->
                val editor = context.getSharedPreferences("medvault_bookmarks", Context.MODE_PRIVATE).edit()
                val keys = bm.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    editor.putString(k, bm.optString(k))
                }
                editor.apply()
            }
            backup.optJSONObject("pdfReader")?.let { PdfReaderStore.restoreFromBackupJson(context, it) }
            backup.optJSONObject("watchHistory")?.let { hist ->
                val editor = context.getSharedPreferences("telegram_watch_history", Context.MODE_PRIVATE).edit()
                val keys = hist.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    editor.putString(k, hist.optString(k))
                }
                editor.apply()
            }
            backup.optJSONObject("playbackPositions")?.let { pos ->
                val editor = context.getSharedPreferences("telegram_playback_local", Context.MODE_PRIVATE).edit()
                val keys = pos.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    editor.putLong(k, pos.optLong(k, 0L))
                }
                editor.apply()
            }
            backup.optJSONObject("qbank")?.let { QBankStore.restoreFromBackupJson(context, it) }
            backup.optJSONObject("preferences")?.let { prefs ->
                context.getSharedPreferences("medvault_app_settings", Context.MODE_PRIVATE).edit()
                    .putString("active_edition", prefs.optString("activeEdition", "M"))
                    .putFloat("playback_speed", prefs.optDouble("playbackSpeed", 1.0).toFloat())
                    .putBoolean("auto_play_next", prefs.optBoolean("autoPlayNext", true))
                    .apply()
                prefs.optString("displayName").takeIf { it.isNotBlank() }?.let { name ->
                    context.getSharedPreferences("medvault_profile", Context.MODE_PRIVATE).edit()
                        .putString("display_name", name).apply()
                }
                PlannerReminderSettings.set(context, PlannerReminderSettings.SESSION, prefs.optBoolean("reminderSession", true))
                PlannerReminderSettings.set(context, PlannerReminderSettings.TASK, prefs.optBoolean("reminderTask", true))
                PlannerReminderSettings.set(context, PlannerReminderSettings.TASK_ADVANCE, prefs.optBoolean("reminderTaskAdvance", false))
                PlannerReminderSettings.set(context, PlannerReminderSettings.EXAM, prefs.optBoolean("reminderExam", true))
            }

            "Restored backup ($restoredTasks planner tasks & study progress)"
        }
    }
}
