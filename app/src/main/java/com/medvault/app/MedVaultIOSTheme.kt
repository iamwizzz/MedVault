package com.medvault.app

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Info
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlin.math.cos
import kotlin.math.sin

/** Single source of truth for MedVault's Apple-inspired dark visual system. */
internal object MedVaultIOS {
    val bgCanvas = Color(0xFF070812)
    val bgSurfacePrimary = Color(0xFF1C1C1E)
    val bgSurfaceSecondary = Color(0xFF2C2C2E)
    val bgGlass = Color(0xCC1C1C1E)
    val headerGlass = Color(0xF2121214) // stable Android fallback where backdrop blur is unavailable
    val borderHairline = Color.White.copy(alpha = 0.08f)
    val textPrimary = Color(0xFFFFFFFF)
    val textSecondary = Color(0xFFA1A1A6)
    val textTertiary = Color(0xFF828287)
    val accentPrimary = Color(0xFF0A84FF)

    val largeTitle = TextStyle(
        color = textPrimary, fontSize = 32.sp, fontWeight = FontWeight.Bold,
        letterSpacing = (-0.5).sp, lineHeight = 38.sp
    )
    val navTitle = TextStyle(
        color = textPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
        letterSpacing = (-0.2).sp
    )
    val sectionHeader = TextStyle(
        color = textSecondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
        letterSpacing = 0.8.sp
    )
    val cardTitle = TextStyle(
        color = textPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
        lineHeight = 21.sp
    )
    val cardSubtitle = TextStyle(
        color = textSecondary, fontSize = 13.sp, fontWeight = FontWeight.Normal,
        lineHeight = 18.sp
    )
    val chipText = TextStyle(
        color = textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium
    )
}

/** Non-interactive Apple TV-style ambient lighting with subtle drifting depth. */
internal fun Modifier.ambientObsidianCanvas(): Modifier = composed {
    val reducedMotion = rememberReducedMotion()
    val phaseState = if (reducedMotion) {
        null
    } else {
        val transition = rememberInfiniteTransition(label = "ambient_obsidian_drift")
        transition.animateFloat(
            initialValue = 0f,
            targetValue = (Math.PI * 2.0).toFloat(),
            animationSpec = infiniteRepeatable(
                animation = tween(durationMillis = 22_000, easing = LinearEasing),
                repeatMode = RepeatMode.Restart
            ),
            label = "ambient_obsidian_phase"
        )
    }
    this
        .background(MedVaultIOS.bgCanvas)
        .drawBehind {
            val phase = phaseState?.value ?: 0f
            val w = size.width
            val h = size.height
            val dx = sin(phase) * w * 0.045f
            val dy = cos(phase) * h * 0.03f
            drawRect(
                Brush.radialGradient(
                    colors = listOf(Color(0xFF0A84FF).copy(alpha = 0.30f), Color.Transparent),
                    center = Offset(w * 0.18f + dx, h * 0.08f + dy),
                    radius = w * 0.96f
                )
            )
            drawRect(
                Brush.radialGradient(
                    colors = listOf(Color(0xFF7B2CBF).copy(alpha = 0.27f), Color.Transparent),
                    center = Offset(w * 0.90f - dx * 0.9f, h * 0.24f + dy * 0.8f),
                    radius = w * 0.90f
                )
            )
            drawRect(
                Brush.radialGradient(
                    colors = listOf(Color(0xFF3A0CA3).copy(alpha = 0.18f), Color.Transparent),
                    center = Offset(w * 0.50f + dx * 0.6f, h * 0.92f - dy * 0.7f),
                    radius = w * 0.86f
                )
            )
        }
}

/** Layered translucent glass with dual-edge specular gradient rim (bright top-left catchlight, soft bottom-right bounce). */
internal fun Modifier.liquidGlassCard(cornerRadius: Dp = 22.dp, tint: Color = Color.White): Modifier {
    val shape = RoundedCornerShape(cornerRadius)
    return this
        .clip(shape)
        .background(
            Brush.verticalGradient(
                listOf(
                    Color(0xFF282B3A).copy(alpha = 0.60f),
                    Color(0xFF141622).copy(alpha = 0.74f)
                )
            )
        )
        .border(
            1.dp,
            Brush.linearGradient(
                colorStops = arrayOf(
                    0.0f to Color.White.copy(alpha = 0.34f),
                    0.22f to tint.copy(alpha = 0.16f),
                    0.55f to Color.White.copy(alpha = 0.05f),
                    0.85f to tint.copy(alpha = 0.09f),
                    1.0f to Color.White.copy(alpha = 0.18f)
                ),
                start = Offset.Zero,
                end = Offset(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY)
            ),
            shape
        )
}

/** Accent-washed glass tile for high-priority actions and statistics with dual-edge rim. */
internal fun Modifier.tintedGlassTile(accentColor: Color, cornerRadius: Dp = 18.dp): Modifier {
    val shape = RoundedCornerShape(cornerRadius)
    return this
        .clip(shape)
        .background(
            Brush.verticalGradient(
                listOf(
                    Color(0xFF252A3A).copy(alpha = 0.72f),
                    Color(0xFF111522).copy(alpha = 0.88f)
                )
            )
        )
        .drawBehind {
            drawRect(
                Brush.radialGradient(
                    colors = listOf(accentColor.copy(alpha = 0.28f), Color.Transparent),
                    center = Offset(size.width * 0.5f, 0f),
                    radius = size.maxDimension * 0.95f
                )
            )
        }
        .border(
            1.dp,
            Brush.linearGradient(
                colorStops = arrayOf(
                    0.0f to accentColor.copy(alpha = 0.54f),
                    0.35f to Color.White.copy(alpha = 0.16f),
                    0.75f to Color.White.copy(alpha = 0.05f),
                    1.0f to accentColor.copy(alpha = 0.24f)
                ),
                start = Offset.Zero,
                end = Offset(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY)
            ),
            shape
        )
}

/** iOS-style large title that collapses based on the owning screen's real scroll state. */
@Composable
internal fun IosLargeTitleHeader(
    title: String,
    collapsed: Boolean,
    showExpanded: Boolean = true,
    leading: (@Composable () -> Unit)? = null,
    trailing: @Composable RowScope.() -> Unit = {}
) {
    val headerMode = when {
        collapsed -> 2
        showExpanded -> 1
        else -> 0
    }
    AnimatedContent(
        targetState = headerMode,
        transitionSpec = {
            fadeIn(tween(180, easing = MedVaultMotion.EmphasizedDecelerate)) togetherWith
                fadeOut(tween(110, easing = MedVaultMotion.EmphasizedAccelerate))
        },
        label = "ios_large_title_header"
    ) { mode ->
        when (mode) {
            1 -> Row(
                Modifier.fillMaxWidth().padding(bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                if (leading != null) leading()
                Text(title, modifier = Modifier.weight(1f), style = MedVaultIOS.largeTitle, maxLines = 1)
                trailing()
            }
            2 -> androidx.compose.foundation.layout.Column(
                Modifier
                    .fillMaxWidth()
                    .background(Color(0xD10E0E14))
                    .windowInsetsPadding(WindowInsets.statusBars)
            ) {
                Row(
                    Modifier.fillMaxWidth().height(56.dp).padding(horizontal = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (leading != null) leading()
                    Text(title, modifier = Modifier.weight(1f), style = MedVaultIOS.navTitle, maxLines = 1)
                    trailing()
                }
                HorizontalDivider(color = Color.White.copy(alpha = 0.10f), thickness = 0.5.dp)
            }
            else -> Box(Modifier.fillMaxWidth())
        }
    }
}

// =============================================================
// LIQUID GLASS TOAST / SNACKBAR WITH UNDO SUPPORT
// =============================================================

enum class LiquidToastKind { INFO, SUCCESS, WARNING }

data class LiquidToastMessage(
    val id: Long = System.nanoTime(),
    val message: String,
    val kind: LiquidToastKind = LiquidToastKind.INFO,
    val actionLabel: String? = null,
    val durationMs: Long = 3400L,
    val onAction: (() -> Unit)? = null
)

@Stable
class LiquidToastController {
    var current by mutableStateOf<LiquidToastMessage?>(null)
        private set

    fun show(
        message: String,
        kind: LiquidToastKind = LiquidToastKind.INFO,
        actionLabel: String? = null,
        durationMs: Long = if (actionLabel != null) 4600L else 3000L,
        onAction: (() -> Unit)? = null
    ) {
        current = LiquidToastMessage(
            message = message,
            kind = kind,
            actionLabel = actionLabel,
            durationMs = durationMs,
            onAction = onAction
        )
    }

    fun dismiss() {
        current = null
    }
}

val LocalLiquidToast = compositionLocalOf<LiquidToastController> { LiquidToastController() }

@Composable
internal fun LiquidGlassToastHost(
    controller: LiquidToastController,
    modifier: Modifier = Modifier
) {
    val toast = controller.current
    val reducedMotion = rememberReducedMotion()
    LaunchedEffect(toast?.id) {
        if (toast != null) {
            delay(toast.durationMs)
            if (controller.current?.id == toast.id) {
                controller.dismiss()
            }
        }
    }
    AnimatedVisibility(
        visible = toast != null,
        modifier = modifier,
        enter = if (reducedMotion) fadeIn(tween(1)) else fadeIn(tween(180)) + slideInVertically { it / 2 },
        exit = if (reducedMotion) fadeOut(tween(1)) else fadeOut(tween(150)) + slideOutVertically { it / 2 }
    ) {
        val current = toast ?: return@AnimatedVisibility
        val accent = when (current.kind) {
            LiquidToastKind.SUCCESS -> Color(0xFF30D158)
            LiquidToastKind.WARNING -> Color(0xFFFF9F0A)
            LiquidToastKind.INFO -> MedVaultIOS.accentPrimary
        }
        val icon = when (current.kind) {
            LiquidToastKind.SUCCESS -> Icons.Default.CheckCircle
            LiquidToastKind.WARNING -> Icons.Default.ErrorOutline
            LiquidToastKind.INFO -> Icons.Default.Info
        }
        val shape = RoundedCornerShape(18.dp)
        Box(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .shadow(16.dp, shape, ambientColor = Color.Black.copy(alpha = 0.55f), spotColor = Color.Black.copy(alpha = 0.55f))
                .clip(shape)
                .background(
                    Brush.verticalGradient(
                        listOf(Color(0xF0222638), Color(0xF0151824))
                    )
                )
                .border(
                    1.dp,
                    Brush.linearGradient(
                        colorStops = arrayOf(
                            0.0f to Color.White.copy(alpha = 0.30f),
                            0.35f to accent.copy(alpha = 0.32f),
                            1.0f to Color.White.copy(alpha = 0.14f)
                        ),
                        start = Offset.Zero,
                        end = Offset(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY)
                    ),
                    shape
                )
                .clickable { controller.dismiss() }
                .padding(start = 14.dp, end = if (current.actionLabel != null) 8.dp else 14.dp, top = 11.dp, bottom = 11.dp)
        ) {
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Icon(icon, null, tint = accent, modifier = Modifier.size(19.dp))
                Text(
                    text = current.message,
                    color = Color.White,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.weight(1f),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )
                if (current.actionLabel != null && current.onAction != null) {
                    TextButton(
                        onClick = {
                            current.onAction.invoke()
                            controller.dismiss()
                        }
                    ) {
                        Text(
                            current.actionLabel,
                            color = accent,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Bold
                        )
                    }
                }
            }
        }
    }
}
