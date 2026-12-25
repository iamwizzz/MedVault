package com.medvault.app

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import org.drinkless.tdlib.TdApi
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/** Bounded-range Telegram source for Media3. Enforces single active stream priority and flood-wait guards. */
class TelegramRangeDataSource(
    private val auth: TelegramAuthManager,
    private val fileId: Int,
    initialFileSize: Long
) : BaseDataSource(false) {
    class Factory(private val auth: TelegramAuthManager, private val fileId: Int, private val size: Long) : DataSource.Factory {
        override fun createDataSource(): DataSource = TelegramRangeDataSource(auth, fileId, size)
    }

    companion object {
        private const val ALIGN = 1024L
        private const val WINDOW = 2L * 1024L * 1024L
        private class RefLock { var refs: Int = 0 }
        private val locks = mutableMapOf<Int, RefLock>()

        private fun acquireLock(id: Int): RefLock = synchronized(locks) {
            val lock = locks.getOrPut(id) { RefLock() }
            lock.refs++
            lock
        }

        private fun releaseLock(id: Int) = synchronized(locks) {
            val lock = locks[id] ?: return
            lock.refs--
            if (lock.refs <= 0) locks.remove(id)
        }
    }

    private var fileLock: RefLock? = null
    private var uri: Uri? = null
    private var fileSize = initialFileSize.coerceAtLeast(0L)
    private var position = 0L
    private var remaining = C.LENGTH_UNSET.toLong()
    private var opened = false
    private var file: RandomAccessFile? = null
    private var path: String? = null
    private var bytes = ByteArray(0)
    private var bytesOffset = 0

    override fun open(dataSpec: DataSpec): Long {
        uri = dataSpec.uri
        position = dataSpec.position
        remaining = when {
            dataSpec.length != C.LENGTH_UNSET.toLong() -> dataSpec.length
            fileSize > 0L -> (fileSize - position).coerceAtLeast(0L)
            else -> C.LENGTH_UNSET.toLong()
        }
        if (position < 0L || (fileSize > 0L && position > fileSize)) throw IOException("Invalid seek position.")
        bytes = ByteArray(0)
        bytesOffset = 0
        if (fileLock == null) fileLock = acquireLock(fileId)
        opened = true
        // Immediately cancel any stale previous video stream priority (never cancels active downloads).
        TelegramTdLibGuard.activateStream(auth, fileId)
        transferInitializing(dataSpec)
        transferStarted(dataSpec)
        return remaining
    }

    override fun read(target: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (remaining == 0L) return C.RESULT_END_OF_INPUT
        if (bytesOffset >= bytes.size) {
            fill()
            if (bytesOffset >= bytes.size) return C.RESULT_END_OF_INPUT
        }
        val count = minOf(length, bytes.size - bytesOffset)
        System.arraycopy(bytes, bytesOffset, target, offset, count)
        bytesOffset += count
        position += count
        if (remaining != C.LENGTH_UNSET.toLong()) remaining -= count
        bytesTransferred(count)
        return count
    }

    override fun getUri(): Uri? = uri

    override fun close() {
        if (opened) {
            opened = false
            transferEnded()
        }
        uri = null
        bytes = ByteArray(0)
        bytesOffset = 0
        try { file?.close() } catch (_: IOException) { }
        file = null
        path = null
        if (fileLock != null) {
            fileLock = null
            releaseLock(fileId)
        }
    }

    private fun fill() {
        val start = position - position % ALIGN
        var limit = if (remaining in 1..WINDOW) remaining else WINDOW
        limit += position - start
        limit = ((limit + ALIGN - 1L) / ALIGN) * ALIGN
        if (fileSize > 0L) {
            val available = fileSize - start
            if (available <= 0L) { remaining = 0L; return }
            limit = minOf(limit, available)
        }
        val lock = fileLock ?: acquireLock(fileId).also { fileLock = it }
        val result = synchronized(lock) { downloadRange(start, limit) }
        if (result.size > 0L) {
            fileSize = result.size
            if (remaining != C.LENGTH_UNSET.toLong()) remaining = minOf(remaining, (fileSize - position).coerceAtLeast(0L))
            if (remaining == 0L) return
        }
        val local = result.local ?: throw IOException("Media cache state is unavailable.")
        val localPath = local.path?.takeIf { it.isNotBlank() }
            ?: throw IOException("Media cache path is unavailable.")
        val diskFile = File(localPath)
        if (!diskFile.isFile || diskFile.length() <= start) throw IOException("Requested video segment is not ready yet.")
        // Verify TDLib actually holds bytes past the requested start when not yet fully downloaded.
        if (!local.isDownloadingCompleted && local.downloadedSize <= 0L) {
            throw IOException("Requested video segment has not finished downloading.")
        }
        if (path != localPath || file == null) {
            try { file?.close() } catch (_: IOException) { }
            file = RandomAccessFile(diskFile, "r")
            path = localPath
        }
        val knownEnd = if (local.isDownloadingCompleted) {
            diskFile.length()
        } else if (start == 0L && local.downloadedPrefixSize > 0L) {
            minOf(diskFile.length(), local.downloadedPrefixSize)
        } else {
            diskFile.length()
        }
        val readLength = minOf(limit, knownEnd - start).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        if (readLength <= 0) throw IOException("Empty media segment received.")
        val chunk = ByteArray(readLength)
        val handle = file ?: throw IOException("Unable to open local media cache.")
        handle.seek(start)
        var count = 0
        while (count < chunk.size) {
            val n = handle.read(chunk, count, chunk.size - count)
            if (n < 0) break
            count += n
        }
        val skip = (position - start).toInt()
        if (count <= skip) throw IOException("Incomplete media segment received.")
        bytes = if (count == chunk.size) chunk else chunk.copyOf(count)
        bytesOffset = skip
    }

    private fun downloadRange(offset: Long, limit: Long): TdApi.File {
        if (TelegramTdLibGuard.isFloodWaiting()) {
            val waitSeconds = TelegramTdLibGuard.remainingWaitSeconds()
            throw IOException("Stream is cooling down. Try again in ${waitSeconds}s.")
        }
        val latch = CountDownLatch(1)
        val response = AtomicReference<TdApi.Object?>()
        auth.sendRequest(TdApi.DownloadFile(fileId, TelegramTdLibGuard.PRIORITY_STREAM, offset, limit, true)) {
            response.set(it)
            latch.countDown()
        }
        val completed = try {
            latch.await(120, TimeUnit.SECONDS)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            throw IOException("Stream request cancelled.")
        }
        if (!completed) throw IOException("Timed out waiting for video data.")
        return when (val result = response.get()) {
            is TdApi.File -> {
                TelegramTdLibGuard.recordSuccess()
                result
            }
            is TdApi.Error -> {
                val wait = TelegramTdLibGuard.recordErrorIfFloodWait(result)
                if (wait != null) throw IOException("Stream is cooling down. Pausing for ${wait}s.")
                throw IOException("Streaming error: ${result.message}")
            }
            else -> throw IOException("Unexpected streaming response.")
        }
    }
}
