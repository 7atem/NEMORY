package com.vaultbrain.core.ai.rag

import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import com.vaultbrain.core.database.repository.VaultRepository
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import javax.inject.Inject
import javax.inject.Singleton

/** Read-only authoritative calculations over active, non-stealth vault records. */
@Singleton
class DeterministicToolRegistry @Inject constructor(
    private val repository: VaultRepository,
    private val intentParser: QueryIntentParser,
    private val knowledge: com.vaultbrain.core.database.repository.KnowledgeRepository? = null
) {
    suspend fun execute(query: String, now: Long = System.currentTimeMillis()): RagResponse? {
        val intent = intentParser.parse(query, now) ?: return null
        val items = repository.getActive()
        val arabic = ARABIC.containsMatchIn(query)
        return when (intent) {
            is QueryIntent.SumAmounts -> sumAmounts(items, intent, arabic, now)
            is QueryIntent.FilterByMerchant -> filterByMerchant(items, intent, arabic)
            is QueryIntent.FilterByDateRange -> filterByDateRange(items, intent.range, arabic)
            is QueryIntent.ExpiringSoon -> findExpiringSoon(items, now, intent.days, arabic)
            is QueryIntent.UpcomingTravel -> findUpcomingTravel(items, now, intent.days, arabic)
            is QueryIntent.TripBriefing -> buildTripBriefing(items, now, intent.days, arabic)
            QueryIntent.RecurringSpendIncreases -> recurringSpendIncreases(items, arabic)
            QueryIntent.MediaBacklog -> mediaBacklog(items, arabic)
            is QueryIntent.MoneyDocuments -> moneyDocuments(items, intent.range, arabic)
            is QueryIntent.MissingDocuments -> missingDocuments(items, now, arabic)
            is QueryIntent.DocumentReplacementChains -> documentReplacementChains(items, arabic)
        }
    }

    private suspend fun sumAmounts(
        items: List<VaultItem>,
        intent: QueryIntent.SumAmounts,
        arabic: Boolean,
        now: Long
    ): RagResponse {
        data class Row(val item: VaultItem, val currency: String, val value: BigDecimal)

        val candidateRows = items.asSequence()
            .filter(::isMoneyDocument)
            .filter { intent.merchant == null || matchesMerchant(it, intent.merchant) }
            .filter { intent.range == null || it.createdAt in intent.range.from..intent.range.to }
            .mapNotNull { item ->
                amount(item)?.let { Row(item, currency(item), it) }
            }
            .toList()

        val superseded = supersededIds(candidateRows.map { it.item }, items)
        val activeRows = candidateRows.filter { it.item.id !in superseded }

        val (matching, excludedDuplicates) = dedupeRows(activeRows,
            key = { "${duplicateKey(it.item)}|${it.currency}|${it.value}" },
            time = { it.item.createdAt })
        if (matching.isEmpty()) return noEvidence(
            kind = RagEvidenceKind.TOTAL,
            arabic = arabic,
            en = "No matching recorded amounts",
            ar = "لا توجد مبالغ مسجلة مطابقة"
        )

        val totals = matching.groupBy { it.currency }.mapValues { (_, rows) ->
            rows.fold(BigDecimal.ZERO) { total, row -> total.add(row.value) }
        }.toSortedMap()
        val headline = if (totals.size == 1) {
            totals.entries.single().let { "${it.key} ${it.value.normalized()}" }
        } else if (arabic) "الإجماليات حسب العملة" else "Totals by currency"
        val facts = totals.map { (currency, total) ->
            val count = matching.count { it.currency == currency }
            if (arabic) "$currency ${total.normalized()} • $count عناصر" else "$currency ${total.normalized()} • $count items"
        }.toMutableList()
        if (superseded.isNotEmpty()) {
            facts += if (arabic) "تم استبعاد ${superseded.size} نسخ سابقة ومستبدلة"
                else "${superseded.size} superseded versions excluded"
        }
        if (excludedDuplicates > 0) {
            facts += if (arabic) "تم استبعاد $excludedDuplicates عناصر مكررة محتملة"
                else "$excludedDuplicates possible duplicates excluded"
        }
        val merchant = intent.merchant
        if (merchant != null && intent.range != null) {
            missingMonths(items, merchant, intent.range, now, arabic)?.let { facts += it }
        }
        facts += listOfNotNull(
            intent.merchant?.let { if (arabic) "التاجر: $it" else "Merchant: $it" },
            intent.range?.let { if (arabic) "الفترة: ${it.labelAr}" else "Period: ${it.labelEn}" }
        )
        val answer = if (arabic) {
            "حُسبت النتيجة محليًا من المبالغ المسجلة فقط. تحقّق من السجلات المالية الرسمية."
        } else {
            "Calculated locally from recorded amounts only. Verify with official financial records."
        }
        return RagResponse(
            answer = answer,
            sources = matching.map { it.item }.distinctBy(VaultItem::id).take(MAX_TOOL_SOURCES),
            confidence = 1f,
            evidence = RagEvidence(RagEvidenceKind.TOTAL, headline, facts)
        )
    }

    private fun filterByMerchant(
        items: List<VaultItem>,
        intent: QueryIntent.FilterByMerchant,
        arabic: Boolean
    ): RagResponse {
        val matching = items.filter { item ->
            matchesMerchant(item, intent.merchant) &&
                (intent.range == null || item.createdAt in intent.range.from..intent.range.to)
        }
        val headline = if (arabic) "${matching.size} عناصر مطابقة" else "${matching.size} matching items"
        val facts = listOfNotNull(
            if (arabic) "التاجر: ${intent.merchant}" else "Merchant: ${intent.merchant}",
            intent.range?.let { if (arabic) "الفترة: ${it.labelAr}" else "Period: ${it.labelEn}" }
        )
        return listResponse(matching, headline, facts, arabic)
    }

    private fun filterByDateRange(items: List<VaultItem>, range: DateRange, arabic: Boolean): RagResponse {
        val matching = items.filter { it.createdAt in range.from..range.to }
        val headline = if (arabic) "${matching.size} عناصر محفوظة" else "${matching.size} saved items"
        val facts = listOf(if (arabic) "الفترة: ${range.labelAr}" else "Period: ${range.labelEn}")
        return listResponse(matching, headline, facts, arabic)
    }

    private fun moneyDocuments(items: List<VaultItem>, range: DateRange?, arabic: Boolean): RagResponse {
        val matching = items.filter { item ->
            isMoneyDocument(item) && (range == null || item.createdAt in range.from..range.to)
        }
        val headline = if (arabic) "${matching.size} إيصالات وفواتير" else "${matching.size} receipts and invoices"
        val facts = listOfNotNull(range?.let { if (arabic) "الفترة: ${it.labelAr}" else "Period: ${it.labelEn}" })
        return listResponse(matching, headline, facts, arabic)
    }

    private suspend fun findExpiringSoon(
        items: List<VaultItem>,
        now: Long,
        days: Int,
        arabic: Boolean
    ): RagResponse {
        val until = now + days * MILLIS_PER_DAY
        val candidates = items.filter { item ->
            item.expiryDate?.let { it in now..until } == true
        }
        val superseded = supersededIds(candidates, items)
        val matching = candidates.filter { it.id !in superseded }.sortedBy(VaultItem::expiryDate)
        val headline = if (arabic) "${matching.size} عناصر تنتهي قريبًا" else "${matching.size} items expiring soon"
        val facts = matching.take(MAX_SUPPORTING_FACTS).map { item ->
            "${item.title} • ${formatDate(item.expiryDate!!)}"
        }
        return listResponse(matching, headline, facts, arabic, RagEvidenceKind.EXPIRING)
    }

    private fun findUpcomingTravel(
        items: List<VaultItem>,
        now: Long,
        days: Int,
        arabic: Boolean
    ): RagResponse {
        val until = now + days * MILLIS_PER_DAY
        val matching = items.filter { item ->
            item.effectiveClassification in TRAVEL_CATEGORIES &&
                item.actionDate()?.let { it in now..until } == true
        }.sortedBy { it.actionDate() }
        val headline = if (arabic) "${matching.size} عناصر سفر قادمة" else "${matching.size} upcoming travel items"
        val facts = matching.take(MAX_SUPPORTING_FACTS).map { item ->
            "${item.title} • ${formatDate(item.actionDate()!!)}"
        }
        return listResponse(matching, headline, facts, arabic, RagEvidenceKind.UPCOMING_TRAVEL)
    }

    private fun buildTripBriefing(
        items: List<VaultItem>,
        now: Long,
        days: Int,
        arabic: Boolean
    ): RagResponse {
        val until = now + days * MILLIS_PER_DAY
        val upcoming = items.filter { item ->
            item.effectiveClassification in TRAVEL_CATEGORIES &&
                item.actionDate()?.let { it in now..until } == true
        }.sortedBy { it.actionDate() }
        if (upcoming.isEmpty()) return noEvidence(
            kind = RagEvidenceKind.TRIP_BRIEFING,
            arabic = arabic,
            en = "No upcoming trip evidence",
            ar = "لا توجد أدلة على رحلة قادمة"
        )

        val first = upcoming.first()
        val firstTripId = first.metadataValue("trip_id", "trip", "trip_name")?.normalizedSearch()
        val matching = mutableListOf(first)
        var clusterEnd = first.actionDate()!!
        for (item in upcoming.drop(1)) {
            val itemDate = item.actionDate()!!
            val itemTripId = item.metadataValue("trip_id", "trip", "trip_name")?.normalizedSearch()
            val belongs = when {
                firstTripId != null && itemTripId != null -> itemTripId == firstTripId
                itemTripId != null -> false
                else -> (itemDate - clusterEnd) <= TRIP_CLUSTER_MILLIS
            }
            if (belongs) {
                matching += item
                if (itemDate > clusterEnd) clusterEnd = itemDate
            }
        }
        val facts = matching.take(MAX_SUPPORTING_FACTS).map { item ->
            buildList {
                add(item.title)
                add(formatDate(item.actionDate()!!))
                item.metadataValue("flight_number")?.let { add(if (arabic) "الرحلة $it" else "Flight $it") }
                item.metadataValue("gate")?.let { add(if (arabic) "البوابة $it" else "Gate $it") }
                item.metadataValue("seat")?.let { add(if (arabic) "المقعد $it" else "Seat $it") }
                item.metadataValue("hotel")?.let(::add)
            }.joinToString(" | ")
        }
        return RagResponse(
            answer = if (arabic) {
                "جُمعت التفاصيل محليًا من عناصر الرحلة المحفوظة. راجع المصادر قبل السفر."
            } else {
                "Assembled locally from saved trip details. Review the source items before travel."
            },
            sources = matching.take(MAX_TOOL_SOURCES),
            confidence = 1f,
            evidence = RagEvidence(
                kind = RagEvidenceKind.TRIP_BRIEFING,
                headline = if (arabic) "ملخص الرحلة | ${matching.size} عناصر"
                    else "Trip briefing | ${matching.size} items",
                supportingFacts = facts
            )
        )
    }

    private suspend fun recurringSpendIncreases(items: List<VaultItem>, arabic: Boolean): RagResponse {
        data class Charge(
            val item: VaultItem,
            val provider: String,
            val currency: String,
            val amount: BigDecimal
        )

        val candidateCharges = items.mapNotNull { item ->
            if (!item.isRecurringCharge()) return@mapNotNull null
            val provider = item.metadataValue(
                "merchant", "supplier", "biller", "service_provider", "provider"
            ) ?: return@mapNotNull null
            val value = amount(item) ?: return@mapNotNull null
            Charge(item, provider, currency(item), value)
        }
        val superseded = supersededIds(candidateCharges.map { it.item }, items)
        val activeCharges = candidateCharges.filter { it.item.id !in superseded }
        val (charges, _) = dedupeRows(
            activeCharges,
            key = { "${it.provider.normalizedSearch()}|${it.currency}|${it.amount.normalized()}" },
            time = { it.item.createdAt }
        )
        val increases = charges
            .groupBy { "${it.provider.normalizedSearch()}|${it.currency}" }
            .values
            .mapNotNull { group ->
                val ordered = group.sortedWith(
                    compareBy<Charge> { it.item.createdAt }
                        .thenBy { it.item.metadataValue("billing_period").orEmpty() }
                )
                if (ordered.size < 2) return@mapNotNull null
                val previous = ordered[ordered.lastIndex - 1]
                val current = ordered.last()
                if (current.amount <= previous.amount) return@mapNotNull null
                Triple(previous, current, current.amount.subtract(previous.amount))
            }
            .sortedByDescending { it.third }

        if (increases.isEmpty()) return noEvidence(
            kind = RagEvidenceKind.RECURRING_SPEND,
            arabic = arabic,
            en = "No recorded recurring-charge increases",
            ar = "لا توجد زيادات مسجلة في الدفعات المتكررة"
        )
        val facts = increases.take(MAX_SUPPORTING_FACTS).map { (previous, current, delta) ->
            val percent = if (previous.amount.signum() <= 0) null else delta
                .multiply(BigDecimal(100))
                .divide(previous.amount, 1, RoundingMode.HALF_UP)
            buildString {
                append(current.provider)
                append(" | ${current.currency} ${previous.amount.normalized()} -> ${current.currency} ${current.amount.normalized()}")
                append(" | +${delta.normalized()}")
                percent?.let { append(" (${it.normalized()}%)") }
            }
        }
        val sources = increases.flatMap { listOf(it.second.item, it.first.item) }
            .distinctBy(VaultItem::id)
            .take(MAX_TOOL_SOURCES)
        return RagResponse(
            answer = if (arabic) {
                "قورنت أحدث دفعتين متكررتين لكل مزود وعملة محليًا. تحقق من كشوفك الرسمية."
            } else {
                "Compared the two latest recurring charges per provider and currency locally. Verify with official statements."
            },
            sources = sources,
            confidence = 1f,
            evidence = RagEvidence(
                kind = RagEvidenceKind.RECURRING_SPEND,
                headline = if (arabic) "${increases.size} زيادات متكررة"
                    else "${increases.size} recurring increases",
                supportingFacts = facts
            )
        )
    }

    private fun missingDocuments(items: List<VaultItem>, now: Long, arabic: Boolean): RagResponse {
        val missing = mutableListOf<String>()
        val flaggedSources = mutableListOf<VaultItem>()
        val trips = items.filter {
            it.effectiveClassification == Classification.TICKET ||
                it.effectiveClassification == Classification.FLIGHT_BOARDING_PASS
        }
        val hotels = items.filter { it.effectiveClassification == Classification.HOTEL }
        trips.forEach { trip ->
            val tripDate = trip.actionDate()
            if (tripDate != null && tripDate >= now &&
                hotels.none { hotel ->
                    val hotelDate = hotel.actionDate()
                    hotelDate != null && kotlin.math.abs(hotelDate - tripDate) <= TRIP_CLUSTER_MILLIS
                }
            ) {
                missing.add(if (arabic) "رحلة (${trip.title}) بدون حجز فندق" else "Trip (${trip.title}) missing hotel booking")
                flaggedSources += trip
            }
        }
        val insurances = items.filter {
            it.effectiveClassification == Classification.LEGAL_DOCUMENT ||
                it.metadataValue("insurance", "policy_number") != null
        }
        val seenVehicles = mutableSetOf<String>()
        items.forEach { vehicle ->
            val vName = vehicle.metadataValue("vehicle", "car", "vin", "license_plate") ?: return@forEach
            val normalizedVehicle = vName.normalizedSearch()
            if (!seenVehicles.add(normalizedVehicle)) return@forEach
            val hasInsurance = insurances.any { ins ->
                ins.id != vehicle.id && (
                    ins.metadataValue("vehicle", "car", "vin", "license_plate")?.normalizedSearch() == normalizedVehicle ||
                        ins.parsedMetadata.values.any { it.normalizedSearch().contains(normalizedVehicle) } ||
                        ins.customFields.values.any { it.normalizedSearch().contains(normalizedVehicle) }
                )
            }
            if (!hasInsurance) {
                missing.add(if (arabic) "مركبة ($vName) بدون تأمين" else "Vehicle ($vName) missing insurance")
                flaggedSources += vehicle
            }
        }
        if (missing.isEmpty()) return noEvidence(RagEvidenceKind.MISSING_DOCUMENTS, arabic, "No obvious missing documents detected.", "لم يتم اكتشاف مستندات مفقودة واضحة.")
        return RagResponse(
            answer = if (arabic) "التحليل استند إلى القواعد الاستدلالية (رحلات بدون فنادق، سيارات بدون تأمين)." else "Analysis based on heuristics (trips without hotels, cars without insurance).",
            sources = flaggedSources.distinctBy(VaultItem::id).take(MAX_TOOL_SOURCES),
            confidence = 1f,
            evidence = RagEvidence(RagEvidenceKind.MISSING_DOCUMENTS, if (arabic) "المستندات المفقودة المحتملة" else "Potential Missing Documents", missing.take(MAX_SUPPORTING_FACTS))
        )
    }

    private suspend fun documentReplacementChains(items: List<VaultItem>, arabic: Boolean): RagResponse {
        val (graphRenewals, graphSources) = relationshipChains(items, arabic)
        val renewals = graphRenewals.toMutableList()
        val chainSources = graphSources.toMutableList()
        val fromRelationships = renewals.isNotEmpty()
        if (renewals.isEmpty()) {
            // No knowledge-graph evidence: fall back to grouping recurring documents by merchant.
            val byMerchant = items.filter { it.isRecurringCharge() }
                .mapNotNull { item ->
                    val label = item.metadataValue("merchant", "supplier", "biller", "service_provider", "provider")
                        ?: return@mapNotNull null
                    label to item
                }
                .groupBy { it.first.normalizedSearch() }
            byMerchant.values.forEach { entries ->
                if (entries.size > 1) {
                    val displayMerchant = entries.first().first
                    renewals.add(if (arabic) "تجديدات $displayMerchant (${entries.size} مستندات)" else "$displayMerchant renewals (${entries.size} documents)")
                    chainSources.addAll(entries.map { it.second })
                }
            }
        }
        if (renewals.isEmpty()) return noEvidence(RagEvidenceKind.REPLACEMENT_CHAIN, arabic, "No document chains detected.", "لم يتم اكتشاف سلاسل مستندات.")
        val answer = when {
            fromRelationships && arabic -> "سلاسل المستندات المكتشفة من علاقات المستندات المحفوظة."
            fromRelationships -> "Detected document chains from saved document relationships."
            arabic -> "سلاسل المستندات المكتشفة بناءً على الدفعات المتكررة."
            else -> "Detected document chains based on recurring payments."
        }
        return RagResponse(
            answer = answer,
            sources = chainSources.distinctBy(VaultItem::id).take(MAX_TOOL_SOURCES),
            confidence = 1f,
            evidence = RagEvidence(RagEvidenceKind.REPLACEMENT_CHAIN, if (arabic) "سلاسل المستندات" else "Document Chains", renewals.take(MAX_SUPPORTING_FACTS))
        )
    }

    private fun mediaBacklog(items: List<VaultItem>, arabic: Boolean): RagResponse {
        val matching = items.filter { item ->
            val status = item.metadataValue("media_status", "status")
                ?.replace('_', ' ')
                ?.replace('-', ' ')
                ?.normalizedSearch()
            item.effectiveClassification in MEDIA_CATEGORIES && status !in COMPLETED_MEDIA_STATUSES
        }.sortedWith(compareByDescending<VaultItem> { it.isPinned }.thenByDescending { it.createdAt })
        val facts = matching.take(MAX_SUPPORTING_FACTS).map { item ->
            val type = when (item.effectiveClassification) {
                Classification.MOVIE -> if (arabic) "فيلم" else "Movie"
                Classification.TV_SERIES -> if (arabic) "مسلسل" else "TV series"
                Classification.BOOK -> if (arabic) "كتاب" else "Book"
                else -> if (arabic) "وسائط" else "Media"
            }
            listOfNotNull(
                item.title,
                type,
                item.metadataValue("media_status", "status")
            ).joinToString(" | ")
        }
        return listResponse(
            items = matching,
            headline = if (arabic) "${matching.size} عناصر للمشاهدة أو القراءة"
                else "${matching.size} items to watch or read",
            facts = facts,
            arabic = arabic,
            kind = RagEvidenceKind.MEDIA_BACKLOG
        )
    }

    private fun listResponse(
        items: List<VaultItem>,
        headline: String,
        facts: List<String>,
        arabic: Boolean,
        kind: RagEvidenceKind = RagEvidenceKind.FILTERED_ITEMS
    ) = RagResponse(
        answer = if (items.isEmpty()) {
            if (arabic) "لم أعثر على دليل مطابق في خزنتك." else "I found no matching evidence in your vault."
        } else {
            if (arabic) "النتيجة مبنية على العناصر المحفوظة المطابقة أدناه." else "This result is based on the matching saved items below."
        },
        sources = items.take(MAX_TOOL_SOURCES),
        confidence = 1f,
        evidence = RagEvidence(kind, headline, facts)
    )

    private fun noEvidence(kind: RagEvidenceKind, arabic: Boolean, en: String, ar: String) = RagResponse(
        answer = if (arabic) "لم أعثر على دليل مطابق في خزنتك." else "I found no matching evidence in your vault.",
        sources = emptyList(),
        confidence = 1f,
        evidence = RagEvidence(kind, if (arabic) ar else en)
    )

    private fun isMoneyDocument(item: VaultItem): Boolean =
        item.effectiveClassification in MONEY_CATEGORIES || amount(item) != null

    private fun matchesMerchant(item: VaultItem, merchant: String): Boolean {
        val needle = merchant.normalizedSearch()
        val candidates = listOfNotNull(
            item.metadataValue("merchant"),
            item.metadataValue("supplier"),
            item.metadataValue("store"),
            item.metadataValue("biller"),
            item.metadataValue("service_provider"),
            item.metadataValue("provider"),
            item.title
        )
        return candidates.any { needle in it.normalizedSearch() }
    }

    private fun amount(item: VaultItem): BigDecimal? =
        AMOUNT_KEYS.firstNotNullOfOrNull { key ->
            val raw = item.customFields[key] ?: item.parsedMetadata[key]
            parseAmountValue(raw)
        }

    private fun parseAmountValue(raw: String?): BigDecimal? {
        if (raw.isNullOrBlank()) return null
        val asciiDigits = buildString(raw.length) {
            for (ch in raw) {
                append(if (ch in '٠'..'٩') ('0' + (ch - '٠')) else ch)
            }
        }
        val cleaned = CURRENCY_DECORATION.replace(asciiDigits, "")
            .replace(",", "")
            .trim()
        return cleaned.toBigDecimalOrNull()
    }

    private fun currency(item: VaultItem): String =
        item.metadataValue("currency")?.uppercase() ?: "—"

    private fun VaultItem.metadataValue(vararg keys: String): String? = keys.firstNotNullOfOrNull { key ->
        customFields[key]?.trim()?.takeIf(String::isNotBlank)
            ?: parsedMetadata[key]?.trim()?.takeIf(String::isNotBlank)
    }

    private fun VaultItem.isRecurringCharge(): Boolean {
        if (!recurringRule.isNullOrBlank()) return true
        return metadataValue("recurring", "subscription", "billing_period", "frequency")
            ?.normalizedSearch() in RECURRING_MARKERS
    }

    private suspend fun supersessionRelationships(itemIds: List<String>) =
        if (knowledge == null || itemIds.isEmpty()) emptyList()
        else try {
            knowledge.relationshipsForItems(itemIds).filter { it.type in SUPERSEDING_TYPES }
        } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) { emptyList() }

    /** Endpoints superseded by a newer document: REPLACES/VERSION_OF target, RENEWS source. */
    private suspend fun supersededIds(candidates: List<VaultItem>, items: List<VaultItem>): Set<String> {
        val relationships = supersessionRelationships(candidates.map { it.id })
        if (relationships.isEmpty()) return emptySet()
        val candidateIds = candidates.map { it.id }.toSet()
        val byId = items.associateBy { it.id }
        return relationships.mapNotNull { rel ->
            val supersededId = if (rel.type == "RENEWS") rel.sourceItemId else rel.targetItemId
            if (supersededId !in candidateIds) return@mapNotNull null
            val otherId = if (rel.sourceItemId == supersededId) rel.targetItemId else rel.sourceItemId
            val supersededItem = byId[supersededId]
            val otherItem = byId[otherId]
            val supersededExpiry = supersededItem?.expiryDate
            if (supersededExpiry == null) {
                if (rel.type == "RENEWS" && supersededItem != null && otherItem != null &&
                    supersededItem.createdAt > otherItem.createdAt
                ) {
                    return@mapNotNull null
                }
                // Non-expiring documents (invoices, bills, amendments): target is superseded
                return@mapNotNull supersededId
            }
            val otherExpiry = otherItem?.expiryDate
            if (otherExpiry == null || supersededExpiry <= otherExpiry) supersededId else null
        }.toSet()
    }

    private suspend fun relationshipChains(items: List<VaultItem>, arabic: Boolean): Pair<List<String>, List<VaultItem>> {
        val relationships = supersessionRelationships(items.map { it.id })
        if (relationships.isEmpty()) return emptyList<String>() to emptyList()
        val parent = mutableMapOf<String, String>()
        fun root(id: String): String {
            val current = parent.getOrPut(id) { id }
            return if (current == id) id else root(current).also { parent[id] = it }
        }
        relationships.forEach { parent[root(it.sourceItemId)] = root(it.targetItemId) }
        val byId = items.associateBy { it.id }
        val facts = mutableListOf<String>()
        val members = mutableListOf<VaultItem>()
        relationships.flatMap { listOf(it.sourceItemId, it.targetItemId) }
            .distinct()
            .groupBy { root(it) }
            .values
            .forEach { ids ->
                val chain = ids.mapNotNull(byId::get)
                if (chain.size < 2) return@forEach
                val label = chain.firstNotNullOfOrNull { it.metadataValue("merchant", "supplier", "biller", "service_provider", "provider") }
                    ?: chain.first().title
                facts += if (arabic) "تجديدات $label (${chain.size} مستندات)" else "$label renewals (${chain.size} documents)"
                members.addAll(chain)
            }
        return facts to members
    }

    private fun <T> dedupeRows(rows: List<T>, key: (T) -> String, time: (T) -> Long): Pair<List<T>, Int> {
        val kept = mutableListOf<T>()
        val lastKeptTimeByKey = HashMap<String, Long>()
        var excluded = 0
        rows.sortedBy(time).forEach { row ->
            val rowKey = key(row)
            val rowTime = time(row)
            val lastTime = lastKeptTimeByKey[rowKey]
            if (lastTime != null && kotlin.math.abs(rowTime - lastTime) <= DUPLICATE_WINDOW_MILLIS) {
                excluded++
            } else {
                kept += row
                lastKeptTimeByKey[rowKey] = rowTime
            }
        }
        return kept to excluded
    }

    private fun duplicateKey(item: VaultItem): String =
        (item.metadataValue("merchant", "supplier", "store", "biller") ?: item.title).normalizedSearch()

    private fun missingMonths(items: List<VaultItem>, merchant: String, range: DateRange, now: Long, arabic: Boolean): String? {
        val zone = ZoneId.systemDefault()
        val covered = items
            .filter { isMoneyDocument(it) && matchesMerchant(it, merchant) && it.createdAt in range.from..range.to }
            .map { YearMonth.from(Instant.ofEpochMilli(it.createdAt).atZone(zone)) }
            .toSet()
        if (covered.isEmpty()) return null
        val start = YearMonth.from(Instant.ofEpochMilli(range.from).atZone(zone))
        val end = minOf(
            YearMonth.from(Instant.ofEpochMilli(range.to).atZone(zone)),
            YearMonth.from(Instant.ofEpochMilli(now).atZone(zone))
        )
        if (start.isAfter(end)) return null
        val missing = mutableListOf<Int>()
        var cursor = start
        while (!cursor.isAfter(end) && missing.size < MAX_MISSING_MONTHS) {
            if (cursor !in covered) missing += cursor.monthValue
            cursor = cursor.plusMonths(1)
        }
        if (missing.isEmpty()) return null
        val names = missing.map { if (arabic) MONTHS_AR[it - 1] else MONTHS_EN[it - 1] }
        return if (arabic) "لا يوجد مستند لدى $merchant في ${names.joinToString("، ")}"
            else "No $merchant document found for ${names.joinToString(", ")}"
    }

    private fun VaultItem.actionDate(): Long? = secondaryAlertDate ?: expiryDate

    private fun String.normalizedSearch(): String = lowercase().replace(WHITESPACE, " ").trim()

    private fun BigDecimal.normalized(): String = stripTrailingZeros().toPlainString()

    private fun formatDate(timestamp: Long): String = DateTimeFormatter.ISO_LOCAL_DATE.format(
        Instant.ofEpochMilli(timestamp).atZone(ZoneId.systemDefault()).toLocalDate()
    )

    private companion object {
        const val MAX_TOOL_SOURCES = 10
        const val MAX_SUPPORTING_FACTS = 5
        const val MAX_MISSING_MONTHS = 6
        const val MILLIS_PER_DAY = 24L * 60 * 60 * 1000
        const val DUPLICATE_WINDOW_MILLIS = 3L * MILLIS_PER_DAY
        const val TRIP_CLUSTER_MILLIS = 7L * MILLIS_PER_DAY
        val WHITESPACE = Regex("\\s+")
        val AMOUNT_KEYS = listOf("total", "amount", "total_amount")
        val CURRENCY_DECORATION = Regex("(?i)(?:[\\$€£]|\\b(?:USD|EUR|GBP|SAR|AED|EGP|KWD|QAR|BHD|OMR)\\b|ر\\.س|ج\\.م|د\\.إ)")
        val SUPERSEDING_TYPES = setOf("RENEWS", "REPLACES", "VERSION_OF")
        val MONTHS_EN = listOf("January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December")
        val MONTHS_AR = listOf("يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو",
            "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر")
        val MONEY_CATEGORIES = setOf(Classification.RECEIPT, Classification.INVOICE)
        val TRAVEL_CATEGORIES = setOf(Classification.TICKET, Classification.FLIGHT_BOARDING_PASS, Classification.HOTEL)
        val MEDIA_CATEGORIES = setOf(Classification.MOVIE, Classification.TV_SERIES, Classification.BOOK)
        val COMPLETED_MEDIA_STATUSES = setOf(
            "watched", "read", "finished", "completed", "done",
            "dropped", "abandoned", "finished watching", "finished reading",
            "already watched", "already read",
            "تمت مشاهدته", "تمت قراءته", "تمت المشاهدة", "تمت القراءة", "مكتمل"
        )
        val RECURRING_MARKERS = setOf(
            "true", "yes", "monthly", "weekly", "yearly", "annual", "subscription",
            "نعم", "شهري", "أسبوعي", "سنوي", "اشتراك"
        )
        val ARABIC = Regex("[\\u0600-\\u06FF]")
    }
}
