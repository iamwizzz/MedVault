package com.medvault.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.work.CoroutineWorker
import androidx.work.Data
import androidx.work.ForegroundInfo
import androidx.work.WorkerParameters
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withTimeout
import org.drinkless.tdlib.TdApi
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.atomic.AtomicReference

/**
 * Bridges TDLib's persistent message-file download queue into MedVault's
 * offline library. Uses lower priority than live video streaming and enforces
 * a strict concurrency cap of max 1 active download.
 */
class TelegramDownloadWorker(
    context: Context,
    params: WorkerParameters
) : CoroutineWorker(context, params) {

    companion object {
        const val KEY_STABLE_ID = "telegram_stable_id"
        const val KEY_TITLE = "telegram_title"
        const val KEY_FILE_NAME = "telegram_file_name"
        const val KEY_MIME_TYPE = "telegram_mime_type"
        const val KEY_FILE_ID = "telegram_file_id"
        const val KEY_CHAT_ID = "telegram_chat_id"
        const val KEY_MESSAGE_ID = "telegram_message_id"
        const val KEY_TOPIC_ID = "telegram_topic_id"
        const val KEY_DURATION = "telegram_duration"
        const val KEY_FILE_SIZE = "telegram_file_size"
        const val KEY_SUBTITLE = "telegram_subtitle"
        private const val CHANNEL_ID = "medvault_telegram_downloads"
        private const val MIN_FREE_SPACE_BYTES = 50L * 1024L * 1024L
    }

    override suspend fun doWork(): Result {
        val fileId = inputData.getInt(KEY_FILE_ID, 0)
        val chatId = inputData.getLong(KEY_CHAT_ID, 0L)
        val messageId = inputData.getLong(KEY_MESSAGE_ID, 0L)
        if (fileId <= 0 || chatId == 0L || messageId == 0L) return Result.failure()

        val expectedSize = inputData.getLong(KEY_FILE_SIZE, 0L).coerceAtLeast(0L)
        val availableBytes = runCatching {
            android.os.StatFs(applicationContext.filesDir.path).availableBytes
        }.getOrDefault(Long.MAX_VALUE)
        if (availableBytes < expectedSize + MIN_FREE_SPACE_BYTES) {
            return Result.failure(
                Data.Builder().putString("error", "Not enough storage space to download this lecture.").build()
            )
        }

        createNotificationChannel()
        setProgressAsyncCompat(0, 0L, expectedSize)

        // Enforce strict concurrency cap (max 1 concurrent Telegram download).
        // Wait for permit BEFORE entering dataSync foreground service to preserve Android 15's 6-hr budget.
        var permitAcquired = false
        while (!permitAcquired) {
            coroutineContextEnsureActive()
            permitAcquired = TelegramTdLibGuard.downloadConcurrencySemaphore.tryAcquire()
            if (!permitAcquired) delay(1200)
        }

        val auth = TelegramAuthManager.getInstance(applicationContext)
        auth.start()
        TelegramTdLibGuard.registerActiveDownload(fileId)

        return try {
            setForeground(createForegroundInfo("Preparing offline lecture…", 0))

            var attempts = 0
            while (auth.currentState !is TelegramAuthManager.State.Ready && attempts < 90) {
                coroutineContextEnsureActive()
                when (auth.currentState) {
                    TelegramAuthManager.State.WaitingForPhone,
                    TelegramAuthManager.State.WaitingForCode,
                    TelegramAuthManager.State.WaitingForPassword,
                    TelegramAuthManager.State.Closed -> return Result.failure(
                        Data.Builder().putString("error", "Sign in to Telegram to download lectures.").build()
                    )
                    is TelegramAuthManager.State.Failed -> return Result.retry()
                    else -> Unit
                }
                delay(1000)
                attempts++
            }
            if (auth.currentState !is TelegramAuthManager.State.Ready) return Result.retry()

            // Respect active FLOOD_WAIT backoff before issuing TDLib download commands.
            var lastWaitSec = -1L
            while (TelegramTdLibGuard.isFloodWaiting()) {
                coroutineContextEnsureActive()
                val secs = TelegramTdLibGuard.remainingWaitSeconds()
                if (secs != lastWaitSec) {
                    lastWaitSec = secs
                    setForeground(createForegroundInfo("Paused (rate limit: ${secs}s)", 0))
                }
                delay(1000)
            }

            setForeground(createForegroundInfo("Downloading ${inputData.getString(KEY_TITLE).orEmpty()}", 0))

            val latestFile = AtomicReference<TdApi.File?>()
            val completion = CompletableDeferred<TdApi.File>()
            var lastProgressEmitMs = 0L
            val updateListener: (TdApi.Object) -> Unit = { update ->
                if (update is TdApi.UpdateFile && update.file.id == fileId) {
                    latestFile.set(update.file)
                    if (update.file.local.isDownloadingCompleted && update.file.local.path.isNotBlank()) {
                        completion.complete(update.file)
                    }
                    val now = System.currentTimeMillis()
                    if (now - lastProgressEmitMs >= 750L || update.file.local.isDownloadingCompleted) {
                        lastProgressEmitMs = now
                        val total = update.file.size.takeIf { it > 0L } ?: expectedSize
                        val downloaded = update.file.local.downloadedSize.coerceAtLeast(0L)
                        val progress = if (total > 0L) (downloaded * 100L / total).toInt().coerceIn(0, 100) else 0
                        setProgressAsyncCompat(progress, downloaded, total)
                    }
                }
            }
            auth.addUpdateListener(updateListener)
            try {
                auth.sendRequest(TdApi.GetFile(fileId)) { result ->
                    when (result) {
                        is TdApi.File -> {
                            TelegramTdLibGuard.recordSuccess()
                            latestFile.set(result)
                            if (result.local.isDownloadingCompleted && result.local.path.isNotBlank()) completion.complete(result)
                        }
                        is TdApi.Error -> TelegramTdLibGuard.recordErrorIfFloodWait(result)
                    }
                }
                // Use PRIORITY_DOWNLOAD (12) so active video playback (32) always stays smooth.
                auth.sendRequest(
                    TdApi.AddFileToDownloads(fileId, chatId, messageId, TelegramTdLibGuard.PRIORITY_DOWNLOAD)
                ) { result ->
                    when (result) {
                        is TdApi.File -> {
                            TelegramTdLibGuard.recordSuccess()
                            latestFile.set(result)
                            if (result.local.isDownloadingCompleted && result.local.path.isNotBlank()) completion.complete(result)
                        }
                        is TdApi.Error -> TelegramTdLibGuard.recordErrorIfFloodWait(result)
                    }
                }

                var lastNotifiedPercent = -1
                var lastNotifiedWaitNote = ""
                val completedFile = withTimeout(5 * 60 * 60 * 1000L) {
                    while (true) {
                        coroutineContextEnsureActive()
                        val snapshot = latestFile.get()
                        if (snapshot?.local?.isDownloadingCompleted == true && snapshot.local.path.isNotBlank()) {
                            return@withTimeout snapshot
                        }
                        if (completion.isCompleted) return@withTimeout completion.await()
                        val total = snapshot?.size?.takeIf { it > 0L } ?: expectedSize
                        val downloaded = snapshot?.local?.downloadedSize?.coerceAtLeast(0L) ?: 0L
                        val percent = if (total > 0L) (downloaded * 100L / total).toInt().coerceIn(0, 99) else 0
                        val waitNote = if (TelegramTdLibGuard.isFloodWaiting()) {
                            " (paused ${TelegramTdLibGuard.remainingWaitSeconds()}s)"
                        } else ""
                        if (percent != lastNotifiedPercent || waitNote != lastNotifiedWaitNote) {
                            lastNotifiedPercent = percent
                            lastNotifiedWaitNote = waitNote
                            setForeground(createForegroundInfo("Downloading ${inputData.getString(KEY_TITLE).orEmpty()}$waitNote", percent))
                        }
                        delay(1000)
                    }
                    throw IllegalStateException("Unreachable")
                }

                val source = File(completedFile.local.path)
                if (!source.isFile || source.length() <= 0L) return Result.retry()
                val directory = File(applicationContext.filesDir, "downloads")
                if (!directory.exists() && !directory.mkdirs()) return Result.failure()
                val safeName = (inputData.getString(KEY_FILE_NAME) ?: "lecture_$messageId.mp4")
                    .replace(Regex("[\\\\/:*?\"<>|]"), "_").ifBlank { "lecture_$messageId.mp4" }
                val destination = File(directory, "telegram_${chatId}_${messageId}_$safeName")
                if (source.canonicalPath != destination.canonicalPath) {
                    source.copyTo(destination, overwrite = true)
                    FileOutputStream(destination, true).use { it.fd.sync() }
                    // Avoid 2x disk usage: remove TDLib's duplicate cached copy once verified on disk.
                    if (destination.isFile && destination.length() == source.length()) {
                        runCatching { auth.sendRequest(TdApi.DeleteFile(fileId)) { } }
                    }
                }
                val record = DownloadedLecture(
                    fileId = inputData.getString(KEY_STABLE_ID) ?: "$chatId:$messageId",
                    name = inputData.getString(KEY_TITLE) ?: safeName,
                    localPath = destination.absolutePath,
                    downloadId = id.hashCode().toLong(),
                    downloadedAt = System.currentTimeMillis(),
                    accountId = "telegram",
                    source = "telegram",
                    chatId = chatId,
                    topicId = inputData.getInt(KEY_TOPIC_ID, 0),
                    messageId = messageId,
                    telegramFileId = fileId,
                    mimeType = inputData.getString(KEY_MIME_TYPE) ?: "video/mp4",
                    durationSeconds = inputData.getInt(KEY_DURATION, 0)
                )
                DownloadStore.save(applicationContext, record)
                setProgressAsyncCompat(100, destination.length(), destination.length())
                Result.success(
                    Data.Builder()
                        .putString("file_name", record.name)
                        .putString("file_path", destination.absolutePath)
                        .putLong("file_size", destination.length())
                        .putString("source", "telegram")
                        .putString(KEY_STABLE_ID, record.fileId)
                        .build()
                )
            } finally {
                auth.removeUpdateListener(updateListener)
            }
        } catch (cancelled: CancellationException) {
            runCatching { auth.sendRequest(TdApi.CancelDownloadFile(fileId, false)) { } }
            throw cancelled
        } catch (_: kotlinx.coroutines.TimeoutCancellationException) {
            Result.retry()
        } catch (error: java.io.IOException) {
            val msg = error.message.orEmpty()
            if (msg.contains("ENOSPC", ignoreCase = true) || msg.contains("No space", ignoreCase = true)) {
                Result.failure(Data.Builder().putString("error", "Not enough storage space.").build())
            } else {
                Result.retry()
            }
        } catch (_: Exception) {
            if (runAttemptCount >= 3) Result.failure() else Result.retry()
        } finally {
            TelegramTdLibGuard.unregisterActiveDownload(fileId)
            if (permitAcquired) TelegramTdLibGuard.downloadConcurrencySemaphore.release()
        }
    }

    private fun setProgressAsyncCompat(progress: Int, downloaded: Long, total: Long) {
        setProgressAsync(
            Data.Builder()
                .putString(KEY_TITLE, inputData.getString(KEY_TITLE) ?: "Study lecture")
                .putString(KEY_SUBTITLE, inputData.getString(KEY_SUBTITLE) ?: "Video · Library")
                .putString(DriveDownloadWorker.KEY_FILE_NAME, inputData.getString(KEY_FILE_NAME) ?: "lecture.mp4")
                .putInt("progress", progress)
                .putLong(DriveDownloadWorker.KEY_DOWNLOADED, downloaded)
                .putLong(DriveDownloadWorker.KEY_TOTAL, total)
                .putString("source", "telegram")
                .build()
        )
    }

    private suspend fun coroutineContextEnsureActive() {
        kotlinx.coroutines.currentCoroutineContext().ensureActive()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID, "Offline lecture downloads", NotificationManager.IMPORTANCE_LOW
                )
            )
        }
    }

    private fun createForegroundInfo(message: String, progress: Int): ForegroundInfo {
        val notification = NotificationCompat.Builder(applicationContext, CHANNEL_ID)
            .setContentTitle("MedVault")
            .setContentText(message)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(100, progress, progress == 0)
            .build()
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ForegroundInfo(
                id.hashCode().and(0x7fffffff), notification,
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else ForegroundInfo(id.hashCode().and(0x7fffffff), notification)
    }
}
