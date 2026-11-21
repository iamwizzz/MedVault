package com.medvault.app

import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalView

/** Shared, interruptible motion and semantic haptics for MedVault surfaces. */
internal object MedVaultMotion {
    val SnappySpring = spring<Float>(dampingRatio = 0.82f, stiffness = 520f)
    val FluidSpring = spring<Float>(dampingRatio = 0.86f, stiffness = 360f)
    val GentleSpring = spring<Float>(dampingRatio = 0.90f, stiffness = 240f)
}

internal class MedVaultSemanticHaptics internal constructor(private val view: android.view.View) {
    fun tick() {
        view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
    }

    fun lightTap() {
        val constant = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            HapticFeedbackConstants.CONTEXT_CLICK
        } else {
            HapticFeedbackConstants.KEYBOARD_TAP
        }
        view.performHapticFeedback(constant)
    }

    fun success() {
        val constant = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            HapticFeedbackConstants.CONFIRM
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            HapticFeedbackConstants.CONTEXT_CLICK
        } else {
            HapticFeedbackConstants.KEYBOARD_TAP
        }
        view.performHapticFeedback(constant)
    }
}

@Composable
internal fun rememberMedVaultSemanticHaptics(): MedVaultSemanticHaptics {
    val view = LocalView.current
    return remember(view) { MedVaultSemanticHaptics(view) }
}

/**
 * Draw-phase press feedback. The clickable owns the interaction source, so callers
 * should not add a second clickable/Surface(onClick) to the same element.
 */
@Composable
internal fun Modifier.iosPressable(
    scaleDown: Float = 0.965f,
    hapticTick: Boolean = false,
    onClick: () -> Unit
): Modifier {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) scaleDown else 1f,
        animationSpec = MedVaultMotion.SnappySpring,
        label = "medvault_press_scale"
    )
    val alpha by animateFloatAsState(
        targetValue = if (pressed) 0.92f else 1f,
        animationSpec = MedVaultMotion.SnappySpring,
        label = "medvault_press_alpha"
    )
    val haptics = rememberMedVaultSemanticHaptics()
    return this
        .graphicsLayer {
            scaleX = scale
            scaleY = scale
            this.alpha = alpha
        }
        .clickable(interactionSource = interaction, indication = null) {
            if (hapticTick) haptics.tick() else haptics.lightTap()
            onClick()
        }
}
