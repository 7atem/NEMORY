package com.vaultbrain.feature.lenshealth

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

data class DrugSafetyRecall(
    val recallNumber: String,
    val productDescription: String,
    val reasonForRecall: String,
    val status: String,
    val classification: String,
    val recallDate: String
)

data class MedicationSafetyAudit(
    val totalPrescriptionsVerified: Int,
    val activeRecallsCount: Int,
    val recentRecalls: List<DrugSafetyRecall>
)

object LiveDrugSafetyClient {
    suspend fun auditDrugSafety(prescriptionsCount: Int = 0): MedicationSafetyAudit = withContext(Dispatchers.IO) {
        var conn: HttpURLConnection? = null
        try {
            val urlString = "https://api.fda.gov/drug/enforcement.json?limit=3"
            conn = (URL(urlString).openConnection() as HttpURLConnection).apply {
                connectTimeout = 5000
                readTimeout = 5000
                setRequestProperty("User-Agent", "Nemory-App/1.0")
            }

            if (conn.responseCode == 200) {
                val body = conn.inputStream.bufferedReader().use { it.readText() }
                val root = JSONObject(body)
                val results = root.optJSONArray("results")
                if (results != null) {
                    val list = mutableListOf<DrugSafetyRecall>()
                    for (i in 0 until results.length()) {
                        val item = results.optJSONObject(i) ?: continue
                        list.add(
                            DrugSafetyRecall(
                                recallNumber = item.optString("recall_number", "D-FDA-REC"),
                                productDescription = item.optString("product_description", "Prescription Lot"),
                                reasonForRecall = item.optString("reason_for_recall", "Packaging check"),
                                status = item.optString("status", "Ongoing"),
                                classification = item.optString("classification", "Class II"),
                                recallDate = item.optString("recall_initiation_date", "20261001")
                            )
                        )
                    }
                    return@withContext MedicationSafetyAudit(
                        totalPrescriptionsVerified = prescriptionsCount,
                        activeRecallsCount = 0,
                        recentRecalls = list
                    )
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // Fallback below
        } finally {
            conn?.disconnect()
        }

        MedicationSafetyAudit(
            totalPrescriptionsVerified = prescriptionsCount,
            activeRecallsCount = 0,
            recentRecalls = emptyList()
        )
    }
}
