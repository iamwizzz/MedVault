package com.medvault.app

import android.content.Context
import androidx.room.ColumnInfo
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.Transaction
import androidx.room.Upsert
import androidx.room.withTransaction
import kotlinx.coroutines.flow.Flow
import org.json.JSONArray

/**
 * Persistent data layer for the Study Planner.
 *
 * The legacy SharedPreferences task list is intentionally retained after import.
 * It is only marked as imported after a successful Room transaction.
 */
@Entity(tableName = "planner_subjects", indices = [Index(value = ["name"], unique = true)])
data class PlannerSubjectEntity(
    @PrimaryKey val id: String,
    val name: String,
    val shortName: String = "",
    val colorArgb: Long = 0L,
    val icon: String = "",
    val sortOrder: Int = 0,
    val isArchived: Boolean = false,
    val createdAt: Long = System.currentTimeMillis()
)

@Entity(
    tableName = "planner_topics",
    foreignKeys = [
        ForeignKey(
            entity = PlannerSubjectEntity::class,
            parentColumns = ["id"],
            childColumns = ["subjectId"],
            onDelete = ForeignKey.RESTRICT
        ),
        ForeignKey(
            entity = PlannerTopicEntity::class,
            parentColumns = ["id"],
            childColumns = ["parentTopicId"],
            onDelete = ForeignKey.SET_NULL
        )
    ],
    indices = [Index("subjectId"), Index("parentTopicId")]
)
data class PlannerTopicEntity(
    @PrimaryKey val id: String,
    val subjectId: String,
    val name: String,
    val parentTopicId: String? = null,
    val sortOrder: Int = 0,
    val isArchived: Boolean = false,
    val createdAt: Long = System.currentTimeMillis()
)

@Entity(
    tableName = "planner_tasks",
    foreignKeys = [
        ForeignKey(
            entity = PlannerSubjectEntity::class,
            parentColumns = ["id"],
            childColumns = ["subjectId"],
            onDelete = ForeignKey.SET_NULL
        ),
        ForeignKey(
            entity = PlannerTopicEntity::class,
            parentColumns = ["id"],
            childColumns = ["topicId"],
            onDelete = ForeignKey.SET_NULL
        )
    ],
    indices = [Index("subjectId"), Index("topicId"), Index("dueDate"), Index("status")]
)
data class PlannerTaskEntity(
    @PrimaryKey val id: Long,
    val title: String,
    val subjectName: String = "",
    val dueDate: String = "",
    val status: String = "PENDING",
    val type: String = "Study",
    val priority: String = "Normal",
    val durationMinutes: Int = 0,
    val notes: String = "",
    val subjectId: String? = null,
    val topicId: String? = null,
    val createdAt: Long = System.currentTimeMillis(),
    val completedAt: Long? = null
)

@Entity(
    tableName = "planner_sessions",
    foreignKeys = [
        ForeignKey(
            entity = PlannerTaskEntity::class,
            parentColumns = ["id"],
            childColumns = ["taskId"],
            onDelete = ForeignKey.SET_NULL
        ),
        ForeignKey(
            entity = PlannerSubjectEntity::class,
            parentColumns = ["id"],
            childColumns = ["subjectId"],
            onDelete = ForeignKey.SET_NULL
        ),
        ForeignKey(
            entity = PlannerTopicEntity::class,
            parentColumns = ["id"],
            childColumns = ["topicId"],
            onDelete = ForeignKey.SET_NULL
        )
    ],
    indices = [Index("taskId"), Index("subjectId"), Index("topicId"), Index("startAt")]
)
data class PlannerSessionEntity(
    @PrimaryKey val id: String,
    val title: String,
    val taskId: Long? = null,
    val subjectId: String? = null,
    val topicId: String? = null,
    val startAt: Long,
    val endAt: Long,
    val status: String = "PLANNED",
    val actualDurationMinutes: Int? = null,
    val notes: String = "",
    val createdAt: Long = System.currentTimeMillis()
)

@Entity(tableName = "planner_exams", indices = [Index("examDate")])
data class PlannerExamEntity(
    @PrimaryKey val id: String,
    val name: String,
    val type: String = "Internal",
    val examDate: Long,
    val notes: String = "",
    val createdAt: Long = System.currentTimeMillis()
)

@Entity(
    tableName = "planner_exam_subjects",
    primaryKeys = ["examId", "subjectId"],
    foreignKeys = [
        ForeignKey(entity = PlannerExamEntity::class, parentColumns = ["id"], childColumns = ["examId"], onDelete = ForeignKey.CASCADE),
        ForeignKey(entity = PlannerSubjectEntity::class, parentColumns = ["id"], childColumns = ["subjectId"], onDelete = ForeignKey.CASCADE)
    ],
    indices = [Index("subjectId")]
)
data class PlannerExamSubjectCrossRef(
    val examId: String,
    val subjectId: String
)

@Entity(tableName = "planner_settings")
data class PlannerSettingEntity(
    @PrimaryKey val key: String,
    val value: String
)

@Dao
interface PlannerTaskDao {
    @Query("SELECT * FROM planner_tasks ORDER BY CASE WHEN dueDate = '' THEN 1 ELSE 0 END, dueDate ASC, CASE priority WHEN 'High' THEN 0 WHEN 'Normal' THEN 1 ELSE 2 END")
    fun observeAll(): Flow<List<PlannerTaskEntity>>

    @Query("SELECT * FROM planner_tasks WHERE id = :id LIMIT 1")
    suspend fun getById(id: Long): PlannerTaskEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertAll(tasks: List<PlannerTaskEntity>)

    @Upsert
    suspend fun upsert(task: PlannerTaskEntity)

    @Query("DELETE FROM planner_tasks WHERE id = :id")
    suspend fun deleteById(id: Long)

    @Query("SELECT COUNT(*) FROM planner_tasks")
    fun observeCount(): Flow<Int>

    @Query("UPDATE planner_tasks SET dueDate = :today WHERE status != 'COMPLETED' AND dueDate != '' AND dueDate < :today")
    suspend fun moveOverdueToDate(today: String)
}

@Dao
interface PlannerSubjectDao {
    @Query("SELECT * FROM planner_subjects WHERE isArchived = 0 ORDER BY sortOrder, name COLLATE NOCASE")
    fun observeActive(): Flow<List<PlannerSubjectEntity>>

    @Query("SELECT * FROM planner_subjects ORDER BY sortOrder, name COLLATE NOCASE")
    fun observeAll(): Flow<List<PlannerSubjectEntity>>

    @Upsert
    suspend fun upsert(subject: PlannerSubjectEntity)

    @Query("UPDATE planner_subjects SET isArchived = 1 WHERE id = :id")
    suspend fun archive(id: String)
}

@Dao
interface PlannerTopicDao {
    @Query("SELECT * FROM planner_topics WHERE subjectId = :subjectId AND isArchived = 0 ORDER BY sortOrder, name COLLATE NOCASE")
    fun observeForSubject(subjectId: String): Flow<List<PlannerTopicEntity>>

    @Query("SELECT t.* FROM planner_topics t INNER JOIN planner_subjects s ON s.id = t.subjectId WHERE t.isArchived = 0 AND s.isArchived = 0 ORDER BY t.sortOrder, t.name COLLATE NOCASE")
    fun observeAllActive(): Flow<List<PlannerTopicEntity>>

    @Upsert
    suspend fun upsert(topic: PlannerTopicEntity)

    @Query("UPDATE planner_topics SET isArchived = 1 WHERE id = :id OR parentTopicId = :id")
    suspend fun archive(id: String)
}

@Dao
interface PlannerSessionDao {
    @Query("SELECT * FROM planner_sessions ORDER BY startAt")
    fun observeAll(): Flow<List<PlannerSessionEntity>>

    @Query("SELECT * FROM planner_sessions WHERE endAt > :from AND startAt < :until ORDER BY startAt")
    fun observeBetween(from: Long, until: Long): Flow<List<PlannerSessionEntity>>

    @Query("SELECT * FROM planner_sessions WHERE status = 'PLANNED' AND endAt > :startAt AND startAt < :endAt AND id != :excludeId LIMIT 1")
    suspend fun findPlannedOverlap(startAt: Long, endAt: Long, excludeId: String): PlannerSessionEntity?

    @Query("SELECT * FROM planner_sessions WHERE taskId = :taskId ORDER BY startAt")
    fun observeForTask(taskId: Long): Flow<List<PlannerSessionEntity>>

    @Upsert
    suspend fun upsert(session: PlannerSessionEntity)

    @Query("DELETE FROM planner_sessions WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("UPDATE planner_sessions SET status = :status, actualDurationMinutes = :actualDuration WHERE id = :id")
    suspend fun updateCompletion(id: String, status: String, actualDuration: Int?)
}

@Dao
interface PlannerExamDao {
    @Query("SELECT * FROM planner_exams ORDER BY examDate")
    fun observeAll(): Flow<List<PlannerExamEntity>>

    @Query("SELECT * FROM planner_exams WHERE examDate >= :from AND examDate < :until ORDER BY examDate")
    fun observeBetween(from: Long, until: Long): Flow<List<PlannerExamEntity>>

    @Query("DELETE FROM planner_exams WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM planner_exam_subjects WHERE examId = :examId")
    suspend fun clearExamSubjects(examId: String)

    @Query("SELECT GROUP_CONCAT(s.name, ', ') FROM planner_subjects s INNER JOIN planner_exam_subjects x ON x.subjectId = s.id WHERE x.examId = :examId AND s.isArchived = 0")
    fun observeSubjectNames(examId: String): Flow<String?>

    @Upsert
    suspend fun upsert(exam: PlannerExamEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun setExamSubjects(links: List<PlannerExamSubjectCrossRef>)

    @Query("SELECT subjectId FROM planner_exam_subjects WHERE examId = :examId")
    suspend fun subjectIdsForExam(examId: String): List<String>
}

@Database(
    entities = [
        PlannerSubjectEntity::class,
        PlannerTopicEntity::class,
        PlannerTaskEntity::class,
        PlannerSessionEntity::class,
        PlannerExamEntity::class,
        PlannerExamSubjectCrossRef::class,
        PlannerSettingEntity::class
    ],
    version = 1,
    exportSchema = false
)
abstract class PlannerDatabase : RoomDatabase() {
    abstract fun tasks(): PlannerTaskDao
    abstract fun subjects(): PlannerSubjectDao
    abstract fun topics(): PlannerTopicDao
    abstract fun sessions(): PlannerSessionDao
    abstract fun exams(): PlannerExamDao

    companion object {
        @Volatile private var INSTANCE: PlannerDatabase? = null

        fun get(context: Context): PlannerDatabase =
            INSTANCE ?: synchronized(this) {
                INSTANCE ?: Room.databaseBuilder(
                    context.applicationContext,
                    PlannerDatabase::class.java,
                    "medvault_study_planner.db"
                ).build().also { INSTANCE = it }
            }
    }
}

/**
 * One-time, idempotent import of the old JSON task list into Room.
 * Old preferences are not deleted, so the source remains recoverable.
 */
object PlannerLegacyImporter {
    private const val PREFS_NAME = "medvault_study_planner"
    private const val TASKS_KEY = "tasks"
    private const val IMPORT_PREFS = "medvault_study_planner_migration"
    private const val IMPORTED_KEY = "legacy_tasks_imported_v1"

    suspend fun importIfNeeded(context: Context, database: PlannerDatabase) {
        val migrationPrefs = context.getSharedPreferences(IMPORT_PREFS, Context.MODE_PRIVATE)
        if (migrationPrefs.getBoolean(IMPORTED_KEY, false)) return

        val legacyPrefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = legacyPrefs.getString(TASKS_KEY, null)
        val importedTasks = if (raw.isNullOrBlank()) {
            emptyList()
        } else {
            val array = JSONArray(raw) // malformed JSON throws; migration flag remains unset
            (0 until array.length()).mapNotNull { index ->
                val item = array.optJSONObject(index) ?: return@mapNotNull null
                val id = item.optLong("id", 0L)
                val title = item.optString("title").trim()
                if (id <= 0L || title.isBlank()) return@mapNotNull null
                val done = item.optBoolean("done", false)
                PlannerTaskEntity(
                    id = id,
                    title = title,
                    subjectName = item.optString("subject"),
                    dueDate = item.optString("due"),
                    status = if (done) "COMPLETED" else "PENDING",
                    type = item.optString("type", "Study"),
                    priority = item.optString("priority", "Normal"),
                    durationMinutes = item.optInt("durationMinutes", 0).coerceAtLeast(0),
                    notes = item.optString("notes"),
                    completedAt = if (done) System.currentTimeMillis() else null
                )
            }
        }

        database.withTransaction {
            database.tasks().insertAll(importedTasks)
        }

        check(migrationPrefs.edit().putBoolean(IMPORTED_KEY, true).commit()) {
            "Could not record Study Planner migration state"
        }
    }
}
