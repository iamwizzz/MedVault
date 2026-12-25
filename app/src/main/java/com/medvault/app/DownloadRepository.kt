package com.medvault.app

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.lifecycle.Observer
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import org.json.JSONObject

enum class DownloadMediaType { VIDEO, PDF }
enum class DownloadStatus { DOWNLOADING, PAUSED, COMPLETED, FAILED }

data class ActiveDownload(
    val fileId: String,
    val title: String,
    val subtitle: String,
    val type: DownloadMediaType,
    val downloadedBytes: Long,
    val totalBytes: Long,
    val progress: Float,
    val status: DownloadStatus,
    val workInfo: WorkInfo?
)

class DownloadRepository(context: Context) {
    private val appContext = context.applicationContext
    private val workManager = WorkManager.getInstance(appContext)
    private val mutableActiveDownloads = MutableStateFlow<List<ActiveDownload>>(emptyList())
    val activeDownloads: StateFlow<List<ActiveDownload>> = mutableActiveDownloads

    private val downloadObserver = Observer<List<WorkInfo>> { workItems ->
        mutableActiveDownloads.value = workItems.orEmpty().mapNotNull { work ->
            val isTelegram = "medvault_source_telegram" in work.tags
            val telegramId = work.tags.firstOrNull { it.startsWith("medvault_telegram_id_") }
                ?.removePrefix("medvault_telegram_id_")
            val driveFileId = if (isTelegram) null else work.tags.firstOrNull {
                it.startsWith(UNIQUE_WORK_PREFIX) && it != UNIQUE_WORK_PREFIX
            }?.removePrefix(UNIQUE_WORK_PREFIX)
            val stableId = telegramId ?: driveFileId ?: work.id.toString()
            val driveAccountKey = work.tags.firstOrNull { it.startsWith(ACCOUNT_TAG_PREFIX) }
                ?.removePrefix(ACCOUNT_TAG_PREFIX)
            val drivePaused = !isTelegram && !driveFileId.isNullOrBlank() && !driveAccountKey.isNullOrBlank() &&
                "$driveAccountKey:$driveFileId" in pausedIds(appContext)
            val isPaused = if (isTelegram) stableId in telegramPausedIds() else drivePaused
            if (work.state == WorkInfo.State.CANCELLED && !isPaused) return@mapNotNull null
            if (work.state == WorkInfo.State.SUCCEEDED) return@mapNotNull null
            val source = if (isTelegram) "Library" else "Cloud"
            val displayTitle = work.progress.getString(TelegramDownloadWorker.KEY_TITLE)
                ?: work.progress.getString(DriveDownloadWorker.KEY_FILE_NAME) ?: work.outputData.getString("file_name") ?: "Download"
            val subtitle = work.progress.getString(TelegramDownloadWorker.KEY_SUBTITLE)
                ?: "$source · video"
            val type = if (displayTitle.endsWith(".pdf", true)) DownloadMediaType.PDF else DownloadMediaType.VIDEO
            val downloaded = work.progress.getLong(DriveDownloadWorker.KEY_DOWNLOADED, 0L).coerceAtLeast(0L)
            val total = work.progress.getLong(DriveDownloadWorker.KEY_TOTAL, 0L).coerceAtLeast(0L)
            val percent = work.progress.getInt("progress", 0).coerceIn(0, 100)
            val status = when {
                work.state == WorkInfo.State.FAILED -> DownloadStatus.FAILED
                isPaused || work.state == WorkInfo.State.CANCELLED -> DownloadStatus.PAUSED
                else -> DownloadStatus.DOWNLOADING
            }
            ActiveDownload(stableId, displayTitle, subtitle, type, downloaded, total,
                if (total > 0L) (downloaded.toFloat() / total).coerceIn(0f, 1f) else percent / 100f,
                status, work)
        }.distinctBy { it.fileId }
    }

    init {
        observeAll().observeForever(downloadObserver)
    }

    companion object {
        private const val DOWNLOAD_TAG = "medvault_download"
        private const val SOURCE_TAG_PREFIX = "medvault_source_"
        private const val UNIQUE_WORK_PREFIX = "medvault_download_"
        private const val ACCOUNT_TAG_PREFIX = "medvault_account_"
        private const val PREFS = "medvault_download_controls"
        private const val PAUSED_IDS = "paused_file_ids"
        private const val TELEGRAM_META = "telegram_download_metadata"
        private const val TELEGRAM_PAUSED = "telegram_paused_ids"

        fun accountKey(accountId: String): String {
            val bytes = MessageDigest.getInstance("SHA-256")
                .digest(accountId.toByteArray(Charsets.UTF_8))
            return bytes.take(8).joinToString("") { "%02x".format(it) }
        }

        private fun workName(file: DriveItem) =
            "$UNIQUE_WORK_PREFIX" + accountKey(file.accountId) + "_" + file.id

        private fun pausedKey(fileId: String, accountId: String) =
            accountKey(accountId) + ":" + fileId

        fun pausedIds(context: Context): Set<String> =
            context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getStringSet(PAUSED_IDS, emptySet())?.toSet() ?: emptySet()

        fun isPaused(context: Context, fileId: String, accountId: String = "default"): Boolean =
            pausedKey(fileId, accountId) in pausedIds(context)

        private fun setPaused(context: Context, fileId: String, accountId: String, paused: Boolean) {
            val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val ids = prefs.getStringSet(PAUSED_IDS, emptySet())?.toMutableSet() ?: mutableSetOf()
            val key = pausedKey(fileId, accountId)
            if (paused) ids.add(key) else ids.remove(key)
            prefs.edit().putStringSet(PAUSED_IDS, ids).apply()
        }

        fun displayState(state: WorkInfo.State): String = when (state) {
            WorkInfo.State.ENQUEUED -> "Queued"
            WorkInfo.State.RUNNING -> "Downloading"
            WorkInfo.State.SUCCEEDED -> "Downloaded"
            WorkInfo.State.FAILED -> "Failed"
            WorkInfo.State.BLOCKED -> "Waiting"
            WorkInfo.State.CANCELLED -> "Cancelled"
        }
    }

    private fun request(file: DriveItem) =
        OneTimeWorkRequestBuilder<DriveDownloadWorker>()
            .setInputData(
                Data.Builder()
                    .putString(DriveDownloadWorker.KEY_FILE_ID, file.id)
                    .putString(DriveDownloadWorker.KEY_FILE_NAME, file.name)
                    .putString(DriveDownloadWorker.KEY_ACCOUNT_ID, file.accountId)
                    .build()
            )
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .addTag(DOWNLOAD_TAG)
            .addTag("$UNIQUE_WORK_PREFIX" + file.id)
            .addTag(ACCOUNT_TAG_PREFIX + accountKey(file.accountId))
            .build()

    fun enqueue(file: DriveItem): UUID {
        setPaused(appContext, file.id, file.accountId, false)
        val request = request(file)
        workManager.enqueueUniqueWork(workName(file), ExistingWorkPolicy.KEEP, request)
        return request.id
    }

    private fun telegramData(json: JSONObject): Data = Data.Builder()
        .putString(TelegramDownloadWorker.KEY_STABLE_ID, json.getString("stableId"))
        .putString(TelegramDownloadWorker.KEY_TITLE, json.getString("title"))
        .putString(TelegramDownloadWorker.KEY_FILE_NAME, json.getString("fileName"))
        .putString(TelegramDownloadWorker.KEY_MIME_TYPE, json.getString("mimeType"))
        .putString(TelegramDownloadWorker.KEY_SUBTITLE, json.optString("subjectName").takeIf { it.isNotBlank() }?.let { "$it • Video" } ?: "Video · Library")
        .putInt(TelegramDownloadWorker.KEY_FILE_ID, json.getInt("fileId"))
        .putLong(TelegramDownloadWorker.KEY_CHAT_ID, json.getLong("chatId"))
        .putLong(TelegramDownloadWorker.KEY_MESSAGE_ID, json.getLong("messageId"))
        .putInt(TelegramDownloadWorker.KEY_TOPIC_ID, json.getInt("topicId"))
        .putInt(TelegramDownloadWorker.KEY_DURATION, json.getInt("durationSeconds"))
        .putLong(TelegramDownloadWorker.KEY_FILE_SIZE, json.getLong("fileSizeBytes"))
        .build()

    private fun telegramJson(lecture: TelegramLecture) = JSONObject().apply {
        put("stableId", lecture.stableId); put("title", lecture.title)
        put("fileName", lecture.fileName); put("mimeType", lecture.mimeType)
        put("fileId", lecture.fileId); put("chatId", lecture.chatId)
        put("messageId", lecture.messageId); put("topicId", lecture.topicId)
        put("durationSeconds", lecture.durationSeconds); put("fileSizeBytes", lecture.fileSizeBytes)
        put("subjectName", lecture.subjectName)
    }

    private fun enqueueTelegramData(stableId: String, json: JSONObject, policy: ExistingWorkPolicy): UUID {
        val uniqueKey = "telegram_" + json.getLong("chatId") + "_" + json.getLong("messageId")
        val constraints = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.CONNECTED)
            .build()
        val request = OneTimeWorkRequestBuilder<TelegramDownloadWorker>()
            .setInputData(telegramData(json))
            .setConstraints(constraints)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30L, java.util.concurrent.TimeUnit.SECONDS)
            .addTag(DOWNLOAD_TAG)
            .addTag(SOURCE_TAG_PREFIX + "telegram")
            .addTag("medvault_telegram_id_" + stableId)
            .addTag(UNIQUE_WORK_PREFIX + uniqueKey)
            .build()
        workManager.enqueueUniqueWork(UNIQUE_WORK_PREFIX + uniqueKey, policy, request)
        return request.id
    }

    private fun telegramPausedIds(): Set<String> = appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        .getStringSet(TELEGRAM_PAUSED, emptySet())?.toSet() ?: emptySet()

    private fun setTelegramPaused(stableId: String, paused: Boolean) {
        val prefs = appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val ids = prefs.getStringSet(TELEGRAM_PAUSED, emptySet())?.toMutableSet() ?: mutableSetOf()
        if (paused) ids.add(stableId) else ids.remove(stableId)
        prefs.edit().putStringSet(TELEGRAM_PAUSED, ids).apply()
    }

    fun enqueueTelegram(lecture: TelegramLecture): UUID {
        val json = telegramJson(lecture)
        appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(TELEGRAM_META + ":" + lecture.stableId, json.toString()).apply()
        setTelegramPaused(lecture.stableId, false)
        return enqueueTelegramData(lecture.stableId, json, ExistingWorkPolicy.KEEP)
    }

    fun pauseTelegram(work: WorkInfo, stableId: String) {
        setTelegramPaused(stableId, true)
        workManager.cancelWorkById(work.id)
    }

    fun resumeTelegram(stableId: String): UUID? {
        val prefs = appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val raw = prefs.getString(TELEGRAM_META + ":" + stableId, null) ?: return null
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        setTelegramPaused(stableId, false)
        return enqueueTelegramData(stableId, json, ExistingWorkPolicy.REPLACE)
    }

    fun cancelTelegram(work: WorkInfo?, stableId: String) {
        if (work != null) workManager.cancelWorkById(work.id)
        setTelegramPaused(stableId, false)
        appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .remove(TELEGRAM_META + ":" + stableId).apply()
    }

    fun observeAll() = workManager.getWorkInfosByTagLiveData(DOWNLOAD_TAG)
    fun observe(id: UUID) = workManager.getWorkInfoByIdLiveData(id)

    fun pause(id: UUID, fileId: String, accountId: String = "default") {
        setPaused(appContext, fileId, accountId, true)
        workManager.cancelWorkById(id)
    }

    fun resume(file: DriveItem): UUID {
        setPaused(appContext, file.id, file.accountId, false)
        val request = request(file)
        workManager.enqueueUniqueWork(workName(file), ExistingWorkPolicy.REPLACE, request)
        return request.id
    }

    fun cancel(id: UUID, fileId: String, accountId: String = "default") {
        setPaused(appContext, fileId, accountId, false)
        workManager.cancelWorkById(id)
        val prefix = accountKey(accountId) + "_" + fileId + "_"
        File(appContext.filesDir, "downloads").listFiles()
            ?.filter { it.name.startsWith(prefix) && it.name.endsWith(".part") }
            ?.forEach { it.delete() }
    }

    fun cancelAll() {
        appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(PAUSED_IDS).apply()
        workManager.cancelAllWorkByTag(DOWNLOAD_TAG)
    }

    fun pruneWork() = workManager.pruneWork()
}
