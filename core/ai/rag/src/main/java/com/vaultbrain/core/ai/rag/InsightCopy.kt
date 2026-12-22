package com.vaultbrain.core.ai.rag

import android.content.Context
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject

/** Wording for the insights computed in code. The English defaults keep the engine testable on the JVM. */
open class InsightCopy {
    open fun expires(date: String): String = "Expires ${date} — review or renew soon."
    open fun happening(date: String): String = "Coming up on ${date}."
    open fun expiresBeforeTrip(date: String, trip: String, tripDate: String): String = "Expires ${date}, before \"${trip}\" on ${tripDate}."
    open fun expiresNearTrip(date: String, trip: String, tripDate: String): String = "Expires ${date} (within 6 months of \"${trip}\" on ${tripDate}) — verify entry validity."
    open fun sameDay(date: String, event: String): String = "Due ${date} on the same day as \"${event}\" — prepare in advance."
    open fun missingBillTitle(merchant: String): String = "Missing ${merchant} bill"
    open fun missingBill(merchant: String, month: String): String = "No ${merchant} utility bill found for ${month}."
    open fun noHotel(): String = "Trip coming up — no hotel saved yet."
    open fun noVehicleInsurance(): String = "No saved insurance document for this vehicle."
    open fun due(date: String): String = "Due ${date}."
}

/** [InsightCopy] in the app language. */
class ResourceInsightCopy @Inject constructor(
    @ApplicationContext private val context: Context
) : InsightCopy() {
    override fun expires(date: String): String = context.getString(R.string.insight_expires, date)
    override fun happening(date: String): String = context.getString(R.string.insight_happening, date)
    override fun expiresBeforeTrip(date: String, trip: String, tripDate: String): String = context.getString(R.string.insight_expires_before_trip, date, trip, tripDate)
    override fun expiresNearTrip(date: String, trip: String, tripDate: String): String = context.getString(R.string.insight_expires_near_trip, date, trip, tripDate)
    override fun sameDay(date: String, event: String): String = context.getString(R.string.insight_same_day, date, event)
    override fun missingBillTitle(merchant: String): String = context.getString(R.string.insight_missing_bill_title, merchant)
    override fun missingBill(merchant: String, month: String): String = context.getString(R.string.insight_missing_bill, merchant, month)
    override fun noHotel(): String = context.getString(R.string.insight_no_hotel)
    override fun noVehicleInsurance(): String = context.getString(R.string.insight_no_vehicle_insurance)
    override fun due(date: String): String = context.getString(R.string.insight_due, date)
}
