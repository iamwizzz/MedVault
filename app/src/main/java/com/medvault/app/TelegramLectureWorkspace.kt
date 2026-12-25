package com.medvault.app

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccessTime
import androidx.compose.material.icons.filled.AddTask
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.PictureAsPdf
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.exoplayer.ExoPlayer
import coil.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

internal data class LectureTimestamp(
    val timeMs: Long,
    val title: String,
    val tag: String = ""
)

internal object TimestampStore {
    private const val PREFS = "lecture_workspace"
    private const val PREFIX = "timestamps:"
    val QUICK_TAGS = listOf("Important", "Doubt", "Revise", "High-Yield")

    fun load(context: Context, stableId: String): List<LectureTimestamp> {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString("$PREFIX$stableId", "")
            .orEmpty()
        return parse(raw)
    }

    fun save(context: Context, stableId: String, items: List<LectureTimestamp>) {
        val serialized = items.sortedBy { it.timeMs }.joinToString(separator = "|") { item ->
            val safeTitle = item.title.replace("|", " ").replace("::", ":").trim()
            val safeTag = item.tag.replace("|", " ").replace("::", ":").trim()
            if (safeTag.isNotBlank()) "${item.timeMs}::$safeTag::$safeTitle"
            else "${item.timeMs}::$safeTitle"
        }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString("$PREFIX$stableId", serialized)
            .apply()
    }

    fun allTimestamps(context: Context): Map<String, List<LectureTimestamp>> {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val result = linkedMapOf<String, List<LectureTimestamp>>()
        prefs.all.forEach { (key, value) ->
            if (!key.startsWith(PREFIX)) return@forEach
            val raw = value as? String ?: return@forEach
            val parsed = parse(raw)
            if (parsed.isNotEmpty()) {
                result[key.removePrefix(PREFIX)] = parsed
            }
        }
        return result
    }

    fun toBackupJson(context: Context): JSONObject {
        val root = JSONObject()
        allTimestamps(context).forEach { (stableId, items) ->
            val arr = JSONArray()
            items.forEach {
                arr.put(JSONObject().put("timeMs", it.timeMs).put("title", it.title).put("tag", it.tag))
            }
            root.put(stableId, arr)
        }
        return root
    }

    fun restoreFromBackupJson(context: Context, root: JSONObject) {
        val keys = root.keys()
        while (keys.hasNext()) {
            val stableId = keys.next()
            val arr = root.optJSONArray(stableId) ?: continue
            val items = buildList {
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    val ms = obj.optLong("timeMs", -1L)
                    val title = obj.optString("title").trim()
                    if (ms >= 0L && title.isNotBlank()) {
                        add(LectureTimestamp(ms, title, obj.optString("tag")))
                    }
                }
            }
            save(context, stableId, items)
        }
    }

    private fun parse(raw: String): List<LectureTimestamp> {
        if (raw.isBlank()) return emptyList()
        return raw.split("|").mapNotNull { entry ->
            val parts = entry.split("::")
            when {
                parts.size >= 3 -> parts[0].toLongOrNull()?.let { ms ->
                    LectureTimestamp(ms, parts.drop(2).joinToString("::").trim(), parts[1].trim())
                }
                parts.size == 2 -> parts[0].toLongOrNull()?.let { ms ->
                    LectureTimestamp(ms, parts[1].trim())
                }
                else -> null
            }
        }.filter { it.title.isNotBlank() }.sortedBy { it.timeMs }
    }
}

@Composable
internal fun TelegramLectureWorkspace(
    lecture: TelegramLecture,
    player: ExoPlayer,
    scrollState: androidx.compose.foundation.ScrollState,
    onSelectLecture: (TelegramLecture) -> Unit,
    watchRecords: List<WatchRecord>,
    activeEdition: MedVaultEdition,
    onDownloadLecture: (TelegramLecture) -> Unit,
    activeDownloads: List<ActiveDownload> = emptyList(),
    downloadedLectures: List<DownloadedLecture> = emptyList(),
    onMarkComplete: (TelegramLecture, Boolean) -> Unit = { _, _ -> },
    onOpenPdf: (File, String) -> Unit = { _, _ -> },
    captureRevision: Int = 0
) {
    val context = LocalContext.current
    val toast = LocalLiquidToast.current
    val haptics = rememberMedVaultHaptics()
    val scope = rememberCoroutineScope()
    val settingsPrefs = remember { context.getSharedPreferences("medvault_app_settings", Context.MODE_PRIVATE) }
    var timestamps by remember(lecture.stableId) {
        mutableStateOf(TimestampStore.load(context, lecture.stableId))
    }
    var showDialog by remember(lecture.stableId) { mutableStateOf(false) }
    var timestampTitle by remember(lecture.stableId) { mutableStateOf("") }
    var timestampTag by remember(lecture.stableId) { mutableStateOf("") }
    var pendingTime by remember(lecture.stableId) { mutableLongStateOf(0L) }
    var playlist by remember(lecture.chatId, lecture.topicId) { mutableStateOf<List<TelegramLecture>>(emptyList()) }
    var loading by remember(lecture.chatId, lecture.topicId) { mutableStateOf(true) }
    var error by remember(lecture.chatId, lecture.topicId) { mutableStateOf<String?>(null) }
    val playlistState = rememberLazyListState()

    val currentRecord = remember(watchRecords, lecture.stableId) {
        watchRecords.firstOrNull { it.accountId == "telegram-local" && it.fileId == lecture.stableId }
    }
    val isCompleted = currentRecord?.completed == true

    LaunchedEffect(lecture.chatId, lecture.topicId) {
        loading = true
        error = null
        val auth = TelegramAuthManager.getInstance(context)
        auth.start()
        val repo = TelegramLibraryRepository(context, auth)
        val topic = TelegramForumTopic(lecture.chatId, lecture.topicId, lecture.subjectName.ifBlank { lecture.title }, lecture.topicId == 0, false)
        val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())
        repo.loadAllTopicMessages(topic) { result ->
            mainHandler.post {
                result.onSuccess { messages ->
                    playlist = repo.extractLectures(topic, messages).sortedWith(
                        compareBy<TelegramLecture> { lectureNumber(it.title) ?: Int.MAX_VALUE }.thenBy { it.messageId }
                    )
                    loading = false
                }.onFailure {
                    error = it.message ?: "Could not load this subject playlist."
                    loading = false
                }
            }
        }
    }

    val currentIndex = playlist.indexOfFirst { it.stableId == lecture.stableId }.coerceAtLeast(0)
    LaunchedEffect(playlist, lecture.stableId) {
        if (playlist.isNotEmpty()) playlistState.scrollToItem(currentIndex)
    }

    val pairedPdfs = remember(lecture.subjectName, lecture.title) {
        val keywords = buildSet {
            lecture.subjectName.lowercase().split(Regex("[^a-z0-9]+")).filter { it.length >= 4 }.forEach(::add)
            lecture.title.lowercase().split(Regex("[^a-z0-9]+")).filter { it.length >= 5 }.forEach(::add)
        }
        val localPdfs = TelegramPdfStore.downloaded(context)
        if (keywords.isEmpty()) localPdfs.take(6)
        else localPdfs.filter { file ->
            val name = file.nameWithoutExtension.lowercase()
            keywords.any { kw -> name.contains(kw) }
        }.ifEmpty { localPdfs.take(4) }
    }

    val cleanTitle = lecture.title.replace(Regex("(?i)\\.(mp4|mkv|webm|mov|m4v|avi|3gp)$"), "").trim()
    val currentDownload = activeDownloads.firstOrNull { it.fileId == lecture.stableId && it.status == DownloadStatus.DOWNLOADING }
    val isDownloaded = downloadedLectures.any { it.source == "telegram" && it.fileId == lecture.stableId && File(it.localPath).isFile }

    var selectedTab by remember(lecture.stableId) { mutableIntStateOf(0) }
    var autoPlay by remember(lecture.chatId, lecture.topicId) {
        mutableStateOf(settingsPrefs.getBoolean("auto_play_next", true))
    }
    var autoNextCountdown by remember(lecture.stableId) { mutableIntStateOf(-1) }
    var speed by remember(player) { mutableFloatStateOf(player.playbackParameters.speed) }
    val speedOptions = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f)

    DisposableEffect(player, playlist, currentIndex, autoPlay) {
        val listener = object : androidx.media3.common.Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == androidx.media3.common.Player.STATE_ENDED) {
                    if (autoPlay && playlist.getOrNull(currentIndex + 1) != null) {
                        autoNextCountdown = 5
                    }
                }
            }

            override fun onPlaybackParametersChanged(playbackParameters: androidx.media3.common.PlaybackParameters) {
                speed = playbackParameters.speed
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener) }
    }

    LaunchedEffect(autoNextCountdown) {
        if (autoNextCountdown > 0) {
            delay(1000L)
            autoNextCountdown -= 1
        } else if (autoNextCountdown == 0) {
            autoNextCountdown = -1
            playlist.getOrNull(currentIndex + 1)?.let(onSelectLecture)
        }
    }

    val nextLecture = playlist.getOrNull(currentIndex + 1)

    Column(
        Modifier
            .fillMaxWidth()
            .verticalScroll(scrollState)
            .background(Color(0xFF0B0D12))
            .padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 104.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        // Auto-next countdown banner with Cancel & Play Now
        if (autoNextCountdown >= 0 && nextLecture != null) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(16.dp, MedVaultIOS.accentPrimary)
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        "Playing next in ${autoNextCountdown}s",
                        color = MedVaultIOS.accentPrimary,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        nextLecture.title,
                        color = Color.White,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                TextButton(onClick = { autoNextCountdown = -1 }) {
                    Text("Cancel", color = MedVaultIOS.textSecondary, fontSize = 12.sp)
                }
                Button(
                    onClick = {
                        autoNextCountdown = -1
                        onSelectLecture(nextLecture)
                    },
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = MedVaultIOS.accentPrimary)
                ) {
                    Text("Play now", fontSize = 12.sp, color = Color.White)
                }
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                cleanTitle,
                color = Color.White,
                fontSize = 19.sp,
                lineHeight = 24.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            if (loading) {
                SkeletonBox(Modifier.fillMaxWidth(0.58f).height(14.dp), cornerRadius = 6.dp)
            } else {
                Text(
                    buildString {
                        append("LECTURE ${lectureNumber(lecture.title)?.toString() ?: (currentIndex + 1)} OF ${playlist.size.coerceAtLeast(1)}")
                        append("  •  ${formatWorkspaceDuration(lecture.durationSeconds)}")
                        if (isCompleted) append("  •  COMPLETED")
                    },
                    color = if (isCompleted) Color(0xFF62D7C8) else Color(0xFF8993A4),
                    fontSize = 11.sp,
                    letterSpacing = 0.35.sp
                )
            }
        }

        // Action row (Bookmark, Timestamp, Speed, Download)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Surface(
                Modifier.weight(1f).height(72.dp).liquidGlassCard(14.dp, Color(0xFFBF5AF2)),
                shape = RoundedCornerShape(14.dp),
                color = Color.Transparent
            ) {
                Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    LiquidBookmarkButton("video:${lecture.stableId}", lecture.title, "video", activeEdition)
                    Spacer(Modifier.height(3.dp))
                    Text("Bookmark", color = Color.White, fontSize = 10.sp)
                }
            }
            PlayerWorkspaceAction("Timestamp", Icons.Default.AccessTime, Color(0xFF38BDF8), Modifier.weight(1f)) {
                // Auto-pause while naming so the student doesn't miss lecture content.
                if (player.isPlaying) player.pause()
                selectedTab = 1
                pendingTime = player.currentPosition.coerceAtLeast(0L)
                timestampTitle = ""
                timestampTag = ""
                showDialog = true
            }
            PlayerWorkspaceAction(
                String.format(java.util.Locale.US, "%.2gx", speed),
                Icons.Default.Speed,
                Color(0xFFFF9F0A),
                Modifier.weight(1f)
            ) {
                val idx = speedOptions.indexOfFirst { kotlin.math.abs(it - speed) < 0.01f }.coerceAtLeast(0)
                val next = speedOptions[(idx + 1) % speedOptions.size]
                speed = next
                player.setPlaybackSpeed(next)
                settingsPrefs.edit().putFloat("playback_speed", next).apply()
                haptics(MedVaultHaptics.Kind.SELECTION)
            }
            PlayerWorkspaceAction(
                label = when {
                    isDownloaded -> "Saved"
                    currentDownload != null -> "${(currentDownload.progress * 100).toInt()}%"
                    else -> "Download"
                },
                icon = if (isDownloaded) Icons.Default.CheckCircle else Icons.Default.Download,
                accent = if (isDownloaded) Color(0xFF30D158) else Color(0xFF0A84FF),
                modifier = Modifier.weight(1f),
                trailingProgress = currentDownload?.progress
            ) {
                if (!isDownloaded && currentDownload == null) {
                    haptics(MedVaultHaptics.Kind.MEDIUM)
                    onDownloadLecture(lecture)
                }
            }
        }

        // Quick study controls: Mark complete + Add to Study Planner / Revision
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                Modifier
                    .weight(1f)
                    .height(40.dp)
                    .liquidGlassCard(12.dp, if (isCompleted) Color(0xFF30D158) else Color.White)
                    .iosPressable(scaleDown = 0.96f) {
                        val nextComplete = !isCompleted
                        onMarkComplete(lecture, nextComplete)
                        haptics(if (nextComplete) MedVaultHaptics.Kind.SUCCESS else MedVaultHaptics.Kind.SELECTION)
                        toast.show(
                            if (nextComplete) "Marked lecture complete" else "Marked as incomplete",
                            if (nextComplete) LiquidToastKind.SUCCESS else LiquidToastKind.INFO
                        )
                    }
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally)
            ) {
                Icon(
                    if (isCompleted) Icons.Filled.CheckCircle else Icons.Outlined.CheckCircle,
                    null,
                    tint = if (isCompleted) Color(0xFF30D158) else Color.White.copy(alpha = 0.85f),
                    modifier = Modifier.size(16.dp)
                )
                Text(
                    if (isCompleted) "Completed" else "Mark complete",
                    color = if (isCompleted) Color(0xFF62D7C8) else Color.White,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1
                )
            }
            Row(
                Modifier
                    .weight(1f)
                    .height(40.dp)
                    .liquidGlassCard(12.dp, Color(0xFFFF9F0A))
                    .iosPressable(scaleDown = 0.96f) {
                        scope.launch {
                            PlannerQuickAdd.addRevisionTask(
                                context = context,
                                title = "Revise: $cleanTitle",
                                subjectName = lecture.subjectName,
                                notes = "Linked lecture (${formatWorkspaceDuration(lecture.durationSeconds)})"
                            )
                            haptics(MedVaultHaptics.Kind.SUCCESS)
                            toast.show("Added to Revision Planner", LiquidToastKind.SUCCESS)
                        }
                    }
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally)
            ) {
                Icon(Icons.Default.AddTask, null, tint = Color(0xFFFF9F0A), modifier = Modifier.size(16.dp))
                Text(
                    "Add to Planner",
                    color = Color.White,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1
                )
            }
        }

        // Sliding Liquid Glass Tab Switcher
        LiquidGlassSegmentedTabs(
            options = listOf("Up Next", "Timestamps (${timestamps.size})", "Notes"),
            selectedIndex = selectedTab,
            onSelect = { selectedTab = it }
        )

        when (selectedTab) {
            1 -> {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Surface(
                            Modifier.weight(1f).iosPressable(scaleDown = 0.95f) {
                                if (player.isPlaying) player.pause()
                                pendingTime = player.currentPosition.coerceAtLeast(0L)
                                timestampTitle = ""
                                timestampTag = ""
                                showDialog = true
                            },
                            shape = RoundedCornerShape(12.dp),
                            color = Color(0xFF1D2A3D),
                            border = androidx.compose.foundation.BorderStroke(1.dp, Color(0xFF344A69))
                        ) {
                            Text(
                                "+ Add at ${formatWorkspaceTime(player.currentPosition.coerceAtLeast(0L))}",
                                Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                                color = Color(0xFF9DBEFF),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold
                            )
                        }
                        if (timestamps.isNotEmpty()) {
                            Surface(
                                Modifier.iosPressable(scaleDown = 0.94f) {
                                    val exported = buildString {
                                        appendLine(cleanTitle)
                                        timestamps.forEach { ts ->
                                            val tagPart = if (ts.tag.isNotBlank()) " [${ts.tag}]" else ""
                                            appendLine("${formatWorkspaceTime(ts.timeMs)}$tagPart — ${ts.title}")
                                        }
                                    }.trim()
                                    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                                    clipboard.setPrimaryClip(ClipData.newPlainText("Lecture timestamps", exported))
                                    haptics(MedVaultHaptics.Kind.SUCCESS)
                                    toast.show("Copied ${timestamps.size} timestamps", LiquidToastKind.SUCCESS)
                                },
                                shape = RoundedCornerShape(12.dp),
                                color = Color.White.copy(alpha = 0.08f),
                                border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.14f))
                            ) {
                                Row(
                                    Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp)
                                ) {
                                    Icon(Icons.Default.ContentCopy, null, tint = Color.White, modifier = Modifier.size(14.dp))
                                    Text("Copy", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                }
                            }
                        }
                    }
                    if (timestamps.isEmpty()) {
                        Text(
                            "No timestamps yet. Tap '+ Add' to bookmark an important moment (player auto-pauses while naming).",
                            color = Color(0xFF7F8999),
                            fontSize = 12.sp,
                            modifier = Modifier.padding(vertical = 12.dp)
                        )
                    }
                    timestamps.forEach { ts ->
                        val tagColor = timestampTagColor(ts.tag)
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .liquidGlassCard(13.dp, tagColor)
                                .clickable {
                                    player.seekTo(ts.timeMs)
                                    haptics(MedVaultHaptics.Kind.SELECTION)
                                }
                                .padding(start = 12.dp, end = 4.dp, top = 8.dp, bottom = 8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                formatWorkspaceTime(ts.timeMs),
                                color = Color(0xFF9DB8FF),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Bold
                            )
                            Spacer(Modifier.width(10.dp))
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    ts.title,
                                    color = Color.White,
                                    fontSize = 13.sp,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                                if (ts.tag.isNotBlank()) {
                                    Text(
                                        ts.tag.uppercase(),
                                        color = tagColor,
                                        fontSize = 9.sp,
                                        fontWeight = FontWeight.Bold,
                                        letterSpacing = 0.6.sp
                                    )
                                }
                            }
                            IconButton(onClick = {
                                val removed = ts
                                val previousList = timestamps
                                timestamps = timestamps.filterNot { it.timeMs == ts.timeMs && it.title == ts.title }
                                TimestampStore.save(context, lecture.stableId, timestamps)
                                haptics(MedVaultHaptics.Kind.WARNING)
                                toast.show("Timestamp deleted", LiquidToastKind.INFO, "Undo") {
                                    timestamps = previousList
                                    TimestampStore.save(context, lecture.stableId, previousList)
                                }
                            }) {
                                Icon(Icons.Default.Delete, "Delete timestamp", tint = Color(0xFF8994A6), modifier = Modifier.size(17.dp))
                            }
                        }
                    }
                }
            }
            2 -> {
                var localCaptureVersion by remember { mutableIntStateOf(0) }
                var activeImageNote by remember { mutableStateOf<LectureImageNote?>(null) }
                val capturedNotes = remember(lecture.stableId, captureRevision, localCaptureVersion) {
                    LectureImageNotesStore.forLecture(context, lecture.stableId)
                }
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            "CAPTURED SLIDE NOTES",
                            color = MedVaultIOS.textSecondary,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold,
                            letterSpacing = 1.1.sp,
                            modifier = Modifier.weight(1f)
                        )
                        if (capturedNotes.isNotEmpty()) {
                            Text("${capturedNotes.size} snaps", color = Color(0xFF78AFFF), fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                    if (capturedNotes.isEmpty()) {
                        Text(
                            "Tap the camera button on the video player to capture slides as image notes for this lecture.",
                            color = MedVaultIOS.textSecondary,
                            fontSize = 12.sp
                        )
                    } else {
                        androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            items(capturedNotes, key = { it.id }) { note ->
                                Column(
                                    Modifier.width(136.dp).clip(RoundedCornerShape(12.dp))
                                        .background(Color(0xFF131C2E))
                                        .border(1.dp, Color.White.copy(alpha = 0.10f), RoundedCornerShape(12.dp))
                                        .clickable { activeImageNote = note }
                                ) {
                                    Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f)) {
                                        coil.compose.AsyncImage(
                                            model = File(note.imagePath),
                                            contentDescription = note.caption.ifBlank { "Slide note" },
                                            contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                                            modifier = Modifier.fillMaxSize()
                                        )
                                        Surface(
                                            modifier = Modifier.align(Alignment.BottomEnd).padding(4.dp),
                                            shape = RoundedCornerShape(5.dp),
                                            color = Color(0xC8090D16)
                                        ) {
                                            Text(
                                                formatNoteTimestamp(note.timestampMs),
                                                color = Color.White,
                                                fontSize = 9.sp,
                                                modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp)
                                            )
                                        }
                                    }
                                    if (note.caption.isNotBlank()) {
                                        Text(
                                            note.caption,
                                            color = MedVaultIOS.textSecondary,
                                            fontSize = 10.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.padding(horizontal = 7.dp, vertical = 5.dp)
                                        )
                                    }
                                }
                            }
                        }
                    }

                    Spacer(Modifier.height(4.dp))
                    Text(
                        "PAIRED OFFLINE PDFs",
                        color = MedVaultIOS.textSecondary,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold,
                        letterSpacing = 1.1.sp
                    )
                    if (pairedPdfs.isEmpty()) {
                        Text(
                            "No downloaded PDFs found yet. Download matching Notes or QBank PDFs to view them side-by-side here.",
                            color = MedVaultIOS.textSecondary,
                            fontSize = 12.sp,
                            modifier = Modifier.padding(vertical = 10.dp)
                        )
                    } else {
                        pairedPdfs.forEach { pdf ->
                            val pdfTitle = remember(pdf.absolutePath) { TelegramPdfStore.displayTitle(context, pdf) }
                            Row(
                                Modifier
                                    .fillMaxWidth()
                                    .liquidGlassCard(14.dp, Color(0xFFFF6B6B))
                                    .iosPressable(scaleDown = 0.97f) { onOpenPdf(pdf, pdfTitle) }
                                    .padding(12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(11.dp)
                            ) {
                                Box(
                                    Modifier.size(38.dp).clip(RoundedCornerShape(10.dp))
                                        .background(Color(0xFFFF7777).copy(alpha = 0.14f)),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(Icons.Default.PictureAsPdf, null, tint = Color(0xFFFF8585), modifier = Modifier.size(20.dp))
                                }
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        pdfTitle,
                                        color = Color.White,
                                        fontSize = 13.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                    Text(
                                        "${(pdf.length() / 1024).coerceAtLeast(1)} KB · Available offline",
                                        color = MedVaultIOS.textSecondary,
                                        fontSize = 10.sp
                                    )
                                }
                                Icon(Icons.Default.ChevronRight, null, tint = MedVaultIOS.textSecondary, modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
                activeImageNote?.let { note ->
                    LectureImageNoteViewerDialog(
                        note = note,
                        onDismiss = { activeImageNote = null },
                        onSeekTo = { ms -> player.seekTo(ms) },
                        onCaptionUpdated = { cap ->
                            LectureImageNotesStore.updateCaption(context, note.id, cap)
                            localCaptureVersion++
                            activeImageNote = LectureImageNotesStore.forLecture(context, lecture.stableId).firstOrNull { it.id == note.id }
                        },
                        onDelete = {
                            LectureImageNotesStore.delete(context, note)
                            activeImageNote = null
                            localCaptureVersion++
                        }
                    )
                }
            }
            else -> {
                Column(
                    Modifier
                        .fillMaxWidth()
                        .liquidGlassCard(18.dp)
                        .padding(13.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text("UP NEXT", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                            Text("${playlist.size} lectures in this subject", color = Color(0xFF8993A4), fontSize = 10.sp)
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("Auto-play", color = Color(0xFFB8C2D4), fontSize = 11.sp)
                            LiquidGlassSwitch(
                                checked = autoPlay,
                                onCheckedChange = {
                                    autoPlay = it
                                    settingsPrefs.edit().putBoolean("auto_play_next", it).apply()
                                }
                            )
                        }
                    }
                    when {
                        loading -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            repeat(4) { SkeletonBox(Modifier.fillMaxWidth().height(78.dp), cornerRadius = 18.dp) }
                        }
                        error != null -> Text(
                            "Unable to load this playlist. Check your connection and retry.",
                            color = Color(0xFF8E8E93),
                            fontSize = 13.sp
                        )
                        playlist.isEmpty() -> Text(
                            "No playable lectures found in this subject.",
                            color = Color(0xFF8792A3),
                            fontSize = 13.sp
                        )
                        else -> LazyColumn(
                            state = playlistState,
                            modifier = Modifier.fillMaxWidth().heightIn(max = 560.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            itemsIndexed(playlist, key = { _, item -> item.stableId }) { index, item ->
                                val current = item.stableId == lecture.stableId
                                // Lazy thumbnail loading: only requested when this row enters viewport, throttled by guard.
                                var thumbnailPath by remember(item.thumbnailFileId) { mutableStateOf<String?>(null) }
                                LaunchedEffect(item.thumbnailFileId) {
                                    val thumbId = item.thumbnailFileId ?: return@LaunchedEffect
                                    val auth = TelegramAuthManager.getInstance(context)
                                    TelegramTdLibGuard.requestThumbnail(auth, thumbId) { path ->
                                        thumbnailPath = path
                                    }
                                }
                                val record = watchRecords.firstOrNull { it.accountId == "telegram-local" && it.fileId == item.stableId }
                                val completed = record?.completed == true
                                val progress = if (record != null && record.durationMs > 0L) {
                                    (record.positionMs.toFloat() / record.durationMs.toFloat()).coerceIn(0f, 1f)
                                } else 0f
                                Row(
                                    Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(15.dp))
                                        .background(if (current) Color(0xFF1C2737) else Color(0xFF141922))
                                        .border(
                                            if (current) 1.4.dp else 0.6.dp,
                                            if (current) Color(0xFF86B8FF) else Color.White.copy(alpha = 0.045f),
                                            RoundedCornerShape(15.dp)
                                        )
                                        .iosPressable(scaleDown = 0.985f) { if (!current) onSelectLecture(item) }
                                        .padding(8.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Box(
                                        Modifier.width(108.dp).height(61.dp)
                                            .clip(RoundedCornerShape(9.dp))
                                            .background(Color(0xFF252D3A)),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        if (thumbnailPath != null) {
                                            AsyncImage(
                                                model = File(thumbnailPath!!),
                                                contentDescription = "Lecture thumbnail",
                                                modifier = Modifier.fillMaxSize(),
                                                contentScale = ContentScale.Crop
                                            )
                                        } else {
                                            Icon(Icons.Default.PlayArrow, null, tint = Color(0xFF9DA7B7), modifier = Modifier.size(27.dp))
                                        }
                                        Box(
                                            Modifier.align(Alignment.BottomEnd).padding(4.dp)
                                                .background(Color(0xCC080B12), RoundedCornerShape(4.dp))
                                                .padding(horizontal = 5.dp, vertical = 2.dp)
                                        ) {
                                            Text(formatWorkspaceDuration(item.durationSeconds), color = Color.White, fontSize = 9.sp)
                                        }
                                    }
                                    Spacer(Modifier.width(11.dp))
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                        Text(
                                            item.title.replace(Regex("(?i)\\.(mp4|mkv|webm|mov|m4v|avi|3gp)$"), ""),
                                            color = Color.White,
                                            fontSize = 13.sp,
                                            fontWeight = if (current) FontWeight.SemiBold else FontWeight.Medium,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis,
                                            lineHeight = 17.sp
                                        )
                                        Row(verticalAlignment = Alignment.CenterVertically) {
                                            Text(
                                                lectureNumber(item.title)?.let { "LECTURE $it" } ?: "LECTURE ${index + 1}",
                                                color = if (current) Color(0xFF9DB8FF) else Color(0xFF8792A3),
                                                fontSize = 9.sp,
                                                letterSpacing = 0.8.sp
                                            )
                                            if (current) {
                                                Spacer(Modifier.width(7.dp))
                                                Text(
                                                    "Playing",
                                                    Modifier.clip(RoundedCornerShape(5.dp))
                                                        .background(Color(0x223F83D8))
                                                        .padding(horizontal = 6.dp, vertical = 2.dp),
                                                    color = Color(0xFF9DB8FF),
                                                    fontSize = 8.sp,
                                                    fontWeight = FontWeight.SemiBold
                                                )
                                            } else if (completed) {
                                                Spacer(Modifier.width(7.dp))
                                                Text("✓ COMPLETED", color = Color(0xFF6ADBCB), fontSize = 8.sp, fontWeight = FontWeight.Bold)
                                            }
                                        }
                                        if (!completed && progress > 0f) {
                                            Box(
                                                Modifier.fillMaxWidth().height(3.dp).clip(CircleShape)
                                                    .background(Color.White.copy(alpha = 0.10f))
                                            ) {
                                                Box(
                                                    Modifier.fillMaxWidth(progress).fillMaxHeight().clip(CircleShape)
                                                        .background(Color(0xFF78AFFF))
                                                )
                                            }
                                        }
                                    }
                                    Icon(Icons.Default.ChevronRight, null, tint = Color(0xFF647084), modifier = Modifier.size(18.dp))
                                }
                            }
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(22.dp))
    }

    if (showDialog) {
        AlertDialog(
            onDismissRequest = {
                showDialog = false
                haptics(MedVaultHaptics.Kind.LIGHT)
            },
            containerColor = Color(0xFF1A202C),
            title = { Text("Name this timestamp", color = Color.White) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        formatWorkspaceTime(pendingTime),
                        color = Color(0xFF9DB8FF),
                        fontWeight = FontWeight.SemiBold
                    )
                    OutlinedTextField(
                        value = timestampTitle,
                        onValueChange = { timestampTitle = it },
                        singleLine = true,
                        placeholder = { Text("e.g. Classification of glaucoma") },
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedTextColor = Color.White,
                            unfocusedTextColor = Color.White,
                            focusedBorderColor = Color(0xFF9DB8FF),
                            unfocusedBorderColor = Color(0xFF424C5D)
                        )
                    )
                    Row(
                        Modifier.horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        TimestampStore.QUICK_TAGS.forEach { tag ->
                            val selectedTag = timestampTag == tag
                            val tagColor = timestampTagColor(tag)
                            Surface(
                                shape = CircleShape,
                                color = if (selectedTag) tagColor.copy(alpha = 0.25f) else Color.White.copy(alpha = 0.06f),
                                border = androidx.compose.foundation.BorderStroke(
                                    0.8.dp,
                                    if (selectedTag) tagColor.copy(alpha = 0.7f) else Color.White.copy(alpha = 0.14f)
                                ),
                                modifier = Modifier.clickable {
                                    timestampTag = if (selectedTag) "" else tag
                                    haptics(MedVaultHaptics.Kind.SELECTION)
                                }
                            ) {
                                Text(
                                    tag,
                                    color = if (selectedTag) tagColor else MedVaultIOS.textSecondary,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.Medium,
                                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                                )
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(
                    enabled = timestampTitle.isNotBlank(),
                    onClick = {
                        val updated = (timestamps.filterNot { it.timeMs == pendingTime } +
                            LectureTimestamp(pendingTime, timestampTitle.trim(), timestampTag)).sortedBy { it.timeMs }
                        timestamps = updated
                        TimestampStore.save(context, lecture.stableId, updated)
                        showDialog = false
                        haptics(MedVaultHaptics.Kind.SUCCESS)
                        toast.show("Timestamp saved at ${formatWorkspaceTime(pendingTime)}", LiquidToastKind.SUCCESS)
                    }
                ) { Text("Save", color = MedVaultIOS.accentPrimary) }
            },
            dismissButton = { TextButton(onClick = { showDialog = false }) { Text("Cancel") } }
        )
    }
}

private fun timestampTagColor(tag: String): Color = when (tag.lowercase()) {
    "important" -> Color(0xFFFF9F0A)
    "doubt" -> Color(0xFFFF6B8A)
    "revise" -> Color(0xFFBF5AF2)
    "high-yield" -> Color(0xFF30D158)
    else -> MedVaultIOS.accentPrimary
}

@Composable
private fun PlayerWorkspaceAction(
    label: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    accent: Color,
    modifier: Modifier = Modifier,
    trailingProgress: Float? = null,
    onClick: () -> Unit
) {
    Surface(
        modifier = modifier.height(72.dp).liquidGlassCard(14.dp, accent)
            .iosPressable(scaleDown = 0.94f, onClick = onClick),
        shape = RoundedCornerShape(14.dp),
        color = Color.Transparent
    ) {
        Column(
            Modifier.fillMaxSize().padding(vertical = 7.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterVertically)
        ) {
            Box(
                Modifier.size(34.dp).clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.075f))
                    .border(1.dp, Color.White.copy(alpha = 0.12f), CircleShape),
                contentAlignment = Alignment.Center
            ) {
                if (trailingProgress != null) {
                    CircularProgressIndicator(
                        progress = { trailingProgress.coerceIn(0f, 1f) },
                        modifier = Modifier.size(20.dp),
                        strokeWidth = 2.dp,
                        color = accent,
                        trackColor = Color.White.copy(alpha = 0.14f)
                    )
                } else {
                    Icon(icon, null, tint = accent, modifier = Modifier.size(19.dp))
                }
            }
            Text(
                label,
                color = Color.White,
                fontSize = 10.sp,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

private fun lectureNumber(title: String): Int? =
    Regex("(?i)(?:^|\\D)(\\d{1,3})(?=\\s*[.)\\-:]|\\s+[A-Za-z]|$)").find(title.trim())?.groupValues?.getOrNull(1)?.toIntOrNull()

private fun formatWorkspaceTime(ms: Long): String {
    val s = ms.coerceAtLeast(0L) / 1000L
    val h = s / 3600L
    val m = (s % 3600L) / 60L
    val sec = s % 60L
    return if (h > 0L) "%d:%02d:%02d".format(h, m, sec) else "%d:%02d".format(m, sec)
}

private fun formatWorkspaceDuration(seconds: Int): String =
    if (seconds <= 0) "Video" else formatDurationSeconds(seconds.toLong())
