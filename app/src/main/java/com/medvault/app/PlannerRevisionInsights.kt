package com.medvault.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val PIInk = Color(0xFFF5F6FA)
private val PIMuted = Color(0xFF9299AA)
private val PIAccent = Color(0xFF78AFFF)
private val PIZone = ZoneId.systemDefault()

@Composable
fun PlannerRevisionContent(
    tasks: List<PlannerTaskEntity>,
    onToggle: (PlannerTaskEntity) -> Unit,
    onEdit: (PlannerTaskEntity) -> Unit,
    onDelete: (PlannerTaskEntity) -> Unit,
    onMoveOverdueToday: () -> Unit = {},
    onScheduleRepeat: (PlannerTaskEntity, Long) -> Unit = { _, _ -> }
) {
    val today = LocalDate.now()
    val overdue = tasks.filter { it.status != "COMPLETED" && it.dueDate.isNotBlank() && runCatching { LocalDate.parse(it.dueDate).isBefore(today) }.getOrDefault(false) }
    val upcoming = tasks.filter { it.status != "COMPLETED" && it.dueDate.isNotBlank() && runCatching { !LocalDate.parse(it.dueDate).isBefore(today) }.getOrDefault(false) }
    val unscheduled = tasks.filter { it.status != "COMPLETED" && it.dueDate.isBlank() }
    val completed = tasks.filter { it.status == "COMPLETED" }
    LazyColumn(verticalArrangement = Arrangement.spacedBy(9.dp), contentPadding = PaddingValues(bottom = 100.dp)) {
        item {
            Text("Spaced revision queue", color = PIMuted, fontSize = 12.sp)
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                PIStat("Overdue", overdue.size.toString(), Color(0xFFFFB27A))
                PIStat("Upcoming", upcoming.size.toString(), PIAccent)
                PIStat("Done", completed.size.toString(), Color(0xFF82D6B0))
            }
        }
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                PISection("OVERDUE", overdue.size, Modifier.weight(1f))
                if (overdue.isNotEmpty()) {
                    TextButton(onClick = onMoveOverdueToday) {
                        Text("Move all to today", color = Color(0xFFFFB27A), fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
        if (overdue.isEmpty()) item { PIEmpty("Nothing overdue", "Revision tasks past their due date appear here.") }
        items(overdue, key = { it.id }) { task -> PIRevisionTask(task, onToggle, onEdit, onDelete, onScheduleRepeat) }
        item { PISection("UPCOMING", upcoming.size) }
        if (upcoming.isEmpty()) item { PIEmpty("No upcoming revisions", "Add a due date to organise revision work.") }
        items(upcoming, key = { it.id }) { task -> PIRevisionTask(task, onToggle, onEdit, onDelete, onScheduleRepeat) }
        item { PISection("UNSCHEDULED", unscheduled.size) }
        if (unscheduled.isEmpty()) item { PIEmpty("Queue is clear", "Revision tasks without a due date appear here.") }
        items(unscheduled, key = { it.id }) { task -> PIRevisionTask(task, onToggle, onEdit, onDelete, onScheduleRepeat) }
        item { PISection("COMPLETED", completed.size) }
        items(completed, key = { it.id }) { task -> PIRevisionTask(task, onToggle, onEdit, onDelete, onScheduleRepeat) }
    }
}

@Composable
private fun PIRevisionTask(
    task: PlannerTaskEntity,
    onToggle: (PlannerTaskEntity) -> Unit,
    onEdit: (PlannerTaskEntity) -> Unit,
    onDelete: (PlannerTaskEntity) -> Unit,
    onScheduleRepeat: (PlannerTaskEntity, Long) -> Unit
) {
    Card(
        Modifier.fillMaxWidth().liquidGlassCard(16.dp),
        colors = CardDefaults.cardColors(containerColor = Color.Transparent),
        shape = RoundedCornerShape(16.dp)
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 9.dp, vertical = 7.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Checkbox(checked = task.status == "COMPLETED", onCheckedChange = { onToggle(task) }, colors = CheckboxDefaults.colors(checkedColor = PIAccent))
                Column(Modifier.weight(1f)) {
                    Text(task.title, color = PIInk, fontWeight = FontWeight.SemiBold)
                    val due = task.dueDate.takeIf { it.isNotBlank() }?.let { "Due $it" } ?: "No due date"
                    Text(listOfNotNull(task.subjectName.takeIf { it.isNotBlank() }, due, task.priority).joinToString(" · "), color = PIMuted, fontSize = 11.sp)
                }
                TextButton(onClick = { onEdit(task) }) { Text("Edit", color = PIAccent) }
                IconButton(onClick = { onDelete(task) }) { Text("×", color = PIMuted, fontSize = 20.sp) }
            }
            if (task.status == "COMPLETED") {
                Row(Modifier.padding(start = 10.dp, bottom = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Repeat:", color = PIMuted, fontSize = 10.sp, modifier = Modifier.align(Alignment.CenterVertically))
                    listOf(1L, 3L, 7L, 14L).forEach { days ->
                        Surface(
                            color = PIAccent.copy(alpha = 0.14f),
                            shape = RoundedCornerShape(8.dp),
                            modifier = Modifier.clickable { onScheduleRepeat(task, days) }
                        ) {
                            Text("+${days}d", color = PIAccent, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp))
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun PlannerInsightsContent(tasks: List<PlannerTaskEntity>, subjects: List<PlannerSubjectEntity>, database: PlannerDatabase) {
    val today = LocalDate.now()
    val weekStart = today.with(DayOfWeek.MONDAY)
    val from = remember(weekStart) { weekStart.atStartOfDay(PIZone).toInstant().toEpochMilli() }
    val until = remember(today) { today.plusDays(1).atStartOfDay(PIZone).toInstant().toEpochMilli() }
    val sessions by database.sessions().observeBetween(from, until).collectAsState(initial = emptyList())
    val completedTasks = tasks.count { it.status == "COMPLETED" }
    val pendingTasks = tasks.size - completedTasks
    val completion = if (tasks.isEmpty()) 0 else completedTasks * 100 / tasks.size
    val revisionTasks = tasks.filter { it.type.equals("Revision", true) }
    val completedRevision = revisionTasks.count { it.status == "COMPLETED" }
    val completedSessions = sessions.filter { it.status == "COMPLETED" }
    val recordedMinutes = completedSessions.sumOf { it.actualDurationMinutes ?: 0 }
    val dailyMinutes = (0..6).map { offset ->
        val date = weekStart.plusDays(offset.toLong())
        val total = completedSessions.filter { Instant.ofEpochMilli(it.startAt).atZone(PIZone).toLocalDate() == date }.sumOf { it.actualDurationMinutes ?: 0 }
        date to total
    }
    val maxMinutes = (dailyMinutes.maxOfOrNull { it.second } ?: 0).coerceAtLeast(1)
    val subjectMinutes = completedSessions.groupBy { it.subjectId }.map { (id, entries) ->
        val name = subjects.firstOrNull { it.id == id }?.name ?: "Focus / Unassigned"
        name to entries.sumOf { it.actualDurationMinutes ?: 0 }
    }.filter { it.second > 0 }.sortedByDescending { it.second }.take(5)
    LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp), contentPadding = PaddingValues(bottom = 100.dp)) {
        item {
            Text("A factual snapshot of your planner activity.", color = PIMuted, fontSize = 12.sp)
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                PIStat("Tasks", tasks.size.toString(), PIAccent)
                PIStat("Completed", completedTasks.toString(), Color(0xFF82D6B0))
                PIStat("Pending", pendingTasks.toString(), Color(0xFFFFB27A))
            }
        }
        item {
            PICard("TASK COMPLETION") {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("$completion%", color = PIAccent, fontSize = 30.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.width(12.dp))
                    Text("$completedTasks of ${tasks.size} tasks completed", color = PIMuted, fontSize = 12.sp)
                }
                LinearProgressIndicator(progress = { completion / 100f }, modifier = Modifier.fillMaxWidth().height(7.dp), color = PIAccent, trackColor = Color.White.copy(alpha = 0.08f))
            }
        }
        item {
            PICard("THIS WEEK · STUDY SESSIONS") {
                Text("${completedSessions.size} completed sessions", color = PIInk, fontWeight = FontWeight.SemiBold)
                Text("${recordedMinutes / 60}h ${recordedMinutes % 60}m recorded study time", color = PIAccent, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                Text("Includes Focus/Pomodoro sessions logged from My Day.", color = PIMuted, fontSize = 10.sp)
                dailyMinutes.forEach { (date, minutes) ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(date.format(DateTimeFormatter.ofPattern("EEE")), color = PIMuted, fontSize = 11.sp, modifier = Modifier.width(34.dp))
                        Box(Modifier.weight(1f).height(7.dp).background(Color.White.copy(alpha = 0.07f), RoundedCornerShape(8.dp))) {
                            Box(Modifier.fillMaxWidth(minutes.toFloat() / maxMinutes).fillMaxHeight().background(PIAccent, RoundedCornerShape(8.dp)))
                        }
                        Text(if (minutes == 0) "—" else "${minutes}m", color = PIInk, fontSize = 10.sp, modifier = Modifier.width(42.dp))
                    }
                }
            }
        }
        item {
            PICard("STUDY TIME BY SUBJECT") {
                if (subjectMinutes.isEmpty()) Text("No completed study sessions with recorded duration yet.", color = PIMuted, fontSize = 12.sp)
                subjectMinutes.forEach { (name, minutes) ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(name, color = PIInk, fontSize = 12.sp, modifier = Modifier.weight(1f))
                        Text("${minutes / 60}h ${minutes % 60}m", color = PIAccent, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
        item {
            PICard("REVISION PROGRESS") {
                Text("$completedRevision of ${revisionTasks.size} revision tasks completed", color = PIInk, fontWeight = FontWeight.SemiBold)
                val percent = if (revisionTasks.isEmpty()) 0 else completedRevision * 100 / revisionTasks.size
                LinearProgressIndicator(progress = { percent / 100f }, modifier = Modifier.fillMaxWidth().height(7.dp), color = PIAccent, trackColor = Color.White.copy(alpha = 0.08f))
            }
        }
    }
}

@Composable
private fun PICard(title: String, content: @Composable ColumnScope.() -> Unit) {
    Card(Modifier.fillMaxWidth().liquidGlassCard(18.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(18.dp)) {
        Column(Modifier.fillMaxWidth().padding(15.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            Text(title, color = PIMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.1.sp)
            content()
        }
    }
}

@Composable
private fun RowScope.PIStat(label: String, value: String, color: Color) {
    Surface(Modifier.weight(1f).liquidGlassCard(14.dp, color), color = Color.Transparent, shape = RoundedCornerShape(14.dp)) {
        Column(Modifier.padding(11.dp)) {
            Text(value, color = color, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Text(label, color = PIMuted, fontSize = 10.sp)
        }
    }
}

@Composable
private fun PISection(title: String, count: Int, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = PIMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.1.sp, modifier = Modifier.weight(1f))
        Text(count.toString(), color = PIAccent, fontSize = 11.sp)
    }
}

@Composable
private fun PIEmpty(title: String, detail: String) {
    Card(Modifier.fillMaxWidth().liquidGlassCard(15.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(15.dp)) {
        Column(Modifier.fillMaxWidth().padding(15.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(title, color = PIInk, fontWeight = FontWeight.SemiBold)
            Text(detail, color = PIMuted, fontSize = 11.sp)
        }
    }
}
