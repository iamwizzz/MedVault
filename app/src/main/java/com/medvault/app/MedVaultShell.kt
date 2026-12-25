package com.medvault.app

import androidx.compose.ui.graphics.asAndroidPath


import androidx.compose.ui.graphics.Path

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Paint as AndroidPaint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.os.Handler
import android.os.Looper
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas

import androidx.compose.ui.graphics.BlendMode

import androidx.compose.ui.layout.onSizeChanged

import androidx.compose.ui.unit.IntSize

import androidx.compose.ui.input.pointer.positionChange

import androidx.compose.foundation.gestures.awaitFirstDown

import androidx.compose.foundation.gestures.awaitEachGesture

import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.view.Gravity
import android.view.WindowManager
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected as semanticsSelected
import androidx.compose.ui.semantics.semantics

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.Canvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.window.DialogWindowProvider
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.core.Animatable
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.runtime.livedata.observeAsState
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.Velocity
import androidx.work.WorkInfo
import androidx.work.WorkManager
import kotlinx.coroutines.launch
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.receiveAsFlow
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import coil.compose.AsyncImage
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import org.drinkless.tdlib.TdApi
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.io.File

// MedVault's iOS-inspired dark surface system: quiet graphite layers and a cool periwinkle accent.
private val ShellBackground = MedVaultIOS.bgCanvas
private val ShellInk = MedVaultIOS.textPrimary
private val ShellMuted = MedVaultIOS.textSecondary
private val ShellBlue = MedVaultIOS.accentPrimary
private val HomeBackground = MedVaultIOS.bgCanvas
private val HomeInk = MedVaultIOS.textPrimary
private val HomeMuted = MedVaultIOS.textSecondary
private val HomeBlue = MedVaultIOS.accentPrimary
private val HomePanel = MedVaultIOS.bgSurfacePrimary
private val HomePanelAlt = MedVaultIOS.bgSurfaceSecondary
private val HomeBorder = MedVaultIOS.borderHairline

private val LiquidViolet = Color(0xFFB18CFF)
private val LiquidTeal = Color(0xFF62D7C8)

/**
 * Central Liquid design tokens. These are intentionally semantic rather than
 * screen-specific so every surface and interaction shares the same material language.
 */
internal object LiquidPalette {
    val Background = MedVaultIOS.bgCanvas
    val Surface = MedVaultIOS.bgSurfacePrimary
    val SurfaceRaised = MedVaultIOS.bgSurfaceSecondary
    val Primary = MedVaultIOS.accentPrimary
    val Violet = Color(0xFFB69AFF)
    val Teal = Color(0xFF6ADBCB)
    val Amber = Color(0xFFF2C66D)
    val Ink = MedVaultIOS.textPrimary
    val Muted = MedVaultIOS.textSecondary
    val Hairline = MedVaultIOS.borderHairline
}

/**
 * Motion presets for interruptible, velocity-continuous Compose spring animations.
 * Use low/no bounce for navigation and content; reserve slight under-damping for touch.
 */
internal object LiquidMotion {
    // Navigation springs are deliberately overdamped: fast, controlled, no theatrical bounce.
    val Navigation = MedVaultMotion.FluidSpring
    val NavigationOffset = spring<IntOffset>(dampingRatio = 0.86f, stiffness = 360f)
    val Selection = MedVaultMotion.SnappySpring
    val Touch = MedVaultMotion.SnappySpring
    val Content = spring<Float>(dampingRatio = 1.0f, stiffness = 420f)
    val FadeIn = tween<Float>(durationMillis = 150)
    val FadeOut = tween<Float>(durationMillis = 110)
}

/**
 * Shared tactile response for high-value interactive surfaces.
 * The animated transform is applied in the draw phase to avoid per-frame layout work.
 */
@Composable
private fun Modifier.liquidPressFeedback(
    interactionSource: MutableInteractionSource,
    pressedScale: Float = 0.985f
): Modifier {
    val pressed by interactionSource.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) pressedScale else 1f,
        animationSpec = LiquidMotion.Touch,
        label = "liquid_surface_press"
    )
    return this.graphicsLayer {
        scaleX = scale
        scaleY = scale
    }
}

/**
 * Lightweight glass approximation for API 26+: translucent layered tint,
 * a restrained cool highlight and a hairline edge. This is not backdrop blur;
 * API 31+ blur must be implemented at the parent/backdrop layer, not on this child.
 */
internal fun Modifier.liquidGlassSurface(accent: Color = LiquidPalette.Primary, radius: androidx.compose.ui.unit.Dp = 18.dp): Modifier =
    liquidGlassCard(radius, accent)

/** A low-cost glass-like surface: layered colour, a restrained highlight and a fine edge. */
internal fun Modifier.liquidPanel(accent: Color = HomeBlue, radius: androidx.compose.ui.unit.Dp = 18.dp): Modifier =
    liquidGlassCard(radius, accent)


@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun MedVaultHomeScreen(
    onVideos: () -> Unit, onQBank: () -> Unit,
    onRapidRevision: () -> Unit, onNotes: () -> Unit, onBookmarks: () -> Unit, onPlanner: () -> Unit, onSettings: () -> Unit,
    onHistory: () -> Unit, history: List<WatchRecord>, onResumeLecture: (WatchRecord) -> Unit,
    activeEdition: MedVaultEdition, onEditionChange: (MedVaultEdition) -> Unit,
    onSpotlight: () -> Unit = {}
) {
    val resume = history.firstOrNull { !it.completed && it.durationMs > 0L } ?: history.firstOrNull()
    val recent = history.distinctBy { it.fileId + "|" + it.accountId }.take(5)
    val progress = resume?.let { if (it.durationMs > 0L) (it.positionMs.toFloat() / it.durationMs).coerceIn(0f, 1f) else 0f } ?: 0f
    var resumeThumbnailPath by remember(resume?.fileId) { mutableStateOf<String?>(null) }
    val homeContext = androidx.compose.ui.platform.LocalContext.current
    val plannerDb = remember(homeContext) { PlannerDatabase.get(homeContext) }
    val upcomingExams by plannerDb.exams().observeAll().collectAsState(initial = emptyList())
    val nowMs = remember { System.currentTimeMillis() }
    val todayStart = remember { java.time.LocalDate.now().atStartOfDay(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli() }
    val todayEnd = remember { java.time.LocalDate.now().plusDays(1).atStartOfDay(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli() }
    val todaySessions by plannerDb.sessions().observeBetween(todayStart, todayEnd).collectAsState(initial = emptyList())
    val nextExam = remember(upcomingExams) {
        upcomingExams.firstOrNull { it.examDate >= todayStart }
    }
    val nextSession = remember(todaySessions) {
        todaySessions.firstOrNull { it.status == "PLANNED" && it.endAt >= nowMs }
    }
    LaunchedEffect(resume?.fileId) {
        val recordId = resume?.fileId ?: return@LaunchedEffect
        val parts = recordId.split(":")
        val chatId = parts.getOrNull(0)?.toLongOrNull() ?: return@LaunchedEffect
        val messageId = parts.getOrNull(2)?.toLongOrNull() ?: return@LaunchedEffect
        val auth = TelegramAuthManager.getInstance(homeContext)
        auth.start()
        auth.sendRequest(TdApi.GetMessage(chatId, messageId)) getMessageResult@{ result ->
            val message = result as? TdApi.Message ?: return@getMessageResult
            val lecture = TelegramLecture.fromMessage(chatId, parts.getOrNull(1)?.toIntOrNull() ?: 0, message) ?: return@getMessageResult
            val thumbnailId = lecture.thumbnailFileId ?: return@getMessageResult
            TelegramTdLibGuard.requestThumbnail(auth, thumbnailId) { path ->
                resumeThumbnailPath = path
            }
        }
    }
    val homeListState = rememberLazyListState()
    val tabletLayout = androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp >= 600
    var editionMenuExpanded by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxSize()) {
        LazyColumn(
            state = homeListState,
            modifier = Modifier
                .widthIn(max = if (tabletLayout) 1180.dp else androidx.compose.ui.unit.Dp.Unspecified)
                .fillMaxSize()
                .align(Alignment.TopCenter),
            contentPadding = PaddingValues(
                start = if (tabletLayout) 28.dp else 16.dp,
                end = if (tabletLayout) 28.dp else 16.dp,
                top = WindowInsets.statusBars.union(WindowInsets.displayCutout).asPaddingValues().calculateTopPadding() + if (tabletLayout) 24.dp else 16.dp,
                bottom = if (tabletLayout) 40.dp else 104.dp
            ),
            verticalArrangement = Arrangement.spacedBy(20.dp)
        ) {
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("MedVault", modifier = Modifier.weight(1f), color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                    Surface(
                        onClick = onSpotlight,
                        color = MedVaultIOS.bgSurfacePrimary,
                        shape = CircleShape,
                        border = androidx.compose.foundation.BorderStroke(0.5.dp, MedVaultIOS.borderHairline)
                    ) {
                        Box(Modifier.size(34.dp), contentAlignment = Alignment.Center) {
                            Icon(Icons.Default.Search, "Spotlight search", tint = MedVaultIOS.textPrimary, modifier = Modifier.size(18.dp))
                        }
                    }
                    Spacer(Modifier.width(7.dp))
                    Box {
                        Surface(modifier = Modifier.height(32.dp).medVaultClickable { editionMenuExpanded = true },
                            color = MedVaultIOS.bgSurfaceSecondary, shape = CircleShape,
                            border = androidx.compose.foundation.BorderStroke(0.5.dp, Color.White.copy(alpha = 0.10f))) {
                            Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                Text("Edition ${activeEdition.name}", color = MedVaultIOS.textPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                Icon(Icons.Default.ExpandMore, null, tint = MedVaultIOS.textSecondary, modifier = Modifier.size(15.dp))
                            }
                        }
                        DropdownMenu(
                            expanded = editionMenuExpanded,
                            onDismissRequest = { editionMenuExpanded = false },
                            containerColor = Color(0xF2181A28),
                            shape = RoundedCornerShape(16.dp),
                            modifier = Modifier.border(1.dp, Color.White.copy(alpha = 0.18f), RoundedCornerShape(16.dp))
                        ) {
                            listOf(MedVaultEdition.M, MedVaultEdition.P, MedVaultEdition.U).forEach { edition ->
                                DropdownMenuItem(
                                    text = { Text("Edition ${edition.name}", color = MedVaultIOS.textPrimary) },
                                    onClick = { editionMenuExpanded = false; onEditionChange(edition) },
                                    leadingIcon = { if (activeEdition == edition) Icon(Icons.Default.Check, null, tint = MedVaultIOS.accentPrimary) }
                                )
                            }
                        }
                    }
                    Spacer(Modifier.width(8.dp))
                    Surface(onClick = onSettings, color = MedVaultIOS.bgSurfacePrimary, shape = CircleShape,
                        border = androidx.compose.foundation.BorderStroke(0.5.dp, MedVaultIOS.borderHairline)) {
                        Box(Modifier.size(36.dp), contentAlignment = Alignment.Center) {
                            Icon(Icons.Default.PersonOutline, "Profile and settings", tint = MedVaultIOS.textPrimary, modifier = Modifier.size(20.dp))
                        }
                    }
                }
            }
            item {
                Text("Home", color = Color.White, fontSize = 32.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.5).sp)
            }
            if (nextExam != null || nextSession != null) {
                item {
                    val zone = java.time.ZoneId.systemDefault()
                    val eyebrow = if (nextExam != null) {
                        val days = java.time.temporal.ChronoUnit.DAYS.between(
                            java.time.LocalDate.now(),
                            java.time.Instant.ofEpochMilli(nextExam.examDate).atZone(zone).toLocalDate()
                        )
                        if (days <= 0L) "EXAM TODAY" else "EXAM IN $days DAY${if (days == 1L) "" else "S"}"
                    } else "TODAY'S NEXT BLOCK"
                    val title = nextExam?.name ?: nextSession?.title.orEmpty()
                    val detail = when {
                        nextSession != null -> {
                            val startStr = java.time.Instant.ofEpochMilli(nextSession.startAt).atZone(zone)
                                .format(java.time.format.DateTimeFormatter.ofPattern("HH:mm"))
                            "Next block · ${nextSession.title} at $startStr"
                        }
                        nextExam != null -> "${nextExam.type} exam · Tap to open Planner"
                        else -> ""
                    }
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .liquidGlassCard(18.dp, Color(0xFFFF9F0A))
                            .iosPressable(scaleDown = 0.98f, onClick = onPlanner)
                            .padding(horizontal = 15.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Box(
                            Modifier.size(38.dp).clip(RoundedCornerShape(12.dp))
                                .background(Color(0xFFFF9F0A).copy(alpha = 0.16f)),
                            contentAlignment = Alignment.Center
                        ) {
                            Icon(if (nextExam != null) Icons.Default.School else Icons.Default.Schedule, null, tint = Color(0xFFFF9F0A), modifier = Modifier.size(20.dp))
                        }
                        Column(Modifier.weight(1f)) {
                            Text(eyebrow, color = Color(0xFFFF9F0A), fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp)
                            Text(title, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (detail.isNotBlank()) Text(detail, color = MedVaultIOS.textSecondary, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Icon(Icons.Default.ChevronRight, null, tint = MedVaultIOS.textSecondary, modifier = Modifier.size(18.dp))
                    }
                }
            }
            item {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text("PICK UP WHERE YOU LEFT OFF", color = HomeMuted, fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.2.sp)
                        Text("Continue watching", color = HomeInk, fontSize = 21.sp, fontWeight = FontWeight.SemiBold)
                    }
                    if (resume != null) {
                        Box(
                            Modifier.fillMaxWidth()
                                .then(if (tabletLayout) Modifier.height(300.dp) else Modifier.aspectRatio(16f / 9f))
                                .liquidGlassCard(22.dp, HomeBlue)
                                .clip(RoundedCornerShape(22.dp))
                                .iosPressable(scaleDown = 0.985f) { onResumeLecture(resume) }
                        ) {
                            // Watch history stores no thumbnail URL; use a cinematic poster fallback
                            // until a thumbnail is persisted with the history record.
                            Box(Modifier.fillMaxSize().background(Brush.linearGradient(
                                listOf(Color(0xFF172B55), Color(0xFF101522), Color(0xFF261B3B)),
                                start = Offset.Zero, end = Offset(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY)
                            )))
                            if (resumeThumbnailPath != null) {
                                AsyncImage(
                                    model = java.io.File(resumeThumbnailPath!!),
                                    contentDescription = "Continue watching lecture thumbnail",
                                    modifier = Modifier.fillMaxSize(),
                                    contentScale = ContentScale.Crop
                                )
                            }
                            Canvas(Modifier.fillMaxSize()) {
                                drawCircle(Color(0xFF0A84FF).copy(alpha = 0.22f), size.width * 0.34f, Offset(size.width * 0.76f, size.height * 0.30f))
                                drawCircle(Color(0xFFBF5AF2).copy(alpha = 0.15f), size.width * 0.25f, Offset(size.width * 0.22f, size.height * 0.12f))
                            }
                            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(
                                0.0f to Color.Transparent,
                                0.35f to Color.Transparent,
                                1.0f to Color(0xFF070812).copy(alpha = 0.92f)
                            )))
                            Surface(
                                Modifier.align(Alignment.TopStart).padding(12.dp).height(26.dp),
                                color = Color.Black.copy(alpha = 0.45f), shape = CircleShape,
                                border = androidx.compose.foundation.BorderStroke(0.5.dp, Color.White.copy(alpha = 0.22f))
                            ) {
                                Box(Modifier.padding(horizontal = 10.dp), contentAlignment = Alignment.Center) {
                                    Text("LECTURE • RESUME", color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 0.35.sp)
                                }
                            }
                            Row(
                                Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp)
                            ) {
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(resume.name, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold,
                                        maxLines = 2, lineHeight = 21.sp, overflow = TextOverflow.Ellipsis)
                                    Text("Continue from ${formatWatchPosition(resume.positionMs)}",
                                        color = Color(0xFFEBEBF5).copy(alpha = 0.72f), fontSize = 12.sp, fontWeight = FontWeight.Medium)
                                }
                                Surface(Modifier.size(40.dp), color = Color.White, shape = CircleShape) {
                                    Box(Modifier.fillMaxSize().medVaultClickable { onResumeLecture(resume) }, contentAlignment = Alignment.Center) {
                                        Icon(Icons.Default.PlayArrow, "Resume lecture", tint = Color(0xFF050508), modifier = Modifier.size(22.dp))
                                    }
                                }
                            }
                            Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(3.dp).background(Color.White.copy(alpha = 0.18f))) {
                                Box(Modifier.fillMaxWidth(progress).fillMaxHeight().background(Color(0xFF0A84FF)))
                            }
                        }
                    } else {
                        Surface(Modifier.fillMaxWidth().liquidPanel(HomeBlue, 24.dp).medVaultClickable(onClick = onVideos), color = Color.Transparent, shape = RoundedCornerShape(24.dp), border = null) {
                            Row(Modifier.padding(20.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                                Icon(Icons.Default.PlayCircleOutline, null, tint = HomeBlue, modifier = Modifier.size(34.dp))
                                Column(Modifier.weight(1f)) { Text("Your next lecture starts here", color = HomeInk, fontWeight = FontWeight.SemiBold); Text("Open your library and start learning.", color = HomeMuted, fontSize = 12.sp) }
                                Icon(Icons.Default.ArrowForward, null, tint = HomeBlue)
                            }
                        }
                    }
                }
            }
            item {
                Column(verticalArrangement = Arrangement.spacedBy(11.dp)) {
                    Text("QUICK ACCESS", color = Color.White.copy(alpha = 0.68f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        HomeSquareActionTile("Notes Vault", Icons.Default.MenuBook, Color(0xFF38BDF8), onNotes, Modifier.weight(1f))
                        HomeSquareActionTile("Study Planner", Icons.Default.CalendarMonth, Color(0xFFFF9F0A), onPlanner, Modifier.weight(1f))
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        HomePillActionTile("Bookmarks", Icons.Default.Bookmark, Color(0xFFBF5AF2), onBookmarks, Modifier.weight(1f))
                        HomePillActionTile("Rapid Revision", Icons.Default.Bolt, Color(0xFF0A84FF), onRapidRevision, Modifier.weight(1f))
                    }
                }
            }
            item {
                Column(verticalArrangement = Arrangement.spacedBy(11.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text("YOUR ACTIVITY", color = HomeMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.5.sp)
                            Text("Recently accessed", color = HomeInk, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
                        }
                        if (recent.isNotEmpty()) TextButton(onClick = onHistory) { Text("See all", color = HomeBlue, fontSize = 12.sp) }
                    }
                    if (recent.isEmpty()) {
                        Surface(Modifier.fillMaxWidth().liquidPanel(HomeMuted, 20.dp), color = Color.Transparent, shape = RoundedCornerShape(20.dp), border = null) {
                            Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Icon(Icons.Default.History, null, tint = HomeMuted, modifier = Modifier.size(24.dp))
                                Column { Text("Nothing here yet", color = HomeInk, fontWeight = FontWeight.SemiBold, fontSize = 14.sp); Text("Lectures you watch will appear here.", color = HomeMuted, fontSize = 12.sp) }
                            }
                        }
                    } else {
                        Surface(Modifier.fillMaxWidth().liquidPanel(HomeBlue, 20.dp), color = Color.Transparent, shape = RoundedCornerShape(20.dp), border = null) {
                            Column {
                                recent.forEachIndexed { index, record ->
                                    Row(Modifier.fillMaxWidth().medVaultClickable { onResumeLecture(record) }.padding(horizontal = 15.dp, vertical = 13.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                        Surface(color = HomeBlue.copy(alpha = 0.12f), shape = RoundedCornerShape(12.dp)) { Box(Modifier.size(38.dp), contentAlignment = Alignment.Center) { Icon(Icons.Default.PlayArrow, null, tint = HomeBlue) } }
                                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                            Text(record.name, color = HomeInk, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            Text(if (record.completed) "Completed" else "Continue · ${formatWatchPosition(record.positionMs)}", color = HomeMuted, fontSize = 11.sp)
                                        }
                                        Icon(Icons.Default.ChevronRight, null, tint = HomeMuted, modifier = Modifier.size(19.dp))
                                    }
                                    if (index != recent.lastIndex) HorizontalDivider(color = HomeBorder.copy(alpha = 0.55f), thickness = 0.7.dp)
                                }
                            }
                        }
                    }
                }
            }
        }

    }
}

private fun formatWatchPosition(positionMs: Long): String {
    val seconds = positionMs.coerceAtLeast(0L) / 1000L
    val hours = seconds / 3600L
    val minutes = (seconds % 3600L) / 60L
    val remainder = seconds % 60L
    return if (hours > 0L) "%d:%02d:%02d".format(hours, minutes, remainder) else "%d:%02d".format(minutes, remainder)
}
@Composable
private fun HomeLiveFeedSection(
    title: String,
    subtitle: String,
    items: List<ContentItemEntity>,
    emptyMessage: String,
    onOpen: () -> Unit,
    onArticle: (String) -> Unit
) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(title, color = HomeMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.15.sp)
                Text(subtitle, color = HomeInk, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            }
            TextButton(onClick = onOpen, contentPadding = PaddingValues(0.dp)) { Text("VIEW ALL") }
        }
        if (items.isEmpty()) {
            Card(
                modifier = Modifier.fillMaxWidth().liquidPanel(LiquidTeal, 18.dp),
                colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                shape = RoundedCornerShape(18.dp)
            ) {
                Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.RssFeed, null, tint = HomeMuted, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(10.dp))
                    Text(emptyMessage, color = HomeMuted, fontSize = 12.sp, lineHeight = 17.sp)
                }
            }
        } else {
            items.forEach { article ->
                Card(
                    modifier = Modifier.fillMaxWidth().liquidPanel(LiquidTeal, 18.dp)
                        .medVaultClickable { onArticle(article.url) },
                    colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                    shape = RoundedCornerShape(18.dp)
                ) {
                    Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Text(article.title, color = HomeInk, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, lineHeight = 19.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
                        Text(listOfNotNull(article.sourceName.takeIf { it.isNotBlank() }, article.publishedAt?.take(10)).joinToString(" · "), color = HomeMuted, fontSize = 10.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun HomeSectionHeading(title: String, subtitle: String) {
    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(title, color = HomeMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.15.sp)
        Text(subtitle, color = HomeInk, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun HomeTag(text: String, tint: Color) {
    Surface(color = tint.copy(alpha = 0.13f), shape = RoundedCornerShape(6.dp)) {
        Text(text, modifier = Modifier.padding(horizontal = 8.dp, vertical = 5.dp), color = tint, fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.6.sp)
    }
}

@Composable
private fun HomeSquareActionTile(
    title: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    accent: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(modifier = modifier.height(104.dp).tintedGlassTile(accent, 18.dp)
            .iosPressable(scaleDown = 0.94f, onClick = onClick),
        shape = RoundedCornerShape(18.dp), color = Color.Transparent) {
        Column(Modifier.fillMaxSize().padding(horizontal = 3.dp, vertical = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(icon, null, tint = accent, modifier = Modifier.size(26.dp))
            Spacer(Modifier.height(7.dp))
            Text(title, color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Medium,
                maxLines = 2, lineHeight = 12.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun HomePillActionTile(
    title: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    accent: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(modifier = modifier.height(56.dp).tintedGlassTile(accent, 16.dp)
            .iosPressable(scaleDown = 0.965f, onClick = onClick),
        shape = RoundedCornerShape(16.dp), color = Color.Transparent) {
        Row(Modifier.fillMaxSize().padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.size(36.dp).clip(RoundedCornerShape(12.dp))
                .background(accent.copy(alpha = 0.18f))
                .border(0.8.dp, accent.copy(alpha = 0.38f), RoundedCornerShape(12.dp)),
                contentAlignment = Alignment.Center) {
                Icon(icon, null, tint = accent, modifier = Modifier.size(19.dp))
            }
            Text(title, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 2, lineHeight = 14.sp, overflow = TextOverflow.Clip)
        }
    }
}

@Composable
private fun HomeActionTile(
    title: String,
    subtitle: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val accent = when (title) {
        "Notes" -> Color(0xFF64D2FF)
        "Rapid Revision" -> Color(0xFF30D158)
        "Bookmarks" -> Color(0xFFBF5AF2)
        "Study Planner" -> Color(0xFFFF9F0A)
        "Flashcards" -> Color(0xFFBF5AF2)
        else -> Color(0xFF0A84FF)
    }
    val interactionSource = remember { MutableInteractionSource() }
    Surface(
        onClick = onClick,
        interactionSource = interactionSource,
        modifier = modifier.liquidPanel(accent, 18.dp).liquidPressFeedback(interactionSource),
        shape = RoundedCornerShape(18.dp),
        color = Color.Transparent
    ) {
        Column(Modifier.fillMaxWidth().heightIn(min = 142.dp).padding(16.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            Surface(
                color = accent.copy(alpha = 0.16f),
                shape = RoundedCornerShape(12.dp),
                border = androidx.compose.foundation.BorderStroke(0.8.dp, accent.copy(alpha = 0.34f))
            ) {
                Box(Modifier.size(42.dp), contentAlignment = Alignment.Center) {
                    Icon(icon, null, tint = accent, modifier = Modifier.size(20.dp))
                }
            }
            Spacer(Modifier.weight(1f))
            Text(title, color = HomeInk, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Text(subtitle, color = HomeMuted, fontSize = 11.sp)
        }
    }
}

@Composable
private fun HomeEditorialCard(
    eyebrow: String,
    title: String,
    subtitle: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    onClick: (() -> Unit)?,
    footnote: String
) {
    val interactionSource = remember { MutableInteractionSource() }
    Card(
        modifier = if (onClick != null) Modifier.fillMaxWidth()
            .liquidPressFeedback(interactionSource)
            .clickable(interactionSource = interactionSource, indication = null, onClick = onClick)
            else Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = HomePanel)
    ) {
        Row(Modifier.fillMaxWidth().padding(15.dp), verticalAlignment = Alignment.Top) {
            Surface(color = HomePanelAlt, shape = RoundedCornerShape(12.dp), modifier = Modifier.size(42.dp)) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(icon, null, tint = HomeBlue, modifier = Modifier.size(22.dp))
                }
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Text(eyebrow, color = HomeBlue, fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.55.sp)
                Text(title, color = HomeInk, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, lineHeight = 19.sp)
                Text(subtitle, color = HomeMuted, fontSize = 11.sp, lineHeight = 16.sp)
                Text(footnote, color = if (onClick != null) HomeBlue else HomeMuted, fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.4.sp)
            }
            if (onClick != null) {
                Icon(Icons.Default.ChevronRight, null, tint = HomeMuted, modifier = Modifier.padding(start = 4.dp).size(19.dp))
            }
        }
    }
}

/**
 * Uses Android's cross-window blur to sample the real app content behind the dock.
 * If the system disables cross-window blur, the existing glass surface remains
 * readable and functional without blur.
 */
private sealed interface DockMotionCommand {
    data class DragTo(val centerX: Float) : DockMotionCommand
    data class Release(
        val releaseCenterX: Float,
        val dragged: Boolean,
        val targetCenterX: Float
    ) : DockMotionCommand
    data class Cancel(val targetCenterX: Float) : DockMotionCommand
}

private data class LiquidDockGeometry(val slotWidthPx:Float,val widthPx:Float,val heightPx:Float,val centerX:Float,val centerY:Float){
 val topLeft get()=Offset(centerX-widthPx/2f,centerY-heightPx/2f)
 val cornerRadius get()=CornerRadius(heightPx/2f,heightPx/2f)
 val size get()=androidx.compose.ui.geometry.Size(widthPx,heightPx)
}
private fun calculateLiquidDockGeometry(dockWidthPx:Float,rowWidthPx:Float,dockHeightPx:Float,requestedBaseHeightPx:Float,horizontalInsetPx:Float,requestedCenterX:Float,progress:Float,velocityX:Float):LiquidDockGeometry{
 val g=LiquidDockGeometryEngine.calculate(dockWidthPx,rowWidthPx,dockHeightPx,requestedCenterX,progress,velocityX,horizontalInsetPx,requestedBaseHeightPx)
 return LiquidDockGeometry(g.slotWidthPx,g.widthPx,g.heightPx,g.centerX,g.centerY)
}
@Composable
fun MedVaultBottomBarHost(
    selected: String,
    compact: Boolean = false,
    onHome: () -> Unit,
    onVideos: () -> Unit,
    onQBank: () -> Unit,
    onOffline: () -> Unit
) {
    val context = LocalContext.current
    val density = androidx.compose.ui.platform.LocalDensity.current
    val backdropBlurEnabled = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
        context.getSystemService(WindowManager::class.java)?.isCrossWindowBlurEnabled == true
    val dockHeight = 64.dp
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val windowHeightPx = with(density) { (dockHeight + 12.dp + bottomInset).roundToPx() }

    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        Dialog(
            onDismissRequest = {},
            properties = DialogProperties(
                dismissOnBackPress = false,
                dismissOnClickOutside = false,
                usePlatformDefaultWidth = false,
                decorFitsSystemWindows = false
            )
        ) {
            val dialogWindow = (LocalView.current.parent as? DialogWindowProvider)?.window
            SideEffect {
                dialogWindow?.let { window ->
                    window.setBackgroundDrawable(ColorDrawable(android.graphics.Color.TRANSPARENT))
                    window.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL)
                    window.addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE)

                    if (backdropBlurEnabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_BLUR_BEHIND)
                        window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                        window.setBackgroundBlurRadius(with(density) { 24.dp.roundToPx() })
                        window.setDimAmount(0.10f)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_BLUR_BEHIND)
                        window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                        window.setBackgroundBlurRadius(0)
                        window.setDimAmount(0f)
                    }

                    window.attributes = window.attributes.apply {
                        gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                        width = WindowManager.LayoutParams.MATCH_PARENT
                        height = windowHeightPx
                        dimAmount = if (backdropBlurEnabled) 0.10f else 0f
                    }
                }
            }

            Box(
                Modifier.fillMaxWidth().height(dockHeight + 12.dp + bottomInset),
                contentAlignment = Alignment.BottomCenter
            ) {
                MedVaultBottomBar(
                    selected = selected,
                    onHome = onHome,
                    onVideos = onVideos,
                    onQBank = onQBank,
                    onOffline = onOffline,
                    compact = compact,
                    backdropBlurEnabled = backdropBlurEnabled
                )
            }
        }
    } else {
        MedVaultBottomBar(
            selected = selected,
            onHome = onHome,
            onVideos = onVideos,
            onQBank = onQBank,
            onOffline = onOffline,
            compact = compact,
            backdropBlurEnabled = backdropBlurEnabled
        )
    }
}

@Composable
fun MedVaultBottomBar(
    selected: String,
    onHome: () -> Unit,
    onVideos: () -> Unit,
    onQBank: () -> Unit,
    onOffline: () -> Unit,
    compact: Boolean = false,
    backdropBlurEnabled: Boolean = false
) {
    val items = remember {
        listOf(
            Triple("home", "Home", Icons.Default.Home),
            Triple("videos", "Lectures", Icons.Default.PlayCircle),
            Triple("qbank", "QBank", Icons.Default.MenuBook),
            Triple("offline", "Offline", Icons.Default.Download)
        )
    }
    val actions = listOf(onHome, onVideos, onQBank, onOffline)
    val selectedIndex = items.indexOfFirst { it.first == selected }.coerceAtLeast(0)
    val haptics = rememberMedVaultHaptics()
    val reducedMotion = rememberReducedMotion()
    val density = androidx.compose.ui.platform.LocalDensity.current
    val scope = rememberCoroutineScope()

    val dockHeightDp = if (compact) 52.dp else 64.dp
    val restingPillHeightDp = if (compact) 40.dp else 48.dp
    val horizontalInsetPx = with(density) { 5.dp.toPx() }
    val dockShape = RoundedCornerShape(32.dp)

    var dockWidthPx by remember { mutableFloatStateOf(0f) }
    var isDragging by remember { mutableStateOf(false) }
    var liveHoverIndex by remember { mutableIntStateOf(selectedIndex) }
    val pillCenterX = remember { Animatable(0f) }
    val lensProgress = remember { Animatable(0f) }
    val dragVelocityNorm = remember { Animatable(0f) }

    LaunchedEffect(selectedIndex, dockWidthPx, isDragging) {
        if (dockWidthPx <= 0f || isDragging) return@LaunchedEffect
        val contentWidth = (dockWidthPx - horizontalInsetPx * 2f).coerceAtLeast(1f)
        val slot = contentWidth / items.size
        val targetCenter = horizontalInsetPx + slot * (selectedIndex + 0.5f)
        liveHoverIndex = selectedIndex
        if (pillCenterX.value == 0f || reducedMotion) {
            pillCenterX.snapTo(targetCenter)
        } else {
            pillCenterX.animateTo(targetCenter, MedVaultMotion.SnappySpring)
        }
    }

    Box(
        Modifier.fillMaxWidth().navigationBarsPadding()
            .padding(start = 16.dp, end = 16.dp, bottom = 12.dp)
            .height(dockHeightDp),
        contentAlignment = Alignment.Center
    ) {
        BoxWithConstraints(
            Modifier.fillMaxSize()
                .onSizeChanged { dockWidthPx = it.width.toFloat() }
                .shadow(
                    12.dp, dockShape, clip = false,
                    ambientColor = Color.Black.copy(alpha = 0.45f),
                    spotColor = Color.Black.copy(alpha = 0.45f)
                )
                .clip(dockShape)
                .background(if (backdropBlurEnabled) Color(0xCC1C1C1E) else Color(0xF01C1C1E))
                .border(
                    1.dp,
                    Brush.linearGradient(
                        colorStops = arrayOf(
                            0.0f to Color.White.copy(alpha = 0.28f),
                            0.5f to Color.White.copy(alpha = 0.08f),
                            1.0f to Color.White.copy(alpha = 0.16f)
                        ),
                        start = Offset.Zero,
                        end = Offset(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY)
                    ),
                    dockShape
                )
                .pointerInput(items.size, selectedIndex, reducedMotion) {
                    val velocityTracker = VelocityTracker()
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val width = size.width.toFloat().coerceAtLeast(1f)
                        val contentW = (width - horizontalInsetPx * 2f).coerceAtLeast(1f)
                        val slot = contentW / items.size
                        velocityTracker.resetTracking()
                        velocityTracker.addPosition(down.uptimeMillis, down.position)
                        var dragged = false
                        var startX = down.position.x
                        var lastIndex = ((down.position.x - horizontalInsetPx) / slot).toInt().coerceIn(0, items.lastIndex)

                        isDragging = true
                        if (!reducedMotion) {
                            scope.launch { lensProgress.animateTo(1f, MedVaultMotion.SnappySpring) }
                        }

                        var pointerId = down.id
                        while (true) {
                            val event = awaitPointerEvent()
                            val change = event.changes.firstOrNull { it.id == pointerId } ?: break
                            if (!change.pressed) {
                                break
                            }
                            velocityTracker.addPosition(change.uptimeMillis, change.position)
                            val dx = kotlin.math.abs(change.position.x - startX)
                            if (dx > 6f) dragged = true
                            val clampedCenter = change.position.x.coerceIn(
                                horizontalInsetPx + slot * 0.5f,
                                width - horizontalInsetPx - slot * 0.5f
                            )
                            scope.launch { pillCenterX.snapTo(clampedCenter) }
                            val rawVx = velocityTracker.calculateVelocity().x
                            val normVx = (rawVx / 2200f).coerceIn(-1f, 1f)
                            if (!reducedMotion) {
                                scope.launch { dragVelocityNorm.snapTo(normVx) }
                            }
                            val idx = ((clampedCenter - horizontalInsetPx) / slot).toInt().coerceIn(0, items.lastIndex)
                            if (idx != lastIndex) {
                                lastIndex = idx
                                liveHoverIndex = idx
                                haptics(MedVaultHaptics.Kind.SELECTION)
                            }
                            if (dragged) change.consume()
                        }

                        isDragging = false
                        val targetIdx = lastIndex.coerceIn(0, items.lastIndex)
                        val targetCenter = horizontalInsetPx + slot * (targetIdx + 0.5f)
                        if (targetIdx != selectedIndex || !dragged) {
                            haptics(MedVaultHaptics.Kind.SELECTION)
                            actions[targetIdx]()
                        }
                        scope.launch {
                            if (reducedMotion) {
                                pillCenterX.snapTo(targetCenter)
                                lensProgress.snapTo(0f)
                                dragVelocityNorm.snapTo(0f)
                            } else {
                                launch { pillCenterX.animateTo(targetCenter, MedVaultMotion.SnappySpring) }
                                launch { lensProgress.animateTo(0f, MedVaultMotion.FluidSpring) }
                                launch { dragVelocityNorm.animateTo(0f, MedVaultMotion.SnappySpring) }
                            }
                        }
                    }
                }
        ) {
            val dockHeightPx = with(density) { dockHeightDp.toPx() }
            val restingHeightPx = with(density) { restingPillHeightDp.toPx() }
            val contentWidthPx = (dockWidthPx - horizontalInsetPx * 2f).coerceAtLeast(1f)
            val geometry = LiquidDockGeometryEngine.calculate(
                dockWidthPx = dockWidthPx.coerceAtLeast(1f),
                contentWidthPx = contentWidthPx,
                dockHeightPx = dockHeightPx,
                requestedCenterX = if (pillCenterX.value > 0f) pillCenterX.value else horizontalInsetPx + contentWidthPx / items.size * (selectedIndex + 0.5f),
                progress = lensProgress.value,
                velocityX = dragVelocityNorm.value,
                horizontalInsetPx = horizontalInsetPx,
                restingHeightPx = restingHeightPx
            )
            val pillWidthDp = with(density) { geometry.widthPx.toDp() }
            val pillHeightDp = with(density) { geometry.heightPx.coerceAtMost(dockHeightPx - 8f).toDp() }
            val pillLeftPx = geometry.centerX - geometry.widthPx / 2f
            val pillTopPx = (dockHeightPx - with(density) { pillHeightDp.toPx() }) / 2f

            Box(
                Modifier
                    .graphicsLayer {
                        translationX = pillLeftPx
                        translationY = pillTopPx
                    }
                    .width(pillWidthDp)
                    .height(pillHeightDp)
                    .clip(CircleShape)
                    .background(
                        Brush.verticalGradient(
                            listOf(
                                Color.White.copy(alpha = if (isDragging) 0.22f else 0.16f),
                                Color.White.copy(alpha = if (isDragging) 0.12f else 0.10f)
                            )
                        )
                    )
                    .border(
                        0.8.dp,
                        Brush.linearGradient(
                            listOf(
                                Color.White.copy(alpha = if (isDragging) 0.42f else 0.24f),
                                Color.White.copy(alpha = 0.08f)
                            )
                        ),
                        CircleShape
                    )
            )
            Row(Modifier.fillMaxSize().padding(horizontal = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                items.forEachIndexed { index, item ->
                    val active = (if (isDragging) liveHoverIndex else selectedIndex) == index
                    val iconScale by animateFloatAsState(
                        targetValue = if (active && !reducedMotion) 1.12f else 1f,
                        animationSpec = MedVaultMotion.specOrSnap(reducedMotion, MedVaultMotion.BouncySpring),
                        label = "dock_icon_bounce"
                    )
                    Column(
                        Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .semantics(mergeDescendants = true) {
                                role = Role.Tab
                                semanticsSelected = active
                            },
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center
                    ) {
                        Icon(
                            item.third,
                            item.second,
                            tint = if (active) Color.White else Color(0xFF8E8E93),
                            modifier = Modifier
                                .size(22.dp)
                                .graphicsLayer {
                                    scaleX = iconScale
                                    scaleY = iconScale
                                }
                        )
                        if (!compact) {
                            Spacer(Modifier.height(2.dp))
                            Text(
                                item.second,
                                color = if (active) Color.White else Color(0xFF8E8E93),
                                fontSize = 10.sp,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                maxLines = 1
                            )
                        }
                    }
                }
            }
        }
    }
}
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun MedVaultOfflineScreen(
    downloadedLectures: List<DownloadedLecture>,
    activeDownloads: List<ActiveDownload> = emptyList(),
    onCancelActiveDownload: (ActiveDownload) -> Unit = {},
    onPauseResumeActiveDownload: (ActiveDownload) -> Unit = {},
    onOpenPdf: (File, String) -> Unit,
    onPlayOffline: (DownloadedLecture) -> Unit,
    onBack: () -> Unit,
    onDeleteOffline: (DownloadedLecture) -> Unit,
    watchRecords: List<WatchRecord> = emptyList(),
    onRetryActiveDownload: (ActiveDownload) -> Unit = onPauseResumeActiveDownload,
    onLocalImportChanged: () -> Unit = {}
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()
    val toast = LocalLiquidToast.current
    val haptics = rememberMedVaultHaptics()
    var pendingDelete by remember { mutableStateOf(false) }
    var pendingClearWatched by remember { mutableStateOf(false) }
    var pdfs by remember { mutableStateOf(TelegramPdfStore.downloaded(context)) }
    LaunchedEffect(activeDownloads) {
        pdfs = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            TelegramPdfStore.downloaded(context)
        }
    }

    val localImportLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            scope.launch(kotlinx.coroutines.Dispatchers.IO) {
                val result = runCatching {
                    val resolver = context.contentResolver
                    val mime = resolver.getType(uri).orEmpty()
                    val rawName = uri.lastPathSegment?.substringAfterLast('/')?.replace(Regex("[\\\\/:*?\"<>|]"), "_") ?: "local_file"
                    val isPdf = mime.contains("pdf", true) || rawName.endsWith(".pdf", true)
                    if (isPdf) {
                        val dir = File(context.filesDir, "study-pdfs/local").apply { mkdirs() }
                        val fileName = if (rawName.endsWith(".pdf", true)) rawName else "$rawName.pdf"
                        val target = File(dir, "${System.currentTimeMillis()}_$fileName")
                        resolver.openInputStream(uri)?.use { input -> target.outputStream().use { output -> input.copyTo(output) } }
                            ?: throw IllegalStateException("Unable to read selected file.")
                        true to TelegramPdfStore.downloaded(context)
                    } else {
                        val dir = File(context.filesDir, "downloads").apply { mkdirs() }
                        val target = File(dir, "local_${System.currentTimeMillis()}_$rawName")
                        resolver.openInputStream(uri)?.use { input -> target.outputStream().use { output -> input.copyTo(output) } }
                            ?: throw IllegalStateException("Unable to read selected file.")
                        val rec = DownloadedLecture(
                            fileId = "local:${target.name}",
                            name = rawName.substringBeforeLast('.').ifBlank { "Local video" },
                            localPath = target.absolutePath,
                            downloadId = 0L,
                            downloadedAt = System.currentTimeMillis(),
                            accountId = "local",
                            source = "local",
                            mimeType = mime.ifBlank { "video/mp4" }
                        )
                        DownloadStore.save(context, rec)
                        false to null
                    }
                }
                kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) {
                    result.onSuccess { (isPdf, updatedPdfs) ->
                        if (isPdf && updatedPdfs != null) {
                            pdfs = updatedPdfs
                            toast.show("Imported PDF to Offline Vault", LiquidToastKind.SUCCESS)
                        } else {
                            onLocalImportChanged()
                            toast.show("Imported video to Offline Vault", LiquidToastKind.SUCCESS)
                        }
                        haptics(MedVaultHaptics.Kind.SUCCESS)
                    }.onFailure {
                        toast.show("Import failed: ${it.message}", LiquidToastKind.WARNING)
                    }
                }
            }
        }
    }

    val completedIds = remember(watchRecords) {
        watchRecords.filter { it.completed }.map { it.fileId }.toSet()
    }
    val watchedDownloads = remember(downloadedLectures, completedIds) {
        downloadedLectures.filter { it.fileId in completedIds }
    }

    var selectionMode by remember { mutableStateOf(false) }
    var selectedItems by remember { mutableStateOf<Set<String>>(emptySet()) }
    androidx.activity.compose.BackHandler(enabled = selectionMode) {
        selectionMode = false
        selectedItems = emptySet()
    }
    val allKeys = remember(downloadedLectures, pdfs) {
        downloadedLectures.map { "v:${it.fileId}:${it.accountId}" } + pdfs.map { "p:${it.absolutePath}" }
    }
    val selectedCount = selectedItems.size
    val storageStats by produceState(initialValue = Triple(1L, 0L, 0L to 0L), context, downloadedLectures, pdfs) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            val stat = android.os.StatFs(context.filesDir.path)
            val totalDev = stat.totalBytes.coerceAtLeast(1L)
            val availDev = stat.availableBytes.coerceAtLeast(0L)
            val vBytes = downloadedLectures.sumOf { File(it.localPath).length() }
            val pBytes = pdfs.sumOf { it.length() }
            Triple(totalDev, availDev, vBytes to pBytes)
        }
    }
    val totalDeviceBytes = storageStats.first
    val availableDeviceBytes = storageStats.second
    val usedDeviceFraction = ((totalDeviceBytes - availableDeviceBytes).toFloat() / totalDeviceBytes.toFloat()).coerceIn(0f, 1f)
    fun sizeLabel(bytes: Long): String = when {
        bytes >= 1024L * 1024L * 1024L -> String.format(java.util.Locale.US, "%.1f GB", bytes / (1024.0 * 1024.0 * 1024.0))
        bytes >= 1024L * 1024L -> String.format(java.util.Locale.US, "%.0f MB", bytes / (1024.0 * 1024.0))
        else -> "${(bytes / 1024L).coerceAtLeast(0L)} KB"
    }
    fun toggleSelection(key: String) {
        selectedItems = if (key in selectedItems) selectedItems - key else selectedItems + key
    }
    val videoBytes = storageStats.third.first
    val pdfBytes = storageStats.third.second
    val totalBytes = videoBytes + pdfBytes
    val storageFraction = (totalBytes.toFloat() / totalDeviceBytes.toFloat()).coerceIn(0f, 1f)
    val offlineListState = rememberLazyListState()
    val offlineThreshold = with(androidx.compose.ui.platform.LocalDensity.current) { 44.dp.roundToPx() }
    val offlineCollapsed by remember {
        derivedStateOf { offlineListState.firstVisibleItemIndex > 0 || offlineListState.firstVisibleItemScrollOffset > offlineThreshold }
    }
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout))) {
        IosLargeTitleHeader(
            title = if (selectionMode) "$selectedCount selected" else "Downloads",
            collapsed = offlineCollapsed,
            leading = { IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, "Back", tint = ShellInk) } },
            trailing = {
                TextButton(onClick = { localImportLauncher.launch(arrayOf("application/pdf", "video/*")) }) {
                    Text("Import", color = Color(0xFF62D7C8))
                }
                TextButton(onClick = { selectionMode = !selectionMode; selectedItems = emptySet() }) {
                    Text(if (selectionMode) "Cancel" else "Select", color = ShellBlue)
                }
            }
        )
        if (selectionMode) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = { selectedItems = if (selectedItems.size == allKeys.size) emptySet() else allKeys.toSet() }) {
                    Text(if (selectedItems.size == allKeys.size) "Deselect all" else "Select all", color = ShellBlue)
                }
                Spacer(Modifier.weight(1f))
                TextButton(enabled = selectedCount > 0, onClick = { pendingDelete = true }) {
                    Icon(Icons.Default.DeleteOutline, null, tint = if (selectedCount > 0) Color(0xFFFF8A80) else ShellMuted)
                    Spacer(Modifier.width(4.dp))
                    Text("Delete", color = if (selectedCount > 0) Color(0xFFFF8A80) else ShellMuted)
                }
            }
        }
        Card(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 8.dp).liquidPanel(Color(0xFFB18CFF), 26.dp),
            colors = CardDefaults.cardColors(containerColor = Color.Transparent),
            shape = RoundedCornerShape(26.dp),
            border = null
        ) {
            Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Downloaded storage", color = ShellMuted, fontSize = 13.sp, modifier = Modifier.weight(1f))
                    Text(sizeLabel(totalBytes), color = Color(0xFFF4C34F), fontSize = 16.sp, fontWeight = FontWeight.Bold)
                }
                Box(Modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(50)).background(Color.White.copy(alpha = 0.10f))) {
                    Box(Modifier.fillMaxWidth(storageFraction).fillMaxHeight().background(Color(0xFFB477F5)))
                }
                Row(horizontalArrangement = Arrangement.spacedBy(18.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text("● Videos  ${sizeLabel(videoBytes)}", color = Color(0xFFB477F5), fontSize = 11.sp)
                    Text("● PDFs  ${sizeLabel(pdfBytes)}", color = Color(0xFFFF5470), fontSize = 11.sp)
                    if (watchedDownloads.isNotEmpty()) {
                        Spacer(Modifier.weight(1f))
                        TextButton(
                            onClick = { pendingClearWatched = true },
                            contentPadding = PaddingValues(horizontal = 6.dp, vertical = 0.dp)
                        ) {
                            Text("Clear watched (${watchedDownloads.size})", color = Color(0xFFFF8A80), fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
                Spacer(Modifier.height(2.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Device storage", color = ShellMuted, fontSize = 11.sp, modifier = Modifier.weight(1f))
                    Text("${sizeLabel(availableDeviceBytes)} free of ${sizeLabel(totalDeviceBytes)}", color = ShellInk, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                }
                Box(Modifier.fillMaxWidth().height(5.dp).clip(RoundedCornerShape(50)).background(Color.White.copy(alpha = 0.10f))) {
                    Box(Modifier.fillMaxWidth(usedDeviceFraction).fillMaxHeight().background(Color(0xFF78AFFF)))
                }
            }
        }
        LazyColumn(
            state = offlineListState,
            modifier = Modifier.weight(1f).fillMaxWidth(),
            contentPadding = PaddingValues(start = 16.dp, top = 8.dp, end = 16.dp, bottom = 104.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            val liveDownloads = activeDownloads.filter {
                it.status == DownloadStatus.DOWNLOADING || it.status == DownloadStatus.PAUSED || it.status == DownloadStatus.FAILED
            }
            if (liveDownloads.isNotEmpty()) {
                item { Text("DOWNLOAD QUEUE", color = ShellBlue, fontSize = 11.sp, fontWeight = FontWeight.Bold) }
                items(liveDownloads, key = { it.fileId }) { download ->
                    val failed = download.status == DownloadStatus.FAILED
                    Row(Modifier.fillMaxWidth().liquidPanel(if (failed) Color(0xFFFF6B6B) else ShellBlue, 18.dp).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                            Text(download.title, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(download.subtitle, color = ShellMuted, fontSize = 12.sp)
                            if (!failed) {
                                Box(Modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.12f))) {
                                    Box(Modifier.fillMaxWidth(download.progress.coerceIn(0f, 1f)).fillMaxHeight().background(Color(0xFF0A84FF), CircleShape))
                                }
                            }
                            val percentText = (download.progress * 100).toInt()
                            Text(
                                when (download.status) {
                                    DownloadStatus.FAILED -> "Failed · Tap retry"
                                    DownloadStatus.PAUSED -> "Paused • $percentText% • ${sizeLabel(download.downloadedBytes)} / ${sizeLabel(download.totalBytes)}"
                                    else -> "$percentText% • ${sizeLabel(download.downloadedBytes)} / ${sizeLabel(download.totalBytes)}"
                                },
                                color = when (download.status) {
                                    DownloadStatus.FAILED -> Color(0xFFFF8A80)
                                    DownloadStatus.PAUSED -> Color(0xFFFFC66D)
                                    else -> Color(0xFF38BDF8)
                                },
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium
                            )
                        }
                        Spacer(Modifier.width(8.dp))
                        Surface(
                            Modifier.size(32.dp).clickable {
                                if (failed) onRetryActiveDownload(download) else onPauseResumeActiveDownload(download)
                            },
                            color = Color.White.copy(alpha = 0.10f),
                            shape = CircleShape
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                Icon(
                                    when (download.status) {
                                        DownloadStatus.FAILED -> Icons.Default.Refresh
                                        DownloadStatus.PAUSED -> Icons.Default.PlayArrow
                                        else -> Icons.Default.Pause
                                    },
                                    when (download.status) {
                                        DownloadStatus.FAILED -> "Retry download"
                                        DownloadStatus.PAUSED -> "Resume download"
                                        else -> "Pause download"
                                    },
                                    tint = Color.White,
                                    modifier = Modifier.size(17.dp)
                                )
                            }
                        }
                        Spacer(Modifier.width(8.dp))
                        Surface(Modifier.size(32.dp).clickable { onCancelActiveDownload(download) }, color = Color.White.copy(alpha = 0.10f), shape = CircleShape) {
                            Box(contentAlignment = Alignment.Center) { Text("×", color = Color.White, fontSize = 20.sp) }
                        }
                    }
                }
            }
            if (downloadedLectures.isNotEmpty()) {
                item { Text("DOWNLOADED VIDEOS", color = ShellMuted, fontSize = 11.sp, fontWeight = FontWeight.Bold) }
            }
            items(downloadedLectures, key = { it.fileId }) { lecture ->
                val isWatched = lecture.fileId in completedIds
                Card(Modifier.fillMaxWidth().liquidGlassCard(16.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                    border = null) {
                    val key = "v:${lecture.fileId}:${lecture.accountId}"
                    Row(Modifier.fillMaxWidth().padding(start = 13.dp, end = 5.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(if (isWatched) Icons.Default.CheckCircle else Icons.Default.PlayCircle, null, tint = if (isWatched) Color(0xFF62D7C8) else ShellBlue)
                        Spacer(Modifier.width(10.dp))
                        Column(Modifier.weight(1f).medVaultClickable {
                            if (selectionMode) toggleSelection(key) else onPlayOffline(lecture)
                        }.padding(vertical = 5.dp)) {
                            Text(lecture.name, color = ShellInk, maxLines = 2, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium)
                            Text(
                                "${sizeLabel(File(lecture.localPath).length())} · ${if (lecture.source == "local") "On-device" else "Offline ready"}${if (isWatched) " · Watched" else ""}",
                                color = if (isWatched) Color(0xFF62D7C8) else ShellMuted,
                                fontSize = 10.sp
                            )
                        }
                        if (selectionMode) {
                            Checkbox(checked = key in selectedItems, onCheckedChange = { toggleSelection(key) })
                        } else {
                            IconButton(onClick = { selectedItems = setOf(key); pendingDelete = true }) {
                                Icon(Icons.Default.DeleteOutline, contentDescription = "Delete offline copy", tint = ShellMuted)
                            }
                        }
                    }
                }
            }
            if (pdfs.isNotEmpty()) {
                item { Spacer(Modifier.height(8.dp)); Text("DOWNLOADED PDFs", color = ShellMuted, fontSize = 11.sp, fontWeight = FontWeight.Bold) }
            }
            items(pdfs, key = { it.absolutePath }) { file ->
                val pdfTitle = remember(file.absolutePath) { TelegramPdfStore.displayTitle(context, file) }
                Card(Modifier.fillMaxWidth().liquidGlassCard(16.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent)) {
                    val key = "p:${file.absolutePath}"
                    Row(Modifier.fillMaxWidth().padding(start = 13.dp, end = 5.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.PictureAsPdf, null, tint = Color(0xFFE45E5E))
                        Spacer(Modifier.width(10.dp))
                        Column(Modifier.weight(1f).medVaultClickable {
                            if (selectionMode) toggleSelection(key) else onOpenPdf(file, pdfTitle)
                        }.padding(vertical = 7.dp)) {
                            Text(pdfTitle, color = ShellInk, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text("${sizeLabel(file.length())} · Available offline", color = Color(0xFF62D7C8), fontSize = 11.sp)
                        }
                        if (selectionMode) {
                            Checkbox(checked = key in selectedItems, onCheckedChange = { toggleSelection(key) })
                        } else {
                            IconButton(onClick = { selectedItems = setOf(key); pendingDelete = true }) {
                                Icon(Icons.Default.DeleteOutline, contentDescription = "Delete PDF", tint = ShellMuted)
                            }
                        }
                    }
                }
            }
            if (downloadedLectures.isEmpty() && pdfs.isEmpty() && liveDownloads.isEmpty()) {
                item { Text("Nothing downloaded yet. Download lectures/PDFs or tap Import to add local files.", color = ShellMuted, modifier = Modifier.padding(vertical = 20.dp)) }
            }
        }
    }

    if (pendingClearWatched) {
        AlertDialog(
            onDismissRequest = { pendingClearWatched = false },
            containerColor = Color(0xF51A2033),
            title = { Text("Clear ${watchedDownloads.size} watched downloads?", color = ShellInk) },
            text = { Text("Only offline files on this device are removed. Watch history and timestamps stay saved.", color = ShellMuted) },
            confirmButton = {
                TextButton(onClick = {
                    watchedDownloads.forEach(onDeleteOffline)
                    pendingClearWatched = false
                    haptics(MedVaultHaptics.Kind.SUCCESS)
                    toast.show("Cleared ${watchedDownloads.size} watched downloads", LiquidToastKind.SUCCESS)
                }) { Text("Clear", color = Color(0xFFFF8A80)) }
            },
            dismissButton = {
                TextButton(onClick = { pendingClearWatched = false }) { Text("Cancel", color = ShellBlue) }
            }
        )
    }

    if (pendingDelete) {
        AlertDialog(
            onDismissRequest = { pendingDelete = false; selectedItems = emptySet() },
            containerColor = Color(0xF51A2033),
            title = { Text("Delete ${selectedItems.size} selected items?", color = ShellInk) },
            confirmButton = {
                TextButton(onClick = {
                    downloadedLectures.filter { "v:${it.fileId}:${it.accountId}" in selectedItems }.forEach(onDeleteOffline)
                    pdfs.filter { "p:${it.absolutePath}" in selectedItems }.forEach { it.delete() }
                    pdfs = TelegramPdfStore.downloaded(context)
                    selectedItems = emptySet()
                    selectionMode = false
                    pendingDelete = false
                    haptics(MedVaultHaptics.Kind.WARNING)
                }) { Text("Delete", color = Color(0xFFFF8A80)) }
            },
            dismissButton = {
                TextButton(onClick = { pendingDelete = false; selectedItems = emptySet() }) {
                    Text("Cancel", color = ShellBlue)
                }
            }
        )
    }
}


@Composable
fun MedVaultSettingsScreen(onBack: () -> Unit, onStudySources: () -> Unit, onConnectAccount: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val toast = LocalLiquidToast.current
    val haptics = rememberMedVaultHaptics()
    val scope = rememberCoroutineScope()
    val prefs = remember { context.getSharedPreferences("medvault_profile", android.content.Context.MODE_PRIVATE) }
    var displayName by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(prefs.getString("display_name", "Aftab Khan") ?: "Aftab Khan") }
    var photoUri by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(prefs.getString("profile_photo_uri", null)) }
    val profilePhotoPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            runCatching { context.contentResolver.takePersistableUriPermission(uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            photoUri = uri.toString()
            prefs.edit().putString("profile_photo_uri", photoUri).apply()
        }
    }
    var backupBusy by remember { mutableStateOf(false) }
    val exportBackupLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("application/json")
    ) { uri ->
        if (uri != null) {
            backupBusy = true
            scope.launch {
                val res = MedVaultBackupManager.exportToUri(context, uri)
                backupBusy = false
                res.onSuccess {
                    haptics(MedVaultHaptics.Kind.SUCCESS)
                    toast.show(it, LiquidToastKind.SUCCESS)
                }.onFailure {
                    haptics(MedVaultHaptics.Kind.ERROR)
                    toast.show("Export failed: ${it.message}", LiquidToastKind.WARNING)
                }
            }
        }
    }
    val importBackupLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri ->
        if (uri != null) {
            backupBusy = true
            scope.launch {
                val res = MedVaultBackupManager.importFromUri(context, uri)
                backupBusy = false
                res.onSuccess {
                    displayName = prefs.getString("display_name", displayName) ?: displayName
                    haptics(MedVaultHaptics.Kind.SUCCESS)
                    toast.show(it, LiquidToastKind.SUCCESS)
                }.onFailure {
                    haptics(MedVaultHaptics.Kind.ERROR)
                    toast.show("Import failed: ${it.message}", LiquidToastKind.WARNING)
                }
            }
        }
    }
    var editing by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    var showAbout by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }

    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout)).verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(horizontal = 16.dp, vertical = 18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, "Back", tint = ShellInk) }
            Column {
                Text("ACCOUNT", color = ShellBlue, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.4.sp)
                Text("Profile & Settings", color = ShellInk, fontSize = 26.sp, fontWeight = FontWeight.Bold)
            }
        }
        Card(modifier = Modifier.fillMaxWidth().liquidGlassCard(22.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(22.dp), border = null) {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(
                        Modifier.size(58.dp).clip(CircleShape)
                            .clickable { profilePhotoPicker.launch(arrayOf("image/*")) },
                        contentAlignment = Alignment.Center
                    ) {
                        if (photoUri != null) {
                            AsyncImage(
                                model = android.net.Uri.parse(photoUri),
                                contentDescription = "Profile photo",
                                modifier = Modifier.fillMaxSize().clip(CircleShape),
                                contentScale = androidx.compose.ui.layout.ContentScale.Crop
                            )
                        } else {
                            Icon(Icons.Default.AccountCircle, null, tint = ShellBlue, modifier = Modifier.size(54.dp))
                        }
                        Box(
                            Modifier.align(Alignment.BottomEnd).size(20.dp)
                                .background(ShellBlue, CircleShape),
                            contentAlignment = Alignment.Center
                        ) {
                            Icon(Icons.Default.CameraAlt, "Change profile photo", tint = Color(0xFF071326), modifier = Modifier.size(12.dp))
                        }
                    }
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(displayName, color = ShellInk, fontWeight = FontWeight.Bold, fontSize = 18.sp)
                        Text("Medical student", color = ShellBlue, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    }
                    TextButton(onClick = { editing = !editing }) { Text(if (editing) "Close" else "Edit") }
                }
                if (editing) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton(onClick = { profilePhotoPicker.launch(arrayOf("image/*")) }) {
                            Text(if (photoUri == null) "Add photo" else "Change photo", color = ShellBlue)
                        }
                        if (photoUri != null) {
                            TextButton(onClick = {
                                runCatching { context.contentResolver.releasePersistableUriPermission(android.net.Uri.parse(photoUri), android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION) }
                                photoUri = null
                                prefs.edit().remove("profile_photo_uri").apply()
                            }) { Text("Remove", color = Color(0xFFFF8A80)) }
                        }
                    }
                    OutlinedTextField(
                        value = displayName,
                        onValueChange = { displayName = it },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text("Name") }
                    )
                    Button(onClick = {
                        prefs.edit().putString("display_name", displayName.trim().ifBlank { "Medical student" }).putString("profile_photo_uri", photoUri).apply()
                        haptics(MedVaultHaptics.Kind.SUCCESS)
                        toast.show("Profile saved", LiquidToastKind.SUCCESS)
                        editing = false
                    }) { Text("Save profile") }
                }
            }
        }
        Card(Modifier.fillMaxWidth().liquidPanel(ShellBlue, 22.dp).iosPressable(onClick = onConnectAccount), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(22.dp), border = null) {
            Row(Modifier.fillMaxWidth().padding(18.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.AccountBox, null, tint = ShellBlue, modifier = Modifier.size(26.dp))
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text("Content account", color = ShellInk, fontWeight = FontWeight.SemiBold)
                    Text("Connect or manage your study content account", color = ShellMuted, fontSize = 12.sp)
                }
                Icon(Icons.Default.ChevronRight, null, tint = ShellMuted)
            }
        }
        Card(Modifier.fillMaxWidth().liquidPanel(ShellBlue, 22.dp).iosPressable(onClick = onStudySources), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(22.dp), border = null) {
            Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.FolderOpen, null, tint = ShellBlue, modifier = Modifier.size(26.dp))
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text("Library sources", color = ShellInk, fontWeight = FontWeight.SemiBold)
                    Text("Configure video editions and Notes source group", color = ShellMuted, fontSize = 12.sp)
                }
                Icon(Icons.Default.ChevronRight, null, tint = ShellMuted)
            }
        }
        Card(Modifier.fillMaxWidth().liquidPanel(LiquidTeal, 22.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(22.dp), border = null) {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Save, null, tint = LiquidTeal, modifier = Modifier.size(24.dp))
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text("Local JSON Backup", color = ShellInk, fontWeight = FontWeight.SemiBold)
                        Text("Zero-cloud safety net for planner, timestamps, bookmarks, watch history, QBank stats & preferences", color = ShellMuted, fontSize = 11.sp)
                    }
                    if (backupBusy) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = LiquidTeal)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        enabled = !backupBusy,
                        onClick = { exportBackupLauncher.launch("medvault-backup-${java.time.LocalDate.now()}.json") },
                        modifier = Modifier.weight(1f),
                        colors = ButtonDefaults.buttonColors(containerColor = LiquidTeal.copy(alpha = 0.22f), contentColor = LiquidTeal)
                    ) { Text("Export JSON", fontSize = 12.sp, fontWeight = FontWeight.SemiBold) }
                    OutlinedButton(
                        enabled = !backupBusy,
                        onClick = { importBackupLauncher.launch(arrayOf("application/json", "*/*")) },
                        modifier = Modifier.weight(1f)
                    ) { Text("Import JSON", fontSize = 12.sp, color = Color.White) }
                }
            }
        }
        Card(Modifier.fillMaxWidth().liquidPanel(LiquidViolet, 22.dp).iosPressable { showAbout = !showAbout }, colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(22.dp), border = null) {
            Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Info, null, tint = ShellBlue, modifier = Modifier.size(25.dp))
                    Spacer(Modifier.width(12.dp))
                    Text("About MedVault", color = ShellInk, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                    Icon(if (showAbout) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null, tint = ShellMuted)
                }
                if (showAbout) {
                    Text("MedVault is a personal medical learning library for lectures, question banks, tests and revision.", color = ShellMuted, fontSize = 12.sp)
                    Text("Version 1.0", color = ShellMuted, fontSize = 11.sp)
                    Text("Developed by Aftab Khan", color = ShellBlue, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        Spacer(Modifier.height(80.dp))
    }
}


private data class MedVaultMcq(
    val id: Int,
    val subject: String,
    val question: String,
    val options: List<String>,
    val answerIndex: Int,
    val explanation: String
)

private val starterMcqs = listOf(
    MedVaultMcq(1, "Pharmacology", "A patient develops a persistent dry cough after starting enalapril. The most likely mediator is:", listOf("Angiotensin II", "Bradykinin", "Aldosterone", "Renin"), 1, "ACE degrades bradykinin. ACE inhibition increases bradykinin, which can cause cough."),
    MedVaultMcq(2, "Pathology", "Which marker combination is characteristic of classical Hodgkin lymphoma Reed–Sternberg cells?", listOf("CD3 and CD5", "CD15 and CD30", "CD10 and CD20", "CD34 and CD117"), 1, "Classical Reed–Sternberg cells typically express CD15 and CD30."),
    MedVaultMcq(3, "Microbiology", "India ink preparation is classically used to demonstrate the capsule of:", listOf("Candida albicans", "Cryptococcus neoformans", "Aspergillus fumigatus", "Histoplasma capsulatum"), 1, "India ink is a negative stain that demonstrates the prominent polysaccharide capsule of Cryptococcus."),
    MedVaultMcq(4, "Physiology", "The pacemaker potential of the SA node is primarily associated with:", listOf("Fast voltage-gated sodium current", "Funny current and calcium currents", "Chloride influx", "Potassium influx"), 1, "The funny current (If) and calcium currents contribute to spontaneous phase 4 depolarization."),
    MedVaultMcq(5, "Biochemistry", "The rate-limiting enzyme of cholesterol synthesis is:", listOf("HMG-CoA reductase", "HMG-CoA synthase", "Lecithin cholesterol acyltransferase", "Acetyl-CoA carboxylase"), 0, "HMG-CoA reductase converts HMG-CoA to mevalonate and is inhibited by statins."),
    MedVaultMcq(6, "Medicine", "A wide pulse pressure is classically associated with:", listOf("Aortic stenosis", "Aortic regurgitation", "Cardiac tamponade", "Mitral stenosis"), 1, "Aortic regurgitation increases systolic pressure and lowers diastolic pressure, widening pulse pressure."),
    MedVaultMcq(7, "Surgery", "The most common cause of small bowel obstruction in adults in developed settings is:", listOf("Adhesions", "Intussusception", "Volvulus", "Gallstone ileus"), 0, "Postoperative adhesions are the leading cause of small bowel obstruction in adults."),
    MedVaultMcq(8, "Obstetrics", "The most common site of ectopic pregnancy is:", listOf("Interstitial part", "Ampulla of fallopian tube", "Isthmus", "Ovary"), 1, "Most tubal ectopic pregnancies occur in the ampullary portion."),
    MedVaultMcq(9, "Pediatrics", "The most common cause of nephrotic syndrome in children is:", listOf("Focal segmental glomerulosclerosis", "Minimal change disease", "Membranous nephropathy", "IgA nephropathy"), 1, "Minimal change disease is the most common cause of nephrotic syndrome in children."),
    MedVaultMcq(10, "PSM", "The best measure of association in a cohort study is:", listOf("Odds ratio", "Relative risk", " attributable risk percent", "Prevalence ratio"), 1, "A cohort study directly measures incidence in exposed and unexposed groups, allowing calculation of relative risk.")
)

private val highYieldFacts = listOf(
    "Rifampicin can cause orange-red discoloration of urine, sweat and tears.",
    "The most common site of ectopic pregnancy is the ampulla of the fallopian tube.",
    "Classical Hodgkin lymphoma cells typically express CD15 and CD30.",
    "Cryptococcus neoformans has a polysaccharide capsule demonstrable by India ink.",
    "HMG-CoA reductase is the rate-limiting enzyme in cholesterol synthesis.",
    "ACE inhibitors may cause cough through increased bradykinin.",
    "Minimal change disease is the most common cause of nephrotic syndrome in children.",
    "Aortic regurgitation classically produces a wide pulse pressure."
)

internal fun spotlightMcqEntries(): List<Triple<Int, String, String>> =
    starterMcqs.mapIndexed { idx, mcq -> Triple(idx, mcq.subject, mcq.question) }

@Composable
fun MedVaultQuestionScreen(onBack: () -> Unit, dailyMode: Boolean) {
    val context = LocalContext.current
    val toast = LocalLiquidToast.current
    val haptics = rememberMedVaultHaptics()
    val scope = rememberCoroutineScope()
    val todaySeed = remember { java.time.LocalDate.now().toEpochDay().toInt() }
    var stats by remember { mutableStateOf(QBankStore.load(context)) }
    var selectedSubject by remember { mutableStateOf("All") }
    var poolMode by remember { mutableIntStateOf(0) } // 0 = All, 1 = Mistakes, 2 = Bookmarked
    var timedMode by remember { mutableStateOf(false) }
    var secondsLeft by remember { mutableIntStateOf(30) }

    val subjects = remember { listOf("All") + starterMcqs.map { it.subject }.distinct().sorted() }
    val filteredPool = remember(selectedSubject, poolMode, stats.mistakeIds, stats.bookmarkedIds, dailyMode) {
        if (dailyMode) {
            listOf(starterMcqs[Math.floorMod(todaySeed, starterMcqs.size)])
        } else {
            starterMcqs.filter { mcq ->
                val subjectOk = selectedSubject == "All" || mcq.subject == selectedSubject
                val poolOk = when (poolMode) {
                    1 -> mcq.id in stats.mistakeIds
                    2 -> mcq.id in stats.bookmarkedIds
                    else -> true
                }
                subjectOk && poolOk
            }
        }
    }

    var index by remember(filteredPool.size, selectedSubject, poolMode) { mutableIntStateOf(0) }
    val safeIndex = if (filteredPool.isEmpty()) 0 else index.coerceIn(0, filteredPool.lastIndex)
    val question = filteredPool.getOrNull(safeIndex)
    var selected by remember(question?.id) { mutableIntStateOf(-1) }
    var answered by remember(question?.id) { mutableStateOf(false) }
    var factIndex by remember { mutableIntStateOf(Math.floorMod(todaySeed, highYieldFacts.size)) }

    LaunchedEffect(timedMode, answered, question?.id) {
        if (timedMode && !answered && question != null) {
            secondsLeft = 30
            while (secondsLeft > 0 && !answered) {
                kotlinx.coroutines.delay(1000L)
                secondsLeft -= 1
            }
            if (secondsLeft == 0 && !answered) {
                answered = true
                val correct = selected == question.answerIndex
                stats = QBankStore.recordAttempt(context, question.id, correct, dailyMode)
                haptics(if (correct) MedVaultHaptics.Kind.SUCCESS else MedVaultHaptics.Kind.ERROR)
            }
        }
    }

    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout))) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, "Back", tint = ShellInk) }
            Column(Modifier.weight(1f)) {
                Text(if (dailyMode) "Daily Dose" else "QBank Practice", color = ShellInk, fontSize = 21.sp, fontWeight = FontWeight.Bold)
                Text(
                    if (dailyMode) "${stats.streak}d streak · ${stats.accuracyPercent}% accuracy"
                    else "${stats.totalAttempted} solved · ${stats.accuracyPercent}% accuracy",
                    color = ShellMuted,
                    fontSize = 11.sp
                )
            }
            if (!dailyMode) {
                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = if (timedMode) Color(0xFFFF9F0A).copy(alpha = 0.22f) else Color.White.copy(alpha = 0.08f),
                    modifier = Modifier.clickable { timedMode = !timedMode; haptics(MedVaultHaptics.Kind.SELECTION) }
                ) {
                    Text(
                        if (timedMode) "Timed" else "Tutor",
                        color = if (timedMode) Color(0xFFFF9F0A) else ShellInk,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp)
                    )
                }
            } else if (stats.dailyCompletedToday) {
                Text("✓ Done", color = Color(0xFF62D7C8), fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
        }

        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            if (!dailyMode) {
                LiquidGlassSegmentedTabs(
                    options = listOf("All", "Mistakes (${stats.mistakeIds.size})", "Saved (${stats.bookmarkedIds.size})"),
                    selectedIndex = poolMode,
                    onSelect = { poolMode = it },
                    height = 36.dp
                )
                LiquidGlassCategoryRail(
                    options = subjects.map { it to it },
                    selectedId = selectedSubject,
                    onSelect = { selectedSubject = it }
                )
            }

            if (question == null) {
                Card(Modifier.fillMaxWidth().liquidGlassCard(18.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(18.dp)) {
                    Column(Modifier.fillMaxWidth().padding(22.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            when (poolMode) {
                                1 -> "No mistakes saved yet"
                                2 -> "No bookmarked MCQs yet"
                                else -> "No questions match this filter"
                            },
                            color = ShellInk,
                            fontWeight = FontWeight.SemiBold
                        )
                        Text("Switch filters to continue practicing.", color = ShellMuted, fontSize = 12.sp)
                    }
                }
            } else {
                val isBookmarked = question.id in stats.bookmarkedIds
                Card(Modifier.fillMaxWidth().liquidGlassCard(20.dp, ShellBlue), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(20.dp)) {
                    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(question.subject.uppercase(), color = ShellBlue, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                            if (timedMode && !answered) {
                                Text(
                                    "${secondsLeft}s",
                                    color = if (secondsLeft <= 10) Color(0xFFFF8A80) else Color(0xFFFF9F0A),
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.Bold
                                )
                                Spacer(Modifier.width(8.dp))
                            }
                            Text("MCQ ${safeIndex + 1}/${filteredPool.size}", color = ShellMuted, fontSize = 11.sp)
                            IconButton(
                                onClick = {
                                    val added = QBankStore.toggleBookmark(context, question.id)
                                    stats = QBankStore.load(context)
                                    haptics(if (added) MedVaultHaptics.Kind.SUCCESS else MedVaultHaptics.Kind.SELECTION)
                                    toast.show(if (added) "Saved MCQ" else "Removed saved MCQ", LiquidToastKind.INFO)
                                },
                                modifier = Modifier.size(30.dp)
                            ) {
                                Icon(
                                    if (isBookmarked) Icons.Default.Bookmark else Icons.Default.BookmarkBorder,
                                    "Bookmark MCQ",
                                    tint = if (isBookmarked) Color(0xFF9BC4FF) else ShellMuted,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                        }
                        Text(question.question, color = ShellInk, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                        question.options.forEachIndexed { optionIndex, option ->
                            val isCorrect = answered && optionIndex == question.answerIndex
                            val isWrongSelection = answered && selected == optionIndex && optionIndex != question.answerIndex
                            Surface(
                                modifier = Modifier.fillMaxWidth().clickable(enabled = !answered) {
                                    selected = optionIndex
                                    haptics(MedVaultHaptics.Kind.SELECTION)
                                },
                                shape = RoundedCornerShape(12.dp),
                                color = when {
                                    isCorrect -> Color(0xFF173B31)
                                    isWrongSelection -> Color(0xFF422A31)
                                    selected == optionIndex -> HomePanelAlt
                                    else -> ShellBackground.copy(alpha = 0.72f)
                                },
                                border = androidx.compose.foundation.BorderStroke(
                                    1.dp,
                                    when {
                                        isCorrect -> Color(0xFF36A269)
                                        isWrongSelection -> Color(0xFFFF8F87)
                                        selected == optionIndex -> ShellBlue
                                        else -> HomeBorder
                                    }
                                )
                            ) {
                                Row(Modifier.fillMaxWidth().padding(13.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Text("${'A' + optionIndex}.", color = ShellMuted, fontWeight = FontWeight.Bold)
                                    Spacer(Modifier.width(10.dp))
                                    Text(option, color = ShellInk, modifier = Modifier.weight(1f), fontSize = 14.sp)
                                    if (isCorrect) Icon(Icons.Default.CheckCircle, null, tint = Color(0xFF6ED6A0))
                                    if (isWrongSelection) Icon(Icons.Default.Cancel, null, tint = Color(0xFFD85B55))
                                }
                            }
                        }
                        if (answered) {
                            val correct = selected == question.answerIndex
                            Text(
                                if (correct) "Correct" else "Incorrect · Correct answer: ${question.options[question.answerIndex]}",
                                color = if (correct) Color(0xFF26965C) else Color(0xFFD85B55),
                                fontWeight = FontWeight.Bold,
                                fontSize = 13.sp
                            )
                            Text(question.explanation, color = ShellMuted, fontSize = 13.sp)
                            if (!correct) {
                                OutlinedButton(
                                    onClick = {
                                        scope.launch {
                                            PlannerQuickAdd.addRevisionTask(
                                                context = context,
                                                title = "Revise MCQ: ${question.subject}",
                                                subjectName = question.subject,
                                                notes = question.question
                                            )
                                            haptics(MedVaultHaptics.Kind.SUCCESS)
                                            toast.show("Added wrong MCQ to Revision Planner", LiquidToastKind.SUCCESS)
                                        }
                                    },
                                    modifier = Modifier.fillMaxWidth()
                                ) {
                                    Icon(Icons.Default.AddTask, null, modifier = Modifier.size(16.dp), tint = Color(0xFFFF9F0A))
                                    Spacer(Modifier.width(6.dp))
                                    Text("Add to Revision Planner", color = Color(0xFFFF9F0A), fontSize = 12.sp)
                                }
                            }
                        } else {
                            Button(
                                onClick = {
                                    if (selected >= 0) {
                                        answered = true
                                        val correct = selected == question.answerIndex
                                        stats = QBankStore.recordAttempt(context, question.id, correct, dailyMode)
                                        haptics(if (correct) MedVaultHaptics.Kind.SUCCESS else MedVaultHaptics.Kind.ERROR)
                                    }
                                },
                                enabled = selected >= 0,
                                modifier = Modifier.fillMaxWidth()
                            ) { Text("Check answer") }
                        }
                        if (answered && !dailyMode && filteredPool.size > 1) {
                            OutlinedButton(
                                onClick = {
                                    index = (safeIndex + 1) % filteredPool.size
                                    selected = -1
                                    answered = false
                                },
                                modifier = Modifier.fillMaxWidth()
                            ) { Text("Next question") }
                        }
                    }
                }
            }
            Card(Modifier.fillMaxWidth().liquidGlassCard(18.dp, Color(0xFFBF5AF2)), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(18.dp)) {
                Column(Modifier.fillMaxWidth().padding(15.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("HIGH-YIELD FACT", color = ShellBlue, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    Text(highYieldFacts[factIndex], color = ShellInk, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    TextButton(onClick = { factIndex = (factIndex + 1) % highYieldFacts.size }, contentPadding = PaddingValues(0.dp)) { Text("Another fact") }
                }
            }
            Text("These are original practice questions, not claimed previous-year questions.", color = ShellMuted, fontSize = 10.sp)
            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
fun MedVaultLibraryAccessLockScreen(onBack: () -> Unit, onUnlock: () -> Unit) {
    val haptics = rememberMedVaultHaptics()
    val reducedMotion = rememberReducedMotion()
    val scope = rememberCoroutineScope()
    val shakeOffset = remember { Animatable(0f) }
    var password by remember { mutableStateOf("") }
    var passwordVisible by remember { mutableStateOf(false) }
    var incorrectPassword by remember { mutableStateOf(false) }
    val expectedPasswordHash = "2277f816d34ae3bce45f2f2b4d50fa2eb1a3b1b00c00e03d3bffec8315d2510c"

    Column(
        Modifier.fillMaxSize()
            
            .windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout))
            .padding(horizontal = 24.dp, vertical = 18.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp)
    ) {
        IconButton(onClick = onBack) {
            Icon(Icons.Default.ArrowBack, "Back", tint = ShellInk)
        }
        Spacer(Modifier.weight(0.35f))
        Column(
            Modifier.fillMaxWidth()
                .graphicsLayer { translationX = shakeOffset.value }
                .liquidGlassSurface(if (incorrectPassword) Color(0xFFFF6B6B) else ShellBlue, 30.dp)
                .padding(26.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Box(
                Modifier.size(76.dp)
                    .background(ShellBlue.copy(alpha = 0.13f), CircleShape)
                    .border(1.dp, ShellBlue.copy(alpha = 0.30f), CircleShape),
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Default.Lock, null, tint = ShellBlue, modifier = Modifier.size(34.dp))
            }
            Text("LIBRARY ACCESS", color = ShellBlue, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.8.sp)
            Text("Unlock library sources", color = ShellInk, fontSize = 24.sp, fontWeight = FontWeight.Bold)
            Text("Enter your password to manage MedVault's content sources.", color = ShellMuted, fontSize = 13.sp, lineHeight = 19.sp)
            OutlinedTextField(
                value = password,
                onValueChange = { password = it; incorrectPassword = false },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                label = { Text("Password") },
                placeholder = { Text("Enter password") },
                visualTransformation = if (passwordVisible) androidx.compose.ui.text.input.VisualTransformation.None
                else androidx.compose.ui.text.input.PasswordVisualTransformation(),
                trailingIcon = {
                    IconButton(onClick = { passwordVisible = !passwordVisible }) {
                        Icon(
                            if (passwordVisible) Icons.Default.VisibilityOff else Icons.Default.Visibility,
                            contentDescription = if (passwordVisible) "Hide password" else "Show password",
                            tint = ShellMuted
                        )
                    }
                },
                isError = incorrectPassword,
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = ShellBlue,
                    unfocusedBorderColor = Color.White.copy(alpha = 0.18f),
                    focusedLabelColor = ShellBlue,
                    cursorColor = ShellBlue,
                    focusedTextColor = ShellInk,
                    unfocusedTextColor = ShellInk
                )
            )
            if (incorrectPassword) Text("Incorrect password. Try again.", color = Color(0xFFFF8A80), fontSize = 12.sp)
            Button(
                onClick = {
                    val enteredHash = java.security.MessageDigest.getInstance("SHA-256")
                        .digest(password.toByteArray(Charsets.UTF_8))
                        .joinToString("") { "%02x".format(it) }
                    if (enteredHash == expectedPasswordHash) {
                        password = ""
                        incorrectPassword = false
                        haptics(MedVaultHaptics.Kind.SUCCESS)
                        onUnlock()
                    } else {
                        password = ""
                        incorrectPassword = true
                        haptics(MedVaultHaptics.Kind.ERROR)
                        if (!reducedMotion) {
                            scope.launch {
                                listOf(-22f, 22f, -14f, 14f, -6f, 0f).forEach { target ->
                                    shakeOffset.animateTo(target, tween(42))
                                }
                            }
                        }
                    }
                },
                enabled = password.isNotEmpty(),
                modifier = Modifier.fillMaxWidth().height(52.dp),
                shape = RoundedCornerShape(18.dp),
                colors = ButtonDefaults.buttonColors(containerColor = ShellBlue, contentColor = Color(0xFF101827))
            ) {
                Icon(Icons.Default.LockOpen, null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(9.dp))
                Text("Unlock", fontWeight = FontWeight.Bold)
            }
        }
        Spacer(Modifier.weight(0.65f))
        Text(
            "MEDVAULT  ·  PRIVATE CONTENT SETTINGS",
            Modifier.fillMaxWidth(),
            color = ShellMuted.copy(alpha = 0.65f),
            fontSize = 9.sp,
            letterSpacing = 1.1.sp,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center
        )
    }
}
