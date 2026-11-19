package com.medvault.app

import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

@Composable
fun PlannerReminderSettingsDialog(
    context: Context,
    hasNotificationPermission: Boolean,
    onRequestPermission: () -> Unit,
    onChanged: () -> Unit,
    onDismiss: () -> Unit
) {
    val sessionEnabled = PlannerReminderSettings.enabled(context, PlannerReminderSettings.SESSION)
    val taskEnabled = PlannerReminderSettings.enabled(context, PlannerReminderSettings.TASK)
    val advanceEnabled = PlannerReminderSettings.enabled(context, PlannerReminderSettings.TASK_ADVANCE, false)
    val examEnabled = PlannerReminderSettings.enabled(context, PlannerReminderSettings.EXAM)
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Reminder settings") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Choose which planner notifications MedVault should schedule.", style = MaterialTheme.typography.bodySmall, color = Color(0xFF9299AA))
                ReminderToggle("Study sessions", "15 minutes before each planned session", sessionEnabled) { PlannerReminderSettings.set(context, PlannerReminderSettings.SESSION, it); onChanged() }
                HorizontalDivider(color = Color.White.copy(alpha = 0.08f))
                ReminderToggle("Task due dates", "On the due date at 9:00 AM", taskEnabled) { PlannerReminderSettings.set(context, PlannerReminderSettings.TASK, it); onChanged() }
                ReminderToggle("Task advance reminder", "One day before the due date at 9:00 AM", advanceEnabled) { PlannerReminderSettings.set(context, PlannerReminderSettings.TASK_ADVANCE, it); onChanged() }
                HorizontalDivider(color = Color.White.copy(alpha = 0.08f))
                ReminderToggle("Exams", "7, 3 and 1 day before each exam at 9:00 AM", examEnabled) { PlannerReminderSettings.set(context, PlannerReminderSettings.EXAM, it); onChanged() }
                if (!hasNotificationPermission) {
                    Text("Android notification permission is required to display reminders.", color = Color(0xFFFFB27A), style = MaterialTheme.typography.bodySmall)
                    Button(onClick = onRequestPermission, modifier = Modifier.fillMaxWidth(), colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF78AFFF), contentColor = Color(0xFF080B12))) { Text("Allow notifications") }
                } else {
                    Text("Notifications are allowed on this device.", color = Color(0xFF9299AA), style = MaterialTheme.typography.bodySmall)
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("Done", color = Color(0xFF78AFFF)) } },
        containerColor = Color(0xFF151E31),
        titleContentColor = Color(0xFFF5F6FA),
        textContentColor = Color(0xFFF5F6FA)
    )
}

@Composable
private fun ReminderToggle(title: String, detail: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 12.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = Color(0xFFF5F6FA), style = MaterialTheme.typography.bodyMedium)
            Text(detail, color = Color(0xFF9299AA), style = MaterialTheme.typography.bodySmall)
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}