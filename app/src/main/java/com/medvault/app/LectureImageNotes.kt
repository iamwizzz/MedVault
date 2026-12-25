package com.medvault.app

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.TextureView
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import androidx.media3.ui.PlayerView
import coil.compose.AsyncImage
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

data class LectureImageNote(
    val id: String,
    val lectureStableId: String,
    val lectureTitle: String,
    val subjectName: String,
    val timestampMs: Long,
    val imagePath: String,
    val caption: String = "",
    val createdAt: Long = System.currentTimeMillis()
)

object LectureImageNotesStore {
    private const val PREFS = "medvault_lecture_image_notes"
    private const val KEY = "notes_json"
    private val io = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private fun sanitizeSlug(raw: String, fallback: String): String =
        raw.trim().replace(Regex("[^a-zA-Z0-9._-]+"), "_").trim('_').take(48).ifBlank { fallback }

    fun all(context: Context): List<LectureImageNote> {
        val raw = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY, null) ?: return emptyList()
        return runCatching {
            val arr = JSONArray(raw)
            buildList {
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    val path = o.optString("imagePath")
                    if (path.isBlank() || !File(path).isFile) continue
                    add(
                        LectureImageNote(
                            id = o.optString("id"),
                            lectureStableId = o.optString("lectureStableId"),
                            lectureTitle = o.optString("lectureTitle", "Lecture"),
                            subjectName = o.optString("subjectName", "General"),
                            timestampMs = o.optLong("timestampMs", 0L),
                            imagePath = path,
                            caption = o.optString("caption", ""),
                            createdAt = o.optLong("createdAt", 0L)
                        )
                    )
                }
            }.sortedByDescending { it.createdAt }
        }.getOrDefault(emptyList())
    }

    fun forLecture(context: Context, lectureStableId: String): List<LectureImageNote> =
        all(context).filter { it.lectureStableId == lectureStableId }.sortedBy { it.timestampMs }

    fun saveAll(context: Context, notes: List<LectureImageNote>) {
        val arr = JSONArray()
        notes.forEach { n ->
            arr.put(
                JSONObject()
                    .put("id", n.id)
                    .put("lectureStableId", n.lectureStableId)
                    .put("lectureTitle", n.lectureTitle)
                    .put("subjectName", n.subjectName)
                    .put("timestampMs", n.timestampMs)
                    .put("imagePath", n.imagePath)
                    .put("caption", n.caption)
                    .put("createdAt", n.createdAt)
            )
        }
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putString(KEY, arr.toString()).apply()
    }

    fun updateCaption(context: Context, noteId: String, caption: String) {
        val updated = all(context).map {
            if (it.id == noteId) it.copy(caption = caption.trim()) else it
        }
        saveAll(context, updated)
    }

    fun delete(context: Context, note: LectureImageNote) {
        runCatching { File(note.imagePath).delete() }
        saveAll(context, all(context).filterNot { it.id == note.id })
    }

    fun captureFromPlayerView(
        context: Context,
        playerView: PlayerView?,
        lectureStableId: String,
        lectureTitle: String,
        subjectName: String,
        timestampMs: Long,
        onResult: (Result<LectureImageNote>) -> Unit
    ) {
        if (playerView == null) {
            onResult(Result.failure(IllegalStateException("Video surface is not ready yet.")))
            return
        }
        val surface = playerView.videoSurfaceView
        val width = (surface?.width ?: playerView.width).coerceAtLeast(1)
        val height = (surface?.height ?: playerView.height).coerceAtLeast(1)

        fun persistBitmap(bitmap: Bitmap) {
            io.execute {
                runCatching {
                    val subjectSlug = sanitizeSlug(subjectName, "General")
                    val lectureSlug = sanitizeSlug(lectureStableId, "lecture")
                    val dir = File(context.applicationContext.filesDir, "lecture_image_notes/$subjectSlug/$lectureSlug").apply { mkdirs() }
                    val id = "${System.currentTimeMillis()}_${(100..999).random()}"
                    val target = File(dir, "snap_${timestampMs}_$id.jpg")
                    FileOutputStream(target).use { out ->
                        bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out)
                    }
                    bitmap.recycle()
                    val note = LectureImageNote(
                        id = id,
                        lectureStableId = lectureStableId,
                        lectureTitle = lectureTitle,
                        subjectName = subjectName.ifBlank { "General" },
                        timestampMs = timestampMs,
                        imagePath = target.absolutePath
                    )
                    val existing = all(context)
                    saveAll(context, listOf(note) + existing)
                    note
                }.onSuccess { note ->
                    mainHandler.post { onResult(Result.success(note)) }
                }.onFailure { err ->
                    mainHandler.post { onResult(Result.failure(err)) }
                }
            }
        }

        when (surface) {
            is TextureView -> {
                val bmp = surface.bitmap
                if (bmp != null) persistBitmap(bmp)
                else onResult(Result.failure(IllegalStateException("Could not capture frame.")))
            }
            is SurfaceView -> {
                if (!surface.holder.surface.isValid) {
                    onResult(Result.failure(IllegalStateException("Video frame is not ready yet.")))
                    return
                }
                val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                runCatching {
                    PixelCopy.request(surface, bmp, { copyResult ->
                        if (copyResult == PixelCopy.SUCCESS) {
                            persistBitmap(bmp)
                        } else {
                            bmp.recycle()
                            mainHandler.post {
                                onResult(Result.failure(IllegalStateException("Frame capture failed ($copyResult).")))
                            }
                        }
                    }, mainHandler)
                }.onFailure { err ->
                    bmp.recycle()
                    onResult(Result.failure(err))
                }
            }
            else -> onResult(Result.failure(IllegalStateException("Video surface unavailable.")))
        }
    }
}

fun formatNoteTimestamp(ms: Long): String {
    val totalSeconds = (ms / 1000L).coerceAtLeast(0L)
    val h = totalSeconds / 3600L
    val m = (totalSeconds % 3600L) / 60L
    val s = totalSeconds % 60L
    return if (h > 0L) String.format(java.util.Locale.US, "%d:%02d:%02d", h, m, s)
    else String.format(java.util.Locale.US, "%02d:%02d", m, s)
}

@Composable
fun LectureImageNoteViewerDialog(
    note: LectureImageNote,
    onDismiss: () -> Unit,
    onSeekTo: ((Long) -> Unit)? = null,
    onCaptionUpdated: (String) -> Unit,
    onDelete: () -> Unit
) {
    val context = LocalContext.current
    var editingCaption by remember(note.id) { mutableStateOf(false) }
    var captionDraft by remember(note.id) { mutableStateOf(note.caption) }
    var scale by remember(note.id) { mutableFloatStateOf(1f) }
    var offset by remember(note.id) { mutableStateOf(Offset.Zero) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color(0xF505070D))
                .windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.navigationBars))
        ) {
            Box(
                Modifier
                    .fillMaxSize()
                    .pointerInput(note.id) {
                        detectTapGestures(onDoubleTap = {
                            if (scale > 1.2f) { scale = 1f; offset = Offset.Zero } else { scale = 2.4f }
                        })
                    }
                    .pointerInput(note.id) {
                        detectTransformGestures { _, pan, zoom, _ ->
                            val next = (scale * zoom).coerceIn(1f, 4f)
                            scale = next
                            offset = if (next > 1.02f) Offset(
                                (offset.x + pan.x).coerceIn(-600f * (next - 1f), 600f * (next - 1f)),
                                (offset.y + pan.y).coerceIn(-600f * (next - 1f), 600f * (next - 1f))
                            ) else Offset.Zero
                        }
                    },
                contentAlignment = Alignment.Center
            ) {
                AsyncImage(
                    model = File(note.imagePath),
                    contentDescription = note.caption.ifBlank { "Captured slide" },
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize().padding(12.dp).graphicsLayer {
                        scaleX = scale; scaleY = scale; translationX = offset.x; translationY = offset.y
                    }
                )
            }

            Row(
                Modifier.align(Alignment.TopCenter).fillMaxWidth().background(Color(0xAA0A0F1B)).padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "Close", tint = Color.White) }
                Column(Modifier.weight(1f)) {
                    Text(note.lectureTitle, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text("${note.subjectName} · ${formatNoteTimestamp(note.timestampMs)}", color = Color(0xFF78AFFF), fontSize = 11.sp)
                }
                if (onSeekTo != null) {
                    IconButton(onClick = { onSeekTo(note.timestampMs); onDismiss() }) {
                        Icon(Icons.Default.PlayArrow, "Jump to timestamp", tint = Color(0xFF63D6B0))
                    }
                }
                IconButton(onClick = { editingCaption = true }) {
                    Icon(Icons.Default.Edit, "Add note", tint = Color.White)
                }
                IconButton(onClick = {
                    runCatching {
                        val file = File(note.imagePath)
                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "image/jpeg"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            putExtra(Intent.EXTRA_TEXT, "${note.subjectName} — ${note.lectureTitle} (${formatNoteTimestamp(note.timestampMs)})")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        context.startActivity(Intent.createChooser(intent, "Share slide note"))
                    }
                }) {
                    Icon(Icons.Default.Share, "Share", tint = Color.White)
                }
                IconButton(onClick = onDelete) {
                    Icon(Icons.Default.DeleteOutline, "Delete", tint = Color(0xFFFF8A80))
                }
            }

            if (note.caption.isNotBlank()) {
                Surface(
                    modifier = Modifier.align(Alignment.BottomCenter).padding(16.dp).widthIn(max = 560.dp),
                    shape = RoundedCornerShape(16.dp),
                    color = Color(0xDC111726),
                    border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.14f))
                ) {
                    Text(note.caption, color = Color.White, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp))
                }
            }
        }
    }

    if (editingCaption) {
        AlertDialog(
            onDismissRequest = { editingCaption = false },
            containerColor = Color(0xFF151E31),
            title = { Text("Note label", color = Color.White) },
            text = {
                OutlinedTextField(
                    value = captionDraft,
                    onValueChange = { captionDraft = it },
                    placeholder = { Text("e.g. High-yield diagram / Mechanism") },
                    singleLine = false,
                    maxLines = 3
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    onCaptionUpdated(captionDraft)
                    editingCaption = false
                }) { Text("Save", color = Color(0xFF78AFFF)) }
            },
            dismissButton = {
                TextButton(onClick = { editingCaption = false }) { Text("Cancel") }
            }
        )
    }
}

/**
 * Full-screen Subject -> Lecture -> Image Notes browser accessible from Notes Vault.
 */
@Composable
fun LectureImageNotesGalleryScreen(
    onBack: () -> Unit
) {
    val context = LocalContext.current
    var revision by remember { mutableIntStateOf(0) }
    val allNotes = remember(revision) { LectureImageNotesStore.all(context) }
    val bySubject = remember(allNotes) { allNotes.groupBy { it.subjectName.ifBlank { "General" } } }
    var selectedSubject by remember { mutableStateOf<String?>(null) }
    var activeNote by remember { mutableStateOf<LectureImageNote?>(null) }

    androidx.activity.compose.BackHandler {
        if (selectedSubject != null) selectedSubject = null else onBack()
    }

    Column(
        Modifier
            .fillMaxSize()
            .ambientObsidianCanvas()
            .windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout))
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { if (selectedSubject != null) selectedSubject = null else onBack() }) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = MedVaultIOS.textPrimary)
            }
            Column(Modifier.weight(1f)) {
                Text(selectedSubject ?: "Captured Lecture Notes", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text("${allNotes.size} captured slides across ${bySubject.size} subject(s)", color = MedVaultIOS.textSecondary, fontSize = 11.sp)
            }
        }

        if (allNotes.isEmpty()) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Default.PhotoCamera, null, tint = MedVaultIOS.accentPrimary, modifier = Modifier.size(38.dp))
                    Text("No captured lecture slides yet.", color = Color.White, fontWeight = FontWeight.SemiBold)
                    Text("Tap the camera button while watching any lecture to save slides organized by subject.", color = MedVaultIOS.textSecondary, fontSize = 12.sp)
                }
            }
        } else if (selectedSubject == null) {
            LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(bottom = 84.dp)) {
                items(bySubject.keys.sorted(), key = { it }) { subject ->
                    val subjectNotes = bySubject[subject].orEmpty()
                    val lectureCount = subjectNotes.map { it.lectureStableId }.distinct().size
                    Card(
                        Modifier.fillMaxWidth().liquidGlassCard(18.dp).iosPressable { selectedSubject = subject },
                        colors = CardDefaults.cardColors(containerColor = MedVaultIOS.bgSurfacePrimary),
                        shape = RoundedCornerShape(18.dp)
                    ) {
                        Row(Modifier.fillMaxWidth().padding(15.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Icon(Icons.Default.FolderOpen, null, tint = MedVaultIOS.accentPrimary, modifier = Modifier.size(24.dp))
                            Column(Modifier.weight(1f)) {
                                Text(subject, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                                Text("$lectureCount lecture(s) · ${subjectNotes.size} slide(s)", color = MedVaultIOS.textSecondary, fontSize = 12.sp)
                            }
                        }
                    }
                }
            }
        } else {
            val subjectNotes = bySubject[selectedSubject].orEmpty()
            val byLecture = subjectNotes.groupBy { it.lectureStableId }
            LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(14.dp), contentPadding = PaddingValues(bottom = 84.dp)) {
                byLecture.forEach { (lectureKey, lectureNotes) ->
                    val title = lectureNotes.firstOrNull()?.lectureTitle ?: "Lecture"
                    item(key = "hdr_$lectureKey") {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(title, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                items(lectureNotes.sortedBy { it.timestampMs }, key = { it.id }) { note ->
                                    Column(
                                        Modifier.width(154.dp).clip(RoundedCornerShape(14.dp)).background(Color(0xFF131C2E))
                                            .border(1.dp, Color.White.copy(alpha = 0.10f), RoundedCornerShape(14.dp))
                                            .clickable { activeNote = note }
                                    ) {
                                        Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f)) {
                                            AsyncImage(model = File(note.imagePath), contentDescription = note.caption, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                                            Surface(
                                                modifier = Modifier.align(Alignment.BottomEnd).padding(5.dp),
                                                shape = RoundedCornerShape(6.dp),
                                                color = Color(0xC0090D16)
                                            ) {
                                                Text(formatNoteTimestamp(note.timestampMs), color = Color.White, fontSize = 10.sp, modifier = Modifier.padding(horizontal = 5.dp, vertical = 2.dp))
                                            }
                                        }
                                        if (note.caption.isNotBlank()) {
                                            Text(note.caption, color = MedVaultIOS.textSecondary, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    activeNote?.let { note ->
        LectureImageNoteViewerDialog(
            note = note,
            onDismiss = { activeNote = null },
            onCaptionUpdated = { cap ->
                LectureImageNotesStore.updateCaption(context, note.id, cap)
                revision++
                activeNote = LectureImageNotesStore.all(context).firstOrNull { it.id == note.id }
            },
            onDelete = {
                LectureImageNotesStore.delete(context, note)
                activeNote = null
                revision++
            }
        )
    }
}
