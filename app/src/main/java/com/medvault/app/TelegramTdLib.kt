package com.medvault.app

import android.os.Handler
import android.os.Looper
import android.util.Log
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.drinkless.tdlib.Client
import org.drinkless.tdlib.TdApi
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.Semaphore
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/**
 * Small boundary around the official TDLib Java/JNI client.
 */
object TelegramTdLib {
    private const val TAG = "MedVault-Core"

    @Volatile private var nativeLoaded = false

    @Synchronized
    fun createClient(
        updateHandler: (TdApi.Object) -> Unit
    ): Client {
        // Load explicitly so a missing or incorrectly packaged ABI fails here
        // with a useful error instead of failing later during a native call.
        if (!nativeLoaded) {
            System.loadLibrary("tdjni")
            nativeLoaded = true
        }

        return Client.create(
            { update -> updateHandler(update) },
            { error -> Log.e(TAG, "Core update callback failed", error) },
            { error -> Log.e(TAG, "Core callback failed", error) }
        )
    }
}

/**
 * Strict source safety guardrails tuned for low error rates and shared-library safety:
 * - Detects FLOOD_WAIT_X / HTTP 429 and enforces exponential backoff with UI countdown state.
 * - Enforces minimum global spacing between metadata requests so rapid taps never burst.
 * - Caps active video streaming priority to max 1 file and cancels stale priorities immediately.
 * - Never cancels a file currently owned by an offline background download.
 * - Caps concurrent thumbnail downloads (max 2 in flight, priority 1) so scrolling never floods.
 * - Caps concurrent background lecture downloads to max 1 (priority 12 < stream priority 32).
 */
object TelegramTdLibGuard {
    private const val TAG = "MedVault-Guard"
    const val PRIORITY_STREAM = 32
    const val PRIORITY_PDF = 22
    const val PRIORITY_DOWNLOAD = 12
    const val PRIORITY_THUMBNAIL = 1

    private const val MIN_METADATA_SPACING_MS = 180L
    private val lastMetadataRequestMs = AtomicLong(0L)

    private val floodWaitRegex = Regex(
        "(?:FLOOD_WAIT_|retry after\\s+)(\\d+)",
        RegexOption.IGNORE_CASE
    )
    private val mutableFloodWaitUntilMs = MutableStateFlow(0L)
    val floodWaitUntilMs: StateFlow<Long> = mutableFloodWaitUntilMs
    private val consecutiveFloodHits = AtomicInteger(0)

    private val activeStreamFileId = AtomicInteger(0)
    private val activePdfFileId = AtomicInteger(0)
    private val activeDownloadFileIds = ConcurrentHashMap.newKeySet<Int>()

    // Strict single-file download queue for maximum stability and zero rate-limit bursts.
    val downloadConcurrencySemaphore = Semaphore(1, true)

    private val thumbnailQueue = ConcurrentLinkedQueue<ThumbnailRequest>()
    private val thumbnailInFlight = AtomicInteger(0)
    private val thumbnailActiveKeys = ConcurrentHashMap.newKeySet<Int>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private const val MAX_CONCURRENT_THUMBNAILS = 2

    private data class ThumbnailRequest(
        val auth: TelegramAuthManager,
        val fileId: Int,
        val onPathReady: (String) -> Unit
    )

    fun registerActiveDownload(fileId: Int) {
        if (fileId > 0) activeDownloadFileIds.add(fileId)
    }

    fun unregisterActiveDownload(fileId: Int) {
        if (fileId > 0) activeDownloadFileIds.remove(fileId)
    }

    /** Returns delay (ms) required before dispatching the next metadata request. */
    fun reserveMetadataDelayMs(): Long {
        while (true) {
            val now = System.currentTimeMillis()
            val prev = lastMetadataRequestMs.get()
            val nextAllowed = maxOf(now, prev + MIN_METADATA_SPACING_MS)
            if (lastMetadataRequestMs.compareAndSet(prev, nextAllowed)) {
                return (nextAllowed - now).coerceAtLeast(0L)
            }
        }
    }

    fun parseFloodWaitSeconds(error: TdApi.Error): Long? {
        val message = error.message.orEmpty()
        val matchSeconds = floodWaitRegex.find(message)?.groupValues?.getOrNull(1)?.toLongOrNull()
        if (matchSeconds != null && matchSeconds > 0L) return matchSeconds
        if (error.code == 429 || message.contains("TOO_MANY_REQUESTS", ignoreCase = true)) {
            return 15L
        }
        return null
    }

    fun recordErrorIfFloodWait(error: TdApi.Error): Long? {
        val baseSeconds = parseFloodWaitSeconds(error) ?: return null
        val hit = consecutiveFloodHits.incrementAndGet().coerceAtMost(5)
        val waitSeconds = (baseSeconds * (1L shl (hit - 1))).coerceIn(baseSeconds, 300L)
        val deadline = System.currentTimeMillis() + waitSeconds * 1000L
        var updated = false
        while (true) {
            val current = mutableFloodWaitUntilMs.value
            if (deadline <= current) break
            if (mutableFloodWaitUntilMs.compareAndSet(current, deadline)) {
                updated = true
                break
            }
        }
        if (updated) {
            Log.w(TAG, "Rate limit detected: pausing for ${waitSeconds}s (code=${error.code})")
        }
        return waitSeconds
    }

    fun recordSuccess() {
        if (System.currentTimeMillis() >= mutableFloodWaitUntilMs.value) {
            consecutiveFloodHits.set(0)
        }
    }

    fun isFloodWaiting(): Boolean = System.currentTimeMillis() < mutableFloodWaitUntilMs.value

    fun remainingWaitSeconds(): Long {
        val diff = mutableFloodWaitUntilMs.value - System.currentTimeMillis()
        return if (diff <= 0L) 0L else (diff + 999L) / 1000L
    }

    /** Ensures at most 1 active video stream holds high download priority. */
    fun activateStream(auth: TelegramAuthManager, fileId: Int) {
        if (fileId <= 0) return
        val previous = activeStreamFileId.getAndSet(fileId)
        if (previous > 0 && previous != fileId && previous !in activeDownloadFileIds) {
            runCatching {
                auth.sendRequest(TdApi.CancelDownloadFile(previous, false)) { }
            }
        }
    }

    fun releaseStream(auth: TelegramAuthManager, fileId: Int) {
        if (fileId <= 0) return
        if (activeStreamFileId.compareAndSet(fileId, 0) && fileId !in activeDownloadFileIds) {
            runCatching {
                auth.sendRequest(TdApi.CancelDownloadFile(fileId, false)) { }
            }
        }
    }

    /** Cancels any stale PDF download priority when switching documents. */
    fun activatePdf(auth: TelegramAuthManager, fileId: Int) {
        if (fileId <= 0) return
        val previous = activePdfFileId.getAndSet(fileId)
        if (previous > 0 && previous != fileId && previous !in activeDownloadFileIds && previous != activeStreamFileId.get()) {
            runCatching {
                auth.sendRequest(TdApi.CancelDownloadFile(previous, false)) { }
            }
        }
    }

    fun releasePdf(fileId: Int) {
        if (fileId > 0) activePdfFileId.compareAndSet(fileId, 0)
    }

    /**
     * Queues a low-priority thumbnail download with strict concurrency throttling.
     * Silently skips when flood-waiting or already in flight.
     */
    fun requestThumbnail(auth: TelegramAuthManager, fileId: Int, onPathReady: (String) -> Unit) {
        if (fileId <= 0 || isFloodWaiting()) return
        if (!thumbnailActiveKeys.add(fileId)) return
        thumbnailQueue.add(ThumbnailRequest(auth, fileId, onPathReady))
        pumpThumbnails()
    }

    private fun pumpThumbnails() {
        while (thumbnailInFlight.get() < MAX_CONCURRENT_THUMBNAILS) {
            if (isFloodWaiting()) {
                while (true) {
                    val dropped = thumbnailQueue.poll() ?: break
                    thumbnailActiveKeys.remove(dropped.fileId)
                }
                return
            }
            val next = thumbnailQueue.poll() ?: return
            thumbnailInFlight.incrementAndGet()
            val delayMs = reserveMetadataDelayMs()
            mainHandler.postDelayed({
                if (isFloodWaiting()) {
                    thumbnailActiveKeys.remove(next.fileId)
                    thumbnailInFlight.decrementAndGet()
                    return@postDelayed
                }
                next.auth.sendRequest(TdApi.DownloadFile(next.fileId, PRIORITY_THUMBNAIL, 0L, 0L, true)) { result ->
                    try {
                        when (result) {
                            is TdApi.File -> {
                                recordSuccess()
                                val path = result.local?.path
                                if (!path.isNullOrBlank() && java.io.File(path).isFile) {
                                    mainHandler.post { next.onPathReady(path) }
                                }
                            }
                            is TdApi.Error -> recordErrorIfFloodWait(result)
                        }
                    } finally {
                        thumbnailActiveKeys.remove(next.fileId)
                        thumbnailInFlight.decrementAndGet()
                        pumpThumbnails()
                    }
                }
            }, delayMs)
        }
    }
}
