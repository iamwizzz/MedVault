package com.medvault.app

import android.content.Context
import android.os.Build
import android.provider.Settings
import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.AnimationSpec
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.platform.LocalDensity

/** Shared, interruptible motion and semantic haptics for MedVault surfaces. */
internal object MedVaultMotion {
    val SnappySpring = spring<Float>(dampingRatio = 0.82f, stiffness = 520f)
    val FluidSpring = spring<Float>(dampingRatio = 0.86f, stiffness = 360f)
    val GentleSpring = spring<Float>(dampingRatio = 0.90f, stiffness = 240f)
    val BouncySpring = spring<Float>(dampingRatio = 0.58f, stiffness = 460f)
    val IntOffsetSpring = spring<IntOffset>(dampingRatio = 0.86f, stiffness = 380f)

    // Official Material 3 emphasized easing curves.
    val EmphasizedDecelerate = CubicBezierEasing(0.05f, 0.7f, 0.1f, 1.0f)
    val EmphasizedAccelerate = CubicBezierEasing(0.3f, 0.0f, 0.8f, 0.15f)

    fun isReducedMotion(context: Context): Boolean = runCatching {
        Settings.Global.getFloat(
            context.contentResolver,
            Settings.Global.ANIMATOR_DURATION_SCALE,
            1f
        ) == 0f
    }.getOrDefault(false)

    fun <T> specOrSnap(reducedMotion: Boolean, spec: AnimationSpec<T>): AnimationSpec<T> =
        if (reducedMotion) snap() else spec

    fun floatSpringOrSnap(
        reducedMotion: Boolean,
        dampingRatio: Float = 0.84f,
        stiffness: Float = 420f
    ): AnimationSpec<Float> =
        if (reducedMotion) snap() else spring(dampingRatio = dampingRatio, stiffness = stiffness)

    fun intOffsetSpringOrSnap(
        reducedMotion: Boolean,
        dampingRatio: Float = 0.86f,
        stiffness: Float = 380f
    ): AnimationSpec<IntOffset> =
        if (reducedMotion) snap() else spring(dampingRatio = dampingRatio, stiffness = stiffness)

    fun tweenOrSnap(reducedMotion: Boolean, durationMillis: Int): AnimationSpec<Float> =
        if (reducedMotion) snap() else tween(durationMillis)
}

@Composable
internal fun rememberReducedMotion(): Boolean {
    val context = LocalContext.current
    return remember(context) { MedVaultMotion.isReducedMotion(context) }
}

internal class MedVaultSemanticHaptics internal constructor(private val view: android.view.View) {
    fun tick() {
        runCatching { view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK) }
    }

    fun lightTap() {
        val constant = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            HapticFeedbackConstants.CONTEXT_CLICK
        } else {
            HapticFeedbackConstants.KEYBOARD_TAP
        }
        runCatching { view.performHapticFeedback(constant) }
    }

    fun success() {
        val constant = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            HapticFeedbackConstants.CONFIRM
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            HapticFeedbackConstants.CONTEXT_CLICK
        } else {
            HapticFeedbackConstants.KEYBOARD_TAP
        }
        runCatching { view.performHapticFeedback(constant) }
    }
}

@Composable
internal fun rememberMedVaultSemanticHaptics(): MedVaultSemanticHaptics {
    val view = LocalView.current
    return remember(view) { MedVaultSemanticHaptics(view) }
}

/**
 * Draw-phase press feedback with subtle interactive glass glare.
 * The clickable owns the interaction source, so callers should not add a second
 * clickable/Surface(onClick) to the same element.
 */
@Composable
internal fun Modifier.iosPressable(
    scaleDown: Float = 0.965f,
    hapticTick: Boolean = false,
    glareEnabled: Boolean = true,
    onClick: () -> Unit
): Modifier {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val reducedMotion = rememberReducedMotion()
    // Defer state reads to graphicsLayer / drawWithContent so presses never recompose the host.
    val scaleState = animateFloatAsState(
        targetValue = if (pressed && !reducedMotion) scaleDown else 1f,
        animationSpec = MedVaultMotion.specOrSnap(reducedMotion, MedVaultMotion.SnappySpring),
        label = "medvault_press_scale"
    )
    val alphaState = animateFloatAsState(
        targetValue = if (pressed) 0.92f else 1f,
        animationSpec = MedVaultMotion.specOrSnap(reducedMotion, MedVaultMotion.SnappySpring),
        label = "medvault_press_alpha"
    )
    val glareState = animateFloatAsState(
        targetValue = if (pressed && glareEnabled) 0.10f else 0f,
        animationSpec = MedVaultMotion.tweenOrSnap(reducedMotion, if (pressed) 90 else 180),
        label = "medvault_press_glare"
    )
    val haptics = rememberMedVaultSemanticHaptics()
    return this
        .graphicsLayer {
            val s = scaleState.value
            scaleX = s
            scaleY = s
            alpha = alphaState.value
        }
        .drawWithContent {
            drawContent()
            val g = glareState.value
            if (g > 0.002f) {
                drawRect(
                    brush = Brush.radialGradient(
                        colors = listOf(Color.White.copy(alpha = g), Color.Transparent),
                        center = Offset(size.width * 0.35f, size.height * 0.18f),
                        radius = size.maxDimension * 0.85f
                    )
                )
            }
        }
        .clickable(interactionSource = interaction, indication = null) {
            if (hapticTick) haptics.tick() else haptics.lightTap()
            onClick()
        }
}

/**
 * Tactile iOS-style spring toggle switch with zero layout jitter and semantic haptic tick.
 */
@Composable
internal fun LiquidGlassSwitch(
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    activeColor: Color = MedVaultIOS.accentPrimary
) {
    val reducedMotion = rememberReducedMotion()
    val haptics = rememberMedVaultHaptics()
    val density = LocalDensity.current
    val trackWidth = 48.dp
    val trackHeight = 28.dp
    val thumbSize = 22.dp
    val thumbTravelPx = with(density) { (trackWidth - thumbSize - 6.dp).toPx() }
    val progress by animateFloatAsState(
        targetValue = if (checked) 1f else 0f,
        animationSpec = MedVaultMotion.specOrSnap(reducedMotion, MedVaultMotion.SnappySpring),
        label = "liquid_switch_progress"
    )
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val thumbStretch by animateFloatAsState(
        targetValue = if (pressed && !reducedMotion) 1.14f else 1f,
        animationSpec = MedVaultMotion.specOrSnap(reducedMotion, MedVaultMotion.SnappySpring),
        label = "liquid_switch_stretch"
    )
    Box(
        modifier = modifier
            .size(width = trackWidth, height = trackHeight)
            .clip(CircleShape)
            .background(
                if (checked) activeColor.copy(alpha = if (enabled) 0.92f else 0.45f)
                else Color.White.copy(alpha = if (enabled) 0.16f else 0.08f)
            )
            .border(
                width = 0.8.dp,
                color = if (checked) Color.White.copy(alpha = 0.28f) else Color.White.copy(alpha = 0.14f),
                shape = CircleShape
            )
            .toggleable(
                value = checked,
                enabled = enabled,
                role = Role.Switch,
                interactionSource = interaction,
                indication = null,
                onValueChange = { next ->
                    haptics(MedVaultHaptics.Kind.SELECTION)
                    onCheckedChange(next)
                }
            )
            .padding(3.dp),
        contentAlignment = Alignment.CenterStart
    ) {
        Box(
            Modifier
                .size(thumbSize)
                .graphicsLayer {
                    translationX = thumbTravelPx * progress
                    scaleX = thumbStretch
                }
                .clip(CircleShape)
                .background(Color.White.copy(alpha = if (enabled) 0.98f else 0.55f))
                .border(0.5.dp, Color.Black.copy(alpha = 0.12f), CircleShape)
        )
    }
}

/**
 * Equal-width sliding Liquid Glass segmented tab control with damped spring highlight.
 * Zero layout jitter during animation; uses draw/offset transform on the active pill.
 */
@Composable
internal fun LiquidGlassSegmentedTabs(
    options: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
    height: Dp = 38.dp,
    accent: Color = MedVaultIOS.accentPrimary
) {
    if (options.isEmpty()) return
    val clampedIndex = selectedIndex.coerceIn(0, options.lastIndex)
    val reducedMotion = rememberReducedMotion()
    val haptics = rememberMedVaultHaptics()
    val density = LocalDensity.current
    val pillProgress by animateFloatAsState(
        targetValue = clampedIndex.toFloat(),
        animationSpec = MedVaultMotion.specOrSnap(reducedMotion, MedVaultMotion.FluidSpring),
        label = "segmented_tab_pill"
    )
    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .height(height)
            .clip(CircleShape)
            .background(Color(0xFF141824).copy(alpha = 0.78f))
            .border(
                0.8.dp,
                Brush.linearGradient(
                    listOf(Color.White.copy(alpha = 0.22f), Color.White.copy(alpha = 0.06f))
                ),
                CircleShape
            )
            .padding(3.dp)
    ) {
        val slotWidth = maxWidth / options.size
        val slotWidthPx = with(density) { slotWidth.toPx() }
        Box(
            Modifier
                .width(slotWidth)
                .fillMaxHeight()
                .graphicsLayer {
                    translationX = slotWidthPx * pillProgress
                }
                .clip(CircleShape)
                .background(
                    Brush.verticalGradient(
                        listOf(
                            accent.copy(alpha = 0.34f),
                            accent.copy(alpha = 0.20f)
                        )
                    )
                )
                .border(
                    0.8.dp,
                    Brush.linearGradient(
                        listOf(Color.White.copy(alpha = 0.36f), accent.copy(alpha = 0.28f))
                    ),
                    CircleShape
                )
        )
        Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
            options.forEachIndexed { index, label ->
                val isSelected = index == clampedIndex
                Box(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .semantics {
                            role = Role.Tab
                            selected = isSelected
                        }
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null
                        ) {
                            if (!isSelected) {
                                haptics(MedVaultHaptics.Kind.SELECTION)
                                onSelect(index)
                            }
                        },
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        text = label,
                        color = if (isSelected) Color.White else MedVaultIOS.textSecondary,
                        fontSize = 12.sp,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
    }
}

/**
 * Scrollable pill rail with animated glass selection state for category lists.
 */
@Composable
internal fun LiquidGlassCategoryRail(
    options: List<Pair<String, String>>,
    selectedId: String,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
    accent: Color = MedVaultIOS.accentPrimary
) {
    val haptics = rememberMedVaultHaptics()
    val reducedMotion = rememberReducedMotion()
    Row(
        modifier = modifier.horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        options.forEach { (id, label) ->
            val isSelected = id == selectedId
            val bgAlpha by animateFloatAsState(
                targetValue = if (isSelected) 0.28f else 0.08f,
                animationSpec = MedVaultMotion.tweenOrSnap(reducedMotion, 160),
                label = "category_pill_bg"
            )
            val borderAlpha by animateFloatAsState(
                targetValue = if (isSelected) 0.55f else 0.14f,
                animationSpec = MedVaultMotion.tweenOrSnap(reducedMotion, 160),
                label = "category_pill_border"
            )
            Box(
                Modifier
                    .height(34.dp)
                    .clip(CircleShape)
                    .background(if (isSelected) accent.copy(alpha = bgAlpha) else Color.White.copy(alpha = bgAlpha))
                    .border(
                        0.8.dp,
                        if (isSelected) accent.copy(alpha = borderAlpha) else Color.White.copy(alpha = borderAlpha),
                        CircleShape
                    )
                    .semantics {
                        role = Role.Tab
                        selected = isSelected
                    }
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null
                    ) {
                        if (!isSelected) {
                            haptics(MedVaultHaptics.Kind.SELECTION)
                            onSelect(id)
                        }
                    }
                    .padding(horizontal = 14.dp),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    label,
                    color = if (isSelected) Color.White else MedVaultIOS.textSecondary,
                    fontSize = 12.sp,
                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                    maxLines = 1
                )
            }
        }
    }
}
