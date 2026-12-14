package com.vaultbrain.shared.lens

import com.vaultbrain.shared.data.VaultItemDetail
import platform.Foundation.*

/**
 * Entry point for the iOS Life Hubs: maps bridge details into [LensItem]s and supplies the
 * user's calendar month, so Swift only calls the shared builders and formats the results.
 */
object IosLensInput {
    private val DATE_PATTERNS = listOf("yyyy-MM-dd", "dd/MM/yyyy", "d MMM yyyy", "MMM d, yyyy")

    fun from(details: List<VaultItemDetail>): List<LensItem> =
        details.map { IosLensMapping.map(it, ::parseDate) }

    /** Parses a saved date string in the user's time zone; null when no known format matches. */
    fun parseDate(text: String): Long? {
        val formatter = NSDateFormatter().apply {
            locale = NSLocale(localeIdentifier = "en_US_POSIX")
            timeZone = NSTimeZone.localTimeZone
        }
        for (pattern in DATE_PATTERNS) {
            formatter.dateFormat = pattern
            val date = formatter.dateFromString(text.trim()) ?: continue
            return (date.timeIntervalSince1970 * 1000).toLong()
        }
        return null
    }

    /** Last, this and next calendar month starts for [nowMillis] in the user's calendar. */
    fun monthWindow(nowMillis: Long): MonthWindow {
        val calendar = NSCalendar.currentCalendar
        val now = NSDate.dateWithTimeIntervalSince1970(nowMillis / 1000.0)
        val thisStart = calendar.startOfMonth(now)
        val lastStart = calendar.dateByAddingUnit(NSCalendarUnitMonth, -1, thisStart, 0u) ?: thisStart
        val nextStart = calendar.dateByAddingUnit(NSCalendarUnitMonth, 1, thisStart, 0u) ?: thisStart
        return MonthWindow(
            lastMonthStart = lastStart.millis(),
            thisMonthStart = thisStart.millis(),
            nextMonthStart = nextStart.millis()
        )
    }

    private fun NSCalendar.startOfMonth(date: NSDate): NSDate {
        val day = components(NSCalendarUnitYear or NSCalendarUnitMonth, fromDate = date)
        return dateFromComponents(day) ?: date
    }

    private fun NSDate.millis(): Long = (timeIntervalSince1970 * 1000).toLong()
}
