package com.medvault.app

import android.content.Context
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.EditNote
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PlaylistPlay
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.exoplayer.ExoPlayer
import androidx.compose.foundation.ScrollState
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.nestedScroll
import org.drinkless.tdlib.TdApi

@Composable
internal fun TelegramLectureWorkspace(
    lecture: TelegramLecture,
    player: ExoPlayer,
    scrollState: ScrollState,
    nestedScrollConnection: NestedScrollConnection,
    onSelectLecture: (TelegramLecture) -> Unit
) {
    val context = LocalContext.current
    val prefs = remember(lecture.stableId) {
        context.getSharedPreferences("lecture_workspace", Context.MODE_PRIVATE)
    }
    var notes by remember(lecture.stableId) {
        mutableStateOf(prefs.getString("notes:${lecture.stableId}", "") ?: "")
    }
    var bookmarks by remember(lecture.stableId) {
        mutableStateOf(
            prefs.getString("bookmarks:${lecture.stableId}", "")
                .orEmpty().split(",").mapNotNull { it.toLongOrNull() }.distinct().sorted()
        )
    }
    var selectedTab by remember(lecture.stableId) { mutableStateOf("Notes") }
    var playlist by remember(lecture.stableId) { mutableStateOf<List<TelegramLecture>>(emptyList()) }
    var loadingPlaylist by remember(lecture.stableId) { mutableStateOf(true) }
    var playlistError by remember(lecture.stableId) { mutableStateOf<String?>(null) }

    LaunchedEffect(lecture.stableId) {
        loadingPlaylist = true
        playlistError = null
        val auth = TelegramAuthManager.getInstance(context) { }
        val repository = TelegramLibraryRepository(context, auth)
        val topic = TelegramForumTopic(
            chatId = lecture.chatId,
            topicId = lecture.topicId,
            name = lecture.title,
            isGeneral = lecture.topicId == 0,
            isClosed = false
        )
        repository.loadAllTopicMessages(topic) { result ->
            result.onSuccess { messages ->
                playlist = repository.extractLectures(topic, messages)
                loadingPlaylist = false
            }.onFailure {
                playlistError = it.message ?: "Could not load this subject playlist."
                loadingPlaylist = false
            }
        }
    }

    Column(
        Modifier.fillMaxWidth()
            .nestedScroll(nestedScrollConnection)
            .verticalScroll(scrollState)
            .background(Color(0xFF0B0D12))
            .padding(horizontal = 18.dp, vertical = 18.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(lecture.title, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
            Text("TELEGRAM LECTURE  •  ${lecture.fileName}", color = Color(0xFF929BAA), fontSize = 10.sp)
        }

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("Notes", "Bookmarks", "Playlist").forEach { tab ->
                val active = selectedTab == tab
                Surface(
                    color = if (active) Color(0xFF273449) else Color(0xFF171C25),
                    shape = RoundedCornerShape(20.dp),
                    modifier = Modifier.clickable { selectedTab = tab }
                ) {
                    Text(tab, color = if (active) Color.White else Color(0xFF9DA7B7),
                        fontSize = 13.sp, fontWeight = FontWeight.Medium,
                        modifier = Modifier.padding(horizontal = 15.dp, vertical = 9.dp))
                }
            }
        }

        when (selectedTab) {
            "Notes" -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.EditNote, null, tint = Color(0xFF9DB8FF))
                    Spacer(Modifier.width(8.dp))
                    Text("Lecture notes", color = Color.White, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.weight(1f))
                    Text("Saved automatically", color = Color(0xFF778397), fontSize = 11.sp)
                }
                BasicTextField(
                    value = notes,
                    onValueChange = {
                        notes = it
                        prefs.edit().putString("notes:${lecture.stableId}", it).apply()
                    },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 180.dp)
                        .background(Color(0xFF151A23), RoundedCornerShape(16.dp))
                        .border(1.dp, Color(0xFF293241), RoundedCornerShape(16.dp))
                        .padding(16.dp),
                    textStyle = androidx.compose.ui.text.TextStyle(color = Color(0xFFE6EAF1), fontSize = 14.sp, lineHeight = 21.sp),
                    decorationBox = { inner ->
                        Box {
                            if (notes.isEmpty()) Text("Write your notes for this lecture…", color = Color(0xFF687487), fontSize = 14.sp)
                            inner()
                        }
                    }
                )
            }
            "Bookmarks" -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Bookmark, null, tint = Color(0xFF9DB8FF))
                    Spacer(Modifier.width(8.dp))
                    Text("Key moments", color = Color.White, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.weight(1f))
                    TextButton(onClick = {
                        val point = player.currentPosition.coerceAtLeast(0L)
                        bookmarks = (bookmarks + point).distinct().sorted()
                        prefs.edit().putString("bookmarks:${lecture.stableId}", bookmarks.joinToString(",")).apply()
                    }) { Text("＋ Add current time") }
                }
                if (bookmarks.isEmpty()) {
                    Text("No bookmarks yet. Add one while watching.", color = Color(0xFF8792A3), fontSize = 13.sp)
                } else {
                    bookmarks.forEach { point ->
                        Row(
                            Modifier.fillMaxWidth().background(Color(0xFF151A23), RoundedCornerShape(12.dp))
                                .clickable { player.seekTo(point) }.padding(horizontal = 13.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(Icons.Default.Schedule, null, tint = Color(0xFF9DB8FF), modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(10.dp))
                            Text(formatWorkspaceTime(point), color = Color.White, modifier = Modifier.weight(1f))
                            IconButton(onClick = {
                                bookmarks = bookmarks.filterNot { it == point }
                                prefs.edit().putString("bookmarks:${lecture.stableId}", bookmarks.joinToString(",")).apply()
                            }) { Icon(Icons.Default.Delete, "Delete bookmark", tint = Color(0xFF9DA7B7)) }
                        }
                    }
                }
            }
            else -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.PlaylistPlay, null, tint = Color(0xFF9DB8FF))
                    Spacer(Modifier.width(8.dp))
                    Text("This subject", color = Color.White, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.weight(1f))
                    Text("${playlist.size} lectures", color = Color(0xFF8792A3), fontSize = 11.sp)
                }
                when {
                    loadingPlaylist -> CircularProgressIndicator(color = Color(0xFF9DB8FF), modifier = Modifier.size(24.dp))
                    playlistError != null -> Text(playlistError!!, color = Color(0xFFFFA4A4), fontSize = 13.sp)
                    playlist.isEmpty() -> Text("No playable lectures found in this subject.", color = Color(0xFF8792A3), fontSize = 13.sp)
                    else -> playlist.forEachIndexed { index, item ->
                        val current = item.stableId == lecture.stableId
                        Row(
                            Modifier.fillMaxWidth()
                                .background(if (current) Color(0xFF202B3D) else Color(0xFF151A23), RoundedCornerShape(13.dp))
                                .clickable(enabled = !current) { onSelectLecture(item) }
                                .padding(13.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text((index + 1).toString().padStart(2, '0'), color = Color(0xFF7F8CA0), fontSize = 11.sp)
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(item.title, color = Color.White, fontSize = 13.sp, fontWeight = if (current) FontWeight.SemiBold else FontWeight.Medium, maxLines = 2)
                                Text(if (current) "NOW PLAYING" else formatWorkspaceDuration(item.durationSeconds),
                                    color = if (current) Color(0xFF9DB8FF) else Color(0xFF7F8CA0), fontSize = 10.sp)
                            }
                            if (current) Text("●", color = Color(0xFF9DB8FF), fontSize = 10.sp)
                            else Icon(Icons.Default.PlayArrow, null, tint = Color(0xFF9DA7B7))
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(30.dp))
    }
}

private fun formatWorkspaceTime(ms: Long): String {
    val total = ms / 1000L
    return "%d:%02d".format(total / 60L, total % 60L)
}

private fun formatWorkspaceDuration(seconds: Int): String {
    if (seconds <= 0) return "Lecture"
    return "%d:%02d".format(seconds / 60, seconds % 60)
}
