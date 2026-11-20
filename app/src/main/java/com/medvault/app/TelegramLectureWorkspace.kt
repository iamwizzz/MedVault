package com.medvault.app
import android.content.Context
import java.io.File
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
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
    onSelectLecture: (TelegramLecture) -> Unit
) {
    val context = LocalContext.current
    val prefs = remember(lecture.stableId) { context.getSharedPreferences("lecture_workspace", Context.MODE_PRIVATE) }
    var timestamps by remember(lecture.stableId) {
        mutableStateOf(prefs.getString("timestamps:${lecture.stableId}", "").orEmpty().split("|").mapNotNull {
            val p=it.split("::", limit=2); if(p.size==2) p[0].toLongOrNull()?.let { ms -> ms to p[1] } else null
        }.sortedBy { it.first })
    }
    var showDialog by remember(lecture.stableId) { mutableStateOf(false) }
    var timestampTitle by remember(lecture.stableId) { mutableStateOf("") }
    var pendingTime by remember(lecture.stableId) { mutableLongStateOf(0L) }
    var expanded by remember(lecture.stableId) { mutableStateOf(true) }
    var playlist by remember(lecture.stableId) { mutableStateOf<List<TelegramLecture>>(emptyList()) }
    var loading by remember(lecture.stableId) { mutableStateOf(true) }
    var error by remember(lecture.stableId) { mutableStateOf<String?>(null) }
    var thumbs by remember(lecture.stableId) { mutableStateOf<Map<Int,String>>(emptyMap()) }

    LaunchedEffect(lecture.chatId, lecture.topicId) {
        loading=true; error=null
        val auth=TelegramAuthManager.getInstance(context) {}
        auth.start()
        val repo=TelegramLibraryRepository(context,auth)
        val topic=TelegramForumTopic(lecture.chatId,lecture.topicId,lecture.title,lecture.topicId==0,false)
        repo.loadAllTopicMessages(topic) { result ->
            result.onSuccess { messages ->
                playlist=repo.extractLectures(topic,messages).sortedWith(
                    compareBy<TelegramLecture>{ lectureNumber(it.title) ?: Int.MAX_VALUE }.thenBy { it.messageId })
                loading=false
            }.onFailure { error=it.message ?: "Could not load this subject playlist."; loading=false }
        }
    }
    LaunchedEffect(playlist) {
        val auth=TelegramAuthManager.getInstance(context) {}; auth.start()
        playlist.mapNotNull{it.thumbnailFileId}.distinct().forEach { id ->
            if(thumbs.containsKey(id)) return@forEach
            auth.sendRequest(TdApi.DownloadFile(id,16,0L,0L,true)) { result ->
                val path=(result as? TdApi.File)?.local?.path
                if(!path.isNullOrBlank() && File(path).isFile) thumbs=thumbs+(id to path)
            }
        }
    }

    Column(Modifier.fillMaxWidth().verticalScroll(scrollState).background(Color(0xFF0B0D12))
        .padding(horizontal=18.dp,vertical=18.dp), verticalArrangement=Arrangement.spacedBy(22.dp)) {
        Column(verticalArrangement=Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment=Alignment.CenterVertically) {
                Icon(Icons.Default.Bookmark,null,tint=Color(0xFF9DB8FF))
                Spacer(Modifier.width(9.dp))
                Text("Timestamps",color=Color.White,fontSize=18.sp,fontWeight=FontWeight.SemiBold)
                Spacer(Modifier.weight(1f))
                Text("${timestamps.size}",color=Color(0xFF8792A3),fontSize=12.sp)
                TextButton(onClick={pendingTime=player.currentPosition.coerceAtLeast(0L);timestampTitle="";showDialog=true}) { Text("+ Add") }
            }
            if(timestamps.isEmpty()) Text("Save named moments while watching to jump back to important concepts.",color=Color(0xFF8792A3),fontSize=13.sp)
            timestamps.forEach { (ms,title) ->
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color(0xFF151A23))
                    .clickable{player.seekTo(ms)}.padding(start=14.dp,end=4.dp,top=8.dp,bottom=8.dp),verticalAlignment=Alignment.CenterVertically) {
                    Text(formatWorkspaceTime(ms),color=Color(0xFF9DB8FF),fontSize=13.sp,fontWeight=FontWeight.SemiBold)
                    Spacer(Modifier.width(12.dp))
                    Text(title,color=Color.White,fontSize=13.sp,modifier=Modifier.weight(1f),maxLines=2,overflow=TextOverflow.Ellipsis)
                    IconButton(onClick={timestamps=timestamps.filterNot{it.first==ms};saveTimestamps(prefs,lecture.stableId,timestamps)}) {
                        Icon(Icons.Default.Delete,"Delete timestamp",tint=Color(0xFF8994A6))
                    }
                }
            }
        }
        Column(verticalArrangement=Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth().clickable{expanded=!expanded}.padding(vertical=4.dp),verticalAlignment=Alignment.CenterVertically) {
                Icon(Icons.Default.PlaylistPlay,null,tint=Color(0xFF9DB8FF))
                Spacer(Modifier.width(9.dp))
                Text("This subject",color=Color.White,fontSize=18.sp,fontWeight=FontWeight.SemiBold)
                Spacer(Modifier.weight(1f))
                Text("${playlist.size} lectures",color=Color(0xFF8792A3),fontSize=12.sp)
                Icon(if(expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,"Toggle playlist",tint=Color(0xFF9DA7B7))
            }
            if(expanded) when {
                loading -> Box(Modifier.fillMaxWidth().padding(24.dp),contentAlignment=Alignment.Center){CircularProgressIndicator(color=Color(0xFF9DB8FF),modifier=Modifier.size(26.dp))}
                error!=null -> Text(error!!,color=Color(0xFFFFA4A4),fontSize=13.sp)
                playlist.isEmpty() -> Text("No playable lectures found in this subject.",color=Color(0xFF8792A3),fontSize=13.sp)
                else -> playlist.forEachIndexed { index,item ->
                    val current=item.stableId==lecture.stableId
                    val path=item.thumbnailFileId?.let{thumbs[it]}
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(15.dp))
                        .background(if(current) Color(0xFF202B3D) else Color(0xFF151A23))
                        .clickable(enabled=!current){onSelectLecture(item)}.padding(10.dp),verticalAlignment=Alignment.CenterVertically) {
                        Box(Modifier.width(112.dp).height(66.dp).clip(RoundedCornerShape(9.dp)).background(Color(0xFF252D3A)),contentAlignment=Alignment.Center) {
                            if(path!=null) AsyncImage(model=File(path),contentDescription="Lecture thumbnail",modifier=Modifier.fillMaxSize(),contentScale=ContentScale.Crop)
                            else Icon(Icons.Default.PlayArrow,null,tint=Color(0xFF9DA7B7),modifier=Modifier.size(27.dp))
                            Box(Modifier.align(Alignment.BottomEnd).padding(4.dp).background(Color(0xCC080B12),RoundedCornerShape(4.dp)).padding(horizontal=5.dp,vertical=2.dp)) {
                                Text(formatWorkspaceDuration(item.durationSeconds),color=Color.White,fontSize=9.sp)
                            }
                            if(current) Box(Modifier.align(Alignment.TopStart).padding(4.dp).background(Color(0xFF9DB8FF),RoundedCornerShape(4.dp)).padding(horizontal=5.dp,vertical=2.dp)) {
                                Text("PLAYING",color=Color(0xFF101722),fontSize=8.sp,fontWeight=FontWeight.Bold)
                            }
                        }
                        Spacer(Modifier.width(11.dp))
                        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(5.dp)) {
                            Text(item.title,color=Color.White,fontSize=13.sp,fontWeight=if(current) FontWeight.SemiBold else FontWeight.Medium,maxLines=2,overflow=TextOverflow.Ellipsis)
                            Text(lectureNumber(item.title)?.let{"LECTURE $it"} ?: "UNNUMBERED",color=if(current) Color(0xFF9DB8FF) else Color(0xFF8792A3),fontSize=9.sp,letterSpacing=0.8.sp)
                        }
                        if(!current) Icon(Icons.Default.PlayArrow,null,tint=Color(0xFF9DA7B7))
                    }
                }
            }
        }
        Spacer(Modifier.height(26.dp))
    }
    if(showDialog) AlertDialog(
        onDismissRequest={showDialog=false},containerColor=Color(0xFF1A202C),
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
            saveTimestamps(prefs,lecture.stableId,timestamps);showDialog=false
        }){Text("Save")}},
        dismissButton={TextButton(onClick={showDialog=false}){Text("Cancel")}}
    )
}
private fun saveTimestamps(prefs:android.content.SharedPreferences,id:String,items:List<Pair<Long,String>>) {
    prefs.edit().putString("timestamps:$id",items.joinToString("|"){"${it.first}::${it.second.replace("|"," ").replace("::",":")}"}).apply()
}
private fun lectureNumber(title:String):Int? =
    Regex("(?i)(?:^|\\D)(\\d{1,3})(?=\\s*[.)\\-:]|\\s+[A-Za-z]|$)").find(title.trim())?.groupValues?.getOrNull(1)?.toIntOrNull()
private fun formatWorkspaceTime(ms:Long):String { val s=ms/1000L; return "%d:%02d".format(s/60L,s%60L) }
private fun formatWorkspaceDuration(seconds:Int):String = if(seconds<=0) "Video" else "%d:%02d".format(seconds/60,seconds%60)
