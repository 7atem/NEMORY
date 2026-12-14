package com.vaultbrain.feature.lenstravel

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.TrendingDown
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.vaultbrain.core.common.ui.SharedItemCard
import com.vaultbrain.core.common.lens.toLensItems
import com.vaultbrain.shared.lens.PassportReadiness
import com.vaultbrain.shared.lens.PnrParser
import com.vaultbrain.shared.lens.TravelParsedInfo
import com.vaultbrain.shared.lens.TripFlight
import com.vaultbrain.shared.lens.VaultTrip
import com.vaultbrain.shared.lens.VaultTripBuilder
import com.vaultbrain.shared.model.VaultItem

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
fun TravelLensScreen(
    items: List<VaultItem>,
    onItemClick: (VaultItem) -> Unit,
    modifier: Modifier = Modifier,
    onQuickAdd: () -> Unit = {},
    /** Items from other lenses (passports, insurance) used only for trip readiness. */
    relatedItems: List<VaultItem> = emptyList()
) {
    val now = remember(items) { System.currentTimeMillis() }
    val placesCount = remember(items) { items.mapNotNull { it.locationName }.distinct().size }
    // Same rules as the trip card, so the tiles and the card never disagree. Flights and
    // hotels rarely carry an expiry date, so "upcoming" uses the booking date.
    val activeItems = remember(items) { items.filterNot { it.isArchived }.toLensItems() }
    val upcomingCount = remember(activeItems, now) {
        activeItems.count { item ->
            val bookingDate = if (VaultTripBuilder.isFlight(item) || VaultTripBuilder.isHotel(item)) {
                VaultTripBuilder.bookingDate(item)
            } else {
                item.expiryDate
            }
            bookingDate?.let { it >= now - 24L * 60 * 60 * 1000 } == true
        }
    }
    val flightCount = remember(activeItems) { activeItems.count(VaultTripBuilder::isFlight) }
    val hotelCount = remember(activeItems) {
        activeItems.count { !VaultTripBuilder.isFlight(it) && VaultTripBuilder.isHotel(it) }
    }

    val context = LocalContext.current
    val isDemoMode = remember(context) { com.vaultbrain.core.common.OnboardingState.isDemoModeEnabled(context) }
    val sampleTrip = remember { DefaultTripProvider.getSampleTrip() }
    // The user's own next trip, built only from their saved flights, hotels and documents.
    // A real user with nothing saved yet sees one clear first step instead of zero tiles.
    val showFirstRun = items.isEmpty() && !isDemoMode
    val vaultTrip = remember(items, relatedItems, now, isDemoMode) {
        if (isDemoMode) null else VaultTripBuilder.build(items.toLensItems(), now, relatedItems.toLensItems())
    }
    var weather by remember { mutableStateOf<DestinationWeather?>(null) }
    var holidays by remember { mutableStateOf<List<PublicHoliday>>(emptyList()) }
    // Weather and holidays are for the sample New York trip, so they are fetched and shown in
    // Demo Mode only. Real users have no destination yet; never show them another city's data.
    LaunchedEffect(isDemoMode) {
        if (!isDemoMode) return@LaunchedEffect
        weather = LiveWeatherClient.fetchWeather(40.7128, -74.0060)
        holidays = LiveHolidayClient.fetchUpcomingHolidays("US")
    }
    var selectedGatePassDoc by remember { mutableStateOf<TripDocItem?>(null) }

    val recentItems = remember(items, now) { items.filter { (now - it.createdAt) <= 7 * 24 * 60 * 60 * 1000L } }
    val olderItems = remember(items, now) { items.filter { (now - it.createdAt) > 7 * 24 * 60 * 60 * 1000L } }

    selectedGatePassDoc?.let { doc ->
        GatePassDialog(
            flightItem = doc,
            onDismiss = { selectedGatePassDoc = null }
        )
    }

    com.vaultbrain.core.common.ui.ResponsiveContainer(modifier = modifier.fillMaxSize()) {
    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = com.vaultbrain.core.common.ui.VaultSpacing.fabClearance),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.fillMaxSize()
    ) {
        item {
            Text(
                text = stringResource(R.string.travel_lens_view_subtitle),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        if (showFirstRun) {
            item(key = "first_run") {
                com.vaultbrain.core.common.ui.LensEmptyCard(
                    icon = Icons.Default.Flight,
                    title = stringResource(R.string.travel_empty_message),
                    body = stringResource(R.string.travel_empty_body),
                    actionLabel = stringResource(R.string.travel_empty_action),
                    onAction = onQuickAdd
                )
            }
        } else {
            item {
                TravelStatCard(
                    totalCount = items.size,
                    placesCount = placesCount,
                    upcomingCount = upcomingCount,
                    flightCount = flightCount,
                    hotelCount = hotelCount
                )
            }
        }

        // Sample Active Trip Binder (Demo Mode only)
        if (isDemoMode) {
            item {
                TripHeroCard(
                    title = sampleTrip.title,
                    dateRange = sampleTrip.dateRangeText,
                    statusLabel = stringResource(R.string.travel_trip_binder_upcoming),
                    routeLine = "DXB ➔ JFK",
                    detailLine = "Emirates EK 203 • Seat 14A",
                    onShowGatePass = {
                        selectedGatePassDoc = sampleTrip.flightItems.firstOrNull()
                    }
                )
            }
        }

        // The user's real next trip, assembled from their own vault
        vaultTrip?.let { trip ->
            item(key = "vault_trip") {
                VaultTripHeroCard(
                    trip = trip,
                    onShowGatePass = trip.primaryFlight?.let { flight -> { selectedGatePassDoc = flight.toTripDocItem() } }
                )
            }
        }

        weather?.let { w ->
            item {
                LiveDestinationWeatherCard(weather = w)
            }
        }

        if (holidays.isNotEmpty()) {
            item {
                LiveHolidaysCard(holidays = holidays)
            }
        }

        if (isDemoMode) {
            item {
                SkyscannerFlightDealsCard()
            }

            // Destination Places & Google Maps
            item {
                PlacesAndMapsSection(places = sampleTrip.places)
            }
        }

        // Offline Departure Checklist
        item {
            OfflineChecklistSection()
        }

        // Group Bill Splitter (needs saved bookings with prices to split)
        if (!showFirstRun) {
            item {
                BillSplitterCard(items = items)
            }
        }

        // Quick Add Section
        item {
            Text(
                text = stringResource(R.string.travel_quick_add_title),
                style = MaterialTheme.typography.labelLarge
            )

            Spacer(modifier = Modifier.height(8.dp))

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                TravelQuickAddChip(label = stringResource(R.string.travel_quick_add_ticket), onClick = onQuickAdd)
                TravelQuickAddChip(label = stringResource(R.string.travel_quick_add_passport), onClick = onQuickAdd)
                TravelQuickAddChip(label = stringResource(R.string.travel_quick_add_boarding), onClick = onQuickAdd)
            }
        }

        if (!showFirstRun) item {
            Text(
                text = stringResource(R.string.travel_items_title),
                style = MaterialTheme.typography.titleMedium
            )
        }

        if (items.isEmpty()) {
            // On first run the card at the top already explains what to add.
            if (!showFirstRun) item {
                Text(
                    text = stringResource(R.string.travel_empty_message),
                    modifier = Modifier.fillMaxWidth().padding(32.dp),
                    textAlign = TextAlign.Center
                )
            }
        } else {
            if (recentItems.isNotEmpty()) {
                stickyHeader {
                    Text(
                        text = stringResource(R.string.travel_section_recent),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(MaterialTheme.colorScheme.background)
                            .padding(vertical = 8.dp)
                    )
                }
                items(recentItems, key = { it.id }) { item ->
                    TravelItemCard(
                        item = item,
                        onClick = { onItemClick(item) },
                        onGatePassClick = { selectedGatePassDoc = it }
                    )
                }
            }

            if (olderItems.isNotEmpty()) {
                stickyHeader {
                    Text(
                        text = stringResource(R.string.travel_section_older),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(MaterialTheme.colorScheme.background)
                            .padding(vertical = 8.dp)
                    )
                }
                items(olderItems, key = { it.id }) { item ->
                    TravelItemCard(
                        item = item,
                        onClick = { onItemClick(item) },
                        onGatePassClick = { selectedGatePassDoc = it }
                    )
                }
            }
        }
    }
    }
}

@Composable
private fun VaultTripHeroCard(
    trip: VaultTrip,
    onShowGatePass: (() -> Unit)?
) {
    val context = LocalContext.current
    val dateRange = remember(trip.startMillis, trip.endMillis) {
        android.text.format.DateUtils.formatDateRange(
            context,
            trip.startMillis,
            trip.endMillis,
            android.text.format.DateUtils.FORMAT_SHOW_DATE or android.text.format.DateUtils.FORMAT_ABBREV_MONTH
        )
    }
    val seatText = trip.seat?.let { stringResource(R.string.travel_item_seat, it) }
    val readiness = buildList {
        add(TripCheck(pluralStringResource(R.plurals.travel_trip_flights, trip.flightCount, trip.flightCount), trip.flightCount > 0))
        add(
            if (trip.hotelCount > 0) TripCheck(pluralStringResource(R.plurals.travel_trip_hotels, trip.hotelCount, trip.hotelCount), true)
            else TripCheck(stringResource(R.string.travel_trip_no_hotel), false)
        )
        add(
            when (trip.passport) {
                PassportReadiness.VALID -> TripCheck(stringResource(R.string.travel_trip_passport_valid), true)
                PassportReadiness.EXPIRES_TOO_SOON -> TripCheck(stringResource(R.string.travel_trip_passport_expiring), false)
                PassportReadiness.EXPIRY_UNKNOWN -> TripCheck(stringResource(R.string.travel_trip_passport_no_expiry), null)
                PassportReadiness.MISSING -> TripCheck(stringResource(R.string.travel_trip_passport_missing), false)
            }
        )
        add(
            if (trip.hasInsurance) TripCheck(stringResource(R.string.travel_trip_insurance_saved), true)
            else TripCheck(stringResource(R.string.travel_trip_insurance_missing), null)
        )
    }
    TripHeroCard(
        title = trip.destinationIata?.let { stringResource(R.string.travel_trip_to, it) }
            ?: stringResource(R.string.travel_trip_next),
        dateRange = dateRange,
        statusLabel = stringResource(
            if (trip.isInProgress) R.string.travel_trip_in_progress else R.string.travel_trip_binder_upcoming
        ),
        routeLine = if (trip.originIata != null && trip.destinationIata != null) "${trip.originIata} ➔ ${trip.destinationIata}" else null,
        detailLine = listOfNotNull(trip.flightNumber, seatText).joinToString(" • ").ifEmpty { null },
        readiness = readiness,
        onShowGatePass = onShowGatePass
    )
}

/** One readiness line on the trip card. [ok] null means "worth checking" rather than a problem. */
private data class TripCheck(val label: String, val ok: Boolean?)

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun TripHeroCard(
    title: String,
    dateRange: String,
    statusLabel: String,
    routeLine: String?,
    detailLine: String?,
    onShowGatePass: (() -> Unit)?,
    readiness: List<TripCheck> = emptyList()
) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(20.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .background(MaterialTheme.colorScheme.primary, CircleShape),
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(
                            imageVector = Icons.Default.FlightTakeoff,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onPrimary,
                            modifier = Modifier.size(20.dp)
                        )
                    }
                    Column {
                        Text(
                            text = title,
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold
                        )
                        Text(
                            text = dateRange,
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }

                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = MaterialTheme.colorScheme.primaryContainer
                ) {
                    Text(
                        text = statusLabel,
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.onPrimaryContainer,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)
                    )
                }
            }

            // Route summary
            if (routeLine != null || detailLine != null || onShowGatePass != null) {
                // FlowRow: at large text sizes the gate pass button moves under the route
                // instead of squeezing it into a narrow column.
                FlowRow(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(MaterialTheme.colorScheme.surface, RoundedCornerShape(12.dp))
                        .padding(12.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Column(modifier = Modifier.align(Alignment.CenterVertically).padding(end = 8.dp)) {
                        routeLine?.let {
                            Text(
                                text = it,
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.ExtraBold,
                                color = MaterialTheme.colorScheme.primary
                            )
                        }
                        detailLine?.let {
                            Text(
                                text = it,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }

                    onShowGatePass?.let { showGatePass ->
                        Button(
                            onClick = showGatePass,
                            modifier = Modifier.align(Alignment.CenterVertically),
                            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                            shape = RoundedCornerShape(10.dp)
                        ) {
                            Icon(
                                imageVector = Icons.Default.QrCode,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp)
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(
                                text = stringResource(R.string.travel_gate_pass_action),
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = FontWeight.Bold
                            )
                        }
                    }
                }
            }

            if (readiness.isNotEmpty()) {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    readiness.forEach { check ->
                        com.vaultbrain.core.common.ui.InfoPill(
                            text = check.label,
                            leadingIcon = when (check.ok) {
                                true -> Icons.Default.CheckCircle
                                false -> Icons.Default.Error
                                null -> Icons.Default.Info
                            },
                            containerColor = when (check.ok) {
                                false -> MaterialTheme.colorScheme.errorContainer
                                else -> MaterialTheme.colorScheme.surface
                            },
                            contentColor = when (check.ok) {
                                true -> MaterialTheme.colorScheme.primary
                                false -> MaterialTheme.colorScheme.onErrorContainer
                                null -> MaterialTheme.colorScheme.onSurfaceVariant
                            }
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun PlacesAndMapsSection(places: List<TripPlaceItem>) {
    val context = LocalContext.current

    fun openInGoogleMaps(place: TripPlaceItem) {
        val geoUri = Uri.parse("geo:${place.latitude},${place.longitude}?q=${Uri.encode("${place.name}, ${place.address}")}")
        val mapIntent = Intent(Intent.ACTION_VIEW, geoUri).apply {
            setPackage("com.google.android.apps.maps")
        }
        try {
            context.startActivity(mapIntent)
        } catch (_: Exception) {
            val webUri = Uri.parse("https://www.google.com/maps/search/?api=1&query=${Uri.encode("${place.name} ${place.address}")}")
            context.startActivity(Intent(Intent.ACTION_VIEW, webUri))
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = stringResource(R.string.travel_places_title),
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.Bold
            )
        }

        LazyRow(
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            contentPadding = PaddingValues(horizontal = 2.dp)
        ) {
            items(places, key = { it.id }) { place ->
                Card(
                    modifier = Modifier.width(220.dp),
                    shape = RoundedCornerShape(16.dp),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
                ) {
                    Column(
                        modifier = Modifier.padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Surface(
                                shape = RoundedCornerShape(6.dp),
                                color = MaterialTheme.colorScheme.primary.copy(alpha = 0.15f)
                            ) {
                                Text(
                                    text = place.category.uppercase(),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.primary,
                                    fontWeight = FontWeight.Bold,
                                    modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                                )
                            }
                            Text(
                                text = "~${place.etaMinutes} min",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.secondary,
                                fontWeight = FontWeight.Bold
                            )
                        }

                        Text(
                            text = place.name,
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )

                        Text(
                            text = place.address,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )

                        Button(
                            onClick = { openInGoogleMaps(place) },
                            modifier = Modifier.fillMaxWidth(),
                            contentPadding = PaddingValues(vertical = 4.dp),
                            shape = RoundedCornerShape(8.dp)
                        ) {
                            Icon(
                                imageVector = Icons.Default.Directions,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp)
                            )
                            Spacer(modifier = Modifier.width(4.dp))
                            Text(
                                text = stringResource(R.string.travel_places_navigate),
                                style = MaterialTheme.typography.labelSmall,
                                fontWeight = FontWeight.Bold
                            )
                        }
                    }
                }
            }
        }
    }
}

// A manual, user-ticked checklist: everything starts unticked so nothing reads as a verified status.
@Composable
private fun OfflineChecklistSection() {
    var passportChecked by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    var boardingChecked by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    var hotelChecked by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    var insuranceChecked by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    var roamingChecked by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }

    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.6f))
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Icon(
                    imageVector = Icons.Default.Checklist,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary
                )
                Text(
                    text = stringResource(R.string.travel_checklist_title),
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold
                )
            }

            ChecklistItemRow(
                title = stringResource(R.string.travel_checklist_passport),
                isChecked = passportChecked,
                onToggle = { passportChecked = !passportChecked }
            )
            ChecklistItemRow(
                title = stringResource(R.string.travel_checklist_boarding),
                isChecked = boardingChecked,
                onToggle = { boardingChecked = !boardingChecked }
            )
            ChecklistItemRow(
                title = stringResource(R.string.travel_checklist_hotel),
                isChecked = hotelChecked,
                onToggle = { hotelChecked = !hotelChecked }
            )
            ChecklistItemRow(
                title = stringResource(R.string.travel_checklist_insurance),
                isChecked = insuranceChecked,
                onToggle = { insuranceChecked = !insuranceChecked }
            )
            ChecklistItemRow(
                title = stringResource(R.string.travel_checklist_roaming),
                isChecked = roamingChecked,
                onToggle = { roamingChecked = !roamingChecked }
            )
        }
    }
}

@Composable
private fun ChecklistItemRow(
    title: String,
    isChecked: Boolean,
    onToggle: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = com.vaultbrain.core.common.ui.VaultSpacing.minTouchTarget)
            .clip(RoundedCornerShape(8.dp))
            // Announces the checked state and checkbox role to screen readers.
            .toggleable(
                value = isChecked,
                role = androidx.compose.ui.semantics.Role.Checkbox,
                onValueChange = { onToggle() }
            )
            .padding(vertical = 4.dp, horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Icon(
            imageVector = if (isChecked) Icons.Default.CheckCircle else Icons.Default.RadioButtonUnchecked,
            contentDescription = null,
            tint = if (isChecked) Color(0xFF2E7D32) else MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(20.dp)
        )
        Text(
            text = title,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurface
        )
    }
}

@Composable
private fun TravelStatCard(
    totalCount: Int,
    placesCount: Int,
    upcomingCount: Int,
    flightCount: Int,
    hotelCount: Int
) {
    val stats = listOf(
        stringResource(R.string.travel_stat_hero_upcoming) to upcomingCount,
        stringResource(R.string.travel_stat_hero_flights) to flightCount,
        stringResource(R.string.travel_stat_hero_hotels) to hotelCount
    )
    // At large text sizes three tiles side by side cut their labels off, so they stack.
    if (LocalDensity.current.fontScale >= 1.3f) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            stats.forEach { (label, count) -> HeroStatRow(label, count.toString()) }
        }
    } else {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            stats.forEach { (label, count) -> HeroStatBox(label, count.toString(), Modifier.weight(1f)) }
        }
    }
}

@Composable
private fun HeroStatRow(label: String, value: String) {
    Card(
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp).fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = label,
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onPrimaryContainer,
                modifier = Modifier.weight(1f).padding(end = 8.dp)
            )
            Text(
                text = value,
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
                color = MaterialTheme.colorScheme.onPrimaryContainer
            )
        }
    }
}

@Composable
private fun HeroStatBox(label: String, value: String, modifier: Modifier = Modifier) {
    Card(
        modifier = modifier,
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)
    ) {
        Column(
            modifier = Modifier.padding(16.dp).fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Text(
                text = value,
                style = MaterialTheme.typography.displaySmall,
                color = MaterialTheme.colorScheme.onPrimaryContainer
            )
            Spacer(modifier = Modifier.height(4.dp))
            // One line: at large text sizes a narrow tile otherwise breaks the word mid-way.
            Text(
                text = label,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onPrimaryContainer.copy(alpha = 0.8f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
private fun BillSplitterCard(items: List<VaultItem>) {
    var travelers by remember { mutableIntStateOf(2) }

    val totalCost = items.sumOf {
        it.targetPrice ?: it.parsedMetadata["total"]?.toDoubleOrNull() ?: it.parsedMetadata["amount"]?.toDoubleOrNull() ?: 0.0
    }

    val costPerPerson = if (travelers > 0) totalCost / travelers else 0.0

    Card(
        modifier = Modifier.fillMaxWidth(),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer)
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.AttachMoney, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.travel_splitter_title), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSecondaryContainer)
            }
            Spacer(Modifier.height(16.dp))

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.travel_splitter_total_cost), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSecondaryContainer)
                Text("%.2f".format(totalCost), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
            }

            Spacer(Modifier.height(8.dp))

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.travel_splitter_travelers), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSecondaryContainer)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = { if (travelers > 1) travelers-- }) {
                        Icon(Icons.Default.Remove, contentDescription = stringResource(R.string.travel_splitter_decrease), tint = MaterialTheme.colorScheme.onSecondaryContainer)
                    }
                    Text("$travelers", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSecondaryContainer)
                    IconButton(onClick = { travelers++ }) {
                        Icon(Icons.Default.Add, contentDescription = stringResource(R.string.travel_splitter_increase), tint = MaterialTheme.colorScheme.onSecondaryContainer)
                    }
                }
            }

            Spacer(Modifier.height(8.dp))

            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), modifier = Modifier.fillMaxWidth()) {
                Row(modifier = Modifier.padding(12.dp).fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(stringResource(R.string.travel_splitter_per_person), style = MaterialTheme.typography.titleSmall)
                    Text("%.2f".format(costPerPerson), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TravelQuickAddChip(label: String, onClick: () -> Unit) {
    FilterChip(
        selected = false,
        onClick = onClick,
        label = { Text(label) },
        leadingIcon = {
            Icon(
                imageVector = Icons.Default.Add,
                contentDescription = null,
                modifier = Modifier.height(18.dp)
            )
        }
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TravelItemCard(
    item: VaultItem,
    onClick: () -> Unit,
    onGatePassClick: (TripDocItem) -> Unit
) {
    val travelInfo = remember(item.id, item.rawOcrText, item.customFields) {
        val parsed = item.rawOcrText?.let { PnrParser.parse(it) } ?: TravelParsedInfo()
        parsed.copy(
            pnr = item.customFields["pnr"] ?: parsed.pnr,
            flightNumber = item.customFields["flight_number"] ?: parsed.flightNumber,
            seat = item.customFields["seat"] ?: parsed.seat,
            gate = item.customFields["gate"] ?: parsed.gate
        )
    }

    val isFlight = travelInfo.flightNumber != null || travelInfo.pnr != null ||
        item.title.contains("flight", ignoreCase = true) ||
        item.effectiveClassification?.name.equals("TICKET", ignoreCase = true)

    SharedItemCard(
        item = item,
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        extraContent = {
            if (travelInfo.flightNumber != null || travelInfo.pnr != null || (travelInfo.originIata != null && travelInfo.destinationIata != null)) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    travelInfo.flightNumber?.let { flight ->
                        Text(
                            text = flight,
                            style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.primary
                        )
                    }
                    if (travelInfo.originIata != null && travelInfo.destinationIata != null) {
                        Text(
                            text = "${travelInfo.originIata} ➔ ${travelInfo.destinationIata}",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.secondary
                        )
                    }
                    travelInfo.seat?.let { seat ->
                        Text(
                            text = stringResource(R.string.travel_item_seat, seat),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Spacer(modifier = Modifier.weight(1f))
                    travelInfo.pnr?.let { pnr ->
                        Text(
                            text = stringResource(R.string.travel_item_pnr, pnr),
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.tertiary
                        )
                    }
                }
            }

            if (isFlight) {
                OutlinedButton(
                    // Only the user's own parsed/entered values: missing fields render as blanks,
                    // never as sample data.
                    onClick = {
                        onGatePassClick(
                            TripDocItem(
                                id = item.id,
                                title = item.title,
                                subtitle = item.summary.orEmpty(),
                                category = "Flight",
                                refCode = travelInfo.pnr ?: travelInfo.flightNumber,
                                originIata = item.customFields["origin"] ?: travelInfo.originIata,
                                destinationIata = item.customFields["destination"] ?: travelInfo.destinationIata,
                                seat = travelInfo.seat,
                                gate = travelInfo.gate,
                                terminal = item.customFields["terminal"],
                                passengerName = item.customFields["passenger"]
                            )
                        )
                    },
                    modifier = Modifier.fillMaxWidth().padding(top = 6.dp),
                    contentPadding = PaddingValues(vertical = 4.dp),
                    shape = RoundedCornerShape(8.dp)
                ) {
                    Icon(Icons.Default.QrCode, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(modifier = Modifier.width(6.dp))
                    Text(stringResource(R.string.travel_gate_pass_action), style = MaterialTheme.typography.labelSmall)
                }
            }

            item.locationName?.let { location ->
                Text(
                    text = stringResource(R.string.travel_item_location, location),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.padding(top = 4.dp)
                )
            }
        }
    )
}

@Composable
private fun LiveDestinationWeatherCard(weather: DestinationWeather) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Icon(
                        imageVector = Icons.Default.WbSunny,
                        contentDescription = null,
                        tint = Color(0xFFEA580C),
                        modifier = Modifier.size(18.dp)
                    )
                    Text(
                        text = stringResource(R.string.travel_weather_title),
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold
                    )
                }

                Surface(
                    shape = RoundedCornerShape(6.dp),
                    color = Color(0xFFEA580C).copy(alpha = 0.15f)
                ) {
                    Text(
                        text = stringResource(R.string.travel_weather_live_badge),
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Black,
                        color = Color(0xFFEA580C),
                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                    )
                }
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(
                    text = "${weather.temperatureCelsius.toInt()}°C",
                    style = MaterialTheme.typography.headlineMedium,
                    fontWeight = FontWeight.Black
                )
                Column {
                    Text(
                        text = weather.conditionText,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold
                    )
                    Text(
                        text = stringResource(R.string.travel_weather_details, weather.humidity, weather.windSpeedKmh.toInt()),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Text(
                        text = weather.packingAdvice,
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Bold,
                        color = Color(0xFFEA580C)
                    )
                }
            }
        }
    }
}

@Composable
private fun LiveHolidaysCard(holidays: List<PublicHoliday>) {
    val context = LocalContext.current

    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.5f))
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(
                        imageVector = Icons.Default.Event,
                        contentDescription = null,
                        tint = Color(0xFF6366F1),
                        modifier = Modifier.size(20.dp)
                    )
                    Spacer(modifier = Modifier.width(8.dp))
                    Text(
                        text = stringResource(R.string.travel_holidays_title),
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold
                    )
                }

                Surface(
                    shape = RoundedCornerShape(8.dp),
                    color = Color(0xFF6366F1).copy(alpha = 0.15f)
                ) {
                    Text(
                        text = stringResource(R.string.travel_holidays_badge),
                        color = Color(0xFF4F46E5),
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)
                    )
                }
            }

            Spacer(modifier = Modifier.height(12.dp))

            holidays.take(3).forEach { holiday ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 4.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = holiday.name,
                                style = MaterialTheme.typography.bodySmall,
                                fontWeight = FontWeight.SemiBold
                            )
                            if (holiday.isLongWeekend) {
                                Spacer(modifier = Modifier.width(6.dp))
                                Surface(
                                    shape = RoundedCornerShape(4.dp),
                                    color = Color(0xFF10B981).copy(alpha = 0.15f)
                                ) {
                                    Text(
                                        text = stringResource(R.string.travel_holidays_long_weekend),
                                        color = Color(0xFF059669),
                                        style = MaterialTheme.typography.labelSmall,
                                        fontWeight = FontWeight.Bold,
                                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp)
                                    )
                                }
                            }
                        }
                        Text(
                            text = "${holiday.dayOfWeek} • ${holiday.date}",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.outline
                        )
                    }

                    FilledTonalButton(
                        onClick = {
                            SkyscannerDeepLinker.launchEverywhere(context = context, origin = "DXB")
                        },
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                        shape = RoundedCornerShape(8.dp)
                    ) {
                        Icon(Icons.Default.Flight, contentDescription = null, modifier = Modifier.size(14.dp))
                        Spacer(modifier = Modifier.width(4.dp))
                        Text(
                            text = stringResource(R.string.travel_holidays_getaway_btn),
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.Bold
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SkyscannerFlightDealsCard() {
    val context = LocalContext.current

    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Icon(
                        imageVector = Icons.Default.Search,
                        contentDescription = null,
                        tint = Color(0xFF0D9488),
                        modifier = Modifier.size(18.dp)
                    )
                    Text(
                        text = stringResource(R.string.travel_skyscanner_title),
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold
                    )
                }

                Surface(
                    shape = RoundedCornerShape(6.dp),
                    color = Color(0xFF0D9488).copy(alpha = 0.15f)
                ) {
                    Text(
                        text = "LIVE FARES",
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Black,
                        color = Color(0xFF0D9488),
                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                    )
                }
            }

            Button(
                onClick = {
                    SkyscannerDeepLinker.launchFlightSearch(
                        context = context,
                        origin = "DXB",
                        destination = "JFK",
                        departDateIso = "261105",
                        returnDateIso = "261112"
                    )
                },
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(10.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0D9488))
            ) {
                Icon(Icons.AutoMirrored.Filled.TrendingDown, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(modifier = Modifier.width(6.dp))
                Text(
                    text = stringResource(R.string.travel_skyscanner_compare),
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.Bold
                )
            }

            OutlinedButton(
                onClick = {
                    SkyscannerDeepLinker.launchEverywhere(context = context, origin = "DXB")
                },
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(10.dp)
            ) {
                Icon(Icons.Default.Public, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(modifier = Modifier.width(6.dp))
                Text(
                    text = stringResource(R.string.travel_skyscanner_everywhere),
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.Bold
                )
            }
        }
    }
}

/** The shared trip's outbound flight as the gate pass model. */
private fun TripFlight.toTripDocItem() = TripDocItem(
    id = id,
    title = title,
    subtitle = subtitle,
    category = "Flight",
    refCode = refCode,
    originIata = originIata,
    destinationIata = destinationIata,
    seat = seat,
    gate = gate,
    terminal = terminal,
    passengerName = passengerName
)
