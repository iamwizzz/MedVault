package com.medvault.app

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.util.LruCache
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.AddTask
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.DarkMode
import androidx.compose.material.icons.filled.LightMode
import androidx.compose.material.icons.filled.MenuBook
import androidx.compose.material.icons.filled.OpenInNew
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

internal data class PdfPageBookmark(
    val docKey: String,
    val docTitle: String,
    val filePath: String,
    val pageIndex: Int,
    val note: String = "",
    val createdAt: Long = System.currentTimeMillis()
)

internal object PdfReaderStore {
    private const val PREFS = "medvault_pdf_reader"
    private const val PAGE_PREFIX = "last_page:"
    private const val DARK_MODE_KEY = "pdf_dark_tint"
    private const val BOOKMARKS_KEY = "pdf_page_bookmarks"

    fun docKey(file: File): String = file.canonicalPath

    fun lastPage(context: Context, file: File): Int =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getInt("$PAGE_PREFIX${docKey(file)}", 0).coerceAtLeast(0)

    fun saveLastPage(context: Context, file: File, pageIndex: Int) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putInt("$PAGE_PREFIX${docKey(file)}", pageIndex.coerceAtLeast(0)).apply()
    }

    fun darkTint(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(DARK_MODE_KEY, false)

    fun setDarkTint(context: Context, enabled: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean(DARK_MODE_KEY, enabled).apply()
    }

    fun allBookmarks(context: Context): List<PdfPageBookmark> {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(BOOKMARKS_KEY, null) ?: return emptyList()
        return runCatching {
            val arr = JSONArray(raw)
            buildList {
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    val path = o.optString("filePath")
                    if (path.isBlank()) continue
                    add(
                        PdfPageBookmark(
                            docKey = o.optString("docKey", path),
                            docTitle = o.optString("docTitle", File(path).nameWithoutExtension),
                            filePath = path,
                            pageIndex = o.optInt("pageIndex", 0).coerceAtLeast(0),
                            note = o.optString("note"),
                            createdAt = o.optLong("createdAt", 0L)
                        )
                    )
                }
            }
        }.getOrDefault(emptyList())
    }

    fun bookmarksFor(context: Context, file: File): List<PdfPageBookmark> {
        val key = docKey(file)
        return allBookmarks(context).filter { it.docKey == key }.sortedBy { it.pageIndex }
    }

    fun toggleBookmark(context: Context, file: File, title: String, pageIndex: Int): Boolean {
        val key = docKey(file)
        val existing = allBookmarks(context).toMutableList()
        val removed = existing.removeAll { it.docKey == key && it.pageIndex == pageIndex }
        if (!removed) {
            existing.add(PdfPageBookmark(key, title, file.absolutePath, pageIndex))
        }
        saveBookmarks(context, existing)
        return !removed
    }

    fun removeBookmark(context: Context, docKey: String, pageIndex: Int) {
        val remaining = allBookmarks(context).filterNot { it.docKey == docKey && it.pageIndex == pageIndex }
        saveBookmarks(context, remaining)
    }

    private fun saveBookmarks(context: Context, items: List<PdfPageBookmark>) {
        val arr = JSONArray()
        items.forEach {
            arr.put(
                JSONObject()
                    .put("docKey", it.docKey)
                    .put("docTitle", it.docTitle)
                    .put("filePath", it.filePath)
                    .put("pageIndex", it.pageIndex)
                    .put("note", it.note)
                    .put("createdAt", it.createdAt)
            )
        }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putString(BOOKMARKS_KEY, arr.toString()).apply()
    }

    fun toBackupJson(context: Context): JSONObject {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val pages = JSONObject()
        prefs.all.forEach { (k, v) ->
            if (k.startsWith(PAGE_PREFIX) && v is Int) pages.put(k.removePrefix(PAGE_PREFIX), v)
        }
        val bmArr = JSONArray()
        allBookmarks(context).forEach {
            bmArr.put(
                JSONObject()
                    .put("docKey", it.docKey)
                    .put("docTitle", it.docTitle)
                    .put("filePath", it.filePath)
                    .put("pageIndex", it.pageIndex)
                    .put("note", it.note)
                    .put("createdAt", it.createdAt)
            )
        }
        return JSONObject()
            .put("darkTint", darkTint(context))
            .put("lastPages", pages)
            .put("bookmarks", bmArr)
    }

    fun restoreFromBackupJson(context: Context, root: JSONObject) {
        val editor = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
        if (root.has("darkTint")) editor.putBoolean(DARK_MODE_KEY, root.optBoolean("darkTint", false))
        root.optJSONObject("lastPages")?.let { pages ->
            val keys = pages.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                editor.putInt("$PAGE_PREFIX$k", pages.optInt(k, 0).coerceAtLeast(0))
            }
        }
        root.optJSONArray("bookmarks")?.let { arr ->
            editor.putString(BOOKMARKS_KEY, arr.toString())
        }
        editor.apply()
    }
}

/**
 * 100% native Android PdfRenderer reader with:
 * - Pinch-to-zoom, pan, and double-tap zoom
 * - Last-read page restoration & jump slider
 * - Dark-mode reading tint for late-night study
 * - Page-level bookmarks & direct jump list
 * - Toolbar actions: Add to Revision Planner & Open Externally
 */
@Composable
fun MedVaultPdfViewerScreen(
    file: File,
    title: String,
    initialPage: Int? = null,
    activeEdition: MedVaultEdition = MedVaultEdition.NOTES,
    onBack: () -> Unit,
    onOpenExternal: (File, String) -> Unit
) {
    val context = LocalContext.current
    val activity = remember(context) { context as? Activity }
    val configuration = LocalConfiguration.current
    val canTwoPage = configuration.screenWidthDp >= 720
    val haptics = rememberMedVaultHaptics()
    val toast = LocalLiquidToast.current
    val scope = rememberCoroutineScope()

    var pageCount by remember(file.absolutePath) { mutableIntStateOf(0) }
    var currentPage by remember(file.absolutePath, initialPage) {
        mutableIntStateOf((initialPage ?: PdfReaderStore.lastPage(context, file)).coerceAtLeast(0))
    }
    var twoPageMode by remember(canTwoPage) { mutableStateOf(false) }
    val effectiveTwoPage = canTwoPage && twoPageMode
    val pageCache = remember(file.absolutePath) {
        object : LruCache<Int, Bitmap>(24 * 1024 * 1024) {
            override fun sizeOf(key: Int, value: Bitmap): Int = value.allocationByteCount
        }
    }
    var bitmap by remember(file.absolutePath) { mutableStateOf<Bitmap?>(null) }
    var secondBitmap by remember(file.absolutePath) { mutableStateOf<Bitmap?>(null) }
    var loading by remember(file.absolutePath) { mutableStateOf(true) }
    var error by remember(file.absolutePath) { mutableStateOf<String?>(null) }
    var darkTint by remember { mutableStateOf(PdfReaderStore.darkTint(context)) }
    var pageBookmarks by remember(file.absolutePath) {
        mutableStateOf(PdfReaderStore.bookmarksFor(context, file))
    }
    var showBookmarksDialog by remember { mutableStateOf(false) }

    var scale by remember(currentPage, effectiveTwoPage) { mutableFloatStateOf(1f) }
    var offset by remember(currentPage, effectiveTwoPage) { mutableStateOf(Offset.Zero) }

    val rendererHolder = remember(file.absolutePath) { mutableStateOf<Pair<ParcelFileDescriptor, PdfRenderer>?>(null) }

    // Keep screen awake while actively reading study notes/PDFs.
    DisposableEffect(activity) {
        val window = activity?.window
        window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }

    DisposableEffect(file.absolutePath) {
        var closed = false
        val job = scope.launch(Dispatchers.IO) {
            runCatching {
                val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                val renderer = try {
                    PdfRenderer(pfd)
                } catch (err: Exception) {
                    runCatching { pfd.close() }
                    throw err
                }
                pfd to renderer
            }.onSuccess { pair ->
                if (closed) {
                    synchronized(pair.second) {
                        runCatching { pair.second.close() }
                        runCatching { pair.first.close() }
                    }
                    return@onSuccess
                }
                val count = synchronized(pair.second) { pair.second.pageCount }
                withContext(Dispatchers.Main) {
                    if (closed) {
                        scope.launch(Dispatchers.IO) {
                            synchronized(pair.second) {
                                runCatching { pair.second.close() }
                                runCatching { pair.first.close() }
                            }
                        }
                        return@withContext
                    }
                    rendererHolder.value = pair
                    pageCount = count
                    currentPage = currentPage.coerceIn(0, (count - 1).coerceAtLeast(0))
                    loading = false
                }
            }.onFailure { err ->
                withContext(Dispatchers.Main) {
                    error = err.message ?: "Unable to open this PDF."
                    loading = false
                }
            }
        }
        onDispose {
            closed = true
            job.cancel()
            PdfReaderStore.saveLastPage(context, file, currentPage)
            pageCache.evictAll()
            bitmap = null
            secondBitmap = null
            val pair = rendererHolder.value
            rendererHolder.value = null
            if (pair != null) {
                scope.launch(Dispatchers.IO) {
                    synchronized(pair.second) {
                        runCatching { pair.second.close() }
                        runCatching { pair.first.close() }
                    }
                }
            }
        }
    }

    fun renderPageIntoCache(renderer: PdfRenderer, pageIndex: Int): Bitmap? {
        pageCache.get(pageIndex)?.let { return it }
        return try {
            synchronized(renderer) {
                if (pageIndex !in 0 until renderer.pageCount) return null
                renderer.openPage(pageIndex).use { page ->
                    val targetWidth = if (effectiveTwoPage) 1080 else 1440
                    val targetHeight = (targetWidth.toFloat() * page.height / page.width.coerceAtLeast(1))
                        .toInt().coerceIn(320, 2600)
                    val out = Bitmap.createBitmap(targetWidth, targetHeight, Bitmap.Config.ARGB_8888)
                    out.eraseColor(android.graphics.Color.WHITE)
                    page.render(out, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    pageCache.put(pageIndex, out)
                    out
                }
            }
        } catch (_: Exception) {
            null
        } catch (_: OutOfMemoryError) {
            pageCache.evictAll()
            null
        }
    }

    LaunchedEffect(rendererHolder.value, currentPage, effectiveTwoPage) {
        val renderer = rendererHolder.value?.second ?: return@LaunchedEffect
        val total = synchronized(renderer) { runCatching { renderer.pageCount }.getOrDefault(0) }
        if (currentPage !in 0 until total) return@LaunchedEffect
        PdfReaderStore.saveLastPage(context, file, currentPage)
        // Serve instantaneously from LRU cache when available.
        pageCache.get(currentPage)?.let { bitmap = it }
        if (effectiveTwoPage && currentPage + 1 < total) {
            pageCache.get(currentPage + 1)?.let { secondBitmap = it }
        } else {
            secondBitmap = null
        }
        val renderedPair = withContext(Dispatchers.IO) {
            val first = renderPageIntoCache(renderer, currentPage)
            val second = if (effectiveTwoPage && currentPage + 1 < renderer.pageCount) {
                renderPageIntoCache(renderer, currentPage + 1)
            } else null
            first to second
        }
        renderedPair.first?.let { bitmap = it }
        secondBitmap = renderedPair.second
        // Background prefetch adjacent pages for instant turns.
        launch(Dispatchers.IO) {
            val prefetchNext = if (effectiveTwoPage) currentPage + 2 else currentPage + 1
            renderPageIntoCache(renderer, prefetchNext)
            renderPageIntoCache(renderer, currentPage - 1)
        }
    }

    val isCurrentPageBookmarked = pageBookmarks.any { it.pageIndex == currentPage }
    val pageStep = if (effectiveTwoPage) 2 else 1
    val darkMatrix = remember {
        ColorFilter.colorMatrix(
            ColorMatrix(
                floatArrayOf(
                    -0.88f, 0f, 0f, 0f, 224f,
                    0f, -0.86f, 0f, 0f, 218f,
                    0f, 0f, -0.80f, 0f, 204f,
                    0f, 0f, 0f, 1f, 0f
                )
            )
        )
    }

    BackHandler { onBack() }

    Column(
        Modifier
            .fillMaxSize()
            .ambientObsidianCanvas()
            .windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout))
            .navigationBarsPadding()
    ) {
        // Top Liquid Glass Toolbar
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 8.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp)
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White)
            }
            Column(Modifier.weight(1f)) {
                Text(
                    title,
                    color = Color.White,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(
                    if (pageCount > 0) {
                        if (effectiveTwoPage && currentPage + 1 < pageCount) "Pages ${currentPage + 1}–${currentPage + 2} of $pageCount"
                        else "Page ${currentPage + 1} of $pageCount"
                    } else "Offline PDF",
                    color = MedVaultIOS.textSecondary,
                    fontSize = 11.sp
                )
            }
            if (canTwoPage) {
                IconButton(onClick = {
                    twoPageMode = !twoPageMode
                    haptics(MedVaultHaptics.Kind.SELECTION)
                }) {
                    Icon(
                        Icons.Default.MenuBook,
                        "Toggle two-page textbook spread",
                        tint = if (twoPageMode) Color(0xFF55B8FF) else Color.White
                    )
                }
            }
            IconButton(onClick = {
                val added = PdfReaderStore.toggleBookmark(context, file, title, currentPage)
                pageBookmarks = PdfReaderStore.bookmarksFor(context, file)
                haptics(if (added) MedVaultHaptics.Kind.SUCCESS else MedVaultHaptics.Kind.SELECTION)
                toast.show(
                    if (added) "Bookmarked page ${currentPage + 1}" else "Removed page bookmark",
                    if (added) LiquidToastKind.SUCCESS else LiquidToastKind.INFO
                )
            }) {
                Icon(
                    if (isCurrentPageBookmarked) Icons.Default.Bookmark else Icons.Default.BookmarkBorder,
                    "Bookmark page",
                    tint = if (isCurrentPageBookmarked) Color(0xFF9BC4FF) else Color.White
                )
            }
            IconButton(onClick = {
                darkTint = !darkTint
                PdfReaderStore.setDarkTint(context, darkTint)
                haptics(MedVaultHaptics.Kind.SELECTION)
            }) {
                Icon(
                    if (darkTint) Icons.Default.LightMode else Icons.Default.DarkMode,
                    "Toggle dark reading tint",
                    tint = if (darkTint) Color(0xFFFFD580) else Color.White
                )
            }
            IconButton(onClick = {
                scope.launch {
                    PlannerQuickAdd.addRevisionTask(
                        context = context,
                        title = "Revise PDF: $title (p.${currentPage + 1})",
                        subjectName = "",
                        notes = "Offline PDF page ${currentPage + 1}"
                    )
                    haptics(MedVaultHaptics.Kind.SUCCESS)
                    toast.show("Added PDF to Revision Planner", LiquidToastKind.SUCCESS)
                }
            }) {
                Icon(Icons.Default.AddTask, "Add to Study Planner", tint = Color(0xFFFF9F0A))
            }
            IconButton(onClick = { onOpenExternal(file, title) }) {
                Icon(Icons.Default.OpenInNew, "Open in external viewer", tint = MedVaultIOS.textSecondary)
            }
        }

        // Page Viewport with Pinch-to-Zoom, Double-Tap Zoom & Swipe Paging
        Box(
            Modifier
                .weight(1f)
                .fillMaxWidth()
                .background(if (darkTint) Color(0xFF0A0B0F) else Color(0xFF14161D))
                .pointerInput(currentPage, pageCount, scale, effectiveTwoPage) {
                    if (scale <= 1.05f && pageCount > 1) {
                        var totalDrag = 0f
                        detectHorizontalDragGestures(
                            onDragStart = { totalDrag = 0f },
                            onHorizontalDrag = { _, dragAmount -> totalDrag += dragAmount },
                            onDragEnd = {
                                if (totalDrag < -110f && currentPage + pageStep < pageCount) {
                                    currentPage = (currentPage + pageStep).coerceAtMost(pageCount - 1)
                                    haptics(MedVaultHaptics.Kind.SELECTION)
                                } else if (totalDrag > 110f && currentPage > 0) {
                                    currentPage = (currentPage - pageStep).coerceAtLeast(0)
                                    haptics(MedVaultHaptics.Kind.SELECTION)
                                }
                            }
                        )
                    }
                }
                .pointerInput(currentPage) {
                    detectTapGestures(
                        onDoubleTap = {
                            if (scale > 1.2f) {
                                scale = 1f
                                offset = Offset.Zero
                            } else {
                                scale = 2.4f
                            }
                            haptics(MedVaultHaptics.Kind.SELECTION)
                        }
                    )
                }
                .pointerInput(currentPage) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        val nextScale = (scale * zoom).coerceIn(1f, 4f)
                        scale = nextScale
                        offset = if (nextScale > 1.02f) {
                            Offset(
                                x = (offset.x + pan.x).coerceIn(-600f * (nextScale - 1f), 600f * (nextScale - 1f)),
                                y = (offset.y + pan.y).coerceIn(-800f * (nextScale - 1f), 800f * (nextScale - 1f))
                            )
                        } else {
                            Offset.Zero
                        }
                    }
                },
            contentAlignment = Alignment.Center
        ) {
            when {
                loading -> CircularProgressIndicator(color = MedVaultIOS.accentPrimary)
                error != null -> Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.padding(24.dp)
                ) {
                    Text(error.orEmpty(), color = Color(0xFFFF8A80), fontSize = 13.sp)
                    OutlinedButton(onClick = { onOpenExternal(file, title) }) {
                        Text("Open with external app")
                    }
                }
                effectiveTwoPage && bitmap != null -> Row(
                    Modifier
                        .fillMaxSize()
                        .padding(8.dp)
                        .graphicsLayer {
                            scaleX = scale
                            scaleY = scale
                            translationX = offset.x
                            translationY = offset.y
                        },
                    horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Image(
                        bitmap = bitmap!!.asImageBitmap(),
                        contentDescription = "PDF page ${currentPage + 1}",
                        contentScale = ContentScale.Fit,
                        colorFilter = if (darkTint) darkMatrix else null,
                        modifier = Modifier.weight(1f).fillMaxHeight()
                    )
                    if (secondBitmap != null) {
                        Image(
                            bitmap = secondBitmap!!.asImageBitmap(),
                            contentDescription = "PDF page ${currentPage + 2}",
                            contentScale = ContentScale.Fit,
                            colorFilter = if (darkTint) darkMatrix else null,
                            modifier = Modifier.weight(1f).fillMaxHeight()
                        )
                    } else {
                        Spacer(Modifier.weight(1f))
                    }
                }
                bitmap != null -> Image(
                    bitmap = bitmap!!.asImageBitmap(),
                    contentDescription = "PDF page ${currentPage + 1}",
                    contentScale = ContentScale.Fit,
                    colorFilter = if (darkTint) darkMatrix else null,
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(6.dp)
                        .graphicsLayer {
                            scaleX = scale
                            scaleY = scale
                            translationX = offset.x
                            translationY = offset.y
                        }
                )
            }
        }

        // Bottom Page Jump & Bookmark Strip
        if (pageCount > 0) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(20.dp)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                if (pageCount > 1) {
                    Slider(
                        value = currentPage.toFloat(),
                        onValueChange = { currentPage = it.toInt().coerceIn(0, pageCount - 1) },
                        valueRange = 0f..(pageCount - 1).toFloat(),
                        colors = SliderDefaults.colors(
                            thumbColor = MedVaultIOS.accentPrimary,
                            activeTrackColor = MedVaultIOS.accentPrimary,
                            inactiveTrackColor = Color.White.copy(alpha = 0.16f)
                        ),
                        modifier = Modifier.height(26.dp)
                    )
                }
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    IconButton(
                        enabled = currentPage > 0,
                        onClick = {
                            currentPage = (currentPage - pageStep).coerceAtLeast(0)
                            haptics(MedVaultHaptics.Kind.SELECTION)
                        }
                    ) {
                        Icon(Icons.Default.ChevronLeft, "Previous page", tint = if (currentPage > 0) Color.White else MedVaultIOS.textTertiary)
                    }
                    TextButton(onClick = { showBookmarksDialog = true }) {
                        Icon(Icons.Default.Bookmark, null, tint = Color(0xFF9BC4FF), modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(5.dp))
                        Text(
                            if (effectiveTwoPage && currentPage + 1 < pageCount) "${currentPage + 1}–${currentPage + 2} / $pageCount"
                            else "${currentPage + 1} / $pageCount" +
                                if (pageBookmarks.isNotEmpty()) "  ·  ${pageBookmarks.size} saved" else "",
                            color = Color.White,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                    IconButton(
                        enabled = currentPage + pageStep <= pageCount - 1 || currentPage < pageCount - 1,
                        onClick = {
                            currentPage = (currentPage + pageStep).coerceAtMost(pageCount - 1)
                            haptics(MedVaultHaptics.Kind.SELECTION)
                        }
                    ) {
                        Icon(
                            Icons.Default.ChevronRight,
                            "Next page",
                            tint = if (currentPage < pageCount - 1) Color.White else MedVaultIOS.textTertiary
                        )
                    }
                }
            }
        }
    }

    if (showBookmarksDialog) {
        AlertDialog(
            onDismissRequest = { showBookmarksDialog = false },
            containerColor = Color(0xFF151E31),
            title = { Text("Saved pages", color = Color.White) },
            text = {
                if (pageBookmarks.isEmpty()) {
                    Text(
                        "No bookmarked pages yet. Tap the bookmark icon in the toolbar to save this page.",
                        color = MedVaultIOS.textSecondary,
                        fontSize = 13.sp
                    )
                } else {
                    LazyColumn(
                        Modifier.heightIn(max = 280.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        items(pageBookmarks, key = { it.pageIndex }) { bm ->
                            Row(
                                Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(Color.White.copy(alpha = 0.06f))
                                    .clickable {
                                        currentPage = bm.pageIndex.coerceIn(0, (pageCount - 1).coerceAtLeast(0))
                                        showBookmarksDialog = false
                                    }
                                    .padding(horizontal = 12.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text("Page ${bm.pageIndex + 1}", color = Color(0xFF9BC4FF), fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                                IconButton(
                                    onClick = {
                                        PdfReaderStore.removeBookmark(context, bm.docKey, bm.pageIndex)
                                        pageBookmarks = PdfReaderStore.bookmarksFor(context, file)
                                    },
                                    modifier = Modifier.size(30.dp)
                                ) {
                                    Icon(Icons.Default.Delete, "Remove", tint = MedVaultIOS.textSecondary, modifier = Modifier.size(16.dp))
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showBookmarksDialog = false }) { Text("Close", color = MedVaultIOS.accentPrimary) }
            }
        )
    }
}

/**
 * Compact embedded PDF pane for tablet split-screen study alongside video lectures.
 */
@Composable
fun EmbeddedPdfStudyPane(
    file: File,
    title: String,
    onClose: () -> Unit,
    onOpenFull: (File, String) -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val haptics = rememberMedVaultHaptics()
    val scope = rememberCoroutineScope()

    var pageCount by remember(file.absolutePath) { mutableIntStateOf(0) }
    var currentPage by remember(file.absolutePath) {
        mutableIntStateOf(PdfReaderStore.lastPage(context, file).coerceAtLeast(0))
    }
    val pageCache = remember(file.absolutePath) {
        object : LruCache<Int, Bitmap>(16 * 1024 * 1024) {
            override fun sizeOf(key: Int, value: Bitmap): Int = value.allocationByteCount
        }
    }
    var bitmap by remember(file.absolutePath) { mutableStateOf<Bitmap?>(null) }
    var loading by remember(file.absolutePath) { mutableStateOf(true) }
    var darkTint by remember { mutableStateOf(PdfReaderStore.darkTint(context)) }
    var scale by remember(currentPage) { mutableFloatStateOf(1f) }
    var offset by remember(currentPage) { mutableStateOf(Offset.Zero) }
    val rendererHolder = remember(file.absolutePath) { mutableStateOf<Pair<ParcelFileDescriptor, PdfRenderer>?>(null) }

    DisposableEffect(file.absolutePath) {
        var closed = false
        val job = scope.launch(Dispatchers.IO) {
            runCatching {
                val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                val renderer = try {
                    PdfRenderer(pfd)
                } catch (err: Exception) {
                    runCatching { pfd.close() }
                    throw err
                }
                pfd to renderer
            }.onSuccess { pair ->
                if (closed) {
                    synchronized(pair.second) {
                        runCatching { pair.second.close() }
                        runCatching { pair.first.close() }
                    }
                    return@onSuccess
                }
                val count = synchronized(pair.second) { pair.second.pageCount }
                withContext(Dispatchers.Main) {
                    if (closed) {
                        scope.launch(Dispatchers.IO) {
                            synchronized(pair.second) {
                                runCatching { pair.second.close() }
                                runCatching { pair.first.close() }
                            }
                        }
                        return@withContext
                    }
                    rendererHolder.value = pair
                    pageCount = count
                    currentPage = currentPage.coerceIn(0, (count - 1).coerceAtLeast(0))
                    loading = false
                }
            }.onFailure {
                withContext(Dispatchers.Main) { loading = false }
            }
        }
        onDispose {
            closed = true
            job.cancel()
            PdfReaderStore.saveLastPage(context, file, currentPage)
            pageCache.evictAll()
            bitmap = null
            val pair = rendererHolder.value
            rendererHolder.value = null
            if (pair != null) {
                scope.launch(Dispatchers.IO) {
                    synchronized(pair.second) {
                        runCatching { pair.second.close() }
                        runCatching { pair.first.close() }
                    }
                }
            }
        }
    }

    LaunchedEffect(rendererHolder.value, currentPage) {
        val renderer = rendererHolder.value?.second ?: return@LaunchedEffect
        val total = synchronized(renderer) { runCatching { renderer.pageCount }.getOrDefault(0) }
        if (currentPage !in 0 until total) return@LaunchedEffect
        PdfReaderStore.saveLastPage(context, file, currentPage)
        pageCache.get(currentPage)?.let { bitmap = it }
        val rendered = withContext(Dispatchers.IO) {
            pageCache.get(currentPage) ?: try {
                synchronized(renderer) {
                    renderer.openPage(currentPage).use { page ->
                        val targetWidth = 1280
                        val targetHeight = (targetWidth.toFloat() * page.height / page.width.coerceAtLeast(1))
                            .toInt().coerceIn(320, 2400)
                        val out = Bitmap.createBitmap(targetWidth, targetHeight, Bitmap.Config.ARGB_8888)
                        out.eraseColor(android.graphics.Color.WHITE)
                        page.render(out, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        pageCache.put(currentPage, out)
                        out
                    }
                }
            } catch (_: Exception) {
                null
            } catch (_: OutOfMemoryError) {
                pageCache.evictAll()
                null
            }
        }
        if (rendered != null) bitmap = rendered
    }

    val darkMatrix = remember {
        ColorFilter.colorMatrix(
            ColorMatrix(
                floatArrayOf(
                    -0.88f, 0f, 0f, 0f, 224f,
                    0f, -0.86f, 0f, 0f, 218f,
                    0f, 0f, -0.80f, 0f, 204f,
                    0f, 0f, 0f, 1f, 0f
                )
            )
        )
    }

    Column(modifier.background(Color(0xFF0B101B))) {
        Row(
            Modifier
                .fillMaxWidth()
                .background(Color(0xFF101726))
                .padding(horizontal = 10.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            Column(Modifier.weight(1f)) {
                Text(title, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(if (pageCount > 0) "Page ${currentPage + 1} / $pageCount" else "Notes PDF", color = MedVaultIOS.textSecondary, fontSize = 11.sp)
            }
            IconButton(
                onClick = {
                    darkTint = !darkTint
                    PdfReaderStore.setDarkTint(context, darkTint)
                    haptics(MedVaultHaptics.Kind.SELECTION)
                },
                modifier = Modifier.size(32.dp)
            ) {
                Icon(if (darkTint) Icons.Default.LightMode else Icons.Default.DarkMode, "Dark tint", tint = if (darkTint) Color(0xFFFFD580) else Color.White, modifier = Modifier.size(18.dp))
            }
            IconButton(onClick = { onOpenFull(file, title) }, modifier = Modifier.size(32.dp)) {
                Icon(Icons.Default.OpenInNew, "Full viewer", tint = MedVaultIOS.accentPrimary, modifier = Modifier.size(18.dp))
            }
            TextButton(onClick = onClose, contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp)) {
                Text("Workspace", color = MedVaultIOS.accentPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
        }

        Box(
            Modifier
                .weight(1f)
                .fillMaxWidth()
                .background(if (darkTint) Color(0xFF0A0B0F) else Color(0xFF14161D))
                .pointerInput(currentPage, pageCount, scale) {
                    if (scale <= 1.05f && pageCount > 1) {
                        var totalDrag = 0f
                        detectHorizontalDragGestures(
                            onDragStart = { totalDrag = 0f },
                            onHorizontalDrag = { _, dragAmount -> totalDrag += dragAmount },
                            onDragEnd = {
                                if (totalDrag < -90f && currentPage + 1 < pageCount) {
                                    currentPage++
                                    haptics(MedVaultHaptics.Kind.SELECTION)
                                } else if (totalDrag > 90f && currentPage > 0) {
                                    currentPage--
                                    haptics(MedVaultHaptics.Kind.SELECTION)
                                }
                            }
                        )
                    }
                }
                .pointerInput(currentPage) {
                    detectTapGestures(onDoubleTap = {
                        if (scale > 1.2f) { scale = 1f; offset = Offset.Zero } else { scale = 2.2f }
                    })
                }
                .pointerInput(currentPage) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        val next = (scale * zoom).coerceIn(1f, 4f)
                        scale = next
                        offset = if (next > 1.02f) Offset((offset.x + pan.x).coerceIn(-500f * (next - 1f), 500f * (next - 1f)), (offset.y + pan.y).coerceIn(-700f * (next - 1f), 700f * (next - 1f))) else Offset.Zero
                    }
                },
            contentAlignment = Alignment.Center
        ) {
            if (loading) {
                CircularProgressIndicator(color = MedVaultIOS.accentPrimary)
            } else if (bitmap != null) {
                Image(
                    bitmap = bitmap!!.asImageBitmap(),
                    contentDescription = "PDF page ${currentPage + 1}",
                    contentScale = ContentScale.Fit,
                    colorFilter = if (darkTint) darkMatrix else null,
                    modifier = Modifier.fillMaxSize().padding(4.dp).graphicsLayer {
                        scaleX = scale; scaleY = scale; translationX = offset.x; translationY = offset.y
                    }
                )
            } else {
                Text("Unable to render PDF.", color = MedVaultIOS.textSecondary, fontSize = 12.sp)
            }
        }

        if (pageCount > 1) {
            Row(
                Modifier.fillMaxWidth().background(Color(0xFF101726)).padding(horizontal = 8.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                IconButton(enabled = currentPage > 0, onClick = { currentPage--; haptics(MedVaultHaptics.Kind.SELECTION) }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.ChevronLeft, "Previous page", tint = if (currentPage > 0) Color.White else MedVaultIOS.textTertiary)
                }
                Slider(
                    value = currentPage.toFloat(),
                    onValueChange = { currentPage = it.toInt().coerceIn(0, pageCount - 1) },
                    valueRange = 0f..(pageCount - 1).toFloat(),
                    colors = SliderDefaults.colors(thumbColor = MedVaultIOS.accentPrimary, activeTrackColor = MedVaultIOS.accentPrimary, inactiveTrackColor = Color.White.copy(alpha = 0.16f)),
                    modifier = Modifier.weight(1f).height(24.dp).padding(horizontal = 6.dp)
                )
                IconButton(enabled = currentPage < pageCount - 1, onClick = { currentPage++; haptics(MedVaultHaptics.Kind.SELECTION) }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.ChevronRight, "Next page", tint = if (currentPage < pageCount - 1) Color.White else MedVaultIOS.textTertiary)
                }
            }
        }
    }
}
