package com.medvault.app

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.weight
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

@Composable
fun PlannerDatePickerField(
    label: String,
    date: LocalDate?,
    onDateSelected: (LocalDate) -> Unit,
    onClear: (() -> Unit)? = null
) {
    val context = LocalContext.current
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedButton(
            modifier = Modifier.weight(1f),
            onClick = {
                val initial = date ?: LocalDate.now()
                DatePickerDialog(
                    context,
                    { _, year, month, day -> onDateSelected(LocalDate.of(year, month + 1, day)) },
                    initial.year,
                    initial.monthValue - 1,
                    initial.dayOfMonth
                ).show()
            }
        ) { Text(date?.format(DateTimeFormatter.ofPattern("EEE, d MMM yyyy")) ?: label) }
        if (onClear != null && date != null) {
            OutlinedButton(onClick = onClear) { Text("Clear") }
        }
    }
}

@Composable
fun PlannerDateTimePickerField(
    label: String,
    value: LocalDateTime,
    onValueChange: (LocalDateTime) -> Unit
) {
    val context = LocalContext.current
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedButton(
            modifier = Modifier.weight(1.35f),
            onClick = {
                DatePickerDialog(
                    context,
                    { _, year, month, day -> onValueChange(value.withYear(year).withMonth(month + 1).withDayOfMonth(day)) },
                    value.year,
                    value.monthValue - 1,
                    value.dayOfMonth
                ).show()
            }
        ) { Text("$label · ${value.format(DateTimeFormatter.ofPattern("d MMM yyyy"))}") }
        OutlinedButton(
            modifier = Modifier.weight(1f),
            onClick = {
                TimePickerDialog(
                    context,
                    { _, hour, minute -> onValueChange(value.withHour(hour).withMinute(minute)) },
                    value.hour,
                    value.minute,
                    false
                ).show()
            }
        ) { Text(value.format(DateTimeFormatter.ofPattern("hh:mm a"))) }
    }
}
