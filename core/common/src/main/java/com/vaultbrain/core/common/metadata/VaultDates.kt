package com.vaultbrain.core.common.metadata

import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/** Display rules for the calendar dates printed on documents. */
object VaultDates {
    private const val DAY_MS = 24L * 60 * 60 * 1000
    private val ISO_DATE = Regex("\\d{4}-\\d{2}-\\d{2}")

    /**
     * Dates read from a document are stored as UTC midnight, while dates typed on the edit
     * screen are stored as local midnight. Reading a UTC-midnight value in the device zone shows
     * the previous day anywhere west of UTC, so those are read back in UTC.
     */
    fun toLocalDate(epochMillis: Long, zone: ZoneId = ZoneId.systemDefault()): LocalDate {
        val source = if (Math.floorMod(epochMillis, DAY_MS) == 0L) ZoneOffset.UTC else zone
        return Instant.ofEpochMilli(epochMillis).atZone(source).toLocalDate()
    }

    fun format(epochMillis: Long, locale: Locale = Locale.getDefault()): String =
        format(toLocalDate(epochMillis), locale)

    /**
     * The day the event itself happens. `secondaryAlertDate` is when to remind, usually a day
     * earlier, so it is only the fallback for items with no saved event date.
     */
    fun eventMillis(item: VaultItem): Long? {
        val key = when (item.effectiveClassification) {
            Classification.TICKET -> "date"
            Classification.HOTEL -> "check_in"
            else -> null
        }
        return key?.let(item.parsedMetadata::get)?.let(MetadataValueNormalizer::parseDateToEpochMillis)
            ?: item.secondaryAlertDate
    }

    /** Shows a normalized `yyyy-MM-dd` value as a readable date; every other value is unchanged. */
    fun displayValue(value: String, locale: Locale = Locale.getDefault()): String {
        val trimmed = value.trim()
        if (!ISO_DATE.matches(trimmed)) return value
        return runCatching { format(LocalDate.parse(trimmed), locale) }.getOrDefault(value)
    }

    private fun format(date: LocalDate, locale: Locale): String =
        DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).format(date)
}
