package com.medvault.app

import androidx.compose.foundation.background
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
import java.time.temporal.ChronoUnit
import java.util.UUID

private val PCInk = Color(0xFFF5F6FA)
private val PCMuted = Color(0xFF9299AA)
private val PCAccent = Color(0xFF78AFFF)
private val PCZone get() = ZoneId.systemDefault()

@Composable
fun PlannerCalendarContent(
    database: PlannerDatabase,
    tasks: List<PlannerTaskEntity>,
    onAddSession: (LocalDate) -> Unit,
    onEditSession: (PlannerSessionEntity) -> Unit,
    onEditTask: (PlannerTaskEntity) -> Unit,
    onEditExam: (PlannerExamEntity) -> Unit
) {
    var month by remember { mutableStateOf(YearMonth.now()) }
    var selectedDate by remember { mutableStateOf(LocalDate.now()) }
    val from = remember(month) { month.atDay(1).atStartOfDay(PCZone).toInstant().toEpochMilli() }
    val until = remember(month) { month.plusMonths(1).atDay(1).atStartOfDay(PCZone).toInstant().toEpochMilli() }
    val sessions by database.sessions().observeBetween(from, until).collectAsState(initial = emptyList())
    val exams by database.exams().observeBetween(from, until).collectAsState(initial = emptyList())
    val selectedStart = selectedDate.atStartOfDay(PCZone).toInstant().toEpochMilli()
    val selectedEnd = selectedDate.plusDays(1).atStartOfDay(PCZone).toInstant().toEpochMilli()
    val sessionsForDay = sessions.filter { it.endAt > selectedStart && it.startAt < selectedEnd }
    val tasksForDay = tasks.filter { it.dueDate == selectedDate.toString() }
    val examsForDay = exams.filter { Instant.ofEpochMilli(it.examDate).atZone(PCZone).toLocalDate() == selectedDate }
    Column(Modifier.fillMaxSize()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { month = month.minusMonths(1); selectedDate = month.atDay(1) }) { Icon(Icons.Default.ChevronLeft, null, tint = PCInk) }
            Text(month.format(DateTimeFormatter.ofPattern("MMMM yyyy")), color = PCInk, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            IconButton(onClick = { month = month.plusMonths(1); selectedDate = month.atDay(1) }) { Icon(Icons.Default.ChevronRight, null, tint = PCInk) }
            TextButton(onClick = { month = YearMonth.now(); selectedDate = LocalDate.now() }) { Text("Today", color = PCAccent) }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            listOf("M", "T", "W", "T", "F", "S", "S").forEach {
                Text(it, color = PCMuted, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center, fontSize = 11.sp)
            }
        }
        val leading = month.atDay(1).dayOfWeek.value - 1
        val cells = List(leading) { null } + (1..month.lengthOfMonth()).map { month.atDay(it) }
        cells.chunked(7).forEach { week ->
            Row(Modifier.fillMaxWidth()) {
                week.forEach { date ->
                    Box(
                        Modifier
                            .weight(1f)
                            .height(43.dp)
                            .padding(2.dp)
                            .then(
                                if (date != null) Modifier
                                    .background(if (date == selectedDate) PCAccent.copy(alpha = 0.24f) else Color.Transparent, RoundedCornerShape(10.dp))
                                    .clickable { selectedDate = date }
                                else Modifier
                            ),
                        contentAlignment = Alignment.Center
                    ) {
                        if (date != null) {
                            val hasEvent = tasks.any { it.dueDate == date.toString() } ||
                                sessions.any { Instant.ofEpochMilli(it.startAt).atZone(PCZone).toLocalDate() == date } ||
                                exams.any { Instant.ofEpochMilli(it.examDate).atZone(PCZone).toLocalDate() == date }
                            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    date.dayOfMonth.toString(),
                                    color = if (date == selectedDate) PCAccent else PCInk,
                                    fontSize = 12.sp,
                                    fontWeight = if (date == LocalDate.now()) FontWeight.Bold else FontWeight.Normal
                                )
                                Box(Modifier.size(4.dp).background(if (hasEvent) PCAccent else Color.Transparent, RoundedCornerShape(50)))
                            }
                        }
                    }
                }
                repeat(7 - week.size) { Spacer(Modifier.weight(1f)) }
            }
        }
        HorizontalDivider(color = Color.White.copy(alpha = 0.08f), modifier = Modifier.padding(vertical = 8.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(selectedDate.format(DateTimeFormatter.ofPattern("EEEE, d MMM")), color = PCInk, fontWeight = FontWeight.SemiBold)
                Text("Agenda", color = PCMuted, fontSize = 11.sp)
            }
            TextButton(onClick = { onAddSession(selectedDate) }) { Icon(Icons.Default.Add, null); Text("Session") }
        }
        LazyColumn(verticalArrangement = Arrangement.spacedBy(7.dp), contentPadding = PaddingValues(bottom = 80.dp)) {
            if (examsForDay.isNotEmpty()) item { Text("EXAMS", color = PCMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold) }
            items(examsForDay, key = { "exam-${it.id}" }) { exam -> PCEvent(exam.name, "Exam · ${exam.type}", { onEditExam(exam) }) }
            if (sessionsForDay.isNotEmpty()) item { Text("STUDY SESSIONS", color = PCMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold) }
            items(sessionsForDay, key = { "session-${it.id}" }) { session ->
                PCEvent(
                    session.title,
                    "${Instant.ofEpochMilli(session.startAt).atZone(PCZone).format(DateTimeFormatter.ofPattern("HH:mm"))} – ${Instant.ofEpochMilli(session.endAt).atZone(PCZone).format(DateTimeFormatter.ofPattern("HH:mm"))}",
                    { onEditSession(session) }
                )
            }
            if (tasksForDay.isNotEmpty()) item { Text("TASKS", color = PCMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold) }
            items(tasksForDay, key = { "task-${it.id}" }) { task -> PCEvent(task.title, "${task.type} · ${task.status.lowercase()}", { onEditTask(task) }) }
            if (examsForDay.isEmpty() && sessionsForDay.isEmpty() && tasksForDay.isEmpty()) {
                item { PCEmpty("Nothing scheduled", "Select another date or add a task, exam or study session.") }
            }
        }
    }
}

@Composable
fun PlannerExamsContent(database: PlannerDatabase, subjects: List<PlannerSubjectEntity>, onAdd: () -> Unit, onEdit: (PlannerExamEntity) -> Unit) {
    val scope = rememberCoroutineScope()
    val toast = LocalLiquidToast.current
    val haptics = rememberMedVaultHaptics()
    val exams by database.exams().observeAll().collectAsState(initial = emptyList())
    val today = LocalDate.now()
    Column(Modifier.fillMaxSize()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("${exams.size} exams scheduled", color = PCMuted, fontSize = 12.sp, modifier = Modifier.weight(1f))
            TextButton(onClick = onAdd) { Icon(Icons.Default.Add, null); Text("Add exam") }
        }
        if (exams.isEmpty()) PCEmpty("No exams added", "Add internal, university, practical or viva exams.")
        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(bottom = 80.dp)) {
            items(exams, key = { it.id }) { exam ->
                val subjectNames by database.exams().observeSubjectNames(exam.id).collectAsState(initial = null)
                val examDate = Instant.ofEpochMilli(exam.examDate).atZone(PCZone).toLocalDate()
                val daysLeft = ChronoUnit.DAYS.between(today, examDate)
                val countdown = when {
                    daysLeft == 0L -> "TODAY"
                    daysLeft == 1L -> "1 day left"
                    daysLeft > 1L -> "$daysLeft days left"
                    else -> "Past"
                }
                Card(
                    Modifier.fillMaxWidth().liquidGlassCard(16.dp, PCAccent).clickable { onEdit(exam) },
                    colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                    shape = RoundedCornerShape(16.dp)
                ) {
                    Row(Modifier.fillMaxWidth().padding(13.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(exam.name, color = PCInk, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f, fill = false))
                                Surface(color = PCAccent.copy(alpha = 0.16f), shape = RoundedCornerShape(8.dp)) {
                                    Text(countdown, color = PCAccent, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp))
                                }
                            }
                            Text("${examDate.format(DateTimeFormatter.ofPattern("EEE, d MMM yyyy"))} · ${exam.type}", color = PCMuted, fontSize = 11.sp)
                            if (!subjectNames.isNullOrBlank()) Text(subjectNames!!, color = PCAccent, fontSize = 11.sp)
                        }
                        IconButton(onClick = {
                            scope.launch {
                                val linkedSubjectIds = database.exams().subjectIdsForExam(exam.id)
                                database.exams().deleteById(exam.id)
                                haptics(MedVaultHaptics.Kind.WARNING)
                                toast.show("Exam deleted", LiquidToastKind.INFO, "Undo") {
                                    scope.launch {
                                        database.exams().upsert(exam)
                                        if (linkedSubjectIds.isNotEmpty()) {
                                            database.exams().setExamSubjects(linkedSubjectIds.map { PlannerExamSubjectCrossRef(exam.id, it) })
                                        }
                                    }
                                }
                            }
                        }) { Icon(Icons.Default.DeleteOutline, "Delete exam", tint = PCMuted) }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlannerExamEditorSheet(
    initial: PlannerExamEntity?,
    subjects: List<PlannerSubjectEntity>,
    database: PlannerDatabase,
    onDismiss: () -> Unit,
    onSave: (PlannerExamEntity, Set<String>) -> Unit
) {
    val haptics = rememberMedVaultHaptics()
    val dateDefault = initial?.let { Instant.ofEpochMilli(it.examDate).atZone(PCZone).toLocalDate().toString() } ?: LocalDate.now().plusWeeks(2).toString()
    var name by remember(initial?.id) { mutableStateOf(initial?.name.orEmpty()) }
    var date by remember(initial?.id) { mutableStateOf(dateDefault) }
    var type by remember(initial?.id) { mutableStateOf(initial?.type ?: "Internal") }
    var notes by remember(initial?.id) { mutableStateOf(initial?.notes.orEmpty()) }
    val selectedIds = remember(initial?.id) { mutableStateListOf<String>() }
    var typeMenu by remember { mutableStateOf(false) }
    LaunchedEffect(initial?.id) {
        selectedIds.clear()
        if (initial != null) {
            val activeIds = subjects.map { it.id }.toSet()
            selectedIds.addAll(database.exams().subjectIdsForExam(initial.id).filter { it in activeIds })
        }
    }
    val parsedDate = runCatching { LocalDate.parse(date) }.getOrNull()
    val valid = name.isNotBlank() && parsedDate != null
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState, containerColor = Color(0xF5151E31), contentColor = PCInk) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 26.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            Text(if (initial == null) "Add exam" else "Edit exam", fontSize = 21.sp, fontWeight = FontWeight.Bold)
            OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text("Exam name *") }, singleLine = true)
            PlannerDatePickerField(label = "Exam date", date = parsedDate, onDateSelected = { date = it.toString() })
            Box {
                OutlinedButton(onClick = { typeMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(type) }
                DropdownMenu(typeMenu, { typeMenu = false }) {
                    listOf("Internal", "University", "Practical", "Viva", "Custom").forEach { option ->
                        DropdownMenuItem(text = { Text(option) }, onClick = { type = option; typeMenu = false })
                    }
                }
            }
            Text("Subjects", color = PCMuted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            subjects.forEach { subject ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(
                        checked = selectedIds.contains(subject.id),
                        onCheckedChange = { checked -> if (checked) selectedIds.add(subject.id) else selectedIds.remove(subject.id) }
                    )
                    Text(subject.name, color = PCInk, fontSize = 13.sp)
                }
            }
            OutlinedTextField(notes, { notes = it }, Modifier.fillMaxWidth(), label = { Text("Notes") }, minLines = 2)
            if (!valid) Text("Enter an exam name and a valid date.", color = Color(0xFFFFB27A), fontSize = 11.sp)
            Button(
                enabled = valid,
                onClick = {
                    val examDate = parsedDate!!.atStartOfDay(PCZone).toInstant().toEpochMilli()
                    haptics(MedVaultHaptics.Kind.SUCCESS)
                    onSave(
                        PlannerExamEntity(
                            id = initial?.id ?: UUID.randomUUID().toString(),
                            name = name.trim(),
                            type = type,
                            examDate = examDate,
                            notes = notes.trim(),
                            createdAt = initial?.createdAt ?: System.currentTimeMillis()
                        ),
                        selectedIds.toSet()
                    )
                },
                modifier = Modifier.fillMaxWidth(),
                colors = ButtonDefaults.buttonColors(containerColor = PCAccent, contentColor = Color(0xFF080B12))
            ) { Text("Save exam") }
        }
    }
}

@Composable
private fun PCEvent(title: String, detail: String, onClick: () -> Unit) {
    Card(
        Modifier.fillMaxWidth().liquidGlassCard(14.dp).clickable(onClick = onClick),
        colors = CardDefaults.cardColors(containerColor = Color.Transparent),
        shape = RoundedCornerShape(14.dp)
    ) {
        Column(Modifier.padding(11.dp)) {
            Text(title, color = PCInk, fontWeight = FontWeight.SemiBold)
            Text(detail, color = PCMuted, fontSize = 11.sp)
        }
    }
}

@Composable
private fun PCEmpty(title: String, detail: String) {
    Card(
        Modifier.fillMaxWidth().liquidGlassCard(16.dp),
        colors = CardDefaults.cardColors(containerColor = Color.Transparent),
        shape = RoundedCornerShape(16.dp)
    ) {
        Column(Modifier.fillMaxWidth().padding(17.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(title, color = PCInk, fontWeight = FontWeight.SemiBold)
            Text(detail, color = PCMuted, fontSize = 12.sp)
        }
    }
}
