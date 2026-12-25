package com.medvault.app

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.drinkless.tdlib.TdApi
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Telegram is a private content source only. Source labels are never shown
 * in the learner-facing navigation or content cards.
 *
 * Guardrails:
 * - Persists chat/forum/topic metadata locally with TTL to prevent redundant fetches.
 * - Persists parsed topic lecture/PDF listings to disk so restarts render instantaneously.
 * - Performs incremental syncs (only fetches newer messages since the last cached ID).
 * - Throttles chat discovery (max 2 in flight) and paginates history with pacing delays.
 * - Detects FLOOD_WAIT_X and pauses requests with exponential backoff.
 */
class TelegramLibraryRepository(context: Context, private val auth: TelegramAuthManager) {
    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences("telegram_sources", Context.MODE_PRIVATE)
    private val metaPrefs = appContext.getSharedPreferences("telegram_metadata_cache", Context.MODE_PRIVATE)
    private val timeoutHandler = Handler(Looper.getMainLooper())

    companion object {
        private const val REQUEST_TIMEOUT_MS = 14_000L
        private const val TOPICS_TTL_MS = 6L * 60L * 60L * 1000L
        private const val PAGE_PACING_MS = 220L
        private const val MAX_HISTORY_PAGES = 25
        private const val DISCOVERY_CONCURRENCY = 2
        private val diskIo = Executors.newSingleThreadExecutor()
        private val topicCache = ConcurrentHashMap<String, List<TelegramForumTopic>>()
        private val topicCacheTimestamp = ConcurrentHashMap<String, Long>()
        private val messageCache = ConcurrentHashMap<String, List<TdApi.Message>>()
        private val lectureSnapshotCache = ConcurrentHashMap<String, List<TelegramLecture>>()
        private val pdfSnapshotCache = ConcurrentHashMap<String, List<TelegramPdfDocument>>()
        private val diskWarmed = AtomicBoolean(false)

        private fun metaDir(context: Context): File =
            File(context.applicationContext.filesDir, "library_meta").apply { mkdirs() }

        /** Loads previously cached lecture JSON files into memory once per process for instant Spotlight search. */
        fun warmDiskCacheIfNeeded(context: Context) {
            if (!diskWarmed.compareAndSet(false, true)) return
            diskIo.execute {
                runCatching {
                    val dir = metaDir(context)
                    dir.listFiles()?.forEach { file ->
                        if (file.name.startsWith("lectures_") && file.name.endsWith(".json")) {
                            val key = file.name.removePrefix("lectures_").removeSuffix(".json").replace('_', ':')
                            if (!lectureSnapshotCache.containsKey(key)) {
                                parseLectures(file.readText()).takeIf { it.isNotEmpty() }?.let {
                                    lectureSnapshotCache[key] = it
                                }
                            }
                        } else if (file.name.startsWith("pdfs_") && file.name.endsWith(".json")) {
                            val key = file.name.removePrefix("pdfs_").removeSuffix(".json").replace('_', ':')
                            if (!pdfSnapshotCache.containsKey(key)) {
                                parseDocuments(file.readText()).takeIf { it.isNotEmpty() }?.let {
                                    pdfSnapshotCache[key] = it
                                }
                            }
                        }
                    }
                }
            }
        }

        private fun parseLectures(raw: String): List<TelegramLecture> = runCatching {
            val array = JSONArray(raw)
            buildList {
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    add(
                        TelegramLecture(
                            stableId = obj.getString("stableId"),
                            chatId = obj.getLong("chatId"),
                            topicId = obj.getInt("topicId"),
                            messageId = obj.getLong("messageId"),
                            title = obj.optString("title", "Lecture"),
                            fileName = obj.optString("fileName", "lecture.mp4"),
                            caption = obj.optString("caption", ""),
                            fileId = obj.optInt("fileId", 0),
                            fileSizeBytes = obj.optLong("fileSizeBytes", 0L),
                            durationSeconds = obj.optInt("durationSeconds", 0),
                            mimeType = obj.optString("mimeType", "video/*"),
                            thumbnailFileId = if (obj.has("thumbnailFileId") && !obj.isNull("thumbnailFileId")) obj.optInt("thumbnailFileId") else null,
                            messageDate = obj.optInt("messageDate", 0),
                            subjectName = obj.optString("subjectName", "")
                        )
                    )
                }
            }
        }.getOrDefault(emptyList())

        private fun parseDocuments(raw: String): List<TelegramPdfDocument> = runCatching {
            val array = JSONArray(raw)
            buildList {
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    add(
                        TelegramPdfDocument(
                            stableId = obj.getString("stableId"),
                            chatId = obj.getLong("chatId"),
                            topicId = obj.getInt("topicId"),
                            messageId = obj.getLong("messageId"),
                            title = obj.optString("title", "PDF document"),
                            fileName = obj.optString("fileName", "document.pdf"),
                            caption = obj.optString("caption", ""),
                            fileId = obj.optInt("fileId", 0),
                            fileSizeBytes = obj.optLong("fileSizeBytes", 0L),
                            messageDate = obj.optInt("messageDate", 0),
                            subjectName = obj.optString("subjectName", "")
                        )
                    )
                }
            }
        }.getOrDefault(emptyList())

        /** Zero-network local cache snapshot for Spotlight Search & cross-linking. */
        fun cachedLecturesSnapshot(): List<TelegramLecture> =
            lectureSnapshotCache.values.flatten().distinctBy { it.stableId }

        fun clearCachedTopic(chatId: Long, topicId: Int) {
            val key = "$chatId:$topicId"
            messageCache.remove(key)
            lectureSnapshotCache.remove(key)
            pdfSnapshotCache.remove(key)
        }
    }

    fun cachedLecturesForTopic(topic: TelegramForumTopic): List<TelegramLecture> {
        val key = "${topic.chatId}:${topic.topicId}"
        lectureSnapshotCache[key]?.let { return it }
        val file = File(metaDir(appContext), "lectures_${topic.chatId}_${topic.topicId}.json")
        if (!file.isFile) return emptyList()
        val parsed = runCatching { parseLectures(file.readText()) }.getOrDefault(emptyList())
        if (parsed.isNotEmpty()) lectureSnapshotCache[key] = parsed
        return parsed
    }

    fun cachedDocumentsForTopic(topic: TelegramForumTopic): List<TelegramPdfDocument> {
        val key = "${topic.chatId}:${topic.topicId}"
        pdfSnapshotCache[key]?.let { return it }
        val file = File(metaDir(appContext), "pdfs_${topic.chatId}_${topic.topicId}.json")
        if (!file.isFile) return emptyList()
        val parsed = runCatching { parseDocuments(file.readText()) }.getOrDefault(emptyList())
        if (parsed.isNotEmpty()) pdfSnapshotCache[key] = parsed
        return parsed
    }

    private fun persistLectures(topic: TelegramForumTopic, lectures: List<TelegramLecture>) {
        val key = "${topic.chatId}:${topic.topicId}"
        lectureSnapshotCache[key] = lectures
        diskIo.execute {
            runCatching {
                val array = JSONArray()
                lectures.forEach { lec ->
                    array.put(
                        JSONObject()
                            .put("stableId", lec.stableId)
                            .put("chatId", lec.chatId)
                            .put("topicId", lec.topicId)
                            .put("messageId", lec.messageId)
                            .put("title", lec.title)
                            .put("fileName", lec.fileName)
                            .put("caption", lec.caption)
                            .put("fileId", lec.fileId)
                            .put("fileSizeBytes", lec.fileSizeBytes)
                            .put("durationSeconds", lec.durationSeconds)
                            .put("mimeType", lec.mimeType)
                            .put("thumbnailFileId", lec.thumbnailFileId)
                            .put("messageDate", lec.messageDate)
                            .put("subjectName", lec.subjectName)
                    )
                }
                writeAtomically(File(metaDir(appContext), "lectures_${topic.chatId}_${topic.topicId}.json"), array.toString())
            }
        }
    }

    private fun persistDocuments(topic: TelegramForumTopic, docs: List<TelegramPdfDocument>) {
        val key = "${topic.chatId}:${topic.topicId}"
        pdfSnapshotCache[key] = docs
        diskIo.execute {
            runCatching {
                val array = JSONArray()
                docs.forEach { doc ->
                    array.put(
                        JSONObject()
                            .put("stableId", doc.stableId)
                            .put("chatId", doc.chatId)
                            .put("topicId", doc.topicId)
                            .put("messageId", doc.messageId)
                            .put("title", doc.title)
                            .put("fileName", doc.fileName)
                            .put("caption", doc.caption)
                            .put("fileId", doc.fileId)
                            .put("fileSizeBytes", doc.fileSizeBytes)
                            .put("messageDate", doc.messageDate)
                            .put("subjectName", doc.subjectName)
                    )
                }
                writeAtomically(File(metaDir(appContext), "pdfs_${topic.chatId}_${topic.topicId}.json"), array.toString())
            }
        }
    }

    private fun writeAtomically(target: File, content: String) {
        val temp = File(target.parentFile, "${target.name}.tmp")
        temp.writeText(content)
        if (!temp.renameTo(target)) {
            target.writeText(content)
            temp.delete()
        }
    }

    fun readPersistedTopicsForEdition(edition: MedVaultEdition): List<TelegramForumTopic> {
        val chatId = selectedChatId(edition) ?: return emptyList()
        val cacheKey = "${edition.name}:$chatId"
        return topicCache[cacheKey] ?: readPersistedTopics(cacheKey)?.first.orEmpty()
    }

    private fun requestWithTimeout(request: TdApi.Function<*>, callback: (TdApi.Object) -> Unit) {
        if (TelegramTdLibGuard.isFloodWaiting()) {
            val remaining = TelegramTdLibGuard.remainingWaitSeconds()
            callback(TdApi.Error(429, "Server is cooling down. Please wait ${remaining}s and retry."))
            return
        }
        val completed = AtomicBoolean(false)
        val timeout = Runnable {
            if (completed.compareAndSet(false, true)) {
                callback(TdApi.Error(408, "Request timed out. Check your connection and retry."))
            }
        }
        val pacingDelay = TelegramTdLibGuard.reserveMetadataDelayMs()
        timeoutHandler.postDelayed({
            if (completed.get()) return@postDelayed
            if (TelegramTdLibGuard.isFloodWaiting()) {
                if (completed.compareAndSet(false, true)) {
                    val rem = TelegramTdLibGuard.remainingWaitSeconds()
                    callback(TdApi.Error(429, "Server is cooling down. Please wait ${rem}s and retry."))
                }
                return@postDelayed
            }
            timeoutHandler.postDelayed(timeout, REQUEST_TIMEOUT_MS)
            auth.sendRequest(request) { result ->
                if (completed.compareAndSet(false, true)) {
                    timeoutHandler.removeCallbacks(timeout)
                    if (result is TdApi.Error) {
                        TelegramTdLibGuard.recordErrorIfFloodWait(result)
                    } else {
                        TelegramTdLibGuard.recordSuccess()
                    }
                    callback(result)
                }
            }
        }, pacingDelay)
    }

    fun selectedChatId(edition: MedVaultEdition): Long? =
        if (prefs.contains(key(edition))) prefs.getLong(key(edition), 0L).takeIf { it != 0L } else null

    fun selectedTitle(edition: MedVaultEdition): String? = prefs.getString(titleKey(edition), null)

    fun assignSource(edition: MedVaultEdition, candidate: TelegramSourceCandidate) {
        prefs.edit().putLong(key(edition), candidate.chatId)
            .putString(titleKey(edition), candidate.title)
            .putBoolean(forumKey(edition), candidate.isForum).apply()
        val cacheKey = "${edition.name}:${candidate.chatId}"
        topicCache.remove(cacheKey)
        topicCacheTimestamp.remove(cacheKey)
        metaPrefs.edit().remove("topics_$cacheKey").remove("topics_ts_$cacheKey").apply()
    }

    fun clearSource(edition: MedVaultEdition) {
        prefs.edit().remove(key(edition)).remove(titleKey(edition)).remove(forumKey(edition)).apply()
    }

    private fun readPersistedTopics(cacheKey: String): Pair<List<TelegramForumTopic>, Long>? {
        val raw = metaPrefs.getString("topics_$cacheKey", null) ?: return null
        val ts = metaPrefs.getLong("topics_ts_$cacheKey", 0L)
        return runCatching {
            val array = JSONArray(raw)
            val list = buildList {
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    add(
                        TelegramForumTopic(
                            chatId = obj.getLong("chatId"),
                            topicId = obj.getInt("topicId"),
                            name = obj.optString("name", "Topic"),
                            isGeneral = obj.optBoolean("isGeneral", false),
                            isClosed = obj.optBoolean("isClosed", false),
                            lastMessageId = obj.optLong("lastMessageId", 0L),
                            lastMessageDate = obj.optInt("lastMessageDate", 0)
                        )
                    )
                }
            }
            list to ts
        }.getOrNull()
    }

    private fun persistTopics(cacheKey: String, topics: List<TelegramForumTopic>) {
        val array = JSONArray()
        topics.forEach { topic ->
            array.put(
                JSONObject()
                    .put("chatId", topic.chatId)
                    .put("topicId", topic.topicId)
                    .put("name", topic.name)
                    .put("isGeneral", topic.isGeneral)
                    .put("isClosed", topic.isClosed)
                    .put("lastMessageId", topic.lastMessageId)
                    .put("lastMessageDate", topic.lastMessageDate)
            )
        }
        val now = System.currentTimeMillis()
        topicCache[cacheKey] = topics
        topicCacheTimestamp[cacheKey] = now
        metaPrefs.edit()
            .putString("topics_$cacheKey", array.toString())
            .putLong("topics_ts_$cacheKey", now)
            .apply()
    }

    fun discoverForumSources(callback: (Result<List<TelegramSourceCandidate>>) -> Unit) {
        // Per TDLib guidelines, LoadChats populates the local chat list before GetChats.
        // Error 404 simply means all chats are already loaded.
        requestWithTimeout(TdApi.LoadChats(TdApi.ChatListMain(), 100)) { _ ->
            requestWithTimeout(TdApi.GetChats(TdApi.ChatListMain(), 100)) { result ->
                if (result is TdApi.Error) {
                    callback(Result.failure(IllegalStateException(result.message)))
                    return@requestWithTimeout
                }
                if (result !is TdApi.Chats) {
                    callback(Result.failure(IllegalStateException("Library server did not return the list.")))
                    return@requestWithTimeout
                }
                val chatIds = result.chatIds.distinct()
                if (chatIds.isEmpty()) {
                    callback(Result.success(emptyList()))
                    return@requestWithTimeout
                }
                // Strictly throttle discovery requests so we never flood TDLib with 200 concurrent GetChat calls.
                val candidates = Collections.synchronizedList(mutableListOf<TelegramSourceCandidate>())
                val nextIndex = AtomicInteger(0)
                val remaining = AtomicInteger(chatIds.size)
                val completed = AtomicBoolean(false)
                val aborted = AtomicBoolean(false)

            fun finishOne() {
                if (remaining.decrementAndGet() == 0 && completed.compareAndSet(false, true)) {
                    callback(Result.success(candidates.toList().sortedBy { it.title.lowercase() }))
                }
            }

            fun pumpNext() {
                if (aborted.get()) return
                val idx = nextIndex.getAndIncrement()
                if (idx >= chatIds.size) return
                val chatId = chatIds[idx]
                requestWithTimeout(TdApi.GetChat(chatId)) { chatResult ->
                    if (chatResult is TdApi.Error && chatResult.code == 429) {
                        if (aborted.compareAndSet(false, true) && completed.compareAndSet(false, true)) {
                            callback(Result.failure(IllegalStateException(chatResult.message)))
                        }
                        return@requestWithTimeout
                    }
                    val chat = chatResult as? TdApi.Chat
                    when (val type = chat?.type) {
                        is TdApi.ChatTypeSupergroup -> {
                            if (!type.isChannel) {
                                requestWithTimeout(TdApi.GetSupergroup(type.supergroupId)) { supergroup ->
                                    if (supergroup is TdApi.Supergroup) {
                                        candidates.add(TelegramSourceCandidate(chat.id, chat.title, isForum = supergroup.isForum))
                                    }
                                    finishOne()
                                    pumpNext()
                                }
                            } else {
                                finishOne()
                                pumpNext()
                            }
                        }
                        is TdApi.ChatTypeBasicGroup -> {
                            requestWithTimeout(TdApi.GetBasicGroup(type.basicGroupId)) { basicGroup ->
                                if (basicGroup is TdApi.BasicGroup) {
                                    candidates.add(TelegramSourceCandidate(chat.id, chat.title, isForum = false))
                                }
                                finishOne()
                                pumpNext()
                            }
                        }
                        else -> {
                            finishOne()
                            pumpNext()
                        }
                    }
                }
            }

                repeat(DISCOVERY_CONCURRENCY.coerceAtMost(chatIds.size)) { pumpNext() }
            }
        }
    }

    fun loadTopics(
        edition: MedVaultEdition,
        forceRefresh: Boolean = false,
        callback: (Result<List<TelegramForumTopic>>) -> Unit
    ) {
        val chatId = selectedChatId(edition)
        if (chatId == null) {
            callback(Result.failure(IllegalStateException("No source group is assigned to this library.")))
            return
        }
        val cacheKey = "${edition.name}:$chatId"
        val inMemory = topicCache[cacheKey]
        val cachedPair = if (inMemory != null) {
            inMemory to (topicCacheTimestamp[cacheKey] ?: 0L)
        } else {
            readPersistedTopics(cacheKey)?.also { (list, ts) ->
                topicCache[cacheKey] = list
                topicCacheTimestamp[cacheKey] = ts
            }
        }
        val isFresh = cachedPair != null && (System.currentTimeMillis() - cachedPair.second) < TOPICS_TTL_MS
        if (!forceRefresh && cachedPair != null && cachedPair.first.isNotEmpty() && (isFresh || TelegramTdLibGuard.isFloodWaiting())) {
            callback(Result.success(cachedPair.first))
            return
        }
        if (!prefs.getBoolean(forumKey(edition), false)) {
            val general = listOf(TelegramForumTopic(chatId, 0, "General", true, false))
            persistTopics(cacheKey, general)
            callback(Result.success(general))
            return
        }
        val collected = linkedMapOf<Int, TelegramForumTopic>()
        fun page(offsetDate: Int, offsetMessageId: Long, offsetThreadId: Int, pageCount: Int) {
            if (pageCount > 10) {
                val fresh = collected.values.toList()
                persistTopics(cacheKey, fresh)
                callback(Result.success(fresh))
                return
            }
            requestWithTimeout(TdApi.GetForumTopics(chatId, "", offsetDate, offsetMessageId, offsetThreadId, 100)) { result ->
                if (result is TdApi.Error) {
                    if (cachedPair != null && cachedPair.first.isNotEmpty()) {
                        callback(Result.success(cachedPair.first))
                    } else {
                        callback(Result.failure(IllegalStateException(result.message)))
                    }
                    return@requestWithTimeout
                }
                if (result !is TdApi.ForumTopics) {
                    callback(Result.failure(IllegalStateException("Library server did not return subjects.")))
                    return@requestWithTimeout
                }
                val topicPage = result.topics
                topicPage.forEach { item ->
                    val info = item.info
                    collected[info.forumTopicId] = TelegramForumTopic(
                        chatId, info.forumTopicId, info.name, info.isGeneral, info.isClosed,
                        item.lastMessage?.id ?: 0L, item.lastMessage?.date ?: 0
                    )
                }
                if (topicPage.size < 100) {
                    val fresh = collected.values.toList()
                    persistTopics(cacheKey, fresh)
                    callback(Result.success(fresh))
                } else {
                    val last = topicPage.last()
                    val lastMessage = last.lastMessage
                    if (lastMessage == null) {
                        val fresh = collected.values.toList()
                        persistTopics(cacheKey, fresh)
                        callback(Result.success(fresh))
                    } else {
                        timeoutHandler.postDelayed(
                            { page(lastMessage.date, lastMessage.id, last.info.forumTopicId, pageCount + 1) },
                            PAGE_PACING_MS
                        )
                    }
                }
            }
        }
        page(0, 0L, 0, 0)
    }

    fun loadTopicMessages(
        topic: TelegramForumTopic,
        fromMessageId: Long = 0L,
        limit: Int = 100,
        callback: (Result<List<TdApi.Message>>) -> Unit
    ) {
        val request: TdApi.Function<*> = if (topic.topicId == 0) {
            TdApi.GetChatHistory(topic.chatId, fromMessageId, 0, limit.coerceIn(1, 100), false)
        } else {
            TdApi.GetForumTopicHistory(topic.chatId, topic.topicId, fromMessageId, 0, limit.coerceIn(1, 100))
        }
        requestWithTimeout(request) { result ->
            when (result) {
                is TdApi.Messages -> callback(Result.success(result.messages.sortedByDescending { it.id }))
                is TdApi.Error -> callback(Result.failure(IllegalStateException(result.message)))
                else -> callback(Result.failure(IllegalStateException("Library server did not return messages.")))
            }
        }
    }

    /**
     * Loads topic history in sequential, paced TDLib pages with caching.
     * When cached messages exist, performs an incremental sync fetching only newer messages.
     */
    fun loadAllTopicMessages(
        topic: TelegramForumTopic,
        forceFullRefresh: Boolean = false,
        shouldContinue: () -> Boolean = { true },
        callback: (Result<List<TdApi.Message>>) -> Unit
    ) {
        val cacheKey = "${topic.chatId}:${topic.topicId}"
        val cached = messageCache[cacheKey]
        if (!forceFullRefresh && !cached.isNullOrEmpty()) {
            val newestCachedId = cached.maxOfOrNull { it.id } ?: 0L
            // Skip network if Telegram already told us the topic has no newer message or we're rate-limited.
            if (TelegramTdLibGuard.isFloodWaiting() || (topic.lastMessageId in 1..newestCachedId)) {
                callback(Result.success(cached))
                return
            }
            // Incremental sync: fetch only the top page and merge any newer messages.
            loadTopicMessages(topic, fromMessageId = 0L, limit = 100) { result ->
                if (!shouldContinue()) return@loadTopicMessages
                result.onFailure {
                    callback(Result.success(cached))
                }.onSuccess { newestPage ->
                    val merged = linkedMapOf<Long, TdApi.Message>()
                    newestPage.forEach { merged[it.id] = it }
                    cached.forEach { merged.putIfAbsent(it.id, it) }
                    val ordered = merged.values.sortedByDescending { it.id }
                    storeMessages(topic, cacheKey, ordered)
                    callback(Result.success(ordered))
                }
            }
            return
        }
        val collected = linkedMapOf<Long, TdApi.Message>()
        fun loadPage(fromMessageId: Long, pageCount: Int) {
            if (!shouldContinue()) return
            if (pageCount >= MAX_HISTORY_PAGES) {
                val fresh = collected.values.sortedByDescending { it.id }
                storeMessages(topic, cacheKey, fresh)
                callback(Result.success(fresh))
                return
            }
            loadTopicMessages(topic, fromMessageId = fromMessageId, limit = 100) { result ->
                if (!shouldContinue()) return@loadTopicMessages
                result.onFailure { err ->
                    if (collected.isNotEmpty()) {
                        val partial = collected.values.sortedByDescending { it.id }
                        storeMessages(topic, cacheKey, partial)
                        callback(Result.success(partial))
                    } else {
                        callback(Result.failure(err))
                    }
                }
                result.onSuccess { page ->
                    page.forEach { collected[it.id] = it }
                    val oldestId = page.minOfOrNull { it.id }
                    if (page.isEmpty() || oldestId == null || oldestId == fromMessageId) {
                        val fresh = collected.values.sortedByDescending { it.id }
                        storeMessages(topic, cacheKey, fresh)
                        callback(Result.success(fresh))
                    } else {
                        timeoutHandler.postDelayed({ loadPage(oldestId, pageCount + 1) }, PAGE_PACING_MS)
                    }
                }
            }
        }
        loadPage(0L, 0)
    }

    /**
     * Streams topic history into the UI page-by-page with pacing.
     * When a cache already exists, performs an incremental sync for newer messages only.
     */
    fun loadTopicMessagesProgressively(
        topic: TelegramForumTopic,
        shouldContinue: () -> Boolean = { true },
        onPage: (List<TdApi.Message>) -> Unit,
        onComplete: (Result<List<TdApi.Message>>) -> Unit
    ) {
        val cacheKey = "${topic.chatId}:${topic.topicId}"
        val cached = messageCache[cacheKey]
        if (!cached.isNullOrEmpty()) {
            onPage(cached)
            val newestCachedId = cached.maxOfOrNull { it.id } ?: 0L
            if (TelegramTdLibGuard.isFloodWaiting() || (topic.lastMessageId in 1..newestCachedId)) {
                onComplete(Result.success(cached))
                return
            }
            // Incremental sync: fetch only newer messages since last cached ID.
            loadTopicMessages(topic, fromMessageId = 0L, limit = 100) { result ->
                if (!shouldContinue()) return@loadTopicMessages
                result.onFailure {
                    onComplete(Result.success(cached))
                }.onSuccess { newestPage ->
                    val merged = linkedMapOf<Long, TdApi.Message>()
                    newestPage.forEach { merged[it.id] = it }
                    cached.forEach { merged.putIfAbsent(it.id, it) }
                    val ordered = merged.values.sortedByDescending { it.id }
                    storeMessages(topic, cacheKey, ordered)
                    onPage(ordered)
                    onComplete(Result.success(ordered))
                }
            }
            return
        }
        val collected = linkedMapOf<Long, TdApi.Message>()
        var firstPageDelivered = false
        fun loadPage(fromMessageId: Long, pageCount: Int) {
            if (!shouldContinue()) return
            if (pageCount >= MAX_HISTORY_PAGES) {
                val ordered = collected.values.sortedByDescending { it.id }
                storeMessages(topic, cacheKey, ordered)
                onComplete(Result.success(ordered))
                return
            }
            loadTopicMessages(topic, fromMessageId = fromMessageId, limit = 100) { result ->
                if (!shouldContinue()) return@loadTopicMessages
                result.onFailure {
                    if (!firstPageDelivered) onComplete(Result.failure(it))
                    else onComplete(Result.success(collected.values.sortedByDescending { msg -> msg.id }))
                }
                result.onSuccess { page ->
                    if (!shouldContinue()) return@onSuccess
                    page.forEach { collected[it.id] = it }
                    val ordered = collected.values.sortedByDescending { it.id }
                    firstPageDelivered = true
                    onPage(ordered)
                    val oldestId = page.minOfOrNull { it.id }
                    if (page.isEmpty() || oldestId == null || oldestId == fromMessageId) {
                        storeMessages(topic, cacheKey, ordered)
                        onComplete(Result.success(ordered))
                    } else {
                        timeoutHandler.postDelayed({ loadPage(oldestId, pageCount + 1) }, PAGE_PACING_MS)
                    }
                }
            }
        }
        loadPage(0L, 0)
    }

    private fun storeMessages(topic: TelegramForumTopic, cacheKey: String, messages: List<TdApi.Message>) {
        messageCache[cacheKey] = messages
        val lectures = extractLectures(topic, messages)
        persistLectures(topic, lectures)
        val docs = messages.mapNotNull { TelegramPdfDocument.fromMessage(topic.chatId, topic.topicId, it, topic.name) }
            .distinctBy { it.stableId }
        persistDocuments(topic, docs)
    }

    fun extractLectures(topic: TelegramForumTopic, messages: List<TdApi.Message>): List<TelegramLecture> =
        messages.mapNotNull { TelegramLecture.fromMessage(topic.chatId, topic.topicId, it, topic.name) }
            .distinctBy { it.stableId }.sortedByDescending { it.messageId }

    private fun key(edition: MedVaultEdition) = "source_${edition.name}"
    private fun titleKey(edition: MedVaultEdition) = "source_title_${edition.name}"
    private fun forumKey(edition: MedVaultEdition) = "source_forum_${edition.name}"
}
