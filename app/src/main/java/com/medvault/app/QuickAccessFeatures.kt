package com.medvault.app

import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.PictureAsPdf
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.AccessTime
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import org.drinkless.tdlib.TdApi
import org.json.JSONObject
import java.io.File

private val QuickBg = Color(0xFF080B12)
private val QuickInk = Color(0xFFF5F6FA)
private val QuickMuted = Color(0xFF9299AA)
private val QuickBlue = Color(0xFF78AFFF)

private data class BookmarkEntry(
    val id: String,
    val title: String,
    val type: String,
    val edition: MedVaultEdition,
    val chatId: Long,
    val topicId: Int,
    val messageId: Long,
    val page: Int? = null
) {
    companion object {
        fun fromPreference(id: String, raw: String): BookmarkEntry? = runCatching {
            val json = JSONObject(raw)
            val parts = id.split(":")
            BookmarkEntry(
                id = id,
                title = json.optString("title").ifBlank { id },
                type = json.optString("type").ifBlank { parts.firstOrNull()?.removeSuffix(":") ?: "video" },
                edition = runCatching { MedVaultEdition.valueOf(json.optString("edition", "M")) }.getOrDefault(MedVaultEdition.M),
                chatId = json.optLong("chatId", parts.getOrNull(1)?.toLongOrNull() ?: 0L),
                topicId = json.optInt("topicId", parts.getOrNull(2)?.toIntOrNull() ?: 0),
                messageId = json.optLong("messageId", parts.getOrNull(3)?.toLongOrNull() ?: 0L),
                page = if (json.has("page")) json.optInt("page", 0) else null
            )
        }.getOrElse {
            val parts = raw.split("|", limit = 2)
            val idParts = id.split(":")
            BookmarkEntry(
                id = id,
                title = parts.getOrNull(1).orEmpty().ifBlank { id },
                type = parts.firstOrNull().orEmpty().ifBlank { "video" },
                edition = MedVaultEdition.M,
                chatId = idParts.getOrNull(1)?.toLongOrNull() ?: 0L,
                topicId = idParts.getOrNull(2)?.toIntOrNull() ?: 0,
                messageId = idParts.getOrNull(3)?.toLongOrNull() ?: 0L
            )
        }.takeIf { it.chatId != 0L && it.messageId != 0L }
    }
}

@Composable
fun MedVaultBookmarksScreen(
    onBack: () -> Unit,
    onPlayLecture: (TelegramLecture) -> Unit,
    onOpenPdf: (File, String) -> Unit,
    onOpenPdfAtPage: (File, String, Int?) -> Unit = { file, title, _ -> onOpenPdf(file, title) },
    onOpenLectureAt: (WatchRecord, Long) -> Unit = { _, _ -> }
) {
    val context = LocalContext.current
    val toast = LocalLiquidToast.current
    val haptics = rememberMedVaultHaptics()
    val prefs = remember { context.getSharedPreferences("medvault_bookmarks", Context.MODE_PRIVATE) }
    var revision by remember { mutableIntStateOf(0) }
    var selectedTab by remember { mutableIntStateOf(0) }
    var authState by remember { mutableStateOf<TelegramAuthManager.State>(TelegramAuthManager.State.Starting) }
    var auth by remember { mutableStateOf<TelegramAuthManager?>(null) }

    val entries = remember(revision) {
        prefs.all.entries.mapNotNull { (id, value) ->
            BookmarkEntry.fromPreference(id, value as? String ?: return@mapNotNull null)
        }.sortedBy { it.title.lowercase() }
    }
    val pdfPageBookmarks = remember(revision) {
        PdfReaderStore.allBookmarks(context).filter { File(it.filePath).isFile }
    }
    val timestampBookmarks = remember(revision) {
        TimestampStore.allTimestamps(context).entries.flatMap { (stableId, list) ->
            list.map { stableId to it }
        }
    }

    LaunchedEffect(Unit) {
        val manager = TelegramAuthManager.getInstance(context) { authState = it }
        auth = manager
        authState = manager.currentState
        manager.start()
    }
    BackHandler { onBack() }

    Column(
        Modifier
            .fillMaxSize()
            .ambientObsidianCanvas()
            .windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout))
            .padding(horizontal = 18.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, "Back", tint = QuickInk) }
            Column(Modifier.weight(1f)) {
                Text("YOUR LIBRARY", color = QuickBlue, fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.5.sp)
                Text("Bookmarks", color = QuickInk, fontSize = 29.sp, fontWeight = FontWeight.Bold)
            }
            Text(
                (entries.size + pdfPageBookmarks.size + timestampBookmarks.size).toString(),
                color = QuickMuted,
                fontSize = 14.sp
            )
        }

        LiquidGlassSegmentedTabs(
            options = listOf("Saved (${entries.size})", "Pages (${pdfPageBookmarks.size})", "Moments (${timestampBookmarks.size})"),
            selectedIndex = selectedTab,
            onSelect = { selectedTab = it }
        )

        when (selectedTab) {
            1 -> {
                if (pdfPageBookmarks.isEmpty()) {
                    BookmarkEmptyState("No saved PDF pages", "Tap the bookmark icon inside the PDF reader to jump straight back to any page.")
                } else {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(9.dp), contentPadding = PaddingValues(bottom = 28.dp)) {
                        items(pdfPageBookmarks, key = { "${it.docKey}:${it.pageIndex}" }) { bm ->
                            val file = File(bm.filePath)
                            Row(
                                Modifier
                                    .fillMaxWidth()
                                    .liquidGlassCard(18.dp, Color(0xFFFF8585))
                                    .iosPressable(scaleDown = 0.98f) { onOpenPdfAtPage(file, bm.docTitle, bm.pageIndex) }
                                    .padding(14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp)
                            ) {
                                Icon(Icons.Default.PictureAsPdf, null, tint = Color(0xFFFF8585), modifier = Modifier.size(24.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(bm.docTitle, color = QuickInk, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text("Page ${bm.pageIndex + 1} · Tap to jump", color = QuickBlue, fontSize = 12.sp)
                                }
                                IconButton(onClick = {
                                    PdfReaderStore.removeBookmark(context, bm.docKey, bm.pageIndex)
                                    revision++
                                    haptics(MedVaultHaptics.Kind.WARNING)
                                    toast.show("Removed page bookmark", LiquidToastKind.INFO)
                                }) {
                                    Icon(Icons.Default.DeleteOutline, "Remove", tint = QuickMuted)
                                }
                            }
                        }
                    }
                }
            }
            2 -> {
                if (timestampBookmarks.isEmpty()) {
                    BookmarkEmptyState("No saved timestamps", "Add timestamps inside any lecture to jump directly to that exact second.")
                } else {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(9.dp), contentPadding = PaddingValues(bottom = 28.dp)) {
                        items(timestampBookmarks, key = { "${it.first}:${it.second.timeMs}" }) { (stableId, ts) ->
                            Row(
                                Modifier
                                    .fillMaxWidth()
                                    .liquidGlassCard(18.dp, Color(0xFFBF5AF2))
                                    .iosPressable(scaleDown = 0.98f) {
                                        val rec = WatchRecord(stableId, ts.title, ts.timeMs, 0L, 0L, false, "telegram-local")
                                        onOpenLectureAt(rec, ts.timeMs)
                                    }
                                    .padding(14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp)
                            ) {
                                Icon(Icons.Default.AccessTime, null, tint = Color(0xFFBF5AF2), modifier = Modifier.size(24.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(ts.title, color = QuickInk, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(
                                        "${formatDurationSeconds(ts.timeMs / 1000L)}${if (ts.tag.isNotBlank()) " · ${ts.tag}" else ""} · Jump to moment",
                                        color = QuickBlue,
                                        fontSize = 12.sp
                                    )
                                }
                                IconButton(onClick = {
                                    val prev = TimestampStore.load(context, stableId)
                                    TimestampStore.save(context, stableId, prev.filterNot { it.timeMs == ts.timeMs && it.title == ts.title })
                                    revision++
                                    haptics(MedVaultHaptics.Kind.WARNING)
                                    toast.show("Timestamp removed", LiquidToastKind.INFO, "Undo") {
                                        TimestampStore.save(context, stableId, prev)
                                        revision++
                                    }
                                }) {
                                    Icon(Icons.Default.DeleteOutline, "Remove", tint = QuickMuted)
                                }
                            }
                        }
                    }
                }
            }
            else -> {
                if (entries.isEmpty()) {
                    BookmarkEmptyState("Nothing bookmarked yet", "Save a lecture or PDF and it will appear here.")
                } else {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(bottom = 28.dp)) {
                        items(entries, key = { it.id }) { entry ->
                            BookmarkContentCard(
                                entry = entry,
                                auth = auth,
                                authReady = authState is TelegramAuthManager.State.Ready,
                                onPlayLecture = onPlayLecture,
                                onOpenPdf = { f, t -> onOpenPdfAtPage(f, t, entry.page) },
                                onRemove = {
                                    val previousRaw = prefs.getString(entry.id, null)
                                    prefs.edit().remove(entry.id).apply()
                                    revision++
                                    haptics(MedVaultHaptics.Kind.WARNING)
                                    if (previousRaw != null) {
                                        toast.show("Bookmark removed", LiquidToastKind.INFO, "Undo") {
                                            prefs.edit().putString(entry.id, previousRaw).apply()
                                            revision++
                                        }
                                    }
                                }
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun BookmarkEmptyState(title: String, detail: String) {
    Column(
        Modifier.fillMaxWidth().padding(top = 60.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(9.dp)
    ) {
        Icon(Icons.Default.Bookmark, null, tint = QuickBlue, modifier = Modifier.size(38.dp))
        Text(title, color = QuickInk, fontWeight = FontWeight.SemiBold)
        Text(detail, color = QuickMuted, fontSize = 13.sp)
    }
}

@Composable
private fun BookmarkContentCard(
    entry: BookmarkEntry,
    auth: TelegramAuthManager?,
    authReady: Boolean,
    onPlayLecture: (TelegramLecture) -> Unit,
    onOpenPdf: (File, String) -> Unit,
    onRemove: () -> Unit
) {
    val context = LocalContext.current
    val cachedPdf = remember(entry.id) {
        if (entry.type.equals("pdf", true)) TelegramPdfStore.findCachedByMessageId(context, entry.messageId) else null
    }
    var lecture by remember(entry.id) { mutableStateOf<TelegramLecture?>(null) }
    var document by remember(entry.id) { mutableStateOf<TelegramPdfDocument?>(null) }
    var loading by remember(entry.id) { mutableStateOf(cachedPdf == null && authReady) }
    var error by remember(entry.id) { mutableStateOf<String?>(null) }
    var thumbnailPath by remember(entry.id) { mutableStateOf<String?>(null) }
    var downloading by remember(entry.id) { mutableStateOf(false) }

    LaunchedEffect(entry.id, auth, authReady) {
        if (!authReady) {
            loading = false
            return@LaunchedEffect
        }
        val manager = auth ?: return@LaunchedEffect
        loading = cachedPdf == null
        manager.sendRequest(TdApi.GetMessage(entry.chatId, entry.messageId)) { result ->
            when (result) {
                is TdApi.Message -> {
                    if (entry.type.equals("pdf", true)) {
                        document = TelegramPdfDocument.fromMessage(entry.chatId, entry.topicId, result)
                        if (document == null && cachedPdf == null) error = "This saved message is no longer a PDF."
                    } else {
                        lecture = TelegramLecture.fromMessage(entry.chatId, entry.topicId, result)
                        if (lecture == null) error = "This saved message is no longer a playable video."
                    }
                    loading = false
                }
                is TdApi.Error -> {
                    TelegramTdLibGuard.recordErrorIfFloodWait(result)
                    if (cachedPdf == null) error = result.message
                    loading = false
                }
                else -> {
                    if (cachedPdf == null) error = "Could not load this saved item."
                    loading = false
                }
            }
        }
    }
    LaunchedEffect(lecture?.thumbnailFileId) {
        val fileId = lecture?.thumbnailFileId ?: return@LaunchedEffect
        val manager = auth ?: return@LaunchedEffect
        TelegramTdLibGuard.requestThumbnail(manager, fileId) { path -> thumbnailPath = path }
    }

    Card(
        Modifier.fillMaxWidth().liquidGlassCard(22.dp),
        colors = CardDefaults.cardColors(containerColor = Color.Transparent),
        shape = RoundedCornerShape(22.dp),
        border = null
    ) {
        Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(
                    Modifier
                        .size(width = 112.dp, height = 72.dp)
                        .clip(RoundedCornerShape(13.dp))
                        .background(if (entry.type.equals("pdf", true)) Color(0xFFFF7777).copy(alpha = 0.12f) else Color(0xFF17243A))
                        .border(1.dp, Color.White.copy(alpha = 0.10f), RoundedCornerShape(13.dp)),
                    contentAlignment = Alignment.Center
                ) {
                    if (entry.type.equals("pdf", true)) {
                        Icon(Icons.Default.PictureAsPdf, null, tint = Color(0xFFFF8585), modifier = Modifier.size(29.dp))
                    } else if (thumbnailPath != null) {
                        AsyncImage(model = File(thumbnailPath!!), contentDescription = entry.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                        Icon(Icons.Default.PlayCircle, null, tint = Color.White.copy(alpha = 0.92f), modifier = Modifier.size(28.dp))
                    } else {
                        Icon(Icons.Default.PlayCircle, null, tint = QuickBlue, modifier = Modifier.size(29.dp))
                    }
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text(
                        lecture?.title ?: document?.title ?: entry.title,
                        color = QuickInk,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 15.sp,
                        lineHeight = 20.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        if (entry.type.equals("pdf", true)) {
                            if (cachedPdf != null) "PDF DOCUMENT · OFFLINE READY" else "PDF DOCUMENT"
                        } else "VIDEO LECTURE",
                        color = if (cachedPdf != null) Color(0xFF62D7C8) else QuickMuted,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Medium,
                        letterSpacing = 0.8.sp
                    )
                }
                IconButton(onClick = onRemove) { Icon(Icons.Default.DeleteOutline, "Remove bookmark", tint = QuickMuted) }
            }
            error?.let { Text(it, color = Color(0xFFFF8A80), fontSize = 12.sp) }
            if (loading || downloading) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = QuickBlue)
                    Text(if (loading) "Loading saved item…" else "Downloading PDF…", color = QuickMuted, fontSize = 12.sp)
                }
            }
            if (entry.type.equals("pdf", true)) {
                val local = cachedPdf ?: document?.let { TelegramPdfStore.localFile(context, entry.edition, it) }
                if (local != null && local.isFile) {
                    Button(
                        onClick = { onOpenPdf(local, document?.title ?: entry.title) },
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = QuickBlue.copy(alpha = 0.17f), contentColor = QuickBlue)
                    ) {
                        Icon(Icons.Default.Visibility, null)
                        Spacer(Modifier.width(6.dp))
                        Text("Open PDF")
                    }
                } else if (document != null) {
                    Button(
                        enabled = !downloading,
                        onClick = {
                            val manager = auth ?: return@Button
                            downloading = true
                            TelegramPdfStore.download(context, manager, entry.edition, document!!) { result ->
                                downloading = false
                                result.onSuccess { file -> onOpenPdf(file, document!!.title) }
                                    .onFailure { error = it.message }
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = QuickBlue.copy(alpha = 0.17f), contentColor = QuickBlue)
                    ) {
                        Icon(Icons.Default.Download, null)
                        Spacer(Modifier.width(6.dp))
                        Text("Download & Open")
                    }
                }
            } else if (lecture != null) {
                Button(
                    onClick = { lecture?.let(onPlayLecture) },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = QuickBlue.copy(alpha = 0.17f), contentColor = QuickBlue)
                ) {
                    Icon(Icons.Default.PlayCircle, null)
                    Spacer(Modifier.width(7.dp))
                    Text("Play lecture")
                }
            }
        }
    }
}

@Composable
fun MedVaultStudyPlannerScreen(onBack: () -> Unit) {
    MedVaultStudyPlannerHomeScreen(onBack = onBack)
}
