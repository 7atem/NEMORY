package com.vaultbrain.feature.vault.home

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset

/**
 * The Material date picker reports the chosen day as UTC midnight. Reads the calendar day in UTC
 * and the wall-clock time in [zone], so the day never shifts for users east or west of UTC.
 */
fun reminderDueAt(
    pickedDayUtcMillis: Long,
    hour: Int,
    minute: Int,
    zone: ZoneId = ZoneId.systemDefault()
): Long = Instant.ofEpochMilli(pickedDayUtcMillis).atZone(ZoneOffset.UTC).toLocalDate()
    .atTime(hour, minute).atZone(zone).toInstant().toEpochMilli()

/** The user's current calendar day in the UTC-midnight form the date picker expects. */
fun startOfTodayUtc(today: LocalDate = LocalDate.now()): Long =
    today.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
