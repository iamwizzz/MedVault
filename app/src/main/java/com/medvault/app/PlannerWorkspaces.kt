package com.medvault.app
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import java.time.*
import java.time.format.DateTimeFormatter
import java.util.UUID

private val PWInk = Color(0xFFF5F6FA)
private val PWMuted = Color(0xFF9299AA)
private val PWPanel = Color(0xFF171D30)
private val PWAccent = Color(0xFF78AFFF)
private val PWFormat = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm")

@Composable
fun PlannerSubjectTopicsContent(subject: PlannerSubjectEntity, database: PlannerDatabase, onBack: () -> Unit, onAddSession: () -> Unit) {
    val scope = rememberCoroutineScope()
    val topics by database.topics().observeForSubject(subject.id).collectAsState(initial = emptyList())
    var editing by remember { mutableStateOf<PlannerTopicEntity?>(null) }
    var parent by remember { mutableStateOf<PlannerTopicEntity?>(null) }
    var showEditor by remember { mutableStateOf(false) }
    val roots = topics.filter { it.parentTopicId == null }
    Column(Modifier.fillMaxSize()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, null); Text("Subjects") }
            Spacer(Modifier.weight(1f))
            TextButton(onClick = onAddSession) { Icon(Icons.Default.Schedule, null); Text("Session") }
        }
        Text(subject.name, color = PWInk, fontSize = 21.sp, fontWeight = FontWeight.Bold)
        Text("${topics.size} topics", color = PWMuted, fontSize = 12.sp)
        Button(onClick = { editing = null; parent = null; showEditor = true }, colors = ButtonDefaults.buttonColors(containerColor = PWAccent, contentColor = Color(0xFF080B12))) { Icon(Icons.Default.Add, null); Text("Add topic") }
        if (roots.isEmpty()) { PWEmpty("No topics yet", "Create topics and optional subtopics for this subject.") }
        LazyColumn(verticalArrangement = Arrangement.spacedBy(9.dp), contentPadding = PaddingValues(bottom = 80.dp)) {
            items(roots, key = { it.id }) { root ->
                val children = topics.filter { it.parentTopicId == root.id }
                Card(colors = CardDefaults.cardColors(containerColor = PWPanel), shape = RoundedCornerShape(16.dp)) {
                    Column(Modifier.fillMaxWidth().padding(12.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) { Text(root.name, color = PWInk, fontWeight = FontWeight.SemiBold); Text("${children.size} subtopics", color = PWMuted, fontSize = 11.sp) }
                            IconButton(onClick = { editing = root; parent = null; showEditor = true }) { Icon(Icons.Default.Edit, null, tint = PWMuted) }
                            IconButton(onClick = { scope.launch { database.topics().archive(root.id) } }) { Icon(Icons.Default.Archive, null, tint = PWMuted) }
                            IconButton(onClick = { editing = null; parent = root; showEditor = true }) { Icon(Icons.Default.Add, "Add subtopic", tint = PWAccent) }
                        }
                        children.forEach { child ->
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text("↳  ${child.name}", color = PWInk, modifier = Modifier.weight(1f), fontSize = 13.sp)
                                IconButton(onClick = { editing = child; parent = null; showEditor = true }) { Icon(Icons.Default.Edit, null, tint = PWMuted) }
                                IconButton(onClick = { scope.launch { database.topics().archive(child.id) } }) { Icon(Icons.Default.Archive, null, tint = PWMuted) }
                            }
                        }
                    }
                }
            }
        }
    }
    if (showEditor) {
        var name by remember(editing?.id, parent?.id) { mutableStateOf(editing?.name.orEmpty()) }
        AlertDialog(onDismissRequest = { showEditor = false }, title = { Text(if (parent != null) "New subtopic" else if (editing == null) "New topic" else "Rename topic") },
            text = { OutlinedTextField(name, { name = it }, label = { Text("Name") }, singleLine = true) },
            confirmButton = { TextButton(enabled = name.isNotBlank(), onClick = {
                val old = editing; val parentTopic = parent
                scope.launch { database.topics().upsert(PlannerTopicEntity(id = old?.id ?: UUID.randomUUID().toString(), subjectId = subject.id, name = name.trim(), parentTopicId = old?.parentTopicId ?: parentTopic?.id, createdAt = old?.createdAt ?: System.currentTimeMillis())) }
                showEditor = false
            }) { Text("Save", color = PWAccent) } },
            dismissButton = { TextButton(onClick = { showEditor = false }) { Text("Cancel") } }, containerColor = Color(0xFF151E31), titleContentColor = PWInk)
    }
}

@Composable
fun PlannerMyDayContent(database: PlannerDatabase, tasks: List<PlannerTaskEntity>, onAddSession: () -> Unit, onEditSession: (PlannerSessionEntity) -> Unit, onEditTask: (PlannerTaskEntity) -> Unit) {
    val scope = rememberCoroutineScope()
    val today = LocalDate.now()
    val zone = ZoneId.systemDefault()
    val from = remember(today) { today.atStartOfDay(zone).toInstant().toEpochMilli() }
    val until = remember(today) { today.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli() }
    val sessions by database.sessions().observeBetween(from, until).collectAsState(initial = emptyList())
    var completingSession by remember { mutableStateOf<PlannerSessionEntity?>(null) }
    var deletingSession by remember { mutableStateOf<PlannerSessionEntity?>(null) }
    var actualMinutes by remember { mutableStateOf("") }
    val due = tasks.filter { it.dueDate == today.toString() && it.status != "COMPLETED" }
    val unscheduled = tasks.filter { it.dueDate.isBlank() && it.status != "COMPLETED" }
    Column(Modifier.fillMaxSize()) {
        Text(today.format(DateTimeFormatter.ofPattern("EEEE, d MMMM")), color = PWMuted, fontSize = 13.sp)
        Row(verticalAlignment = Alignment.CenterVertically) { Text("Study sessions", color = PWInk, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f)); TextButton(onClick = onAddSession) { Icon(Icons.Default.Add, null); Text("Plan session") } }
        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(bottom = 90.dp)) {
            if (sessions.isEmpty()) item { PWEmpty("No sessions planned", "Add a time block, linked to a task or independent.") }
            items(sessions, key = { it.id }) { session ->
                Card(colors = CardDefaults.cardColors(containerColor = PWPanel), shape = RoundedCornerShape(15.dp)) {
                    Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(session.title, color = PWInk, fontWeight = FontWeight.SemiBold)
                            Text("${Instant.ofEpochMilli(session.startAt).atZone(zone).format(DateTimeFormatter.ofPattern("HH:mm"))} – ${Instant.ofEpochMilli(session.endAt).atZone(zone).format(DateTimeFormatter.ofPattern("HH:mm"))}", color = PWMuted, fontSize = 12.sp)
                            Text(session.status.lowercase().replaceFirstChar { it.uppercase() }, color = PWAccent, fontSize = 10.sp)
                        }
                        TextButton(onClick = { onEditSession(session) }) { Text("Edit") }
                        if (session.status == "PLANNED") {
                            TextButton(onClick = {
                                completingSession = session
                                actualMinutes = ((session.endAt - session.startAt) / 60000).toInt().coerceAtLeast(1).toString()
                            }) { Text("Done") }
                            TextButton(onClick = { scope.launch { database.sessions().updateCompletion(session.id, "SKIPPED", null) } }) { Text("Skip") }
                        }
                        IconButton(onClick = { deletingSession = session }) { Icon(Icons.Default.DeleteOutline, "Delete session", tint = PWMuted) }
                    }
                }
            }
            item { Text("Due today", color = PWInk, fontWeight = FontWeight.SemiBold) }
            if (due.isEmpty()) item { Text("No tasks due today.", color = PWMuted, fontSize = 12.sp) }
            items(due, key = { "due-${it.id}" }) { t -> PWTask(t, { scope.launch { database.tasks().upsert(t.copy(status = "COMPLETED", completedAt = System.currentTimeMillis())) } }, { onEditTask(t) }) }
            item { Text("Unscheduled tasks", color = PWInk, fontWeight = FontWeight.SemiBold) }
            if (unscheduled.isEmpty()) item { Text("No unscheduled tasks.", color = PWMuted, fontSize = 12.sp) }
            items(unscheduled.take(8), key = { "unscheduled-${it.id}" }) { t -> PWTask(t, {}, { onEditTask(t) }) }
        }
    }
    deletingSession?.let { session ->
        AlertDialog(
            onDismissRequest = { deletingSession = null },
            containerColor = Color(0xFF151E31),
            title = { Text("Delete study session?", color = PWInk) },
            text = { Text("${session.title} will be removed. Any linked task will remain unchanged.", color = PWMuted) },
            confirmButton = { TextButton(onClick = { scope.launch { database.sessions().deleteById(session.id) }; deletingSession = null }) { Text("Delete", color = Color(0xFFFF8B8B)) } },
            dismissButton = { TextButton(onClick = { deletingSession = null }) { Text("Cancel", color = PWMuted) } }
        )
    }
    completingSession?.let { session ->
        val minutes = actualMinutes.toIntOrNull()
        AlertDialog(
            onDismissRequest = { completingSession = null },
            containerColor = Color(0xFF151E31),
            title = { Text("Record actual study time", color = PWInk) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(session.title, color = PWMuted, fontSize = 12.sp)
                    OutlinedTextField(
                        value = actualMinutes,
                        onValueChange = { actualMinutes = it.filter(Char::isDigit).take(4) },
                        label = { Text("Actual minutes") },
                        singleLine = true
                    )
                    Text("The scheduled duration is prefilled. Change it to the time you actually studied.", color = PWMuted, fontSize = 11.sp)
                }
            },
            confirmButton = {
                TextButton(
                    enabled = minutes != null && minutes in 1..1440,
                    onClick = {
                        scope.launch { database.sessions().updateCompletion(session.id, "COMPLETED", minutes) }
                        completingSession = null
                    }
                ) { Text("Save", color = PWAccent) }
            },
            dismissButton = { TextButton(onClick = { completingSession = null }) { Text("Cancel", color = PWMuted) } }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlannerSessionEditorSheet(initial: PlannerSessionEntity?, tasks: List<PlannerTaskEntity>, subjects: List<PlannerSubjectEntity>, topics: List<PlannerTopicEntity>, onDismiss: () -> Unit, onHasOverlap: suspend (PlannerSessionEntity) -> Boolean, onSave: (PlannerSessionEntity) -> Unit) {
    val scope = rememberCoroutineScope()
    val zone = ZoneId.systemDefault()
    val startDefault = LocalDateTime.now().withSecond(0).withNano(0).plusMinutes(30)
    var title by remember(initial?.id) { mutableStateOf(initial?.title.orEmpty()) }
    var start by remember(initial?.id) { mutableStateOf(initial?.let { Instant.ofEpochMilli(it.startAt).atZone(zone).toLocalDateTime() } ?: startDefault) }
    var end by remember(initial?.id) { mutableStateOf(initial?.let { Instant.ofEpochMilli(it.endAt).atZone(zone).toLocalDateTime() } ?: startDefault.plusHours(1)) }
    var taskId by remember(initial?.id) { mutableStateOf(initial?.taskId) }
    var subjectId by remember(initial?.id) { mutableStateOf(initial?.subjectId) }
    var topicId by remember(initial?.id) { mutableStateOf(initial?.topicId) }
    var notes by remember(initial?.id) { mutableStateOf(initial?.notes.orEmpty()) }
    var taskMenu by remember { mutableStateOf(false) }
    var subjectMenu by remember { mutableStateOf(false) }
    var topicMenu by remember { mutableStateOf(false) }
    var overlappingSession by remember { mutableStateOf<PlannerSessionEntity?>(null) }
    var pendingSave by remember { mutableStateOf<PlannerSessionEntity?>(null) }
    val valid = title.isNotBlank() && end.isAfter(start)
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Color(0xFF151E31), contentColor = PWInk) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(if (initial == null) "Plan study session" else "Edit study session", fontSize = 21.sp, fontWeight = FontWeight.Bold)
            OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth(), label = { Text("Title *") }, singleLine = true)
            PlannerDateTimePickerField("Starts", start) { start = it }
            PlannerDateTimePickerField("Ends", end) { end = it }
            Box { OutlinedButton(onClick = { taskMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(tasks.firstOrNull { it.id == taskId }?.title ?: "Independent session") }
                DropdownMenu(taskMenu, { taskMenu = false }) { DropdownMenuItem(text = { Text("Independent session") }, onClick = { taskId = null; taskMenu = false }); tasks.filter { it.status != "COMPLETED" }.forEach { t -> DropdownMenuItem(text = { Text(t.title) }, onClick = { taskId = t.id; subjectId = t.subjectId; topicId = t.topicId; if (title.isBlank()) title = t.title; taskMenu = false }) } } }
            Box { OutlinedButton(onClick = { subjectMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(subjects.firstOrNull { it.id == subjectId }?.name ?: "No subject") }
                DropdownMenu(subjectMenu, { subjectMenu = false }) { DropdownMenuItem(text = { Text("No subject") }, onClick = { subjectId = null; topicId = null; subjectMenu = false }); subjects.forEach { s -> DropdownMenuItem(text = { Text(s.name) }, onClick = { subjectId = s.id; topicId = null; subjectMenu = false }) } } }
            Box { OutlinedButton(onClick = { topicMenu = true }, modifier = Modifier.fillMaxWidth(), enabled = subjectId != null) { Text(topics.firstOrNull { it.id == topicId }?.name ?: "No topic") }
                DropdownMenu(topicMenu, { topicMenu = false }) { DropdownMenuItem(text = { Text("No topic") }, onClick = { topicId = null; topicMenu = false }); topics.filter { it.subjectId == subjectId }.forEach { t -> DropdownMenuItem(text = { Text(t.name) }, onClick = { topicId = t.id; topicMenu = false }) } } }
            OutlinedTextField(notes, { notes = it }, Modifier.fillMaxWidth(), label = { Text("Notes") }, minLines = 2)
            if (!valid) Text("Enter valid dates. End must be after start.", color = Color(0xFFFFB27A), fontSize = 11.sp)
            Button(enabled = valid, onClick = {
                val linkedTask = tasks.firstOrNull { it.id == taskId }
                val resolvedSubjectId = linkedTask?.subjectId ?: subjectId
                val resolvedTopicId = (linkedTask?.topicId ?: topicId)?.takeIf { selectedId ->
                    topics.any { it.id == selectedId && it.subjectId == resolvedSubjectId }
                }
                val session = PlannerSessionEntity(
                    id = initial?.id ?: UUID.randomUUID().toString(),
                    title = title.trim(),
                    taskId = taskId,
                    subjectId = resolvedSubjectId,
                    topicId = resolvedTopicId,
                    startAt = start.atZone(zone).toInstant().toEpochMilli(),
                    endAt = end.atZone(zone).toInstant().toEpochMilli(),
                    status = initial?.status ?: "PLANNED",
                    actualDurationMinutes = initial?.actualDurationMinutes,
                    notes = notes.trim(),
                    createdAt = initial?.createdAt ?: System.currentTimeMillis()
                )
                scope.launch {
                    if (session.status == "PLANNED" && onHasOverlap(session)) {
                        pendingSave = session
                    } else {
                        onSave(session)
                    }
                }
            }, modifier = Modifier.fillMaxWidth(), colors = ButtonDefaults.buttonColors(containerColor = PWAccent, contentColor = Color(0xFF080B12))) { Text(if (initial == null) "Save session" else "Save changes") }
            pendingSave?.let { session ->
                AlertDialog(
                    onDismissRequest = { pendingSave = null },
                    containerColor = Color(0xFF151E31),
                    title = { Text("Time conflict", color = PWInk) },
                    text = { Text("Another planned session overlaps this time. Save anyway?", color = PWMuted) },
                    confirmButton = { TextButton(onClick = { onSave(session); pendingSave = null }) { Text("Save anyway", color = PWAccent) } },
                    dismissButton = { TextButton(onClick = { pendingSave = null }) { Text("Change time", color = PWMuted) } }
                )
            }
        }
    }
}

@Composable private fun PWEmpty(title: String, detail: String) { Card(colors = CardDefaults.cardColors(containerColor = PWPanel), shape = RoundedCornerShape(16.dp)) { Column(Modifier.fillMaxWidth().padding(18.dp), horizontalAlignment = Alignment.CenterHorizontally) { Text(title, color = PWInk, fontWeight = FontWeight.SemiBold); Text(detail, color = PWMuted, fontSize = 12.sp) } } }
@Composable private fun PWTask(task: PlannerTaskEntity, onDone: () -> Unit, onEdit: () -> Unit) { Card(Modifier.fillMaxWidth().clickable(onClick = onEdit), colors = CardDefaults.cardColors(containerColor = PWPanel), shape = RoundedCornerShape(14.dp)) { Row(Modifier.padding(11.dp), verticalAlignment = Alignment.CenterVertically) { Text(task.title, color = PWInk, modifier = Modifier.weight(1f)); TextButton(onClick = onDone) { Text("Done") } } } }
