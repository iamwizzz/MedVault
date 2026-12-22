package com.medvault.app

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate

/**
 * Local zero-cloud persistence for QBank & Daily Dose progress:
 * streak, daily completion, accuracy, attempt history, mistakes, and bookmarks.
 */
object QBankStore {
    private const val PREFS = "medvault_qbank_stats"
    private const val KEY_STREAK = "streak"
    private const val KEY_LAST_DAILY_DATE = "last_daily_date"
    private const val KEY_TOTAL_ATTEMPTED = "total_attempted"
    private const val KEY_TOTAL_CORRECT = "total_correct"
    private const val KEY_MISTAKES = "mistake_ids"
    private const val KEY_BOOKMARKS = "bookmark_ids"
    private const val KEY_HISTORY = "attempt_history"

    data class Stats(
        val streak: Int,
        val dailyCompletedToday: Boolean,
        val totalAttempted: Int,
        val totalCorrect: Int,
        val mistakeIds: Set<Int>,
        val bookmarkedIds: Set<Int>
    ) {
        val accuracyPercent: Int
            get() = if (totalAttempted <= 0) 0 else (totalCorrect * 100 / totalAttempted)
    }

    fun load(context: Context): Stats {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val today = LocalDate.now().toString()
        val lastDaily = prefs.getString(KEY_LAST_DAILY_DATE, "").orEmpty()
        val rawStreak = prefs.getInt(KEY_STREAK, 0)
        val activeStreak = if (lastDaily == today || lastDaily == LocalDate.now().minusDays(1).toString()) rawStreak else 0
        val mistakes = prefs.getStringSet(KEY_MISTAKES, emptySet()).orEmpty().mapNotNull { it.toIntOrNull() }.toSet()
        val bookmarks = prefs.getStringSet(KEY_BOOKMARKS, emptySet()).orEmpty().mapNotNull { it.toIntOrNull() }.toSet()
        return Stats(
            streak = activeStreak,
            dailyCompletedToday = lastDaily == today,
            totalAttempted = prefs.getInt(KEY_TOTAL_ATTEMPTED, 0),
            totalCorrect = prefs.getInt(KEY_TOTAL_CORRECT, 0),
            mistakeIds = mistakes,
            bookmarkedIds = bookmarks
        )
    }

    fun recordAttempt(context: Context, mcqId: Int, correct: Boolean, dailyMode: Boolean): Stats {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val today = LocalDate.now().toString()
        val yesterday = LocalDate.now().minusDays(1).toString()
        val lastDaily = prefs.getString(KEY_LAST_DAILY_DATE, "").orEmpty()
        var streak = prefs.getInt(KEY_STREAK, 0)
        val editor = prefs.edit()
        if (dailyMode && lastDaily != today) {
            streak = if (lastDaily == yesterday) streak + 1 else 1
            editor.putInt(KEY_STREAK, streak).putString(KEY_LAST_DAILY_DATE, today)
        }
        val attempted = prefs.getInt(KEY_TOTAL_ATTEMPTED, 0) + 1
        val correctCount = prefs.getInt(KEY_TOTAL_CORRECT, 0) + if (correct) 1 else 0
        val mistakes = prefs.getStringSet(KEY_MISTAKES, emptySet()).orEmpty().toMutableSet()
        if (correct) mistakes.remove(mcqId.toString()) else mistakes.add(mcqId.toString())

        val historyRaw = prefs.getString(KEY_HISTORY, "[]") ?: "[]"
        val historyArr = runCatching { JSONArray(historyRaw) }.getOrDefault(JSONArray())
        historyArr.put(JSONObject().put("id", mcqId).put("correct", correct).put("ts", System.currentTimeMillis()))
        val trimmed = if (historyArr.length() > 200) {
            JSONArray().apply {
                for (i in historyArr.length() - 200 until historyArr.length()) put(historyArr.get(i))
            }
        } else historyArr

        editor.putInt(KEY_TOTAL_ATTEMPTED, attempted)
            .putInt(KEY_TOTAL_CORRECT, correctCount)
            .putStringSet(KEY_MISTAKES, mistakes)
            .putString(KEY_HISTORY, trimmed.toString())
            .apply()
        return load(context)
    }

    fun toggleBookmark(context: Context, mcqId: Int): Boolean {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val set = prefs.getStringSet(KEY_BOOKMARKS, emptySet()).orEmpty().toMutableSet()
        val key = mcqId.toString()
        val added = if (key in set) { set.remove(key); false } else { set.add(key); true }
        prefs.edit().putStringSet(KEY_BOOKMARKS, set).apply()
        return added
    }

    fun toBackupJson(context: Context): JSONObject {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return JSONObject()
            .put("streak", prefs.getInt(KEY_STREAK, 0))
            .put("lastDailyDate", prefs.getString(KEY_LAST_DAILY_DATE, ""))
            .put("totalAttempted", prefs.getInt(KEY_TOTAL_ATTEMPTED, 0))
            .put("totalCorrect", prefs.getInt(KEY_TOTAL_CORRECT, 0))
            .put("mistakes", JSONArray(prefs.getStringSet(KEY_MISTAKES, emptySet()).orEmpty().toList()))
            .put("bookmarks", JSONArray(prefs.getStringSet(KEY_BOOKMARKS, emptySet()).orEmpty().toList()))
            .put("history", prefs.getString(KEY_HISTORY, "[]"))
    }

    fun restoreFromBackupJson(context: Context, root: JSONObject) {
        val mistakes = mutableSetOf<String>()
        root.optJSONArray("mistakes")?.let { arr ->
            for (i in 0 until arr.length()) mistakes.add(arr.optString(i))
        }
        val bookmarks = mutableSetOf<String>()
        root.optJSONArray("bookmarks")?.let { arr ->
            for (i in 0 until arr.length()) bookmarks.add(arr.optString(i))
        }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putInt(KEY_STREAK, root.optInt("streak", 0))
            .putString(KEY_LAST_DAILY_DATE, root.optString("lastDailyDate", ""))
            .putInt(KEY_TOTAL_ATTEMPTED, root.optInt("totalAttempted", 0))
            .putInt(KEY_TOTAL_CORRECT, root.optInt("totalCorrect", 0))
            .putStringSet(KEY_MISTAKES, mistakes)
            .putStringSet(KEY_BOOKMARKS, bookmarks)
            .putString(KEY_HISTORY, root.optString("history", "[]"))
            .apply()
    }
}
