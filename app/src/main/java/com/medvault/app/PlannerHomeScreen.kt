package com.medvault.app

import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.util.UUID

private val PlannerBg = Color(0xFF080B12)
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
    val toast = LocalLiquidToast.current
    val haptics = rememberMedVaultHaptics()
    val database = remember { PlannerDatabase.get(context) }
    val scope = rememberCoroutineScope()
    val tasks by database.tasks().observeAll().collectAsState(initial = emptyList())
    val sessions by database.sessions().observeAll().collectAsState(initial = emptyList())
    val exams by database.exams().observeAll().collectAsState(initial = emptyList())
    val subjects by database.subjects().observeActive().collectAsState(initial = emptyList())
    val allSubjects by database.subjects().observeAll().collectAsState(initial = emptyList())
    val topics by database.topics().observeAllActive().collectAsState(initial = emptyList())
    val activeSubjectIds = remember(subjects) { subjects.map { it.id }.toSet() }
    val archivedSubjectIds = remember(allSubjects) { allSubjects.filter { it.isArchived }.map { it.id }.toSet() }

    var reminderSettingsVersion by remember { mutableIntStateOf(0) }
    var showReminderSettings by remember { mutableStateOf(false) }
    val notificationPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { reminderSettingsVersion++ }
    var selectedSubject by remember { mutableStateOf<PlannerSubjectEntity?>(null) }
    var showSessionEditor by remember { mutableStateOf(false) }
    var editingSession by remember { mutableStateOf<PlannerSessionEntity?>(null) }
    var sessionPrefillDate by remember { mutableStateOf<LocalDate?>(null) }
    var sessionPrefillSubjectId by remember { mutableStateOf<String?>(null) }
    var showExamEditor by remember { mutableStateOf(false) }
    var editingExam by remember { mutableStateOf<PlannerExamEntity?>(null) }
    var destination by remember { mutableStateOf(PlannerDestination.OVERVIEW) }
    val plannerDrawerState = rememberDrawerState(DrawerValue.Closed)
    var showAddMenu by remember { mutableStateOf(false) }
    var showTaskEditor by remember { mutableStateOf(false) }
    var showSubjectEditor by remember { mutableStateOf(false) }
    var editingTask by remember { mutableStateOf<PlannerTaskEntity?>(null) }
    var migrationError by remember { mutableStateOf<String?>(null) }

    fun displaySubjectLabel(task: PlannerTaskEntity): String {
        val sid = task.subjectId
        return if (sid != null && sid in archivedSubjectIds) "" else task.subjectName
    }

    fun deleteTaskWithUndo(task: PlannerTaskEntity) {
        scope.launch {
            database.tasks().deleteById(task.id)
            haptics(MedVaultHaptics.Kind.WARNING)
            toast.show("Task deleted", LiquidToastKind.INFO, "Undo") {
                scope.launch { database.tasks().upsert(task) }
            }
        }
    }

    fun cycleTaskStatus(task: PlannerTaskEntity) {
        val nextStatus = when (task.status) {
            "PENDING" -> "IN_PROGRESS"
            "IN_PROGRESS" -> "COMPLETED"
            else -> "PENDING"
        }
        scope.launch {
            database.tasks().upsert(
                task.copy(
                    status = nextStatus,
                    completedAt = if (nextStatus == "COMPLETED") System.currentTimeMillis() else null
                )
            )
            haptics(if (nextStatus == "COMPLETED") MedVaultHaptics.Kind.SUCCESS else MedVaultHaptics.Kind.SELECTION)
        }
    }

    fun scheduleSpacedRepeat(task: PlannerTaskEntity, daysAhead: Long) {
        val nextDue = LocalDate.now().plusDays(daysAhead).toString()
        scope.launch {
            database.tasks().upsert(
                PlannerTaskEntity(
                    id = System.currentTimeMillis(),
                    title = task.title,
                    subjectName = displaySubjectLabel(task),
                    dueDate = nextDue,
                    status = "PENDING",
                    type = "Revision",
                    priority = task.priority,
                    durationMinutes = task.durationMinutes,
                    notes = "Spaced repetition (+${daysAhead}d)",
                    subjectId = task.subjectId?.takeIf { it in activeSubjectIds },
                    topicId = task.topicId
                )
            )
            haptics(MedVaultHaptics.Kind.SUCCESS)
            toast.show("Scheduled revision in +${daysAhead}d ($nextDue)", LiquidToastKind.SUCCESS)
        }
    }

    fun moveOverdueToday() {
        scope.launch {
            val today = LocalDate.now().toString()
            database.tasks().moveOverdueToDate(today)
            haptics(MedVaultHaptics.Kind.SUCCESS)
            toast.show("Moved overdue tasks to today", LiquidToastKind.SUCCESS)
        }
    }

    LaunchedEffect(database) {
        runCatching { PlannerLegacyImporter.importIfNeeded(context, database) }
            .onFailure { migrationError = it.message ?: "Could not import your existing planner tasks." }
    }

    LaunchedEffect(tasks, sessions, exams, reminderSettingsVersion) {
        PlannerReminderScheduler.reschedule(context, tasks, sessions, exams)
    }

    BackHandler(enabled = plannerDrawerState.isOpen || selectedSubject != null || destination != PlannerDestination.OVERVIEW) {
        if (plannerDrawerState.isOpen) scope.launch { plannerDrawerState.close() }
        else if (selectedSubject != null) selectedSubject = null
        else destination = PlannerDestination.OVERVIEW
    }

    val isTablet = LocalConfiguration.current.screenWidthDp >= 840
    val sidebarContent: @Composable (Boolean) -> Unit = { inDrawer ->
        Column(
            Modifier
                .fillMaxHeight()
                .padding(horizontal = if (inDrawer) 16.dp else 14.dp, vertical = 22.dp)
                .then(if (!inDrawer) Modifier.windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.navigationBars)) else Modifier)
        ) {
            Text("MEDVAULT", color = PlannerAccent, fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 2.sp)
            Text("Study Planner", color = PlannerInk, fontSize = if (inDrawer) 25.sp else 21.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(22.dp))
            PlannerDestination.entries.forEach { item ->
                val selected = destination == item
                NavigationDrawerItem(
                    icon = { Icon(item.icon, null) },
                    label = { Text(item.label, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    selected = selected,
                    onClick = {
                        destination = item
                        haptics(MedVaultHaptics.Kind.SELECTION)
                        if (inDrawer) scope.launch { plannerDrawerState.close() }
                    },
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
                icon = { Icon(Icons.AutoMirrored.Filled.ArrowBack, null) },
                label = { Text("Back to MedVault", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                selected = false,
                onClick = onBack,
                colors = NavigationDrawerItemDefaults.colors(unselectedIconColor = PlannerMuted, unselectedTextColor = PlannerMuted)
            )
        }
    }

    ModalNavigationDrawer(
        drawerState = plannerDrawerState,
        gesturesEnabled = !isTablet,
        drawerContent = {
            if (!isTablet) {
                ModalDrawerSheet(
                    modifier = Modifier.width(304.dp).fillMaxHeight(),
                    drawerContainerColor = Color(0xF5111827),
                    drawerShape = RoundedCornerShape(topEnd = 28.dp, bottomEnd = 28.dp)
                ) {
                    sidebarContent(true)
                }
            }
        }
    ) {
        Row(Modifier.fillMaxSize().ambientObsidianCanvas()) {
            if (isTablet) {
                Box(
                    Modifier
                        .width(232.dp)
                        .fillMaxHeight()
                        .background(Color(0x990D1422))
                ) {
                    sidebarContent(false)
                }
                Box(Modifier.width(1.dp).fillMaxHeight().background(Color.White.copy(alpha = 0.08f)))
            }
        Scaffold(
            modifier = Modifier.weight(1f).fillMaxHeight(),
            containerColor = Color.Transparent,
            floatingActionButton = {
                if (destination != PlannerDestination.INSIGHTS) {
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
                            if (destination == PlannerDestination.MY_DAY || destination == PlannerDestination.CALENDAR) {
                                DropdownMenuItem(
                                    text = { Text("Plan study session") },
                                    leadingIcon = { Icon(Icons.Default.Schedule, null) },
                                    onClick = {
                                        showAddMenu = false
                                        editingSession = null
                                        sessionPrefillDate = null
                                        sessionPrefillSubjectId = null
                                        showSessionEditor = true
                                    }
                                )
                            }
                            if (destination == PlannerDestination.EXAMS) {
                                DropdownMenuItem(text = { Text("Add exam") }, leadingIcon = { Icon(Icons.Default.School, null) }, onClick = { showAddMenu = false; editingExam = null; showExamEditor = true })
                            }
                            if (destination == PlannerDestination.REVISION) {
                                DropdownMenuItem(
                                    text = { Text("New revision task") },
                                    leadingIcon = { Icon(Icons.Default.Replay, null) },
                                    onClick = { showAddMenu = false; editingTask = PlannerTaskEntity(id = System.currentTimeMillis(), title = "", type = "Revision"); showTaskEditor = true }
                                )
                            }
                        }
                    }
                }
            }
        ) { padding ->
            Column(
                Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .padding(horizontal = 18.dp)
            ) {
                Row(Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (!isTablet) {
                        IconButton(onClick = { scope.launch { plannerDrawerState.open() } }) {
                            Icon(Icons.Default.Menu, "Open planner navigation", tint = PlannerInk)
                        }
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

                val reducedMotion = rememberReducedMotion()
                AnimatedContent(
                    targetState = destination,
                    transitionSpec = {
                        if (reducedMotion) {
                            androidx.compose.animation.EnterTransition.None togetherWith androidx.compose.animation.ExitTransition.None
                        } else {
                            (androidx.compose.animation.fadeIn() + androidx.compose.animation.slideInHorizontally { it / 14 })
                                .togetherWith(androidx.compose.animation.fadeOut() + androidx.compose.animation.slideOutHorizontally { -it / 14 })
                        }
                    },
                    label = "planner-destination"
                ) { page ->
                    when (page) {
                        PlannerDestination.OVERVIEW -> PlannerOverviewContent(
                            tasks = tasks,
                            subjects = subjects,
                            subjectLabel = ::displaySubjectLabel,
                            onOpenTasks = { destination = PlannerDestination.TASKS },
                            onOpenSubjects = { destination = PlannerDestination.SUBJECTS },
                            onCycleStatus = ::cycleTaskStatus,
                            onEditTask = { editingTask = it; showTaskEditor = true }
                        )
                        PlannerDestination.TASKS -> PlannerTasksContent(
                            tasks = tasks,
                            subjectLabel = ::displaySubjectLabel,
                            onCycleStatus = ::cycleTaskStatus,
                            onQuickAdd = { quickTitle ->
                                scope.launch {
                                    database.tasks().upsert(
                                        PlannerTaskEntity(
                                            id = System.currentTimeMillis(),
                                            title = quickTitle.trim(),
                                            dueDate = LocalDate.now().toString(),
                                            status = "PENDING",
                                            type = "Study",
                                            priority = "Normal"
                                        )
                                    )
                                    haptics(MedVaultHaptics.Kind.SUCCESS)
                                }
                            },
                            onMoveOverdueToday = ::moveOverdueToday,
                            onScheduleRepeat = ::scheduleSpacedRepeat,
                            onEdit = { editingTask = it; showTaskEditor = true },
                            onDelete = ::deleteTaskWithUndo
                        )
                        PlannerDestination.MY_DAY -> PlannerMyDayContent(
                            database = database,
                            tasks = tasks,
                            onAddSession = {
                                editingSession = null
                                sessionPrefillDate = LocalDate.now()
                                sessionPrefillSubjectId = null
                                showSessionEditor = true
                            },
                            onEditSession = { editingSession = it; showSessionEditor = true },
                            onEditTask = { editingTask = it; showTaskEditor = true }
                        )
                        PlannerDestination.CALENDAR -> PlannerCalendarContent(
                            database = database,
                            tasks = tasks,
                            onAddSession = { selectedDate ->
                                editingSession = null
                                sessionPrefillDate = selectedDate
                                sessionPrefillSubjectId = null
                                showSessionEditor = true
                            },
                            onEditSession = { editingSession = it; showSessionEditor = true },
                            onEditTask = { editingTask = it; showTaskEditor = true },
                            onEditExam = { editingExam = it; showExamEditor = true }
                        )
                        PlannerDestination.EXAMS -> PlannerExamsContent(
                            database = database,
                            subjects = subjects,
                            onAdd = { editingExam = null; showExamEditor = true },
                            onEdit = { editingExam = it; showExamEditor = true }
                        )
                        PlannerDestination.REVISION -> PlannerRevisionContent(
                            tasks = tasks.filter { it.type.equals("Revision", ignoreCase = true) },
                            onToggle = { task -> cycleTaskStatus(task) },
                            onEdit = { editingTask = it; showTaskEditor = true },
                            onDelete = ::deleteTaskWithUndo,
                            onMoveOverdueToday = ::moveOverdueToday,
                            onScheduleRepeat = ::scheduleSpacedRepeat
                        )
                        PlannerDestination.INSIGHTS -> PlannerInsightsContent(tasks = tasks, subjects = subjects, database = database)
                        PlannerDestination.SUBJECTS -> {
                            if (selectedSubject == null) {
                                PlannerSubjectsContent(
                                    subjects = subjects,
                                    onAdd = { showSubjectEditor = true },
                                    onSelect = { selectedSubject = it },
                                    onArchive = { subject ->
                                        scope.launch {
                                            database.subjects().archive(subject.id)
                                            haptics(MedVaultHaptics.Kind.WARNING)
                                            toast.show("Archived ${subject.name}", LiquidToastKind.INFO, "Undo") {
                                                scope.launch { database.subjects().upsert(subject.copy(isArchived = false)) }
                                            }
                                        }
                                    }
                                )
                            } else {
                                PlannerSubjectTopicsContent(
                                    subject = selectedSubject!!,
                                    database = database,
                                    onBack = { selectedSubject = null },
                                    onAddSession = { subjectId ->
                                        editingSession = null
                                        sessionPrefillDate = LocalDate.now()
                                        sessionPrefillSubjectId = subjectId
                                        showSessionEditor = true
                                    }
                                )
                            }
                        }
                    }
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
                haptics(MedVaultHaptics.Kind.SUCCESS)
                showTaskEditor = false
                editingTask = null
            }
        )
    }
    if (showSessionEditor) {
        PlannerSessionEditorSheet(
            initial = editingSession,
            tasks = tasks,
            subjects = subjects,
            topics = topics,
            initialDate = sessionPrefillDate,
            initialSubjectId = sessionPrefillSubjectId,
            onDismiss = {
                showSessionEditor = false
                editingSession = null
                sessionPrefillDate = null
                sessionPrefillSubjectId = null
            },
            onHasOverlap = { session -> database.sessions().findPlannedOverlap(session.startAt, session.endAt, session.id) != null },
            onSave = { session ->
                scope.launch { database.sessions().upsert(session) }
                showSessionEditor = false
                editingSession = null
                sessionPrefillDate = null
                sessionPrefillSubjectId = null
            }
        )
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
                val trimmed = name.trim()
                if (trimmed.isNotEmpty()) {
                    scope.launch {
                        val saved = runCatching {
                            database.subjects().upsert(
                                PlannerSubjectEntity(id = UUID.randomUUID().toString(), name = trimmed, shortName = trimmed.take(4).uppercase())
                            )
                        }.isSuccess
                        if (saved) {
                            haptics(MedVaultHaptics.Kind.SUCCESS)
                        } else {
                            android.widget.Toast.makeText(context, "Subject \"$trimmed\" already exists.", android.widget.Toast.LENGTH_SHORT).show()
                        }
                    }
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
    subjectLabel: (PlannerTaskEntity) -> String,
    onOpenTasks: () -> Unit,
    onOpenSubjects: () -> Unit,
    onCycleStatus: (PlannerTaskEntity) -> Unit,
    onEditTask: (PlannerTaskEntity) -> Unit
) {
    val completed = tasks.count { it.status == "COMPLETED" }
    val pending = tasks.filter { it.status != "COMPLETED" }
    LazyColumn(verticalArrangement = Arrangement.spacedBy(14.dp), contentPadding = PaddingValues(bottom = 100.dp)) {
        item {
            Text("Your study workload at a glance.", color = PlannerMuted, fontSize = 13.sp)
            Spacer(Modifier.height(12.dp))
            Card(
                Modifier.fillMaxWidth().liquidGlassCard(22.dp, PlannerAccent),
                colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                shape = RoundedCornerShape(22.dp)
            ) {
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
                        color = PlannerAccent,
                        trackColor = Color.White.copy(alpha = 0.10f)
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        PlannerMetricPill("Pending", pending.size.toString())
                        PlannerMetricPill("In progress", tasks.count { it.status == "IN_PROGRESS" }.toString())
                        PlannerMetricPill("Subjects", subjects.size.toString())
                    }
                }
            }
        }
        item { PlannerSectionHeader("UP NEXT", "View all", onOpenTasks) }
        if (pending.isEmpty()) {
            item { PlannerEmptyState("No pending tasks", "Add a task to start organising your study workload.") }
        } else {
            items(pending.take(4), key = { it.id }) { task ->
                PlannerTaskRow(task = task, subjectName = subjectLabel(task), onCycleStatus = { onCycleStatus(task) }, onClick = { onEditTask(task) })
            }
        }
        item { PlannerSectionHeader("YOUR SUBJECTS", "View all", onOpenSubjects) }
        if (subjects.isEmpty()) {
            item { PlannerEmptyState("No subjects yet", "Create your own subjects. You can organise topics later.") }
        } else {
            items(subjects.take(4), key = { it.id }) { subject ->
                Card(
                    Modifier.fillMaxWidth().liquidGlassCard(16.dp),
                    colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                    shape = RoundedCornerShape(16.dp)
                ) {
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
    subjectLabel: (PlannerTaskEntity) -> String,
    onCycleStatus: (PlannerTaskEntity) -> Unit,
    onQuickAdd: (String) -> Unit,
    onMoveOverdueToday: () -> Unit,
    onScheduleRepeat: (PlannerTaskEntity, Long) -> Unit,
    onEdit: (PlannerTaskEntity) -> Unit,
    onDelete: (PlannerTaskEntity) -> Unit
) {
    val filterOptions = listOf("All", "Pending", "In progress", "Completed")
    var selectedFilterIndex by remember { mutableIntStateOf(0) }
    var quickInput by remember { mutableStateOf("") }
    val today = LocalDate.now()
    val hasOverdue = tasks.any {
        it.status != "COMPLETED" && it.dueDate.isNotBlank() &&
            runCatching { LocalDate.parse(it.dueDate).isBefore(today) }.getOrDefault(false)
    }
    val filtered = when (selectedFilterIndex) {
        1 -> tasks.filter { it.status == "PENDING" }
        2 -> tasks.filter { it.status == "IN_PROGRESS" }
        3 -> tasks.filter { it.status == "COMPLETED" }
        else -> tasks
    }
    Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        // Quick inline task entry
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(
                value = quickInput,
                onValueChange = { quickInput = it },
                modifier = Modifier.weight(1f),
                singleLine = true,
                placeholder = { Text("Quick add task for today…", color = PlannerMuted, fontSize = 13.sp) },
                shape = RoundedCornerShape(14.dp),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = PlannerAccent.copy(alpha = 0.7f),
                    unfocusedBorderColor = Color.White.copy(alpha = 0.14f),
                    focusedTextColor = PlannerInk,
                    unfocusedTextColor = PlannerInk
                )
            )
            Surface(
                shape = CircleShape,
                color = if (quickInput.isNotBlank()) PlannerAccent else Color.White.copy(alpha = 0.10f),
                modifier = Modifier.size(44.dp).clickable(enabled = quickInput.isNotBlank()) {
                    onQuickAdd(quickInput)
                    quickInput = ""
                }
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(Icons.Default.Add, "Quick add", tint = if (quickInput.isNotBlank()) PlannerBg else PlannerMuted)
                }
            }
        }
        LiquidGlassSegmentedTabs(
            options = filterOptions,
            selectedIndex = selectedFilterIndex,
            onSelect = { selectedFilterIndex = it },
            height = 36.dp
        )
        if (hasOverdue) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                TextButton(onClick = onMoveOverdueToday, contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp)) {
                    Icon(Icons.Default.Update, null, tint = Color(0xFFFFB27A), modifier = Modifier.size(15.dp))
                    Spacer(Modifier.width(5.dp))
                    Text("Move all overdue to today", color = Color(0xFFFFB27A), fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        if (filtered.isEmpty()) {
            PlannerEmptyState("Nothing here yet", "Add a task above or tap the + button.")
        } else {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(9.dp), contentPadding = PaddingValues(bottom = 100.dp)) {
                items(filtered, key = { it.id }) { task ->
                    PlannerTaskRow(
                        task = task,
                        subjectName = subjectLabel(task),
                        onCycleStatus = { onCycleStatus(task) },
                        onClick = { onEdit(task) },
                        onDelete = { onDelete(task) },
                        onScheduleRepeat = { days -> onScheduleRepeat(task, days) }
                    )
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
                    Card(
                        Modifier.fillMaxWidth().liquidGlassCard(17.dp).clickable { onSelect(subject) },
                        colors = CardDefaults.cardColors(containerColor = Color.Transparent),
                        shape = RoundedCornerShape(17.dp)
                    ) {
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
    subjectName: String,
    onCycleStatus: () -> Unit,
    onClick: () -> Unit,
    onDelete: (() -> Unit)? = null,
    onScheduleRepeat: ((Long) -> Unit)? = null
) {
    val statusColor = when (task.status) {
        "COMPLETED" -> Color(0xFF30D158)
        "IN_PROGRESS" -> Color(0xFFFF9F0A)
        else -> PlannerAccent
    }
    val statusIcon = when (task.status) {
        "COMPLETED" -> Icons.Default.CheckCircle
        "IN_PROGRESS" -> Icons.Default.Timelapse
        else -> Icons.Default.RadioButtonUnchecked
    }
    Card(
        modifier = Modifier.fillMaxWidth().liquidGlassCard(17.dp, statusColor).clickable(onClick = onClick),
        colors = CardDefaults.cardColors(containerColor = Color.Transparent),
        shape = RoundedCornerShape(17.dp)
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 9.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                // 1-tap status cycling: PENDING -> IN_PROGRESS -> COMPLETED -> PENDING
                IconButton(onClick = onCycleStatus, modifier = Modifier.size(36.dp)) {
                    Icon(statusIcon, "Cycle task status", tint = statusColor, modifier = Modifier.size(21.dp))
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(
                        task.title,
                        color = if (task.status == "COMPLETED") PlannerMuted else PlannerInk,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    val metadata = listOf(
                        subjectName,
                        task.type,
                        if (task.status == "IN_PROGRESS") "In progress" else "",
                        task.dueDate.takeIf { it.isNotBlank() },
                        task.durationMinutes.takeIf { it > 0 }?.let { "$it min" }
                    ).filter { !it.isNullOrBlank() }
                    Text(metadata.joinToString(" · "), color = PlannerMuted, fontSize = 11.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                if (task.priority == "High" && task.status != "COMPLETED") {
                    Text("HIGH", color = Color(0xFFFFB27A), fontSize = 9.sp, fontWeight = FontWeight.Bold)
                }
                if (onDelete != null) {
                    IconButton(onClick = onDelete) { Icon(Icons.Default.DeleteOutline, "Delete task", tint = PlannerMuted) }
                }
            }
            if (task.status == "COMPLETED" && onScheduleRepeat != null) {
                Row(Modifier.padding(start = 10.dp, bottom = 2.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Repeat:", color = PlannerMuted, fontSize = 10.sp, modifier = Modifier.align(Alignment.CenterVertically))
                    listOf(1L, 3L, 7L, 14L).forEach { days ->
                        Surface(
                            color = PlannerAccent.copy(alpha = 0.14f),
                            shape = RoundedCornerShape(8.dp),
                            modifier = Modifier.clickable { onScheduleRepeat(days) }
                        ) {
                            Text("+${days}d", color = PlannerAccent, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PlannerMetricPill(label: String, value: String) {
    Surface(color = Color.White.copy(alpha = 0.055f), shape = RoundedCornerShape(12.dp)) {
        Row(Modifier.padding(horizontal = 10.dp, vertical = 7.dp), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(value, color = PlannerInk, fontWeight = FontWeight.Bold, fontSize = 12.sp)
            Text(label, color = PlannerMuted, fontSize = 11.sp)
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
    Card(Modifier.fillMaxWidth().liquidGlassCard(17.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(17.dp)) {
        Column(Modifier.fillMaxWidth().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(Icons.Default.AutoAwesome, null, tint = PlannerAccent, modifier = Modifier.size(25.dp))
            Text(title, color = PlannerInk, fontWeight = FontWeight.SemiBold)
            Text(description, color = PlannerMuted, fontSize = 12.sp)
        }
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
    var subjectName by remember(initial?.id) {
        mutableStateOf(
            if (initial?.subjectId != null && subjects.none { it.id == initial.subjectId }) ""
            else initial?.subjectName.orEmpty()
        )
    }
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
    val statusOptions = listOf("PENDING", "IN_PROGRESS", "COMPLETED")
    val statusLabels = listOf("Pending", "In progress", "Completed")
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState, containerColor = Color(0xF5151E31), contentColor = PlannerInk) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 26.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(if (initial == null) "New task" else "Edit task", fontSize = 22.sp, fontWeight = FontWeight.Bold)
            OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth(), label = { Text("Task title *") }, singleLine = true)
            // Status segmented selector so IN_PROGRESS is actually editable.
            LiquidGlassSegmentedTabs(
                options = statusLabels,
                selectedIndex = statusOptions.indexOf(status).coerceAtLeast(0),
                onSelect = { status = statusOptions[it] },
                height = 36.dp
            )
            Box {
                OutlinedButton(onClick = { subjectMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(if (subjectName.isBlank()) "No subject" else subjectName) }
                DropdownMenu(subjectMenu, { subjectMenu = false }) {
                    DropdownMenuItem(text = { Text("No subject") }, onClick = { subjectName = ""; topicId = null; subjectMenu = false })
                    subjects.forEach { subject -> DropdownMenuItem(text = { Text(subject.name) }, onClick = { subjectName = subject.name; topicId = null; subjectMenu = false }) }
                }
            }
            Box {
                OutlinedButton(onClick = { topicMenu = true }, modifier = Modifier.fillMaxWidth(), enabled = subjectName.isNotBlank()) { Text(topics.firstOrNull { it.id == topicId }?.name ?: "No topic") }
                DropdownMenu(topicMenu, { topicMenu = false }) {
                    DropdownMenuItem(text = { Text("No topic") }, onClick = { topicId = null; topicMenu = false })
                    topics.filter { it.subjectId == subjects.firstOrNull { s -> s.name == subjectName }?.id }.forEach { topic ->
                        DropdownMenuItem(text = { Text(topic.name) }, onClick = { topicId = topic.id; topicMenu = false })
                    }
                }
            }
            val parsedDue = due.takeIf { it.isNotBlank() }?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
            PlannerDatePickerField(label = "Due date", date = parsedDue, onDateSelected = { due = it.toString() }, onClear = { due = "" })
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.weight(1f)) {
                    OutlinedButton(onClick = { typeMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(type) }
                    DropdownMenu(typeMenu, { typeMenu = false }) {
                        listOf("Lecture", "Reading", "MCQs", "Revision", "Practical", "Assignment", "Custom").forEach { v ->
                            DropdownMenuItem(text = { Text(v) }, onClick = { type = v; typeMenu = false })
                        }
                    }
                }
                Box(Modifier.weight(1f)) {
                    OutlinedButton(onClick = { priorityMenu = true }, modifier = Modifier.fillMaxWidth()) { Text("$priority priority") }
                    DropdownMenu(priorityMenu, { priorityMenu = false }) {
                        listOf("Low", "Normal", "High").forEach { v ->
                            DropdownMenuItem(text = { Text(v) }, onClick = { priority = v; priorityMenu = false })
                        }
                    }
                }
            }
            OutlinedTextField(duration, { duration = it.filter(Char::isDigit).take(4) }, Modifier.fillMaxWidth(), label = { Text("Estimated duration (minutes)") }, singleLine = true)
            OutlinedTextField(notes, { notes = it }, Modifier.fillMaxWidth(), label = { Text("Notes") }, minLines = 2)
            Button(
                onClick = {
                    if (title.isNotBlank()) {
                        val subject = subjects.firstOrNull { it.name == subjectName }
                        onSave(
                            PlannerTaskEntity(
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
                                completedAt = if (status == "COMPLETED") (initial?.completedAt ?: System.currentTimeMillis()) else null
                            )
                        )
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
        shape = RoundedCornerShape(24.dp),
        title = { Text("New subject") },
        text = { OutlinedTextField(name, { name = it }, label = { Text("Subject name") }, singleLine = true) },
        confirmButton = { TextButton(onClick = { onSave(name) }, enabled = name.isNotBlank()) { Text("Create", color = PlannerAccent) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
        containerColor = Color(0xF5151E31),
        titleContentColor = PlannerInk,
        textContentColor = PlannerMuted
    )
}
