package com.medvault.app

import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.ContextCompat
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.togetherWith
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.launch
import androidx.compose.runtime.LaunchedEffect
import java.util.UUID

private val PlannerBg = Color(0xFF080B12)
private val PlannerPanel = Color(0xFF171D30)
private val PlannerAccent = Color(0xFF78AFFF)
private val PlannerMuted = Color(0xFF9299AA)
private val PlannerInk = Color(0xFFF5F6FA)

private enum class PlannerDestination(val label: String, val icon: androidx.compose.ui.graphics.vector.ImageVector) {
    OVERVIEW("Overview", Icons.Default.Dashboard),
    MY_DAY("My Day", Icons.Default.Today),
    CALENDAR("Calendar", Icons.Default.CalendarMonth),
    TASKS("Tasks", Icons.Default.CheckCircle),
    SUBJECTS("Subjects", Icons.Default.MenuBook),
    EXAMS("Exams", Icons.Default.School),
    REVISION("Revision", Icons.Default.Replay),
    INSIGHTS("Insights", Icons.Default.Insights)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MedVaultStudyPlannerHomeScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val database = remember { PlannerDatabase.get(context) }
    val scope = rememberCoroutineScope()
    val tasks by database.tasks().observeAll().collectAsState(initial = emptyList())
    val sessions by database.sessions().observeAll().collectAsState(initial = emptyList())
    val exams by database.exams().observeAll().collectAsState(initial = emptyList())
    var reminderSettingsVersion by remember { mutableIntStateOf(0) }
    var showReminderSettings by remember { mutableStateOf(false) }
    val notificationPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { reminderSettingsVersion++ }
    val subjects by database.subjects().observeActive().collectAsState(initial = emptyList())
    val topics by database.topics().observeAllActive().collectAsState(initial = emptyList())
    var selectedSubject by remember { mutableStateOf<PlannerSubjectEntity?>(null) }
    var showSessionEditor by remember { mutableStateOf(false) }
    var editingSession by remember { mutableStateOf<PlannerSessionEntity?>(null) }
    var showExamEditor by remember { mutableStateOf(false) }
    var editingExam by remember { mutableStateOf<PlannerExamEntity?>(null) }
    var destination by remember { mutableStateOf(PlannerDestination.OVERVIEW) }
    var drawerOpen by remember { mutableStateOf(false) }
    val plannerDrawerState = rememberDrawerState(DrawerValue.Closed)
    LaunchedEffect(drawerOpen) { if (drawerOpen) plannerDrawerState.open() else plannerDrawerState.close() }
    var showAddMenu by remember { mutableStateOf(false) }
    var showTaskEditor by remember { mutableStateOf(false) }
    var showSubjectEditor by remember { mutableStateOf(false) }
    var editingTask by remember { mutableStateOf<PlannerTaskEntity?>(null) }
    var migrationError by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(database) {
        runCatching { PlannerLegacyImporter.importIfNeeded(context, database) }
            .onFailure { migrationError = it.message ?: "Could not import your existing planner tasks." }
    }

    LaunchedEffect(tasks, sessions, exams, reminderSettingsVersion) {
        PlannerReminderScheduler.reschedule(context, tasks, sessions, exams)
    }

    BackHandler(enabled = drawerOpen || selectedSubject != null || destination != PlannerDestination.OVERVIEW) {
        if (drawerOpen) drawerOpen = false else if (selectedSubject != null) selectedSubject = null else destination = PlannerDestination.OVERVIEW
    }

    ModalNavigationDrawer(
        drawerState = plannerDrawerState,
        gesturesEnabled = true,
        drawerContent = {
            ModalDrawerSheet(
                modifier = Modifier.width(304.dp).fillMaxHeight(),
                drawerContainerColor = Color(0xFF111827),
                drawerShape = RoundedCornerShape(topEnd = 28.dp, bottomEnd = 28.dp)
            ) {
                Column(Modifier.fillMaxSize().padding(horizontal = 16.dp, vertical = 22.dp)) {
                    Text("MEDVAULT", color = PlannerAccent, fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 2.sp)
                    Text("Study Planner", color = PlannerInk, fontSize = 25.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(22.dp))
                    PlannerDestination.entries.forEach { item ->
                        val selected = destination == item
                        NavigationDrawerItem(
                            icon = { Icon(item.icon, null) },
                            label = { Text(item.label, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal) },
                            selected = selected,
                            onClick = { destination = item; drawerOpen = false },
                            shape = RoundedCornerShape(15.dp),
                            colors = NavigationDrawerItemDefaults.colors(
                                selectedContainerColor = PlannerAccent.copy(alpha = 0.16f),
                                selectedIconColor = PlannerAccent,
                                selectedTextColor = PlannerInk,
                                unselectedIconColor = PlannerMuted,
                                unselectedTextColor = PlannerMuted
                            )
                        )
                    }
                    Spacer(Modifier.weight(1f))
                    HorizontalDivider(color = Color.White.copy(alpha = 0.08f))
                    NavigationDrawerItem(
                        icon = { Icon(Icons.Default.ArrowBack, null) },
                        label = { Text("Back to MedVault") },
                        selected = false,
                        onClick = onBack,
                        colors = NavigationDrawerItemDefaults.colors(unselectedIconColor = PlannerMuted, unselectedTextColor = PlannerMuted)
                    )
                }
            }
        }
    ) {
        Scaffold(
            containerColor = PlannerBg,
            floatingActionButton = {
                if (destination in setOf(PlannerDestination.OVERVIEW, PlannerDestination.MY_DAY, PlannerDestination.CALENDAR, PlannerDestination.TASKS, PlannerDestination.SUBJECTS, PlannerDestination.EXAMS, PlannerDestination.REVISION)) {
                    Box {
                        FloatingActionButton(
                            onClick = { showAddMenu = true },
                            containerColor = PlannerAccent,
                            contentColor = PlannerBg,
                            shape = RoundedCornerShape(18.dp)
                        ) { Icon(Icons.Default.Add, contentDescription = "Add") }
                        DropdownMenu(expanded = showAddMenu, onDismissRequest = { showAddMenu = false }) {
                            DropdownMenuItem(text = { Text("New task") }, leadingIcon = { Icon(Icons.Default.Checklist, null) }, onClick = { showAddMenu = false; editingTask = null; showTaskEditor = true })
                            DropdownMenuItem(text = { Text("New subject") }, leadingIcon = { Icon(Icons.Default.MenuBook, null) }, onClick = { showAddMenu = false; showSubjectEditor = true })
                            if (destination == PlannerDestination.MY_DAY || destination == PlannerDestination.CALENDAR) DropdownMenuItem(text = { Text("Plan study session") }, leadingIcon = { Icon(Icons.Default.Schedule, null) }, onClick = { showAddMenu = false; showSessionEditor = true })
                            if (destination == PlannerDestination.EXAMS) DropdownMenuItem(text = { Text("Add exam") }, leadingIcon = { Icon(Icons.Default.School, null) }, onClick = { showAddMenu = false; editingExam = null; showExamEditor = true })
                            if (destination == PlannerDestination.REVISION) DropdownMenuItem(text = { Text("New revision task") }, leadingIcon = { Icon(Icons.Default.Replay, null) }, onClick = { showAddMenu = false; editingTask = PlannerTaskEntity(id = System.currentTimeMillis(), title = "", type = "Revision"); showTaskEditor = true })
                        }
                    }
                }
            }
        ) { padding ->
            Column(
                Modifier.fillMaxSize()
                    .background(Brush.linearGradient(listOf(Color(0xFF0B1428), PlannerBg, Color(0xFF100B1B))))
                    .padding(padding)
                    .padding(horizontal = 18.dp)
            ) {
                Row(Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = { drawerOpen = true }) {
                        Icon(Icons.Default.Menu, "Open planner navigation", tint = PlannerInk)
                    }
                    Column(Modifier.weight(1f)) {
                        Text("STUDY PLANNER", color = PlannerAccent, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.5.sp)
                        Text(destination.label, color = PlannerInk, fontSize = 27.sp, fontWeight = FontWeight.Bold)
                    }
                    IconButton(onClick = { showReminderSettings = true }) { Icon(Icons.Default.NotificationsActive, "Reminder settings", tint = PlannerAccent) }
                    IconButton(onClick = onBack) { Icon(Icons.Default.Close, "Close planner", tint = PlannerMuted) }
                }

                if (migrationError != null) {
                    Card(colors = CardDefaults.cardColors(containerColor = Color(0xFF3A2026)), shape = RoundedCornerShape(14.dp)) {
                        Text("Existing tasks could not be imported: $migrationError. Your original saved data has been retained.", color = PlannerInk, modifier = Modifier.padding(12.dp), fontSize = 12.sp)
                    }
                    Spacer(Modifier.height(10.dp))
                }

                AnimatedContent(targetState = destination, transitionSpec = {
                    (androidx.compose.animation.fadeIn() + androidx.compose.animation.slideInHorizontally { it / 12 })
                        .togetherWith(androidx.compose.animation.fadeOut() + androidx.compose.animation.slideOutHorizontally { -it / 12 })
                }, label = "planner-destination") { page ->
                    when (page) {
                        PlannerDestination.OVERVIEW -> PlannerOverviewContent(
                            tasks = tasks, subjects = subjects,
                            onOpenTasks = { destination = PlannerDestination.TASKS },
                            onOpenSubjects = { destination = PlannerDestination.SUBJECTS },
                            onEditTask = { editingTask = it; showTaskEditor = true }
                        )
                        PlannerDestination.TASKS -> PlannerTasksContent(
                            tasks = tasks,
                            onToggle = { task ->
                                scope.launch {
                                    val completed = task.status != "COMPLETED"
                                    database.tasks().upsert(task.copy(status = if (completed) "COMPLETED" else "PENDING", completedAt = if (completed) System.currentTimeMillis() else null))
                                }
                            },
                            onEdit = { editingTask = it; showTaskEditor = true },
                            onDelete = { task -> scope.launch { database.tasks().deleteById(task.id) } }
                        )
                        PlannerDestination.MY_DAY -> PlannerMyDayContent(database, tasks, onAddSession = { editingSession = null; showSessionEditor = true }, onEditSession = { editingSession = it; showSessionEditor = true }, onEditTask = { editingTask = it; showTaskEditor = true })
                        PlannerDestination.CALENDAR -> PlannerCalendarContent(database, tasks, onAddSession = { editingSession = null; showSessionEditor = true }, onEditSession = { editingSession = it; showSessionEditor = true }, onEditTask = { editingTask = it; showTaskEditor = true }, onEditExam = { editingExam = it; showExamEditor = true })
                        PlannerDestination.EXAMS -> PlannerExamsContent(database, subjects, onAdd = { editingExam = null; showExamEditor = true }, onEdit = { editingExam = it; showExamEditor = true })
                        PlannerDestination.REVISION -> PlannerRevisionContent(tasks = tasks.filter { it.type.equals("Revision", ignoreCase = true) }, onToggle = { task -> scope.launch { val completed = task.status != "COMPLETED"; database.tasks().upsert(task.copy(status = if (completed) "COMPLETED" else "PENDING", completedAt = if (completed) System.currentTimeMillis() else null)) } }, onEdit = { editingTask = it; showTaskEditor = true }, onDelete = { task -> scope.launch { database.tasks().deleteById(task.id) } })
                        PlannerDestination.INSIGHTS -> PlannerInsightsContent(tasks = tasks, subjects = subjects, database = database)
                        PlannerDestination.SUBJECTS -> if (selectedSubject == null) PlannerSubjectsContent(subjects = subjects, onAdd = { showSubjectEditor = true }, onSelect = { selectedSubject = it }, onArchive = { subject -> scope.launch { database.subjects().archive(subject.id) } }) else PlannerSubjectTopicsContent(selectedSubject!!, database, onBack = { selectedSubject = null }, onAddSession = { showSessionEditor = true })
                        else -> PlannerComingSoonContent(page)
                    }
                }
            }
        }
    }

    if (showReminderSettings) {
        val hasNotificationPermission = Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(context, android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        PlannerReminderSettingsDialog(
            context = context,
            hasNotificationPermission = hasNotificationPermission,
            onRequestPermission = {
                if (Build.VERSION.SDK_INT >= 33) notificationPermissionLauncher.launch(android.Manifest.permission.POST_NOTIFICATIONS)
            },
            onChanged = { reminderSettingsVersion++ },
            onDismiss = { showReminderSettings = false }
        )
    }

    if (showTaskEditor) {
        PlannerTaskEditorSheet(
            initial = editingTask,
            subjects = subjects,
            topics = topics,
            onDismiss = { showTaskEditor = false; editingTask = null },
            onSave = { task ->
                scope.launch { database.tasks().upsert(task) }
                showTaskEditor = false
                editingTask = null
            }
        )
    }
    if (showSessionEditor) {
        PlannerSessionEditorSheet(initial = editingSession, tasks = tasks, subjects = subjects, topics = topics, onDismiss = { showSessionEditor = false; editingSession = null }, onHasOverlap = { session -> database.sessions().findPlannedOverlap(session.startAt, session.endAt, session.id) != null }, onSave = { session -> scope.launch { database.sessions().upsert(session) }; showSessionEditor = false; editingSession = null })
    }
    if (showExamEditor) {
        PlannerExamEditorSheet(
            initial = editingExam,
            subjects = subjects,
            database = database,
            onDismiss = { showExamEditor = false; editingExam = null },
            onSave = { exam, subjectIds ->
                scope.launch {
                    database.exams().upsert(exam)
                    database.exams().clearExamSubjects(exam.id)
                    if (subjectIds.isNotEmpty()) {
                        database.exams().setExamSubjects(subjectIds.map { PlannerExamSubjectCrossRef(exam.id, it) })
                    }
                }
                showExamEditor = false
                editingExam = null
            }
        )
    }
    if (showSubjectEditor) {
        PlannerSubjectEditorDialog(
            onDismiss = { showSubjectEditor = false },
            onSave = { name ->
                scope.launch {
                    database.subjects().upsert(PlannerSubjectEntity(id = UUID.randomUUID().toString(), name = name.trim(), shortName = name.trim().take(4).uppercase()))
                }
                showSubjectEditor = false
            }
        )
    }
}

@Composable
private fun PlannerOverviewContent(
    tasks: List<PlannerTaskEntity>,
    subjects: List<PlannerSubjectEntity>,
    onOpenTasks: () -> Unit,
    onOpenSubjects: () -> Unit,
    onEditTask: (PlannerTaskEntity) -> Unit
) {
    val completed = tasks.count { it.status == "COMPLETED" }
    val pending = tasks.filter { it.status != "COMPLETED" }
    LazyColumn(verticalArrangement = Arrangement.spacedBy(14.dp), contentPadding = PaddingValues(bottom = 100.dp)) {
        item {
            Text("Your study workload at a glance.", color = PlannerMuted, fontSize = 13.sp)
            Spacer(Modifier.height(12.dp))
            Card(colors = CardDefaults.cardColors(containerColor = Color(0xD91B2940)), shape = RoundedCornerShape(22.dp)) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("TASK PROGRESS", color = PlannerMuted, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.2.sp)
                            Text("$completed of ${tasks.size} completed", color = PlannerInk, fontSize = 19.sp, fontWeight = FontWeight.SemiBold)
                        }
                        Text(if (tasks.isEmpty()) "0%" else "${completed * 100 / tasks.size}%", color = PlannerAccent, fontSize = 23.sp, fontWeight = FontWeight.Bold)
                    }
                    LinearProgressIndicator(
                        progress = { if (tasks.isEmpty()) 0f else completed.toFloat() / tasks.size },
                        modifier = Modifier.fillMaxWidth().height(6.dp),
                        color = PlannerAccent, trackColor = Color.White.copy(alpha = 0.10f)
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        PlannerMetricPill("Pending", pending.size.toString())
                        PlannerMetricPill("Subjects", subjects.size.toString())
                    }
                }
            }
        }
        item {
            PlannerSectionHeader("UP NEXT", "View all", onOpenTasks)
        }
        if (pending.isEmpty()) {
            item { PlannerEmptyState("No pending tasks", "Add a task to start organising your study workload.") }
        } else {
            items(pending.take(4), key = { it.id }) { task ->
                PlannerTaskRow(task = task, onToggle = {}, onClick = { onEditTask(task) })
            }
        }
        item { PlannerSectionHeader("YOUR SUBJECTS", "View all", onOpenSubjects) }
        if (subjects.isEmpty()) {
            item { PlannerEmptyState("No subjects yet", "Create your own subjects. You can organise topics later.") }
        } else {
            items(subjects.take(4), key = { it.id }) { subject ->
                Card(colors = CardDefaults.cardColors(containerColor = PlannerPanel), shape = RoundedCornerShape(16.dp)) {
                    Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.MenuBook, null, tint = PlannerAccent)
                        Spacer(Modifier.width(12.dp))
                        Text(subject.name, color = PlannerInk, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
    }
}

@Composable
private fun PlannerTasksContent(
    tasks: List<PlannerTaskEntity>,
    onToggle: (PlannerTaskEntity) -> Unit,
    onEdit: (PlannerTaskEntity) -> Unit,
    onDelete: (PlannerTaskEntity) -> Unit
) {
    var filter by remember { mutableStateOf("All") }
    val filtered = when (filter) {
        "Pending" -> tasks.filter { it.status == "PENDING" }
        "In progress" -> tasks.filter { it.status == "IN_PROGRESS" }
        "Completed" -> tasks.filter { it.status == "COMPLETED" }
        else -> tasks
    }
    Column(Modifier.fillMaxSize()) {
        Row(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            listOf("All", "Pending", "In progress", "Completed").forEach { option ->
                FilterChip(selected = filter == option, onClick = { filter = option }, label = { Text(option, fontSize = 11.sp) })
            }
        }
        Spacer(Modifier.height(12.dp))
        if (filtered.isEmpty()) {
            PlannerEmptyState("Nothing here yet", "Create a task using the + button.")
        } else {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(9.dp), contentPadding = PaddingValues(bottom = 100.dp)) {
                items(filtered, key = { it.id }) { task ->
                    PlannerTaskRow(task, onToggle = { onToggle(task) }, onClick = { onEdit(task) }, onDelete = { onDelete(task) })
                }
            }
        }
    }
}

@Composable
private fun PlannerSubjectsContent(
    subjects: List<PlannerSubjectEntity>,
    onAdd: () -> Unit,
    onSelect: (PlannerSubjectEntity) -> Unit,
    onArchive: (PlannerSubjectEntity) -> Unit
) {
    Column(Modifier.fillMaxSize()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("${subjects.size} active subjects", color = PlannerMuted, fontSize = 13.sp, modifier = Modifier.weight(1f))
            TextButton(onClick = onAdd) { Icon(Icons.Default.Add, null); Text("Add subject") }
        }
        if (subjects.isEmpty()) {
            PlannerEmptyState("Build your subject list", "Subjects are fully manual. Add only the ones you actually study.")
        } else {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(9.dp), contentPadding = PaddingValues(bottom = 90.dp)) {
                items(subjects, key = { it.id }) { subject ->
                    Card(modifier = Modifier.fillMaxWidth().clickable { onSelect(subject) }, colors = CardDefaults.cardColors(containerColor = PlannerPanel), shape = RoundedCornerShape(17.dp)) {
                        Row(Modifier.fillMaxWidth().padding(15.dp), verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.size(40.dp).background(PlannerAccent.copy(alpha = 0.13f), RoundedCornerShape(13.dp)), contentAlignment = Alignment.Center) {
                                Icon(Icons.Default.MenuBook, null, tint = PlannerAccent)
                            }
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(subject.name, color = PlannerInk, fontWeight = FontWeight.SemiBold)
                                if (subject.shortName.isNotBlank()) Text(subject.shortName, color = PlannerMuted, fontSize = 11.sp)
                            }
                            IconButton(onClick = { onArchive(subject) }) { Icon(Icons.Default.Archive, "Archive subject", tint = PlannerMuted) }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PlannerTaskRow(
    task: PlannerTaskEntity,
    onToggle: () -> Unit,
    onClick: () -> Unit,
    onDelete: (() -> Unit)? = null
) {
    Card(
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick),
        colors = CardDefaults.cardColors(containerColor = PlannerPanel),
        shape = RoundedCornerShape(17.dp)
    ) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 9.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Checkbox(checked = task.status == "COMPLETED", onCheckedChange = { onToggle() }, colors = CheckboxDefaults.colors(checkedColor = PlannerAccent))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(task.title, color = if (task.status == "COMPLETED") PlannerMuted else PlannerInk, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                val metadata = listOf(task.subjectName, task.type, task.dueDate.takeIf { it.isNotBlank() }, task.durationMinutes.takeIf { it > 0 }?.let { "$it min" }).filter { !it.isNullOrBlank() }
                Text(metadata.joinToString(" · "), color = PlannerMuted, fontSize = 11.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            if (task.priority == "High" && task.status != "COMPLETED") Text("HIGH", color = Color(0xFFFFB27A), fontSize = 9.sp, fontWeight = FontWeight.Bold)
            if (onDelete != null) IconButton(onClick = onDelete) { Icon(Icons.Default.DeleteOutline, "Delete task", tint = PlannerMuted) }
        }
    }
}

@Composable
private fun PlannerMetricPill(label: String, value: String) {
    Surface(color = Color.White.copy(alpha = 0.055f), shape = RoundedCornerShape(12.dp)) {
        Row(Modifier.padding(horizontal = 11.dp, vertical = 7.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(value, color = PlannerInk, fontWeight = FontWeight.Bold, fontSize = 12.sp)
            Text(label, color = PlannerMuted, fontSize = 12.sp)
        }
    }
}

@Composable
private fun PlannerSectionHeader(title: String, action: String, onClick: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = PlannerMuted, fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.2.sp, modifier = Modifier.weight(1f))
        TextButton(onClick = onClick) { Text(action, color = PlannerAccent, fontSize = 12.sp) }
    }
}

@Composable
private fun PlannerEmptyState(title: String, description: String) {
    Card(colors = CardDefaults.cardColors(containerColor = PlannerPanel.copy(alpha = 0.75f)), shape = RoundedCornerShape(17.dp)) {
        Column(Modifier.fillMaxWidth().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(Icons.Default.AutoAwesome, null, tint = PlannerAccent, modifier = Modifier.size(25.dp))
            Text(title, color = PlannerInk, fontWeight = FontWeight.SemiBold)
            Text(description, color = PlannerMuted, fontSize = 12.sp)
        }
    }
}

@Composable
private fun PlannerComingSoonContent(destination: PlannerDestination) {
    Column(Modifier.fillMaxWidth().padding(top = 60.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Icon(destination.icon, null, tint = PlannerAccent, modifier = Modifier.size(38.dp))
        Text(destination.label, color = PlannerInk, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
        Text("This workspace will be connected in the next planner phase.", color = PlannerMuted, fontSize = 13.sp)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PlannerTaskEditorSheet(
    initial: PlannerTaskEntity?,
    subjects: List<PlannerSubjectEntity>,
    topics: List<PlannerTopicEntity>,
    onDismiss: () -> Unit,
    onSave: (PlannerTaskEntity) -> Unit
) {
    var title by remember(initial?.id) { mutableStateOf(initial?.title.orEmpty()) }
    var subjectName by remember(initial?.id) { mutableStateOf(initial?.subjectName.orEmpty()) }
    var due by remember(initial?.id) { mutableStateOf(initial?.dueDate.orEmpty()) }
    var type by remember(initial?.id) { mutableStateOf(initial?.type ?: "Lecture") }
    var priority by remember(initial?.id) { mutableStateOf(initial?.priority ?: "Normal") }
    var duration by remember(initial?.id) { mutableStateOf(initial?.durationMinutes?.takeIf { it > 0 }?.toString().orEmpty()) }
    var notes by remember(initial?.id) { mutableStateOf(initial?.notes.orEmpty()) }
    var status by remember(initial?.id) { mutableStateOf(initial?.status ?: "PENDING") }
    var topicId by remember(initial?.id) { mutableStateOf(initial?.topicId) }
    var topicMenu by remember { mutableStateOf(false) }
    var subjectMenu by remember { mutableStateOf(false) }
    var typeMenu by remember { mutableStateOf(false) }
    var priorityMenu by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Color(0xFF151E31), contentColor = PlannerInk) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 26.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(if (initial == null) "New task" else "Edit task", fontSize = 22.sp, fontWeight = FontWeight.Bold)
            OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth(), label = { Text("Task title *") }, singleLine = true)
            Box {
                OutlinedButton(onClick = { subjectMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(if (subjectName.isBlank()) "No subject" else subjectName) }
                DropdownMenu(subjectMenu, { subjectMenu = false }) {
                    DropdownMenuItem(text = { Text("No subject") }, onClick = { subjectName = ""; subjectMenu = false })
                    subjects.forEach { subject -> DropdownMenuItem(text = { Text(subject.name) }, onClick = { subjectName = subject.name; subjectMenu = false }) }
                }
            }
            Box {
                OutlinedButton(onClick = { topicMenu = true }, modifier = Modifier.fillMaxWidth(), enabled = subjectName.isNotBlank()) { Text(topics.firstOrNull { it.id == topicId }?.name ?: "No topic") }
                DropdownMenu(topicMenu, { topicMenu = false }) {
                    DropdownMenuItem(text = { Text("No topic") }, onClick = { topicId = null; topicMenu = false })
                    topics.filter { it.subjectId == subjects.firstOrNull { s -> s.name == subjectName }?.id }.forEach { topic -> DropdownMenuItem(text = { Text(topic.name) }, onClick = { topicId = topic.id; topicMenu = false }) }
                }
            }
            val parsedDue = due.takeIf { it.isNotBlank() }?.let { runCatching { java.time.LocalDate.parse(it) }.getOrNull() }
            PlannerDatePickerField(
                label = "Due date",
                date = parsedDue,
                onDateSelected = { due = it.toString() },
                onClear = { due = "" }
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.weight(1f)) {
                    OutlinedButton(onClick = { typeMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(type) }
                    DropdownMenu(typeMenu, { typeMenu = false }) {
                        listOf("Lecture", "Reading", "MCQs", "Revision", "Practical", "Assignment", "Custom").forEach { v -> DropdownMenuItem(text = { Text(v) }, onClick = { type = v; typeMenu = false }) }
                    }
                }
                Box(Modifier.weight(1f)) {
                    OutlinedButton(onClick = { priorityMenu = true }, modifier = Modifier.fillMaxWidth()) { Text("$priority priority") }
                    DropdownMenu(priorityMenu, { priorityMenu = false }) {
                        listOf("Low", "Normal", "High").forEach { v -> DropdownMenuItem(text = { Text(v) }, onClick = { priority = v; priorityMenu = false }) }
                    }
                }
            }
            OutlinedTextField(duration, { duration = it.filter(Char::isDigit).take(4) }, Modifier.fillMaxWidth(), label = { Text("Estimated duration (minutes)") }, singleLine = true)
            OutlinedTextField(notes, { notes = it }, Modifier.fillMaxWidth(), label = { Text("Notes") }, minLines = 2)
            Button(
                onClick = {
                    if (title.isNotBlank()) {
                        val subject = subjects.firstOrNull { it.name == subjectName }
                        onSave(PlannerTaskEntity(
                            id = initial?.id ?: System.currentTimeMillis(),
                            title = title.trim(),
                            subjectName = subjectName.trim(),
                            dueDate = due.trim(),
                            status = status,
                            type = type,
                            priority = priority,
                            durationMinutes = duration.toIntOrNull()?.coerceAtLeast(0) ?: 0,
                            notes = notes.trim(),
                            subjectId = subject?.id,
                            topicId = topicId?.takeIf { selectedId -> topics.any { it.id == selectedId && it.subjectId == subject?.id } },
                            createdAt = initial?.createdAt ?: System.currentTimeMillis(),
                            completedAt = initial?.completedAt
                        ))
                    }
                },
                enabled = title.isNotBlank(),
                modifier = Modifier.fillMaxWidth(),
                colors = ButtonDefaults.buttonColors(containerColor = PlannerAccent, contentColor = PlannerBg)
            ) { Text("Save task", fontWeight = FontWeight.SemiBold) }
        }
    }
}

@Composable
private fun PlannerSubjectEditorDialog(onDismiss: () -> Unit, onSave: (String) -> Unit) {
    var name by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("New subject") },
        text = { OutlinedTextField(name, { name = it }, label = { Text("Subject name") }, singleLine = true) },
        confirmButton = { TextButton(onClick = { onSave(name) }, enabled = name.isNotBlank()) { Text("Create", color = PlannerAccent) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
        containerColor = Color(0xFF151E31),
        titleContentColor = PlannerInk,
        textContentColor = PlannerMuted
    )
}
