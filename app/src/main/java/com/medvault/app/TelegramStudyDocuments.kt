package com.medvault.app

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.animation.scaleIn
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.PictureAsPdf
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.drinkless.tdlib.TdApi
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

private val StudyIo = Executors.newSingleThreadExecutor()
private val StudyMain = Handler(Looper.getMainLooper())
private val StudyBg = MedVaultIOS.bgCanvas
private val StudyPanel = MedVaultIOS.bgSurfacePrimary
private val StudyAccent = MedVaultIOS.accentPrimary
private val StudyMuted = MedVaultIOS.textSecondary

data class TelegramPdfDocument(
    val stableId: String,
    val chatId: Long,
    val topicId: Int,
    val messageId: Long,
    val title: String,
    val fileName: String,
    val caption: String,
    val fileId: Int,
    val fileSizeBytes: Long,
    val messageDate: Int,
    val subjectName: String = ""
) {
    companion object {
        fun fromMessage(chatId: Long, topicId: Int, message: TdApi.Message, subjectName: String = ""): TelegramPdfDocument? {
            val content = message.content as? TdApi.MessageDocument ?: return null
            val document = content.document
            val fileName = document.fileName.orEmpty().ifBlank { "document_${message.id}.pdf" }
            val mime = document.mimeType.orEmpty()
            if (!mime.equals("application/pdf", true) &&
                !fileName.substringBefore('?').endsWith(".pdf", true)) return null
            val caption = content.caption.text
            val rawTitle = (caption.lineSequence().firstOrNull()?.trim().orEmpty()
                .ifBlank { fileName.substringAfterLast('/') })
                .replace(Regex("\\.pdf$", RegexOption.IGNORE_CASE), "").trim()
            val title = rawTitle.takeUnless {
                it.matches(Regex("(document[_ -]?)?\\d+", RegexOption.IGNORE_CASE))
            } ?: "PDF document"
            return TelegramPdfDocument(
                stableId = "$chatId:$topicId:${message.id}",
                chatId = chatId,
                topicId = topicId,
                messageId = message.id,
                title = title,
                fileName = fileName,
                caption = caption,
                fileId = document.document.id,
                fileSizeBytes = document.document.size.coerceAtLeast(0L),
                messageDate = message.date,
                subjectName = subjectName
            )
        }
    }
}

object TelegramPdfStore {
    private val mutableActiveDownloads = MutableStateFlow<List<ActiveDownload>>(emptyList())
    val activeDownloads: StateFlow<List<ActiveDownload>> = mutableActiveDownloads
    private val cancelActions = ConcurrentHashMap<String, () -> Unit>()
    private val pauseActions = ConcurrentHashMap<String, () -> Unit>()
    private val resumeActions = ConcurrentHashMap<String, () -> Unit>()
    private val inFlightIds = ConcurrentHashMap.newKeySet<String>()

    fun pause(stableId: String) { pauseActions[stableId]?.invoke() }
    fun resume(stableId: String) { resumeActions[stableId]?.invoke() }

    fun cancel(stableId: String) {
        cancelActions.remove(stableId)?.invoke()
        inFlightIds.remove(stableId)
        mutableActiveDownloads.value = mutableActiveDownloads.value.filterNot { it.fileId == stableId }
    }

    private fun updateProgress(document: TelegramPdfDocument, file: TdApi.File) {
        val total = file.size.takeIf { it > 0L } ?: document.fileSizeBytes
        val downloaded = file.local.downloadedSize.coerceAtLeast(0L)
        val progress = if (total > 0L) (downloaded.toFloat() / total).coerceIn(0f, 1f) else 0f
        val previous = mutableActiveDownloads.value.firstOrNull { it.fileId == document.stableId }
        val item = ActiveDownload(document.stableId, document.title, "${document.subjectName.ifBlank { "Study library" }} · PDF",
            DownloadMediaType.PDF, downloaded, total, progress,
            if (previous?.status == DownloadStatus.PAUSED) DownloadStatus.PAUSED else DownloadStatus.DOWNLOADING, null)
        mutableActiveDownloads.value = mutableActiveDownloads.value.filterNot { it.fileId == document.stableId } + item
    }

    private fun directory(context: Context, edition: MedVaultEdition, topicId: Int): File =
        File(context.filesDir, "study-pdfs/${edition.name.lowercase()}/$topicId").apply { mkdirs() }

    private const val TITLE_PREFS = "medvault_pdf_titles"

    fun saveTitle(context: Context, file: File, title: String) {
        val clean = title.trim()
        if (clean.isBlank()) return
        context.applicationContext.getSharedPreferences(TITLE_PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(file.absolutePath, clean)
            .putString("name:${file.name}", clean)
            .apply()
    }

    fun displayTitle(context: Context, file: File): String {
        val prefs = context.applicationContext.getSharedPreferences(TITLE_PREFS, Context.MODE_PRIVATE)
        prefs.getString(file.absolutePath, null)?.takeIf { it.isNotBlank() }?.let { return it }
        prefs.getString("name:${file.name}", null)?.takeIf { it.isNotBlank() }?.let { return it }
        val base = file.nameWithoutExtension
        // Strip leading timestamp prefix from locally imported PDFs (e.g. 1766530000000_Anatomy.pdf)
        val withoutImportTs = base.replace(Regex("^\\d{12,14}_"), "")
        if (!withoutImportTs.matches(Regex("^\\d+$"))) return withoutImportTs
        // Fallback: search cached PDF metadata JSONs on disk by messageId
        val msgId = withoutImportTs.toLongOrNull() ?: return base
        val metaDir = File(context.applicationContext.filesDir, "library_meta")
        if (metaDir.isDirectory) {
            metaDir.listFiles()?.forEach { jsonFile ->
                if (jsonFile.name.startsWith("pdfs_") && jsonFile.name.endsWith(".json")) {
                    val found = runCatching {
                        val arr = org.json.JSONArray(jsonFile.readText())
                        (0 until arr.length()).asSequence()
                            .mapNotNull { arr.optJSONObject(it) }
                            .firstOrNull { it.optLong("messageId", -1L) == msgId }
                            ?.optString("title", "")
                            ?.takeIf { it.isNotBlank() }
                    }.getOrNull()
                    if (found != null) {
                        saveTitle(context, file, found)
                        return found
                    }
                }
            }
        }
        return "Study PDF #$base"
    }

    fun localFile(context: Context, edition: MedVaultEdition, document: TelegramPdfDocument): File =
        File(directory(context, edition, document.topicId), "${document.messageId}.pdf")

    /** Cross-edition cache lookup so opening a bookmarked PDF never re-hits TDLib if already cached. */
    fun findCachedByMessageId(context: Context, messageId: Long): File? {
        if (messageId <= 0L) return null
        val targetName = "$messageId.pdf"
        return downloaded(context).firstOrNull { it.name == targetName && it.length() > 0L }
    }

    fun downloaded(context: Context): List<File> =
        File(context.filesDir, "study-pdfs").walkTopDown()
            .filter { it.isFile && it.extension.equals("pdf", true) && it.length() > 0L }
            .sortedByDescending { it.lastModified() }.toList()

    fun download(
        context: Context,
        auth: TelegramAuthManager,
        edition: MedVaultEdition,
        document: TelegramPdfDocument,
        callback: (Result<File>) -> Unit
    ) {
        val target = localFile(context, edition, document)
        if (target.isFile && target.length() > 0L) {
            StudyMain.post { callback(Result.success(target)) }
            return
        }
        findCachedByMessageId(context, document.messageId)?.let { cached ->
            StudyMain.post { callback(Result.success(cached)) }
            return
        }
        if (TelegramTdLibGuard.isFloodWaiting()) {
            val wait = TelegramTdLibGuard.remainingWaitSeconds()
            StudyMain.post { callback(Result.failure(IllegalStateException("Library is cooling down. Retry in ${wait}s."))) }
            return
        }
        // Guard against duplicate concurrent downloads for the same document.
        if (!inFlightIds.add(document.stableId)) {
            return
        }
        TelegramTdLibGuard.activatePdf(auth, document.fileId)
        val completed = java.util.concurrent.atomic.AtomicBoolean(false)
        lateinit var updateListener: (TdApi.Object) -> Unit
        fun finish(result: Result<File>) {
            if (!completed.compareAndSet(false, true)) return
            auth.removeUpdateListener(updateListener)
            inFlightIds.remove(document.stableId)
            TelegramTdLibGuard.releasePdf(document.fileId)
            cancelActions.remove(document.stableId)
            pauseActions.remove(document.stableId)
            resumeActions.remove(document.stableId)
            mutableActiveDownloads.value = mutableActiveDownloads.value.filterNot { it.fileId == document.stableId }
            StudyMain.post { callback(result) }
        }
        fun copyCompletedFile(file: TdApi.File) {
            if (!file.local.isDownloadingCompleted) return
            StudyIo.execute {
                try {
                    val source = File(file.local.path)
                    if (!source.isFile || source.length() == 0L) throw IllegalStateException("PDF download finished, but the local file is missing.")
                    target.parentFile?.mkdirs()
                    source.inputStream().use { input -> FileOutputStream(target).use { output -> input.copyTo(output) } }
                    if (target.length() == 0L) throw IllegalStateException("Downloaded PDF is empty.")
                    if (source.canonicalPath != target.canonicalPath && target.length() == source.length()) {
                        runCatching { auth.sendRequest(TdApi.DeleteFile(document.fileId)) { } }
                    }
                    saveTitle(context, target, document.title)
                    finish(Result.success(target))
                } catch (error: Exception) {
                    target.delete()
                    finish(Result.failure(error))
                }
            }
        }
        updateListener = listener@{ update ->
            val fileUpdate = update as? TdApi.UpdateFile ?: return@listener
            if (fileUpdate.file.id == document.fileId) {
                updateProgress(document, fileUpdate.file)
                if (fileUpdate.file.local.isDownloadingCompleted) copyCompletedFile(fileUpdate.file)
            }
        }
        val initialEntry = ActiveDownload(
            document.stableId, document.title, "${document.subjectName.ifBlank { "Study library" }} · PDF", DownloadMediaType.PDF,
            0L, document.fileSizeBytes, 0f, DownloadStatus.DOWNLOADING, null
        )
        mutableActiveDownloads.value = mutableActiveDownloads.value.filterNot { it.fileId == document.stableId } + initialEntry
        fun requestDownload() {
            auth.sendRequest(TdApi.DownloadFile(document.fileId, TelegramTdLibGuard.PRIORITY_PDF, 0L, 0L, true)) { result ->
                when (result) {
                    is TdApi.File -> {
                        TelegramTdLibGuard.recordSuccess()
                        updateProgress(document, result)
                        copyCompletedFile(result)
                    }
                    is TdApi.Error -> {
                        val wait = TelegramTdLibGuard.recordErrorIfFloodWait(result)
                        val msg = if (wait != null) "Library is cooling down. Retry in ${wait}s." else result.message
                        finish(Result.failure(IllegalStateException(msg)))
                    }
                    else -> finish(Result.failure(IllegalStateException("Unexpected download response. Please retry.")))
                }
            }
        }
        cancelActions[document.stableId] = {
            runCatching { auth.sendRequest(TdApi.CancelDownloadFile(document.fileId, false)) { } }
            finish(Result.failure(IllegalStateException("Download cancelled.")))
        }
        pauseActions[document.stableId] = {
            runCatching { auth.sendRequest(TdApi.CancelDownloadFile(document.fileId, false)) { } }
            mutableActiveDownloads.value = mutableActiveDownloads.value.map {
                if (it.fileId == document.stableId) it.copy(status = DownloadStatus.PAUSED) else it
            }
        }
        resumeActions[document.stableId] = {
            mutableActiveDownloads.value = mutableActiveDownloads.value.map {
                if (it.fileId == document.stableId) it.copy(status = DownloadStatus.DOWNLOADING) else it
            }
            requestDownload()
        }
        auth.addUpdateListener(updateListener)
        requestDownload()
    }
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun TelegramStudySourcesSettingsScreen(onBack: () -> Unit, onConnectAccount: () -> Unit) {
    val context = LocalContext.current
    var authState by remember { mutableStateOf<TelegramAuthManager.State>(TelegramAuthManager.State.Starting) }
    var repo by remember { mutableStateOf<TelegramLibraryRepository?>(null) }
    var groups by remember { mutableStateOf<List<TelegramSourceCandidate>>(emptyList()) }
    var target by remember { mutableStateOf(MedVaultEdition.M) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var status by remember { mutableStateOf<String?>(null) }
    val roles = listOf(MedVaultEdition.M, MedVaultEdition.P, MedVaultEdition.U, MedVaultEdition.QBANK_M, MedVaultEdition.QBANK_P, MedVaultEdition.QBANK_U, MedVaultEdition.REVISION, MedVaultEdition.NOTES)
    fun label(role: MedVaultEdition) = when (role) {
        MedVaultEdition.M -> "Video · Edition M"
        MedVaultEdition.P -> "Video · Edition P"
        MedVaultEdition.U -> "Video · Edition U"
        MedVaultEdition.QBANK_M -> "QBank · Edition M"
        MedVaultEdition.QBANK_P -> "QBank · Edition P"
        MedVaultEdition.QBANK_U -> "QBank · Edition U"
        MedVaultEdition.REVISION -> "Rapid Revision · Shared source"
        else -> "Notes · Shared source"
    }
    LaunchedEffect(Unit) {
        val auth = TelegramAuthManager.getInstance(context)
        auth.start()
        repo = TelegramLibraryRepository(context, auth)
        auth.state.collect { authState = it }
    }
    Column(Modifier.fillMaxSize().ambientObsidianCanvas().windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout)).padding(horizontal = 16.dp, vertical = 18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White) }
            Column(Modifier.weight(1f)) {
                Text("Study library sources", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                Text("Independent source groups for Video, QBank and Notes", color = Color.White.copy(alpha = 0.62f), fontSize = 12.sp)
            }
            if (busy) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
        }
        if (authState !is TelegramAuthManager.State.Ready) {
            Text("Connect your content account before selecting source groups.", color = Color.White.copy(alpha = 0.62f))
            Button(onClick = onConnectAccount, colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF), contentColor = Color.White)) { Text("Connect account", color = Color.White) }
        } else {
            LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                items(roles, key = { it.name }) { role ->
                    Card(
                        colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                        shape = RoundedCornerShape(18.dp),
                        border = null,
                        modifier = Modifier.fillMaxWidth().liquidGlassCard(18.dp, if (target == role) StudyAccent else StudyMuted)
                            .medVaultClickable { target = role }
                    ) {
                        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(label(role), color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                            Text(repo?.selectedTitle(role) ?: "No group selected", color = Color.White.copy(alpha = 0.62f), fontSize = 12.sp)
                        }
                    }
                }
            }
            Card(
                        colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                        shape = RoundedCornerShape(24.dp),
                        border = null,
                        modifier = Modifier.fillMaxWidth().liquidPanel(StudyAccent, 24.dp)
                    ) {
                Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Configure " + label(target), color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                    Button(enabled = !busy, onClick = {
                        busy = true
                        repo?.discoverForumSources { result ->
                            busy = false
                            result.onSuccess { groups = it; status = "Found " + it.size + " eligible groups."; error = null }
                                .onFailure { error = it.message }
                        }
                    }, colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF), contentColor = Color.White)) { Icon(Icons.Default.Refresh, null, tint = Color.White); Spacer(Modifier.width(6.dp)); Text("Find available groups", color = Color.White) }
                    OutlinedButton(enabled = repo?.selectedChatId(target) != null, onClick = {
                        repo?.clearSource(target); status = "Source cleared."
                    }, border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.22f)), colors = ButtonDefaults.outlinedButtonColors(contentColor = Color.White)) { Text("Clear selection", color = Color.White) }
                }
            }
            status?.let { Text(it, color = StudyMuted, fontSize = 12.sp) }
            error?.takeUnless(::isTdLibInitializationError)?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 12.sp) }
            if (groups.isNotEmpty()) {
                Text("AVAILABLE GROUPS", color = StudyAccent, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(groups, key = { it.chatId }) { group ->
                        Card(
                            colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                            shape = RoundedCornerShape(18.dp),
                            border = null,
                            modifier = Modifier.fillMaxWidth().liquidGlassCard(22.dp, StudyAccent)
                        ) {
                            Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(group.title, Modifier.weight(1f), color = Color.White, fontWeight = FontWeight.SemiBold)
                                TextButton(onClick = {
                                    repo?.assignSource(target, group)
                                    status = "Saved " + group.title + " for " + label(target) + "."
                                    error = null
                                }) { Text("Select") }
                            }
                        }
                    }
                }
            }
        }
    }
}

class TelegramDocumentLibraryState {
    val authState = mutableStateOf<TelegramAuthManager.State>(TelegramAuthManager.State.Starting)
    val auth = mutableStateOf<TelegramAuthManager?>(null)
    val repo = mutableStateOf<TelegramLibraryRepository?>(null)
    val topics = mutableStateOf<List<TelegramForumTopic>>(emptyList())
    val selectedTopic = mutableStateOf<TelegramForumTopic?>(null)
    val documents = mutableStateOf<List<TelegramPdfDocument>>(emptyList())
    val busy = mutableStateOf(false)
    val error = mutableStateOf<String?>(null)
    val status = mutableStateOf<String?>(null)
    val downloadingId = mutableStateOf<String?>(null)
    val selectedGroup = mutableStateOf<String?>(null)
    val documentSearch = mutableStateOf("")
    val allDocuments = mutableStateOf<List<Pair<String, TelegramPdfDocument>>>(emptyList())
    val allDocumentsLoadedFor = mutableStateOf<MedVaultEdition?>(null)
    val allDocumentsLoading = mutableStateOf(false)
    var loadedSourceEdition: MedVaultEdition? = null
    var loadedRepo: TelegramLibraryRepository? = null
    val documentsCache = mutableMapOf<String, List<TelegramPdfDocument>>()
    val allDocumentsCache = mutableMapOf<MedVaultEdition, List<Pair<String, TelegramPdfDocument>>>()
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun TelegramDocumentLibraryScreen(
    edition: MedVaultEdition,
    onBack: () -> Unit,
    onOpenPdf: (File, String) -> Unit,
    onManageSources: () -> Unit,
    onConnectAccount: () -> Unit,
    activeEdition: MedVaultEdition,
    onOpenPractice: () -> Unit = {},
    state: TelegramDocumentLibraryState,
    onOpenSlideNotes: () -> Unit = {}
) {
    val context = LocalContext.current
    var authState by state.authState
    var auth by state.auth
    var repo by state.repo
    var topics by state.topics
    var selectedTopic by state.selectedTopic
    var documents by state.documents
    var busy by state.busy
    var error by state.error
    var status by state.status
    var downloadingId by state.downloadingId
    var selectedGroup by state.selectedGroup
    var documentSearch by state.documentSearch
    var allDocuments by state.allDocuments
    var allDocumentsLoadedFor by state.allDocumentsLoadedFor
    var allDocumentsLoading by state.allDocumentsLoading
    var pendingDeletePdf by remember { mutableStateOf<File?>(null) }
    var localFileRevision by remember { mutableStateOf(0) }
    val sourceEdition = when (edition) {
        MedVaultEdition.QBANK -> when (activeEdition) {
            MedVaultEdition.M -> MedVaultEdition.QBANK_M
            MedVaultEdition.P -> MedVaultEdition.QBANK_P
            else -> MedVaultEdition.QBANK_U
        }
        MedVaultEdition.NOTES -> MedVaultEdition.NOTES
        else -> activeEdition
    }
    val documentListState = rememberLazyListState()
    var retryGeneration by remember { mutableIntStateOf(0) }
    LaunchedEffect(selectedTopic, documentSearch) { documentListState.scrollToItem(0) }


    LaunchedEffect(Unit) {
        val manager = TelegramAuthManager.getInstance(context)
        auth = manager
        manager.start()
        repo = TelegramLibraryRepository(context, manager)
        manager.state.collect { authState = it }
    }

    LaunchedEffect(repo, sourceEdition) {
        if (state.loadedSourceEdition != sourceEdition || state.loadedRepo !== repo) {
            selectedTopic = null
            documents = emptyList()
            topics = emptyList()
            documentSearch = ""
            allDocuments = state.allDocumentsCache[sourceEdition].orEmpty()
            allDocumentsLoadedFor = sourceEdition.takeIf { it in state.allDocumentsCache }
            allDocumentsLoading = false
            error = null
            status = null
            state.loadedSourceEdition = sourceEdition
            state.loadedRepo = repo
        }
    }
    LaunchedEffect(authState) {
        if (authState == TelegramAuthManager.State.Starting) {
            kotlinx.coroutines.delay(12_000L)
            if (authState == TelegramAuthManager.State.Starting) {
                error = "Content account connection timed out. Retry the connection."
                busy = false
            }
        }
    }

    LaunchedEffect(repo, sourceEdition, authState, retryGeneration) {
        val library = repo ?: return@LaunchedEffect
        selectedGroup = library.selectedTitle(sourceEdition)
        if (topics.isEmpty()) {
            val persisted = library.readPersistedTopicsForEdition(sourceEdition)
            if (persisted.isNotEmpty()) topics = persisted
        }
        if (authState !is TelegramAuthManager.State.Ready) {
            busy = authState is TelegramAuthManager.State.Starting && topics.isEmpty()
            return@LaunchedEffect
        }
        if (library.selectedChatId(sourceEdition) == null) {
            busy = false
            return@LaunchedEffect
        }
        busy = topics.isEmpty()
        error = null
        library.loadTopics(sourceEdition) { result ->
            StudyMain.post {
                busy = false
                result.onSuccess { topics = it }.onFailure {
                    error = it.message ?: "Could not load documents. Check your connection and retry."
                }
            }
        }
    }

    LaunchedEffect(documentSearch, selectedTopic, topics, repo, sourceEdition) {
        val library = repo ?: return@LaunchedEffect
        if (selectedTopic != null || documentSearch.isBlank() || topics.isEmpty() ||
            allDocumentsLoadedFor == sourceEdition || allDocumentsLoading ||
            authState !is TelegramAuthManager.State.Ready
        ) return@LaunchedEffect
        allDocumentsLoading = true
        val collected = mutableListOf<Pair<String, TelegramPdfDocument>>()
        val advancedTopics = mutableSetOf<Int>()
        fun loadTopicAt(index: Int) {
            if (index >= topics.size) {
                allDocuments = collected.toList()
                state.allDocumentsCache[sourceEdition] = allDocuments
                allDocumentsLoadedFor = sourceEdition
                allDocumentsLoading = false
                return
            }
            val currentTopic = topics[index]
            library.loadAllTopicMessages(currentTopic) { result ->
                if (result.isFailure) {
                    if (index !in advancedTopics) {
                        StudyMain.post {
                            error = result.exceptionOrNull()?.message ?: "Could not search this source. Retry."
                            allDocumentsLoading = false
                        }
                    }
                } else {
                    val topicDocuments = result.getOrNull().orEmpty()
                        .mapNotNull { TelegramPdfDocument.fromMessage(currentTopic.chatId, currentTopic.topicId, it, currentTopic.name) }
                        .distinctBy { it.stableId }.map { currentTopic.name to it }
                    StudyMain.post {
                        collected.removeAll { it.first == currentTopic.name }
                        collected += topicDocuments
                        allDocuments = (allDocuments.filterNot { it.first == currentTopic.name } + topicDocuments)
                            .distinctBy { it.second.stableId }
                        state.allDocumentsCache[sourceEdition] = allDocuments
                        if (advancedTopics.add(index)) loadTopicAt(index + 1)
                    }
                }
            }
        }
        loadTopicAt(0)
    }

    val isTabletMasterDetail = LocalConfiguration.current.screenWidthDp >= 840 && topics.isNotEmpty() && documentSearch.isBlank()
    BackHandler(enabled = (selectedTopic != null && !isTabletMasterDetail) || documentSearch.isNotBlank()) {
        if (documentSearch.isNotBlank()) {
            documentSearch = ""
        } else if (selectedTopic != null && !isTabletMasterDetail) {
            selectedTopic = null
            documents = emptyList()
            documentSearch = ""
        }
    }

    Column(Modifier.fillMaxSize().ambientObsidianCanvas().windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout)).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = {
                if (selectedTopic != null && !isTabletMasterDetail) {
                    selectedTopic = null
                    documents = emptyList()
                    documentSearch = ""
                } else {
                    onBack()
                }
            }) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = MedVaultIOS.textPrimary)
            }
            Text(if (edition == MedVaultEdition.QBANK) "QBank Vault" else "Notes Vault",
                Modifier.weight(1f), color = Color.White, fontSize = 25.sp, fontWeight = FontWeight.Bold)
            IconButton(
                onClick = {
                    val topic = selectedTopic
                    val lib = repo
                    if (lib != null && topic != null) {
                        busy = true
                        error = null
                        lib.loadAllTopicMessages(topic, forceFullRefresh = true) { result ->
                            StudyMain.post {
                                busy = false
                                result.onSuccess { messages ->
                                    val freshDocuments = messages.mapNotNull { TelegramPdfDocument.fromMessage(topic.chatId, topic.topicId, it, topic.name) }
                                        .distinctBy { it.stableId }
                                    documents = freshDocuments
                                    val cacheKey = "${sourceEdition.name}:${topic.chatId}:${topic.topicId}"
                                    state.documentsCache[cacheKey] = freshDocuments
                                }.onFailure { error = it.message ?: "Could not refresh this topic." }
                            }
                        }
                    } else if (lib != null) {
                        busy = true
                        error = null
                        lib.loadTopics(sourceEdition, forceRefresh = true) { result ->
                            StudyMain.post {
                                busy = false
                                result.onSuccess { topics = it }.onFailure {
                                    error = it.message ?: "Could not refresh documents."
                                }
                            }
                        }
                    }
                },
                enabled = !busy && authState is TelegramAuthManager.State.Ready
            ) {
                Icon(Icons.Default.Refresh, "Refresh", tint = MedVaultIOS.textPrimary)
            }
            if (edition == MedVaultEdition.QBANK) {
                TextButton(onClick = onOpenPractice) { Text("Practice", color = MedVaultIOS.accentPrimary, fontWeight = FontWeight.SemiBold) }
            } else if (edition == MedVaultEdition.NOTES) {
                TextButton(onClick = onOpenSlideNotes) { Text("Slide Notes", color = MedVaultIOS.accentPrimary, fontWeight = FontWeight.SemiBold) }
            }
        }

        if (authState is TelegramAuthManager.State.Ready && repo?.selectedChatId(sourceEdition) != null) {
            OutlinedTextField(
                value = documentSearch,
                onValueChange = { documentSearch = it },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                placeholder = { Text("Search", color = StudyMuted) },
                leadingIcon = { Icon(Icons.Default.Search, null, tint = StudyMuted) },
                shape = CircleShape,
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = Color.White.copy(alpha = 0.24f),
                    unfocusedBorderColor = Color.White.copy(alpha = 0.16f),
                    focusedContainerColor = Color.White.copy(alpha = 0.08f),
                    unfocusedContainerColor = Color.White.copy(alpha = 0.08f),
                    focusedTextColor = Color.White,
                    unfocusedTextColor = Color.White
                )
            )
        }


        if (edition == MedVaultEdition.QBANK && authState is TelegramAuthManager.State.Ready && !busy && error == null && allDocumentsLoadedFor == sourceEdition) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Card(Modifier.weight(1f).height(96.dp).tintedGlassTile(Color(0xFF30D158), 20.dp),
                    colors = CardDefaults.cardColors(containerColor = Color.Transparent), border = null) {
                    Column(Modifier.fillMaxSize().padding(13.dp), verticalArrangement = Arrangement.SpaceBetween) {
                        Icon(Icons.Default.FolderOpen, null, tint = Color(0xFF30D158), modifier = Modifier.size(20.dp))
                        Text(topics.size.toString(), color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                        Text("Subject Collections", color = Color.White.copy(alpha = 0.76f), fontSize = 11.sp)
                    }
                }
                Card(Modifier.weight(1f).height(96.dp).tintedGlassTile(Color(0xFFBF5AF2), 20.dp),
                    colors = CardDefaults.cardColors(containerColor = Color.Transparent), border = null) {
                    Column(Modifier.fillMaxSize().padding(13.dp), verticalArrangement = Arrangement.SpaceBetween) {
                        Icon(Icons.Default.PictureAsPdf, null, tint = Color(0xFFBF5AF2), modifier = Modifier.size(20.dp))
                        Text(allDocuments.size.toString(), color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                        Text("Loaded Documents", color = Color.White.copy(alpha = 0.76f), fontSize = 11.sp)
                    }
                }
            }
        }
        if ((authState == TelegramAuthManager.State.Starting ||
            ((authState as? TelegramAuthManager.State.Failed)?.message?.let(::isTdLibInitializationError) == true)) && topics.isEmpty() && error == null) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                repeat(5) { SkeletonBox(Modifier.fillMaxWidth().height(76.dp), cornerRadius = 18.dp) }
            }
        } else if (authState !is TelegramAuthManager.State.Ready && topics.isEmpty()) {
            if (error != null) {
                Card(Modifier.fillMaxWidth().liquidGlassCard(18.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent)) {
                    Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("Couldn't load library", Modifier.weight(1f), color = Color.White, fontWeight = FontWeight.SemiBold)
                        Surface(color = Color(0xFF0A84FF), shape = CircleShape, modifier = Modifier.clickable { onConnectAccount() }) {
                            Text("Retry", Modifier.padding(horizontal = 16.dp, vertical = 8.dp), color = Color.White, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            } else {
                Text("Connect your content account to access this library.", color = StudyMuted)
                Button(onClick = onConnectAccount) { Text("Connect account") }
            }
        } else if (repo?.selectedChatId(sourceEdition) == null) {
            Card(
                modifier = Modifier.fillMaxWidth().liquidGlassCard(18.dp),
                colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                shape = RoundedCornerShape(18.dp), border = null
            ) {
                Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    Text("No source group configured for ${when (sourceEdition) {
                        MedVaultEdition.M, MedVaultEdition.QBANK_M, MedVaultEdition.NOTES_M -> "Edition M"
                        MedVaultEdition.P, MedVaultEdition.QBANK_P, MedVaultEdition.NOTES_P -> "Edition P"
                        else -> "Edition U"
                    }}.", fontWeight = FontWeight.SemiBold)
                    Text("Choose a source group in Settings to populate this library.", color = StudyMuted, fontSize = 13.sp)
                    Button(onClick = onManageSources) { Icon(Icons.Default.Settings, null); Spacer(Modifier.width(6.dp)); Text("Configure library") }
                }
            }
        } else {
        val openPdfTopic: (TelegramForumTopic) -> Unit = { topic ->
            selectedTopic = topic
            documentSearch = ""
            val cacheKey = "${sourceEdition.name}:${topic.chatId}:${topic.topicId}"
            val cachedDocuments = state.documentsCache[cacheKey]
                ?: repo?.cachedDocumentsForTopic(topic)?.takeIf { it.isNotEmpty() }?.also {
                    state.documentsCache[cacheKey] = it
                }
            documents = cachedDocuments.orEmpty()
            busy = cachedDocuments == null
            error = null
            repo?.loadAllTopicMessages(topic) { result ->
                StudyMain.post {
                    busy = false
                    result.onSuccess { messages ->
                        val freshDocuments = messages.mapNotNull { TelegramPdfDocument.fromMessage(topic.chatId, topic.topicId, it, topic.name) }
                            .distinctBy { it.stableId }
                        documents = freshDocuments
                        state.documentsCache[cacheKey] = freshDocuments
                    }.onFailure {
                        if (cachedDocuments == null) error = it.message
                    }
                }
            }
        }
        LaunchedEffect(isTabletMasterDetail, topics) {
            if (isTabletMasterDetail && selectedTopic == null) {
                topics.firstOrNull()?.let(openPdfTopic)
            }
        }
        Row(Modifier.weight(1f).fillMaxWidth()) {
            if (isTabletMasterDetail) {
                LazyColumn(
                    modifier = Modifier.width(288.dp).fillMaxHeight().padding(end = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    contentPadding = PaddingValues(bottom = 24.dp)
                ) {
                    items(topics, key = { it.topicId }) { topic ->
                        val active = selectedTopic?.topicId == topic.topicId
                        Card(
                            Modifier.fillMaxWidth().iosPressable { openPdfTopic(topic) },
                            colors = CardDefaults.cardColors(
                                containerColor = if (active) StudyAccent.copy(alpha = 0.16f) else MedVaultIOS.bgSurfacePrimary
                            ),
                            shape = RoundedCornerShape(16.dp),
                            border = androidx.compose.foundation.BorderStroke(
                                if (active) 1.2.dp else 0.75.dp,
                                if (active) StudyAccent.copy(alpha = 0.65f) else MedVaultIOS.borderHairline
                            )
                        ) {
                            Row(Modifier.fillMaxWidth().padding(13.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Default.FolderOpen, null, tint = StudyAccent, modifier = Modifier.size(20.dp))
                                Spacer(Modifier.width(10.dp))
                                Text(topic.name, Modifier.weight(1f), fontWeight = if (active) FontWeight.Bold else FontWeight.Medium, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
                Box(Modifier.width(1.dp).fillMaxHeight().background(Color.White.copy(alpha = 0.08f)))
                Spacer(Modifier.width(14.dp))
            }
            Column(Modifier.weight(1f).fillMaxHeight()) {
        if (selectedTopic == null && documentSearch.isBlank() && !isTabletMasterDetail) {
            if (error != null && topics.isEmpty()) {
                Card(Modifier.fillMaxWidth().liquidGlassCard(18.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent)) {
                    Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("Couldn't load library", Modifier.weight(1f), color = Color.White, fontWeight = FontWeight.SemiBold)
                        Surface(color = Color(0xFF0A84FF), shape = CircleShape, modifier = Modifier.clickable { retryGeneration++ }) {
                            Text("Retry", Modifier.padding(horizontal = 16.dp, vertical = 8.dp), color = Color.White, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
            LazyColumn(state = documentListState, verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(bottom = 104.dp)) {
                items(topics, key = { it.topicId }) { topic ->
                    Card(
                        Modifier.animateItem().fillMaxWidth().liquidGlassCard(18.dp).iosPressable { openPdfTopic(topic) },
                        colors = CardDefaults.cardColors(containerColor = MedVaultIOS.bgSurfacePrimary),
                        shape = RoundedCornerShape(18.dp),
                        border = androidx.compose.foundation.BorderStroke(0.75.dp, MedVaultIOS.borderHairline)
                    ) {
                        Row(Modifier.fillMaxWidth().padding(15.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.FolderOpen, null, tint = StudyAccent, modifier = Modifier.size(23.dp))
                            Spacer(Modifier.width(12.dp))
                            Text(topic.name, Modifier.weight(1f), fontWeight = FontWeight.Medium)
                        }
                    }
                }
                if (topics.isEmpty() && busy && error == null) {
                    items(5) { SkeletonBox(Modifier.fillMaxWidth().height(64.dp), cornerRadius = 18.dp) }
                }
                if (topics.isEmpty() && !busy && error == null) item { Text("No topics found in this source group.", color = StudyMuted) }
            }
        } else {
            val visibleDocuments = if (selectedTopic == null) {
                allDocuments.filter { (_, doc) ->
                    val query = documentSearch.trim()
                    doc.title.contains(query, ignoreCase = true) || doc.fileName.contains(query, ignoreCase = true)
                }.map { it.second }
            } else {
                documents.filter {
                    it.title.contains(documentSearch.trim(), ignoreCase = true) ||
                        it.fileName.contains(documentSearch.trim(), ignoreCase = true)
                }
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(if (selectedTopic == null) "SEARCH RESULTS" else "DOCUMENTS", color = StudyMuted, fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.4.sp)
                Spacer(Modifier.weight(1f))
                if (!busy && !allDocumentsLoading && error == null) Text("${visibleDocuments.size} files", color = StudyMuted, fontSize = 11.sp)
                else if (busy || allDocumentsLoading) Text("Loading…", color = StudyMuted, fontSize = 11.sp)
            }
            if (error != null) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(error.orEmpty(), Modifier.weight(1f), color = MaterialTheme.colorScheme.error, fontSize = 12.sp)
                    TextButton(onClick = {
                        val topic = selectedTopic
                        if (topic == null) retryGeneration++
                        else {
                            busy = true
                            error = null
                            repo?.loadAllTopicMessages(topic) { result ->
                                StudyMain.post {
                                    busy = false
                                    result.onSuccess { messages ->
                                        documents = messages.mapNotNull { TelegramPdfDocument.fromMessage(topic.chatId, topic.topicId, it) }
                                            .distinctBy { it.stableId }
                                    }.onFailure { error = it.message ?: "Could not load this topic. Retry." }
                                }
                            }
                        }
                    }) { Text("Retry") }
                }
            }
            LazyColumn(state = documentListState, verticalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(bottom = 104.dp)) {
                items(visibleDocuments, key = { it.stableId }) { document ->
                    val local = TelegramPdfStore.localFile(context, sourceEdition, document)
                    val isDownloaded = localFileRevision >= 0 && local.isFile
                    fun downloadDocument(openWhenDone: Boolean) {
                        val manager = auth
                        if (manager == null || downloadingId == document.stableId) return
                        downloadingId = document.stableId
                        error = null
                        TelegramPdfStore.download(context, manager, sourceEdition, document) { result ->
                            StudyMain.post {
                                downloadingId = null
                                result.onSuccess { file ->
                                    localFileRevision++
                                    status = "Saved for offline use."
                                    if (openWhenDone) onOpenPdf(file, document.title)
                                }.onFailure { error = it.message ?: "PDF download failed. Retry." }
                            }
                        }
                    }
                    Card(
                        modifier = Modifier.animateItem().fillMaxWidth().liquidGlassCard(18.dp)
                            .iosPressable(scaleDown = 0.99f) {
                                if (local.isFile) {
                                    TelegramPdfStore.saveTitle(context, local, document.title)
                                    onOpenPdf(local, document.title)
                                } else downloadDocument(true)
                            },
                        colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                        shape = RoundedCornerShape(18.dp), border = null
                    ) {
                        Column(Modifier.fillMaxWidth().padding(15.dp), verticalArrangement = Arrangement.spacedBy(13.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Box(
                                    Modifier.size(48.dp).background(Color(0xFFFF7777).copy(alpha = 0.12f), RoundedCornerShape(14.dp))
                                        .border(1.dp, Color(0xFFFF7777).copy(alpha = 0.18f), RoundedCornerShape(14.dp)),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(Icons.Default.PictureAsPdf, null, tint = Color(0xFFFF8585), modifier = Modifier.size(25.dp))
                                }
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(document.title, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp,
                                        lineHeight = 20.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    Text(
                                        if (document.fileSizeBytes > 0) "${document.fileSizeBytes / (1024 * 1024)} MB  ·  PDF" else "PDF DOCUMENT",
                                        color = StudyMuted, fontSize = 10.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.55.sp
                                    )
                                }
                                LiquidBookmarkButton(contentId = "pdf:${document.stableId}", title = document.title, contentType = "pdf", sourceEdition = sourceEdition)
                                Box(
                                    Modifier.size(36.dp).clip(CircleShape)
                                        .background(StudyAccent.copy(alpha = 0.15f))
                                        .border(1.dp, StudyAccent.copy(alpha = 0.28f), CircleShape)
                                        .iosPressable(scaleDown = 0.9f) { if (!isDownloaded) downloadDocument(false) },
                                    contentAlignment = Alignment.Center
                                ) {
                                    when {
                                        downloadingId == document.stableId -> CircularProgressIndicator(Modifier.size(19.dp), strokeWidth = 2.dp, color = StudyAccent)
                                        isDownloaded -> Icon(Icons.Default.CheckCircle, "Downloaded", tint = Color(0xFF62D7C8), modifier = Modifier.size(19.dp))
                                        else -> Icon(Icons.Default.Download, "Download PDF", tint = StudyAccent, modifier = Modifier.size(19.dp))
                                    }
                                }
                            }

                        }
                    }
                }
                if (visibleDocuments.isEmpty() && busy && error == null) {
                    items(4) { SkeletonBox(Modifier.fillMaxWidth().height(112.dp), cornerRadius = 18.dp) }
                }
                if (visibleDocuments.isEmpty() && !busy && !allDocumentsLoading && error == null) item {
                    Text(if (selectedTopic == null) "No PDFs match this search." else "No PDF documents found in this topic.",
                        color = StudyMuted, fontSize = 13.sp,
                        modifier = Modifier.fillMaxWidth().padding(vertical = 22.dp))
                }
                if (visibleDocuments.isEmpty() && allDocumentsLoading && error == null) {
                    items(4) { SkeletonBox(Modifier.fillMaxWidth().height(112.dp), cornerRadius = 18.dp) }
                }
            }
        }
            }
        }
        }
        status?.let { Text(it, color = StudyAccent, fontSize = 12.sp) }
    }
    pendingDeletePdf?.let { file ->
        AlertDialog(
            onDismissRequest = { pendingDeletePdf = null },
            title = { Text("Delete offline PDF?") },
            text = { Text(file.nameWithoutExtension) },
            confirmButton = {
                TextButton(onClick = {
                    if (file.delete()) {
                        localFileRevision++
                        pendingDeletePdf = null
                    } else {
                        error = "Could not delete this PDF."
                        pendingDeletePdf = null
                    }
                }) { Text("Delete", color = Color(0xFFFF8A80)) }
            },
            dismissButton = {
                TextButton(onClick = { pendingDeletePdf = null }) { Text("Cancel") }
            }
        )
    }
}

