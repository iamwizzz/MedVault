package com.medvault.app

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** Reusable dark skeleton with a continuous 1.2s left-to-right shimmer. */
@Composable
internal fun SkeletonBox(
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 18.dp
) {
    val reducedMotion = rememberReducedMotion()
    val progressState = if (reducedMotion) {
        null
    } else {
        val transition = rememberInfiniteTransition(label = "skeleton_shimmer")
        transition.animateFloat(
            initialValue = -1f,
            targetValue = 1f,
            animationSpec = infiniteRepeatable(
                animation = tween(durationMillis = 1200, easing = LinearEasing),
                repeatMode = RepeatMode.Restart
            ),
            label = "skeleton_shimmer_progress"
        )
    }
    Canvas(modifier) {
        val radius = cornerRadius.toPx()
        drawRoundRect(
            color = Color(0xFF1C1C1E),
            cornerRadius = CornerRadius(radius, radius)
        )
        val progress = progressState?.value
        if (progress != null) {
            val start = size.width * progress
            val shimmer = Brush.linearGradient(
                colors = listOf(Color.Transparent, Color(0xFF2C2C2E), Color.Transparent),
                start = Offset(start, 0f),
                end = Offset(start + size.width, size.height)
            )
            drawRoundRect(brush = shimmer, cornerRadius = CornerRadius(radius, radius))
        }
    }
}

internal fun isTdLibInitializationError(message: String?): Boolean =
    message?.contains("Initialization parameters are needed", ignoreCase = true) == true
