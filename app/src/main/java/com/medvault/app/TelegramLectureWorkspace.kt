package com.medvault.app
import android.content.Context
import java.io.File
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.AccessTime
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PlaylistPlay
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.exoplayer.ExoPlayer
import coil.compose.AsyncImage
import org.drinkless.tdlib.TdApi

@Composable
internal fun TelegramLectureWorkspace(
    lecture: TelegramLecture,
    player: ExoPlayer,
    scrollState: androidx.compose.foundation.ScrollState,
    onSelectLecture: (TelegramLecture) -> Unit,
    watchRecords: List<WatchRecord>,
    activeEdition: MedVaultEdition,
    onDownloadLecture: (TelegramLecture) -> Unit,
    activeDownloads: List<ActiveDownload> = emptyList(),
    downloadedLectures: List<DownloadedLecture> = emptyList()
) {
    val context=LocalContext.current
    val prefs=remember(lecture.stableId){context.getSharedPreferences("lecture_workspace",Context.MODE_PRIVATE)}
    var timestamps by remember(lecture.stableId){
        mutableStateOf(prefs.getString("timestamps:${lecture.stableId}","").orEmpty().split("|").mapNotNull{
            val p=it.split("::",limit=2); if(p.size==2) p[0].toLongOrNull()?.let{ms->ms to p[1]} else null
        }.sortedBy{it.first})
    }
    var timestampsExpanded by remember(lecture.stableId){mutableStateOf(true)}
    var showDialog by remember(lecture.stableId){mutableStateOf(false)}
    var timestampTitle by remember(lecture.stableId){mutableStateOf("")}
    var pendingTime by remember(lecture.stableId){mutableLongStateOf(0L)}
    var playlist by remember(lecture.chatId,lecture.topicId){mutableStateOf<List<TelegramLecture>>(emptyList())}
    var loading by remember(lecture.chatId,lecture.topicId){mutableStateOf(true)}
    var error by remember(lecture.chatId,lecture.topicId){mutableStateOf<String?>(null)}
    var thumbs by remember(lecture.chatId,lecture.topicId){mutableStateOf<Map<Int,String>>(emptyMap())}
    val playlistState=rememberLazyListState()

    LaunchedEffect(lecture.chatId,lecture.topicId){
        loading=true; error=null
        val auth=TelegramAuthManager.getInstance(context){}; auth.start()
        val repo=TelegramLibraryRepository(context,auth)
        val topic=TelegramForumTopic(lecture.chatId,lecture.topicId,lecture.title,lecture.topicId==0,false)
        repo.loadAllTopicMessages(topic){result->
            result.onSuccess{messages->
                // Keep the complete chronological sequence. The list opens at the
                // currently playing item, so the next row is the next lecture.
                playlist=repo.extractLectures(topic,messages).sortedWith(
                    compareBy<TelegramLecture>{lectureNumber(it.title)?:Int.MAX_VALUE}.thenBy{it.messageId})
                loading=false
            }.onFailure{error=it.message?: "Could not load this subject playlist.";loading=false}
        }
    }
    val currentIndex=playlist.indexOfFirst{it.stableId==lecture.stableId}.coerceAtLeast(0)
    LaunchedEffect(playlist,lecture.stableId){
        if(playlist.isNotEmpty()) playlistState.scrollToItem(currentIndex)
    }
    LaunchedEffect(playlist){
        val auth=TelegramAuthManager.getInstance(context){};auth.start()
        playlist.mapNotNull{it.thumbnailFileId}.distinct().forEach{id->
            if(thumbs.containsKey(id)) return@forEach
            auth.sendRequest(TdApi.DownloadFile(id,16,0L,0L,true)){result->
                val path=(result as? TdApi.File)?.local?.path
                if(!path.isNullOrBlank()&&File(path).isFile) thumbs=thumbs+(id to path)
            }
        }
    }
    val cleanTitle=lecture.title.replace(Regex("(?i)\\.(mp4|mkv|webm|mov|m4v|avi|3gp)$"),"").trim()
    val currentDownload = activeDownloads.firstOrNull { it.fileId == lecture.stableId && it.status == DownloadStatus.DOWNLOADING }
    val isDownloaded = downloadedLectures.any { it.source == "telegram" && it.fileId == lecture.stableId && File(it.localPath).isFile }

    var selectedTab by remember(lecture.stableId){mutableIntStateOf(0)}
    var autoPlay by remember(lecture.chatId, lecture.topicId) { mutableStateOf(true) }
    var speed by remember(player) { mutableFloatStateOf(player.playbackParameters.speed) }
    val speedOptions = listOf(0.75f, 1f, 1.25f, 1.5f, 2f)
    DisposableEffect(player, playlist, currentIndex, autoPlay) {
        val listener = object : androidx.media3.common.Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == androidx.media3.common.Player.STATE_ENDED && autoPlay) {
                    playlist.getOrNull(currentIndex + 1)?.let(onSelectLecture)
                }
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener) }
    }
    Column(Modifier.fillMaxWidth().verticalScroll(scrollState).background(Color(0xFF0B0D12)).padding(start=16.dp,end=16.dp,top=15.dp,bottom=104.dp),verticalArrangement=Arrangement.spacedBy(15.dp)){
        Text(cleanTitle,color=Color.White,fontSize=19.sp,lineHeight=24.sp,fontWeight=FontWeight.SemiBold,maxLines=2,overflow=TextOverflow.Ellipsis)
        if (loading) {
            SkeletonBox(Modifier.fillMaxWidth(0.58f).height(14.dp), cornerRadius = 6.dp)
            SkeletonBox(Modifier.fillMaxWidth().height(42.dp), cornerRadius = 13.dp)
        } else {
            Text("LECTURE ${lectureNumber(lecture.title)?.toString() ?: (currentIndex+1).toString()} OF ${playlist.size.coerceAtLeast(1)}  •  ${formatWorkspaceDuration(lecture.durationSeconds)}",color=Color(0xFF8993A4),fontSize=11.sp,letterSpacing=0.35.sp)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Surface(Modifier.weight(1f).height(76.dp).liquidGlassCard(14.dp, Color(0xFFBF5AF2)), shape = RoundedCornerShape(14.dp), color = Color(0xFF171C26)) {
                    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                        LiquidBookmarkButton("video:${lecture.stableId}", lecture.title, "video", activeEdition, workspaceStyle = true)
                        Text("Bookmark", color = Color.White, fontSize = 10.sp)
                    }
                }
                PlayerWorkspaceAction("Timestamp", Icons.Default.AccessTime, Color(0xFF38BDF8), Modifier.weight(1f)) {
                    selectedTab = 1; pendingTime = player.currentPosition.coerceAtLeast(0L); timestampTitle = ""; showDialog = true
                }
                PlayerWorkspaceAction("${speed}x", Icons.Default.Speed, Color(0xFFFF9F0A), Modifier.weight(1f)) {
                    val next = speedOptions[(speedOptions.indexOf(speed).coerceAtLeast(0) + 1) % speedOptions.size]
                    speed = next; player.setPlaybackSpeed(next)
                }
                PlayerWorkspaceAction(
                    label = when {
                        isDownloaded -> "Saved"
                        currentDownload != null -> "${(currentDownload.progress * 100).toInt()}%"
                        else -> "Download"
                    },
                    icon = if (isDownloaded) Icons.Default.CheckCircle else Icons.Default.Download,
                    accent = if (isDownloaded) Color(0xFF30D158) else Color(0xFF0A84FF),
                    modifier = Modifier.weight(1f),
                    trailingProgress = currentDownload?.progress
                ) {
                    if (!isDownloaded && currentDownload == null) onDownloadLecture(lecture)
                }
            }
        }
        if(selectedTab==1){
            Column(verticalArrangement=Arrangement.spacedBy(10.dp)){
                Surface(Modifier.align(Alignment.Start).iosPressable(scaleDown = 0.94f){pendingTime=player.currentPosition.coerceAtLeast(0L);timestampTitle="";showDialog=true},shape=RoundedCornerShape(10.dp),color=Color(0xFF1D2A3D),border=androidx.compose.foundation.BorderStroke(1.dp,Color(0xFF344A69))){
                    Text("+ Add at current time",Modifier.padding(horizontal=12.dp,vertical=9.dp),color=Color(0xFF9DBEFF),fontSize=12.sp,fontWeight=FontWeight.SemiBold)
                }
                if(timestamps.isEmpty())Text("No timestamps yet",color=Color(0xFF7F8999),fontSize=12.sp,modifier=Modifier.padding(vertical=14.dp))
                timestamps.forEach{(ms,title)->
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(11.dp)).background(Color(0xFF151A23)).clickable{player.seekTo(ms)}.padding(start=12.dp,end=4.dp,top=7.dp,bottom=7.dp),verticalAlignment=Alignment.CenterVertically){
                        Text(formatWorkspaceTime(ms),color=Color(0xFF9DB8FF),fontSize=12.sp,fontWeight=FontWeight.SemiBold);Spacer(Modifier.width(10.dp))
                        Text(title,color=Color.White,fontSize=12.sp,modifier=Modifier.weight(1f),maxLines=1,overflow=TextOverflow.Ellipsis)
                        IconButton(onClick={timestamps=timestamps.filterNot{it.first==ms};saveTimestamps(prefs,lecture.stableId,timestamps)}){Icon(Icons.Default.Delete,"Delete timestamp",tint=Color(0xFF8994A6),modifier=Modifier.size(17.dp))}
                    }
                }
            }
        } else {
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                .background(Color(0xFF141922))
                .border(1.dp, Color.White.copy(alpha = 0.08f), RoundedCornerShape(18.dp))
                .padding(13.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text("UP NEXT", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    Text("${playlist.size} lectures in this subject", color = Color(0xFF8993A4), fontSize = 10.sp)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text("Auto-play", color = Color(0xFFB8C2D4), fontSize = 11.sp)
                    Switch(checked = autoPlay, onCheckedChange = { autoPlay = it })
                }
            }
            Column(verticalArrangement=Arrangement.spacedBy(12.dp)){
            when{
                loading->Column(verticalArrangement=Arrangement.spacedBy(10.dp)){ repeat(4) { SkeletonBox(Modifier.fillMaxWidth().height(78.dp), cornerRadius = 18.dp) } }
                error!=null->Text("Unable to load this playlist. Check Telegram connection and retry.",color=Color(0xFF8E8E93),fontSize=13.sp)
                playlist.isEmpty()->Text("No playable lectures found in this subject.",color=Color(0xFF8792A3),fontSize=13.sp)
                else->LazyColumn(state=playlistState,modifier=Modifier.fillMaxWidth().heightIn(max=560.dp),
                    verticalArrangement=Arrangement.spacedBy(10.dp)){
                    itemsIndexed(playlist,key={_,item->item.stableId}){index,item->
                        val current=item.stableId==lecture.stableId
                        val path=item.thumbnailFileId?.let{thumbs[it]}
                        val record = watchRecords.firstOrNull { it.accountId == "telegram-local" && it.fileId == item.stableId }
                        val completed = record?.completed == true
                        val progress = if (record != null && record.durationMs > 0L) (record.positionMs.toFloat() / record.durationMs.toFloat()).coerceIn(0f, 1f) else 0f
                        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(15.dp))
                            .background(if(current)Color(0xFF1C2737)else Color(0xFF141922))
                            .border(if(current) 1.4.dp else 0.6.dp, if(current) Color(0xFF86B8FF) else Color.White.copy(alpha = 0.045f), RoundedCornerShape(15.dp))
                            .iosPressable(scaleDown = 0.985f){if(!current)onSelectLecture(item)}.padding(8.dp),
                            verticalAlignment=Alignment.CenterVertically){
                            Box(Modifier.width(108.dp).height(61.dp).clip(RoundedCornerShape(9.dp)).background(Color(0xFF252D3A)),
                                contentAlignment=Alignment.Center){
                                if(path!=null)AsyncImage(model=File(path),contentDescription="Lecture thumbnail",
                                    modifier=Modifier.fillMaxSize(),contentScale=ContentScale.Crop)
                                else Icon(Icons.Default.PlayArrow,null,tint=Color(0xFF9DA7B7),modifier=Modifier.size(27.dp))
                                Box(Modifier.align(Alignment.BottomEnd).padding(4.dp).background(Color(0xCC080B12),RoundedCornerShape(4.dp)).padding(horizontal=5.dp,vertical=2.dp)){
                                    Text(formatWorkspaceDuration(item.durationSeconds),color=Color.White,fontSize=9.sp)
                                }
                            }
                            Spacer(Modifier.width(11.dp))
                            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(5.dp)){
                                Text(item.title.replace(Regex("(?i)\\.(mp4|mkv|webm|mov|m4v|avi|3gp)$"),""),
                                    color=Color.White,fontSize=13.sp,fontWeight=if(current)FontWeight.SemiBold else FontWeight.Medium,
                                    maxLines=2,overflow=TextOverflow.Ellipsis,lineHeight=17.sp)
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Text(lectureNumber(item.title)?.let{"LECTURE $it"}?: "LECTURE ${index+1}", color=if(current)Color(0xFF9DB8FF)else Color(0xFF8792A3),fontSize=9.sp,letterSpacing=0.8.sp)
                                    if (current) { Spacer(Modifier.width(7.dp)); Text("Playing", Modifier.clip(RoundedCornerShape(5.dp)).background(Color(0x223F83D8)).padding(horizontal=6.dp,vertical=2.dp), color=Color(0xFF9DB8FF), fontSize=8.sp, fontWeight=FontWeight.SemiBold) }
                                    else if (completed) { Spacer(Modifier.width(7.dp)); Text("✓ COMPLETED", color=Color(0xFF6ADBCB), fontSize=8.sp, fontWeight=FontWeight.Bold) }
                                }
                                if (!completed && progress > 0f) {
                                    Box(
                                        Modifier.fillMaxWidth().height(3.dp).clip(CircleShape)
                                            .background(Color.White.copy(alpha = 0.10f))
                                    ) {
                                        Box(
                                            Modifier.fillMaxWidth(progress).fillMaxHeight().clip(CircleShape)
                                                .background(Color(0xFF78AFFF))
                                        )
                                    }
                                }
                            }
                            Icon(Icons.Default.ChevronRight,null,tint=Color(0xFF647084),modifier=Modifier.size(18.dp))
                        }
                    }
                }
            }
        }
        }
        Spacer(Modifier.height(22.dp))
    }
    if(showDialog)AlertDialog(onDismissRequest={showDialog=false;context.findActivity()?.window?.decorView?.let{MedVaultHaptics.perform(it,MedVaultHaptics.Kind.LIGHT)}},containerColor=Color(0xFF1A202C),
        title={Text("Name this timestamp",color=Color.White)},
        text={Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
            Text(formatWorkspaceTime(pendingTime),color=Color(0xFF9DB8FF),fontWeight=FontWeight.SemiBold)
            OutlinedTextField(value=timestampTitle,onValueChange={timestampTitle=it},singleLine=true,
                placeholder={Text("e.g. Classification of glaucoma")},
                colors=OutlinedTextFieldDefaults.colors(focusedTextColor=Color.White,unfocusedTextColor=Color.White,
                    focusedBorderColor=Color(0xFF9DB8FF),unfocusedBorderColor=Color(0xFF424C5D)))
        }},
        confirmButton={TextButton(enabled=timestampTitle.isNotBlank(),onClick={
            timestamps=(timestamps.filterNot{it.first==pendingTime}+(pendingTime to timestampTitle.trim())).sortedBy{it.first}
            saveTimestamps(prefs,lecture.stableId,timestamps);showDialog=false;context.findActivity()?.window?.decorView?.let{MedVaultHaptics.perform(it,MedVaultHaptics.Kind.SUCCESS)}
        }){Text("Save")}},
        dismissButton={TextButton(onClick={showDialog=false}){Text("Cancel")}}
    )
}
}
@Composable
private fun PlayerWorkspaceAction(
    label: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    accent: Color,
    modifier: Modifier = Modifier,
    trailingProgress: Float? = null,
    onClick: () -> Unit
) {
    Surface(
        modifier = modifier.height(76.dp).liquidGlassCard(14.dp, accent)
            .iosPressable(scaleDown = 0.94f, onClick = onClick),
        shape = RoundedCornerShape(14.dp),
        color = Color(0xFF171C26)
    ) {
        Column(Modifier.fillMaxSize().padding(vertical = 7.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterVertically)) {
            Box(Modifier.size(36.dp).clip(CircleShape)
                .background(Color.White.copy(alpha = 0.075f))
                .border(1.dp, Color.White.copy(alpha = 0.12f), CircleShape),
                contentAlignment = Alignment.Center) {
                if (trailingProgress != null) {
                    CircularProgressIndicator(progress = { trailingProgress.coerceIn(0f, 1f) },
                        modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = accent, trackColor = Color.White.copy(alpha = 0.14f))
                } else {
                    Icon(icon, null, tint = accent, modifier = Modifier.size(20.dp))
                }
            }
            Text(label, color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Medium,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

private fun saveTimestamps(prefs: android.content.SharedPreferences, id: String, items: List<Pair<Long, String>>) {
    val serialized = items.joinToString(separator = "|") { item ->
        item.first.toString() + "::" + item.second.replace("|", " ").replace("::", ":")
    }
    prefs.edit().putString("timestamps:$id", serialized).apply()
}
private fun lectureNumber(title:String):Int?=
    Regex("(?i)(?:^|\\D)(\\d{1,3})(?=\\s*[.)\\-:]|\\s+[A-Za-z]|$)").find(title.trim())?.groupValues?.getOrNull(1)?.toIntOrNull()
private fun formatWorkspaceTime(ms:Long):String{val s=ms/1000L;return "%d:%02d".format(s/60L,s%60L)}
private fun formatWorkspaceDuration(seconds:Int):String=if(seconds<=0)"Video" else formatDurationSeconds(seconds.toLong())
