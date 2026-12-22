package com.medvault.app

import android.content.Context
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.json.JSONObject

@Composable
fun LiquidBookmarkButton(
    contentId: String,
    title: String,
    contentType: String,
    sourceEdition: MedVaultEdition,
    workspaceStyle: Boolean = false,
    extraPage: Int? = null,
    onToggled: ((Boolean) -> Unit)? = null
) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("medvault_bookmarks", Context.MODE_PRIVATE) }
    var saved by remember(contentId) { mutableStateOf(prefs.contains(contentId)) }
    val haptics = rememberMedVaultHaptics()
    val reducedMotion = rememberReducedMotion()
    val toast = LocalLiquidToast.current
    val scope = rememberCoroutineScope()
    val popScale = remember(contentId) { Animatable(1f) }
    val buttonShape = if (workspaceStyle) RoundedCornerShape(9.dp) else CircleShape
    Box(
        (if (workspaceStyle) Modifier.width(36.dp).height(29.dp) else Modifier.size(36.dp))
            .background(Color.White.copy(alpha = if (workspaceStyle) 0.12f else if (saved) 0.17f else 0.075f), buttonShape)
            .border(1.dp, Color.White.copy(alpha = if (workspaceStyle) 0.12f else if (saved) 0.24f else 0.12f), buttonShape)
            .iosPressable(scaleDown = 0.92f) {
                val previousRaw = prefs.getString(contentId, null)
                val nextSaved = !saved
                saved = nextSaved
                if (nextSaved) {
                    val parts = contentId.split(":")
                    val payload = JSONObject()
                        .put("type", contentType)
                        .put("title", title)
                        .put("edition", sourceEdition.name)
                        .put("chatId", parts.getOrNull(1)?.toLongOrNull() ?: 0L)
                        .put("topicId", parts.getOrNull(2)?.toIntOrNull() ?: 0)
                        .put("messageId", parts.getOrNull(3)?.toLongOrNull() ?: 0L)
                        .apply {
                            if (extraPage != null) put("page", extraPage)
                        }
                    prefs.edit().putString(contentId, payload.toString()).apply()
                    haptics(MedVaultHaptics.Kind.SUCCESS)
                    if (!reducedMotion) {
                        scope.launch {
                            popScale.snapTo(0.76f)
                            popScale.animateTo(1f, MedVaultMotion.BouncySpring)
                        }
                    }
                    toast.show("Saved to Bookmarks", LiquidToastKind.SUCCESS)
                } else {
                    prefs.edit().remove(contentId).apply()
                    haptics(MedVaultHaptics.Kind.SELECTION)
                    if (previousRaw != null) {
                        toast.show(
                            message = "Removed from Bookmarks",
                            kind = LiquidToastKind.INFO,
                            actionLabel = "Undo"
                        ) {
                            prefs.edit().putString(contentId, previousRaw).apply()
                            saved = true
                        }
                    }
                }
                onToggled?.invoke(nextSaved)
            },
        contentAlignment = Alignment.Center
    ) {
        Icon(
            if (saved) Icons.Filled.Bookmark else Icons.Outlined.BookmarkBorder,
            contentDescription = if (saved) "Remove bookmark" else "Bookmark $contentType",
            tint = if (saved) Color(0xFF9BC4FF) else Color.White.copy(alpha = 0.78f),
            modifier = Modifier
                .size(18.dp)
                .graphicsLayer {
                    scaleX = popScale.value
                    scaleY = popScale.value
                }
        )
    }
}
