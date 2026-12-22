package com.medvault.app

import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.time.LocalDate

/** Helper for 1-tap "Add to Study Planner / Revision" from lectures, PDFs, and wrong MCQs. */
object PlannerQuickAdd {
    suspend fun addRevisionTask(
        context: Context,
        title: String,
        subjectName: String = "",
        dueDate: String = LocalDate.now().plusDays(1).toString(),
        notes: String = ""
    ) = withContext(Dispatchers.IO) {
        val db = PlannerDatabase.get(context)
        db.tasks().upsert(
            PlannerTaskEntity(
                id = System.currentTimeMillis(),
                title = title.trim().take(120),
                subjectName = subjectName.trim(),
                dueDate = dueDate,
                status = "PENDING",
                type = "Revision",
                priority = "Normal",
                durationMinutes = 30,
                notes = notes.trim()
            )
        )
    }
}

private sealed class SpotlightResult(
    val key: String,
    val title: String,
    val subtitle: String,
    val category: String,
    val icon: ImageVector,
    val accent: Color
) {
    class Lecture(val record: WatchRecord) : SpotlightResult(
        "lec:${record.fileId}", record.name, "Video lecture · Watch history", "LECTURES",
        Icons.Default.PlayCircle, Color(0xFF0A84FF)
    )
    class CachedLecture(val lecture: TelegramLecture) : SpotlightResult(
        "cache:${lecture.stableId}", lecture.title, "${lecture.subjectName.ifBlank { "Lecture" }} · Cached", "LECTURES",
        Icons.Default.PlayCircle, Color(0xFF38BDF8)
    )
    class Pdf(val file: File, val initialPage: Int? = null, detail: String = "Offline PDF") : SpotlightResult(
        "pdf:${file.absolutePath}:${initialPage ?: -1}", file.nameWithoutExtension, detail, "PDFs",
        Icons.Default.PictureAsPdf, Color(0xFFFF8585)
    )
    class Timestamp(val stableId: String, val ts: LectureTimestamp) : SpotlightResult(
        "ts:$stableId:${ts.timeMs}", ts.title,
        "${formatDurationSeconds(ts.timeMs / 1000L)}${if (ts.tag.isNotBlank()) " · ${ts.tag}" else ""}",
        "TIMESTAMPS", Icons.Default.AccessTime, Color(0xFFBF5AF2)
    )
    class Task(val task: PlannerTaskEntity) : SpotlightResult(
        "task:${task.id}", task.title,
        listOfNotNull(task.subjectName.takeIf { it.isNotBlank() }, task.dueDate.takeIf { it.isNotBlank() }, task.status).joinToString(" · "),
        "PLANNER", Icons.Default.Checklist, Color(0xFFFF9F0A)
    )
    class Mcq(val index: Int, subject: String, question: String) : SpotlightResult(
        "mcq:$index", question, "$subject · Practice MCQ", "QBANK",
        Icons.Default.Quiz, Color(0xFF30D158)
    )
}

/**
 * Local-only Spotlight Search across cached lectures, PDFs, timestamps,
 * PDF page bookmarks, MCQs, and Study Planner tasks. Zero network requests.
 */
@Composable
fun MedVaultSpotlightScreen(
    history: List<WatchRecord>,
    onBack: () -> Unit,
    onOpenLectureAt: (WatchRecord, Long?) -> Unit,
    onOpenCachedLecture: (TelegramLecture) -> Unit,
    onOpenPdfAt: (File, String, Int?) -> Unit,
    onOpenPlanner: () -> Unit,
    onOpenPractice: () -> Unit
) {
    val context = LocalContext.current
    var query by remember { mutableStateOf("") }
    val db = remember { PlannerDatabase.get(context) }
    val tasks by db.tasks().observeAll().collectAsState(initial = emptyList())
    val localPdfs = remember { TelegramPdfStore.downloaded(context) }
    val pdfBookmarks = remember { PdfReaderStore.allBookmarks(context) }
    val timestamps = remember { TimestampStore.allTimestamps(context) }
    val cachedLectures = remember { TelegramLibraryRepository.cachedLecturesSnapshot() }
    val mcqs = remember { spotlightMcqEntries() }

    val allResults = remember(query, history, tasks, localPdfs, pdfBookmarks, timestamps, cachedLectures) {
        val q = query.trim().lowercase()
        val list = mutableListOf<SpotlightResult>()
        history.forEach { rec ->
            if (q.isEmpty() || rec.name.lowercase().contains(q)) list.add(SpotlightResult.Lecture(rec))
        }
        val historyIds = history.map { it.fileId }.toSet()
        cachedLectures.forEach { lec ->
            if (lec.stableId !in historyIds && (q.isEmpty() || lec.title.lowercase().contains(q) || lec.subjectName.lowercase().contains(q))) {
                list.add(SpotlightResult.CachedLecture(lec))
            }
        }
        localPdfs.forEach { file ->
            if (q.isEmpty() || file.nameWithoutExtension.lowercase().contains(q)) list.add(SpotlightResult.Pdf(file))
        }
        pdfBookmarks.forEach { bm ->
            val file = File(bm.filePath)
            if (file.isFile && (q.isEmpty() || bm.docTitle.lowercase().contains(q) || bm.note.lowercase().contains(q))) {
                list.add(SpotlightResult.Pdf(file, bm.pageIndex, "Bookmarked page ${bm.pageIndex + 1} · ${bm.docTitle}"))
            }
        }
        timestamps.forEach { (stableId, tsList) ->
            tsList.forEach { ts ->
                if (q.isEmpty() || ts.title.lowercase().contains(q) || ts.tag.lowercase().contains(q)) {
                    list.add(SpotlightResult.Timestamp(stableId, ts))
                }
            }
        }
        tasks.forEach { task ->
            if (q.isEmpty() || task.title.lowercase().contains(q) || task.subjectName.lowercase().contains(q) || task.notes.lowercase().contains(q)) {
                list.add(SpotlightResult.Task(task))
            }
        }
        if (q.length >= 2) {
            mcqs.forEach { (idx, subject, qText) ->
                if (subject.lowercase().contains(q) || qText.lowercase().contains(q)) {
                    list.add(SpotlightResult.Mcq(idx, subject, qText))
                }
            }
        }
        list.take(60)
    }

    BackHandler { onBack() }

    Column(
        Modifier
            .fillMaxSize()
            .ambientObsidianCanvas()
            .windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout))
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) {
                Icon(Icons.Default.ArrowBack, "Back", tint = Color.White)
            }
            Text("Spotlight Search", color = Color.White, fontSize = 23.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text("Offline", color = Color(0xFF62D7C8), fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
        }
        OutlinedTextField(
            value = query,
            onValueChange = { query = it },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
            placeholder = { Text("Search lectures, PDFs, timestamps, tasks, MCQs…", color = MedVaultIOS.textSecondary) },
            leadingIcon = { Icon(Icons.Default.Search, null, tint = MedVaultIOS.textSecondary) },
            trailingIcon = {
                if (query.isNotEmpty()) {
                    IconButton(onClick = { query = "" }) {
                        Icon(Icons.Default.Close, "Clear", tint = MedVaultIOS.textSecondary)
                    }
                }
            },
            shape = CircleShape,
            colors = OutlinedTextFieldDefaults.colors(
                focusedBorderColor = MedVaultIOS.accentPrimary.copy(alpha = 0.7f),
                unfocusedBorderColor = Color.White.copy(alpha = 0.16f),
                focusedContainerColor = Color.White.copy(alpha = 0.08f),
                unfocusedContainerColor = Color.White.copy(alpha = 0.06f),
                focusedTextColor = Color.White,
                unfocusedTextColor = Color.White
            )
        )
        Text(
            "${allResults.size} local matches · Zero network calls",
            color = MedVaultIOS.textSecondary,
            fontSize = 11.sp
        )
        if (allResults.isEmpty()) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                Text("No local items match “$query”.", color = MedVaultIOS.textSecondary, fontSize = 13.sp)
            }
        } else {
            LazyColumn(
                Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                contentPadding = PaddingValues(bottom = 32.dp)
            ) {
                items(allResults, key = { it.key }) { item ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .liquidGlassCard(16.dp, item.accent)
                            .iosPressable(scaleDown = 0.98f) {
                                when (item) {
                                    is SpotlightResult.Lecture -> onOpenLectureAt(item.record, null)
                                    is SpotlightResult.CachedLecture -> onOpenCachedLecture(item.lecture)
                                    is SpotlightResult.Pdf -> onOpenPdfAt(item.file, item.file.nameWithoutExtension, item.initialPage)
                                    is SpotlightResult.Timestamp -> {
                                        val rec = history.firstOrNull { it.fileId == item.stableId }
                                            ?: WatchRecord(item.stableId, item.ts.title, item.ts.timeMs, 0L, 0L, false, "telegram-local")
                                        onOpenLectureAt(rec, item.ts.timeMs)
                                    }
                                    is SpotlightResult.Task -> onOpenPlanner()
                                    is SpotlightResult.Mcq -> onOpenPractice()
                                }
                            }
                            .padding(13.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Box(
                            Modifier.size(38.dp).background(item.accent.copy(alpha = 0.16f), RoundedCornerShape(11.dp)),
                            contentAlignment = Alignment.Center
                        ) {
                            Icon(item.icon, null, tint = item.accent, modifier = Modifier.size(20.dp))
                        }
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(item.category, color = item.accent, fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.9.sp)
                            Text(item.title, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(item.subtitle, color = MedVaultIOS.textSecondary, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Icon(Icons.Default.ChevronRight, null, tint = MedVaultIOS.textSecondary, modifier = Modifier.size(18.dp))
                    }
                }
            }
        }
    }
}
