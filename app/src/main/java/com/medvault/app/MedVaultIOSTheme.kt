package com.medvault.app

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.Dp
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight

/** Single source of truth for MedVault's Apple-inspired dark visual system. */
internal object MedVaultIOS {
    val bgCanvas = Color(0xFF050508)
    val bgSurfacePrimary = Color(0xFF1C1C1E)
    val bgSurfaceSecondary = Color(0xFF2C2C2E)
    val bgGlass = Color(0xCC1C1C1E)
    val headerGlass = Color(0xF2121214) // stable Android fallback where backdrop blur is unavailable
    val borderHairline = Color.White.copy(alpha = 0.08f)
    val textPrimary = Color(0xFFFFFFFF)
    val textSecondary = Color(0xFF8E8E93)
    val textTertiary = Color(0xFF636366)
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


/** Non-interactive Apple TV-style ambient lighting, drawn behind screen content. */
internal fun Modifier.ambientObsidianCanvas(): Modifier = this
    .background(MedVaultIOS.bgCanvas)
    .drawBehind {
        val w = size.width
        val h = size.height
        drawRect(Brush.radialGradient(
            colors = listOf(Color(0xFF0A84FF).copy(alpha = 0.20f), Color.Transparent),
            center = Offset(w * 0.15f, h * 0.06f), radius = w * 0.85f
        ))
        drawRect(Brush.radialGradient(
            colors = listOf(Color(0xFF5E5CE6).copy(alpha = 0.16f), Color.Transparent),
            center = Offset(w * 0.88f, h * 0.14f), radius = w * 0.75f
        ))
        drawRect(Brush.radialGradient(
            colors = listOf(Color(0xFFBF5AF2).copy(alpha = 0.06f), Color.Transparent),
            center = Offset(w * 0.52f, h * 0.52f), radius = w * 0.55f
        ))
    }

/** Layered translucent glass with a directional specular rim. */
internal fun Modifier.liquidGlassCard(cornerRadius: Dp = 22.dp, tint: Color = Color.White): Modifier {
    val shape = RoundedCornerShape(cornerRadius)
    return this.clip(shape)
        .background(Brush.verticalGradient(listOf(
            Color(0xFF24242C).copy(alpha = 0.62f),
            Color(0xFF14141A).copy(alpha = 0.72f)
        )))
        .border(1.dp, Brush.linearGradient(
            colorStops = arrayOf(
                0.0f to Color.White.copy(alpha = 0.24f),
                0.35f to Color.White.copy(alpha = 0.09f),
                1.0f to Color.White.copy(alpha = 0.03f)
            ),
            start = Offset.Zero,
            end = Offset(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY)
        ), shape)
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
    AnimatedVisibility(
        visible = showExpanded && !collapsed,
        enter = fadeIn(tween(160)),
        exit = fadeOut(tween(120))
    ) {
        Row(
            Modifier.fillMaxWidth().padding(bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            if (leading != null) leading()
            Text(title, modifier = Modifier.weight(1f), style = MedVaultIOS.largeTitle, maxLines = 1)
            trailing()
        }
    }
    AnimatedVisibility(
        visible = collapsed,
        enter = fadeIn(tween(160)),
        exit = fadeOut(tween(120))
    ) {
        androidx.compose.foundation.layout.Column(
            Modifier.fillMaxWidth()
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
    }
}
