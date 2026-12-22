import SwiftUI
import shared
import UIKit

// MARK: - Item detail

struct VaultItemDetailView: View {
    let itemId: String
    private let bridge = IosVaultBridge.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("nemory_demo_mode") private var isDemoMode = false

    @State private var detail: VaultItemDetail?
    @State private var didLoad = false
    @State private var isLoading = true
    @State private var showingCollectionsSheet = false
    @State private var capturedImage: UIImage?
    @State private var notesDraft = ""
    @State private var notesLoaded = false
    @State private var showingDeleteConfirm = false
    @State private var showingEditSheet = false
    @State private var expiryEnabled = false
    @State private var expiryDate = Date()
    @State private var alertEnabled = false
    @State private var alertDate = Date()
    @State private var datesLoaded = false
    @State private var selectedGroundingField: String?
    @State private var showingFullScreenImage = false
    @State private var copiedOcr = false
    @State private var isOcrExpanded = false
    @State private var isAnalyzingItem = false
    @State private var showingAddFieldSheet = false
    @State private var newFieldKey = ""
    @State private var newFieldValue = ""
    @State private var copiedSummary = false
    @State private var ocrSearchQuery = ""
    @State private var showingGatePassSheet = false
    @State private var reminderMessage: String?
    @State private var reminderFailed = false

    var body: some View {
        Group {
            if let detail {
                List {
                    if let capturedImage {
                        Section {
                            VStack(spacing: 12) {
                                ZStack(alignment: .topTrailing) {
                                    Image(uiImage: capturedImage)
                                        .resizable()
                                        .scaledToFit()
                                        .cornerRadius(12)
                                        .accessibilityIdentifier("itemCapturedImage")
                                        .overlay(
                                            GeometryReader { geo in
                                                if let field = selectedGroundingField,
                                                   let coords = parsedEvidenceCoordinates[field], coords.count == 4 {
                                                    let rect = CGRect(
                                                        x: coords[0] * geo.size.width,
                                                        y: coords[1] * geo.size.height,
                                                        width: coords[2] * geo.size.width,
                                                        height: coords[3] * geo.size.height
                                                    )
                                                    RoundedRectangle(cornerRadius: 6)
                                                        .stroke(Color.accentColor, lineWidth: 2.5)
                                                        .background(Color.accentColor.opacity(0.2))
                                                        .frame(width: max(rect.width, 24), height: max(rect.height, 16))
                                                        .position(x: rect.midX, y: rect.midY)
                                                        .shadow(color: Color.accentColor.opacity(0.8), radius: 6)
                                                        .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
                                                }
                                            }
                                        )
                                        .onTapGesture {
                                            showingFullScreenImage = true
                                        }

                                    Button {
                                        showingFullScreenImage = true
                                    } label: {
                                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                                            .scaledFont(size: 13, weight: .bold)
                                            .foregroundStyle(.white)
                                            .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                                            .background(.ultraThinMaterial, in: Circle())
                                            .padding(8)
                                    }
                                    .accessibilityLabel("View image full screen")
                                    .buttonStyle(.plain)
                                }

                                // Quick Actions Hub
                                // One action per row at accessibility sizes; five across
                                // split every label mid-word.
                                AdaptiveStack(spacing: 8) {
                                    Button {
                                        runVisionAnalysisOnCurrentItem()
                                    } label: {
                                        VStack(spacing: 4) {
                                            if isAnalyzingItem {
                                                ProgressView()
                                                    .scaleEffect(0.8)
                                                    .frame(height: 16)
                                            } else {
                                                Image(systemName: "sparkles")
                                                    .scaledFont(size: 15, weight: .semibold)
                                                    .foregroundStyle(Color.accentColor)
                                            }
                                            Group {
                                                if isAnalyzingItem {
                                                    Text("Analyzing...")
                                                } else {
                                                    Text("Read Again")
                                                }
                                            }
                                            .font(.caption2.weight(.medium))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isAnalyzingItem)

                                    ShareLink(item: shareSummaryText) {
                                        VStack(spacing: 4) {
                                            Image(systemName: "square.and.arrow.up")
                                                .scaledFont(size: 15, weight: .semibold)
                                                .foregroundStyle(Color.accentColor)
                                            Text("Share")
                                                .font(.caption2.weight(.medium))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                                    }
                                    .buttonStyle(.plain)

                                    ShareLink(item: SmartRedactionEngine.shared.redactText(shareSummaryText).sanitizedText) {
                                        VStack(spacing: 4) {
                                            Image(systemName: "eye.slash.fill")
                                                .scaledFont(size: 15, weight: .semibold)
                                                .foregroundStyle(Color.indigo)
                                            Text("Redact & Share")
                                                .font(.caption2.weight(.medium))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        UIPasteboard.general.string = shareSummaryText
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        if reduceMotion {
                                            copiedSummary = true
                                        } else {
                                            withAnimation { copiedSummary = true }
                                        }
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                            if reduceMotion {
                                                copiedSummary = false
                                            } else {
                                                withAnimation { copiedSummary = false }
                                            }
                                        }
                                    } label: {
                                        VStack(spacing: 4) {
                                            Image(systemName: copiedSummary ? "checkmark" : "doc.on.doc")
                                                .scaledFont(size: 15, weight: .semibold)
                                                .foregroundStyle(copiedSummary ? .green : Color.accentColor)
                                            Text(copiedSummary ? LocalizedStringKey("Copied") : LocalizedStringKey("Copy"))
                                                .font(.caption2.weight(.medium))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                                        .minTouchTarget()
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        addAppleReminder(for: detail)
                                    } label: {
                                        VStack(spacing: 4) {
                                            Image(systemName: "checklist")
                                                .scaledFont(size: 15, weight: .semibold)
                                                .foregroundStyle(Color.accentColor)
                                            Text("Reminder")
                                                .font(.caption2.weight(.medium))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                                        .minTouchTarget()
                                    }
                                    .buttonStyle(.plain)

                                    if detail.expiryDateMillis > 0 {
                                        Button {
                                            openInCalendar(date: Date(timeIntervalSince1970: TimeInterval(detail.expiryDateMillis)/1000.0), title: detail.title)
                                        } label: {
                                            VStack(spacing: 4) {
                                                Image(systemName: "calendar.badge.plus")
                                                    .scaledFont(size: 15, weight: .semibold)
                                                    .foregroundStyle(Color.accentColor)
                                                Text("Calendar")
                                                    .font(.caption2.weight(.medium))
                                            }
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                                            .minTouchTarget()
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                if isTravelDoc {
                                    Button {
                                        showingGatePassSheet = true
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: "airplane.departure")
                                                .scaledFont(size: 14, weight: .bold)
                                                .foregroundStyle(.white)
                                            Text("Boarding Gate Pass")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                            Spacer()
                                            Text("Show Barcode")
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(.white.opacity(0.85))
                                            Image(systemName: "chevron.right")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.white.opacity(0.8))
                                                .flipsForRightToLeftLayoutDirection(true)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .background(
                                            LinearGradient(colors: [Color.blue, Color.cyan], startPoint: .leading, endPoint: .trailing),
                                            in: RoundedRectangle(cornerRadius: 10)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }

                                if !availableEvidenceKeys.isEmpty {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 5) {
                                            Image(systemName: "sparkle.magnifyingglass")
                                                .scaledFont(size: 11)
                                                .foregroundStyle(.secondary)
                                            Text("SHOW ON THE DOCUMENT")
                                                .scaledFont(size: 10, weight: .bold)
                                                .foregroundStyle(.secondary)
                                        }

                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 8) {
                                                ForEach(availableEvidenceKeys, id: \.self) { field in
                                                    Button {
                                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                        if reduceMotion {
                                                            selectedGroundingField = (selectedGroundingField == field) ? nil : field
                                                        } else {
                                                            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                                                selectedGroundingField = (selectedGroundingField == field) ? nil : field
                                                            }
                                                        }
                                                    } label: {
                                                        HStack(spacing: 4) {
                                                            Image(systemName: iconForEvidenceKey(field))
                                                                .scaledFont(size: 10)
                                                            Text(field)
                                                                .font(.caption2.weight(.medium))
                                                        }
                                                        .padding(.horizontal, 10)
                                                        .padding(.vertical, 5)
                                                        .background(
                                                            selectedGroundingField == field
                                                                ? Color.accentColor.opacity(0.25)
                                                                : Color(.secondarySystemBackground),
                                                            in: Capsule()
                                                        )
                                                        .overlay(
                                                            Capsule().stroke(
                                                                selectedGroundingField == field ? Color.accentColor : Color.clear,
                                                                lineWidth: 1.5
                                                            )
                                                        )
                                                        .minTouchTarget()
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                        }
                                    }
                                    .padding(.top, 2)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    // Run AI Analysis Banner if no metadata exists yet
                    if capturedImage != nil && parsedMetadata.isEmpty {
                        Section {
                            Button {
                                runVisionAnalysisOnCurrentItem()
                            } label: {
                                HStack(spacing: 12) {
                                    if isAnalyzingItem {
                                        ProgressView()
                                            .tint(.white)
                                    } else {
                                        Image(systemName: "sparkles")
                                            .font(.title3)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Group {
                                            if isAnalyzingItem {
                                                Text("Analyzing on-device...")
                                            } else {
                                                Text("Extract Document Details")
                                            }
                                        }
                                        .font(.headline)
                                        Text("Find totals, dates, names and text in this photo")
                                            .font(.caption)
                                            .opacity(0.85)
                                    }
                                    Spacer()
                                    if !isAnalyzingItem {
                                        Image(systemName: "arrow.right.circle.fill")
                                            .font(.title3)
                                            .flipsForRightToLeftLayoutDirection(true)
                                    }
                                }
                                .padding(.vertical, 6)
                                .foregroundStyle(.white)
                            }
                            .listRowBackground(Color.accentColor)
                            .disabled(isAnalyzingItem)
                        }
                    }

                    // Extracted Intelligence Section
                    Section("Details") {
                        // Total Amount Hero Display
                        if let total = metadataValue(for: "Total Amount") {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("TOTAL CHARGE")
                                    .scaledFont(size: 10, weight: .bold)
                                    .foregroundStyle(.secondary)
                                HStack(alignment: .firstTextBaseline) {
                                    Text(total)
                                        .scaledFont(size: 26, weight: .bold, design: .rounded)
                                        .foregroundStyle(Color.accentColor)
                                    Spacer()
                                    if let subtotal = metadataValue(for: "Subtotal") {
                                        Text("Subtotal: \(subtotal)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        // Expiry Status Banner
                        if let expiry = metadataValue(for: "Expiry Date") {
                            HStack {
                                Label("Expiry Status", systemImage: "clock.badge.exclamationmark")
                                Spacer()
                                Text(expiryStatusText(for: expiry))
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(expiryBadgeColor(for: expiry).opacity(0.18), in: Capsule())
                                    .foregroundStyle(expiryBadgeColor(for: expiry))
                            }
                        }

                        // Classification & Primary Lens
                        if let classification = detail.aiClassificationName, !classification.isEmpty {
                            LabeledContent {
                                Text(classification)
                                    .font(.subheadline.weight(.semibold))
                            } label: {
                                Label("Classification", systemImage: "sparkles")
                            }
                        }
                        if let primaryLens = detail.primaryLensId, !primaryLens.isEmpty {
                            LabeledContent {
                                Text(nemoryLensDisplayName(primaryLens))
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                            } label: {
                                Label("Primary Lens", systemImage: "circle.grid.2x2")
                            }
                        }

                        // Actionable Contact Rows
                        if let phone = metadataValue(for: "Phone") {
                            LabeledContent {
                                Button {
                                    if let url = URL(string: "tel://\(phone.filter { $0.isNumber || $0 == "+" })") {
                                        UIApplication.shared.open(url)
                                    }
                                } label: {
                                    Label(phone, systemImage: "phone.fill")
                                        .font(.subheadline.weight(.medium))
                                }
                            } label: {
                                Label("Phone", systemImage: "phone")
                            }
                        }

                        if let email = metadataValue(for: "Email") {
                            LabeledContent {
                                Button {
                                    if let url = URL(string: "mailto:\(email)") {
                                        UIApplication.shared.open(url)
                                    }
                                } label: {
                                    Label(email, systemImage: "envelope.fill")
                                        .font(.subheadline.weight(.medium))
                                }
                            } label: {
                                Label("Email", systemImage: "envelope")
                            }
                        }

                        if let website = metadataValue(for: "Website") {
                            LabeledContent {
                                if let url = URL(string: website.hasPrefix("http") ? website : "https://\(website)") {
                                    Link(destination: url) {
                                        Label(website, systemImage: "safari.fill")
                                            .font(.subheadline.weight(.medium))
                                    }
                                } else {
                                    Text(website)
                                }
                            } label: {
                                Label("Website", systemImage: "globe")
                            }
                        }

                        // Metadata Key-Value Rows (excluding the hero-displayed items)
                        ForEach(parsedMetadata.filter { !["Total Amount", "Phone", "Email", "Website"].contains($0.key) }, id: \.key) { item in
                            LabeledContent {
                                Text(VaultDisplayText.metadataValue(item.value))
                                    .font(.subheadline)
                                    .multilineTextAlignment(.trailing)
                            } label: {
                                // Known field names are in the catalog; anything else shows as saved.
                                Label(LocalizedStringKey(item.key), systemImage: iconForMetadataKey(item.key))
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    bridge.removeMetadataField(id: itemId, key: item.key) { reload() }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }

                        Button {
                            newFieldKey = ""
                            newFieldValue = ""
                            showingAddFieldSheet = true
                        } label: {
                            Label("Add Custom Detail", systemImage: "plus.circle")
                                .font(.subheadline.weight(.medium))
                        }
                    }

                    Section("Item") {
                        LabeledContent("Title", value: detail.title)
                        if let summary = detail.summary {
                            LabeledContent("Summary", value: summary)
                        }
                        LabeledContent("Source", value: VaultDisplayText.source(detail.sourceTypeName))
                        if detail.isPinned {
                            LabeledContent("Pinned", value: String(localized: "Yes"))
                        }
                        if detail.isArchived {
                            LabeledContent("Archived", value: String(localized: "Yes"))
                        }
                        if !detail.lensTags.isEmpty {
                            LabeledContent("Lenses", value: detail.lensTags.map(nemoryLensDisplayString).formatted(.list(type: .and)))
                        }
                        if let location = detail.locationName {
                            LabeledContent("Location", value: location)
                        }
                        LabeledContent("Created", value: formattedDate(detail.createdAtMillis))
                        LabeledContent("Updated", value: formattedDate(detail.updatedAtMillis))
                    }

                    Section {
                        Toggle("Expiry date", isOn: $expiryEnabled)
                        if expiryEnabled {
                            DatePicker("Expires", selection: $expiryDate, displayedComponents: [.date])
                        }
                        Toggle("Reminder alert", isOn: $alertEnabled)
                        if alertEnabled {
                            DatePicker("Remind me", selection: $alertDate, displayedComponents: [.date])
                        }
                        Button("Save dates") {
                            saveDates()
                        }
                        .disabled(!datesChanged())
                        .accessibilityIdentifier("itemSaveDates")
                    } header: {
                        Text("Dates")
                    }

                    Section {
                        TextEditor(text: $notesDraft)
                            .frame(minHeight: 80)
                            .accessibilityIdentifier("itemNotesEditor")
                        Button("Save notes") {
                            saveNotes()
                        }
                        .disabled(notesDraft == (detail.userNotes ?? ""))
                        .accessibilityIdentifier("itemNotesSave")
                    } header: {
                        Text("Notes")
                    }

                    if let ocr = detail.rawOcrText, !ocr.isEmpty {
                        Section {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Group {
                                        if isOcrExpanded {
                                            Text("Full Recognition")
                                        } else {
                                            Text("Preview")
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    Spacer()
                                    Button {
                                        UIPasteboard.general.string = ocr
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        if reduceMotion { copiedOcr = true } else { withAnimation { copiedOcr = true } }
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                            if reduceMotion { copiedOcr = false } else { withAnimation { copiedOcr = false } }
                                        }
                                    } label: {
                                        Group {
                                            if copiedOcr {
                                                Label("Copied", systemImage: "checkmark")
                                            } else {
                                                Label("Copy text", systemImage: "doc.on.doc")
                                            }
                                        }
                                        .font(.caption.weight(.medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(copiedOcr ? .green : .accentColor)
                                }

                                // In-Document Text Search Field
                                HStack {
                                    Image(systemName: "magnifyingglass")
                                        .foregroundStyle(.secondary)
                                        .font(.caption)
                                    TextField("Search in document text...", text: $ocrSearchQuery)
                                        .font(.caption)
                                    if !ocrSearchQuery.isEmpty {
                                        Button {
                                            ocrSearchQuery = ""
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundStyle(.secondary)
                                                .font(.caption)
                                                .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Clear search")
                                    }
                                }
                                .padding(6)
                                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))

                                if !ocrSearchQuery.isEmpty {
                                    let matchCount = countMatches(of: ocrSearchQuery, in: ocr)
                                    Group {
                                        if matchCount > 0 {
                                            Text("Found \(matchCount) occurrences")
                                        } else {
                                            Text("No matches found")
                                        }
                                    }
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(matchCount > 0 ? Color.accentColor : Color.secondary)
                                }

                                Text(ocr)
                                    .font(.system(.footnote, design: .monospaced))
                                    .lineLimit(isOcrExpanded ? nil : 8)
                                    .textSelection(.enabled)

                                if ocr.components(separatedBy: .newlines).count > 8 || ocr.count > 300 {
                                    Button {
                                        if reduceMotion { isOcrExpanded.toggle() } else { withAnimation { isOcrExpanded.toggle() } }
                                    } label: {
                                        if isOcrExpanded {
                                            Text("Show less")
                                        } else {
                                            Text("Show all text")
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                            }
                            .padding(.vertical, 4)
                        } header: {
                            Text("Text in this document")
                        }
                    }
                }
            } else if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Item not found", systemImage: "questionmark.folder")
            }
        }
        .fullScreenCover(isPresented: $showingFullScreenImage) {
            if let capturedImage {
                FullScreenImageViewer(image: capturedImage)
            }
        }
        .sheet(isPresented: $showingAddFieldSheet) {
            NavigationStack {
                Form {
                    Section("Field Detail") {
                        TextField("Name (e.g. Policy #, Warranty, Serial)", text: $newFieldKey)
                        TextField("Value (e.g. POL-94820)", text: $newFieldValue)
                    }
                }
                .navigationTitle("Add Detail")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingAddFieldSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let k = newFieldKey.trimmingCharacters(in: .whitespaces)
                            let v = newFieldValue.trimmingCharacters(in: .whitespaces)
                            if !k.isEmpty && !v.isEmpty {
                                bridge.setMetadataField(id: itemId, key: k, value: v) {
                                    showingAddFieldSheet = false
                                    reload()
                                }
                            }
                        }
                        .disabled(newFieldKey.trimmingCharacters(in: .whitespaces).isEmpty || newFieldValue.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showingGatePassSheet) {
            if let detail {
                GatePassModalView(flightItem: makeFlightItem(for: detail))
            }
        }
        .alert(
            reminderFailed ? LocalizedStringKey("Reminder not added") : LocalizedStringKey("Reminder added"),
            isPresented: Binding(
                get: { reminderMessage != nil },
                set: { if !$0 { reminderMessage = nil } }
            )
        ) {
            if reminderFailed {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
            Button("OK", role: .cancel) { }
        } message: {
            if let reminderMessage { Text(reminderMessage) }
        }
        .navigationTitle(detail?.title ?? String(localized: "Item"))
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            reload()
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button {
                        showingEditSheet = true
                    } label: {
                        Label("Edit title & summary", systemImage: "pencil")
                    }
                    Button {
                        bridge.setItemPinned(id: itemId, pinned: !(detail?.isPinned ?? false)) { reload() }
                    } label: {
                        if detail?.isPinned == true {
                            Label("Unpin", systemImage: "pin.slash")
                        } else {
                            Label("Pin", systemImage: "pin")
                        }
                    }
                    Button {
                        if detail?.isArchived == true {
                            bridge.unarchiveItem(id: itemId) { reload() }
                        } else {
                            VaultNotificationScheduler.cancelAlerts(itemId: itemId)
                            bridge.archiveItem(id: itemId) { reload() }
                        }
                    } label: {
                        if detail?.isArchived == true {
                            Label("Unarchive", systemImage: "archivebox")
                        } else {
                            Label("Archive", systemImage: "archivebox")
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        showingDeleteConfirm = true
                    } label: {
                        Label("Delete permanently", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Item actions")
                .accessibilityIdentifier("itemActions")
                .disabled(detail == nil)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingCollectionsSheet = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .accessibilityLabel("Manage collections")
                .accessibilityIdentifier("itemManageCollections")
                .disabled(detail == nil)
            }
        }
        .confirmationDialog("Delete this item permanently?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                VaultNotificationScheduler.cancelAlerts(itemId: itemId)
                bridge.deleteItem(id: itemId) {
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) { }
        }
        .sheet(isPresented: $showingCollectionsSheet) {
            ItemCollectionsSheet(itemId: itemId)
        }
        .sheet(isPresented: $showingEditSheet) {
            if let detail {
                EditItemSheet(title: detail.title, summary: detail.summary ?? "") { newTitle, newSummary in
                    bridge.updateItemCore(id: itemId, title: newTitle, summary: newSummary) {
                        IosHomeBridge.shared.impactLight()
                        reload()
                    }
                }
            }
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            reload()
        }
    }

    /// Adds a due date to Apple Reminders and says what happened. Only the title is sent:
    /// Reminders can sync through iCloud, so amounts, ID numbers and notes stay in the vault.
    private func addAppleReminder(for detail: VaultItemDetail) {
        let title = detail.title
        let due = detail.expiryDateMillis > 0
            ? Date(timeIntervalSince1970: TimeInterval(detail.expiryDateMillis) / 1000.0)
            : Date().addingTimeInterval(7 * 24 * 3600)
        Task {
            let added = await RemindersConnector.shared.createReminder(title: title, dueDate: due)
            reminderFailed = !added
            reminderMessage = added
                ? String(localized: "Apple Reminders will remind you on \(due.formatted(date: .long, time: .omitted)).")
                : String(localized: "Allow Nemory to use Reminders in Settings, then try again.")
        }
    }

    private func reload() {
        bridge.loadItemDetail(id: itemId) { loaded in
            detail = loaded
            isLoading = false
            if !notesLoaded {
                notesDraft = loaded?.userNotes ?? ""
                notesLoaded = true
            }
            if !datesLoaded, let loaded {
                expiryEnabled = loaded.expiryDateMillis > 0
                expiryDate = loaded.expiryDateMillis > 0
                    ? Date(timeIntervalSince1970: TimeInterval(loaded.expiryDateMillis) / 1000.0)
                    : Date().addingTimeInterval(7 * 24 * 60 * 60)
                alertEnabled = loaded.secondaryAlertDateMillis > 0
                alertDate = loaded.secondaryAlertDateMillis > 0
                    ? Date(timeIntervalSince1970: TimeInterval(loaded.secondaryAlertDateMillis) / 1000.0)
                    : Date().addingTimeInterval(6 * 24 * 60 * 60)
                datesLoaded = true
            }
            if let path = loaded?.capturedImageUri {
                Task.detached(priority: .userInitiated) {
                    let decoded = UIImage(contentsOfFile: path)
                    await MainActor.run {
                        capturedImage = decoded
                    }
                }
            } else {
                capturedImage = nil
            }
        }
    }

    private func datesChanged() -> Bool {
        guard let detail else { return false }
        let currentExpiry = expiryEnabled ? Int64(expiryDate.timeIntervalSince1970 * 1000) : 0
        let currentAlert = alertEnabled ? Int64(alertDate.timeIntervalSince1970 * 1000) : 0
        return currentExpiry != detail.expiryDateMillis || currentAlert != detail.secondaryAlertDateMillis
    }

    private func saveDates() {
        let expiryMillis = expiryEnabled ? Int64(expiryDate.timeIntervalSince1970 * 1000) : 0
        let alertMillis = alertEnabled ? Int64(alertDate.timeIntervalSince1970 * 1000) : 0
        let targetExpiry = expiryEnabled ? expiryDate : nil
        let targetAlert = alertEnabled ? alertDate : nil
        bridge.setItemDates(id: itemId, expiryMillis: expiryMillis, alertMillis: alertMillis) {
            VaultNotificationScheduler.syncAlerts(itemId: itemId, expiryDate: targetExpiry, alertDate: targetAlert)
            IosHomeBridge.shared.impactLight()
            reload()
        }
    }

    private func saveNotes() {
        bridge.updateItemNotes(id: itemId, notes: notesDraft) {
            IosHomeBridge.shared.impactLight()
            reload()
        }
    }

    private func formattedDate(_ millis: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private var parsedMetadata: [(key: String, value: String)] {
        guard let detail,
              let data = detail.parsedMetadataJson.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        return dict.compactMap { key, value in
            guard let str = value as? String, !str.isEmpty else { return nil }
            return (key, str)
        }.sorted { $0.key < $1.key }
    }

    private var parsedEvidenceCoordinates: [String: [CGFloat]] {
        guard let detail,
              let json = detail.evidenceCoordinatesJson,
              let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: [NSNumber]] else {
            return [:]
        }
        return dict.reduce(into: [String: [CGFloat]]()) { result, entry in
            result[entry.key] = entry.value.map { CGFloat(truncating: $0) }
        }
    }

    private var availableEvidenceKeys: [String] {
        parsedEvidenceCoordinates.keys.sorted()
    }

    private func iconForMetadataKey(_ key: String) -> String {
        let lower = key.lowercased()
        if lower.contains("merchant") || lower.contains("issuer") || lower.contains("vendor") {
            return "building.2.fill"
        } else if lower.contains("amount") || lower.contains("total") || lower.contains("price") {
            return "dollarsign.circle.fill"
        } else if lower.contains("expiry") {
            return "calendar.badge.clock"
        } else if lower.contains("date") {
            return "calendar"
        } else if lower.contains("type") {
            return "doc.text.fill"
        } else {
            return "tag.fill"
        }
    }

    private func iconForEvidenceKey(_ key: String) -> String {
        switch key.lowercased() {
        case "total", "amount": return "dollarsign.circle"
        case "merchant", "vendor": return "building.2"
        case "date": return "calendar"
        case "expiry": return "clock"
        case "title": return "doc.text"
        case "tax": return "percent"
        case "ref #", "ref": return "number"
        default: return "sparkle"
        }
    }

    private func metadataValue(for key: String) -> String? {
        parsedMetadata.first { $0.key.lowercased() == key.lowercased() }?.value
    }

    private var isTravelDoc: Bool {
        guard let d = detail else { return false }
        if d.primaryLensId == "TRAVEL" || d.lensTags.contains("TRAVEL") {
            return true
        }
        let titleLower = d.title.lowercased()
        if titleLower.contains("flight") || titleLower.contains("ticket") || titleLower.contains("airline") {
            return true
        }
        let summaryLower = (d.summary ?? "").lowercased()
        if summaryLower.contains("flight") || summaryLower.contains("boarding") || summaryLower.contains("gate") {
            return true
        }
        return false
    }

    private func makeFlightItem(for item: VaultItemDetail) -> TripDocItem {
        let seat = metadataValue(for: "Seat") ?? metadataValue(for: "Seat Number")
        let gate = metadataValue(for: "Gate")
        let airline = metadataValue(for: "Airline") ?? metadataValue(for: "Merchant / Issuer")
        let flight = metadataValue(for: "Flight Number") ?? metadataValue(for: "Flight")
        let ref = metadataValue(for: "Booking Reference") ?? metadataValue(for: "PNR") ?? flight
        let barcode = metadataValue(for: "Barcode / QR") ?? metadataValue(for: "Barcode")
        let route = metadataValue(for: "Route")

        var originCode: String? = nil
        var destinationCode: String? = nil
        if let route, let regex = try? NSRegularExpression(pattern: #"\b([A-Z]{3})\b"#) {
            let matches = regex.matches(in: route, range: NSRange(route.startIndex..<route.endIndex, in: route))
            let codes = matches.compactMap { Range($0.range(at: 1), in: route).map { String(route[$0]) } }
            originCode = codes.first
            if codes.count >= 2 { destinationCode = codes[1] }
        }

        let subtitleParts = [route, flight, seat.map { "Seat \($0)" }, gate.map { "Gate \($0)" }].compactMap { $0 }

        return TripDocItem(
            id: item.id,
            title: item.title,
            subtitle: subtitleParts.isEmpty ? (item.summary ?? "Boarding Pass") : subtitleParts.joined(separator: " • "),
            category: "Boarding Pass",
            date: metadataValue(for: "Date") ?? (item.expiryDateMillis > 0
                ? Date(timeIntervalSince1970: TimeInterval(item.expiryDateMillis) / 1000.0).formatted(date: .abbreviated, time: .shortened)
                : nil),
            amount: metadataValue(for: "Total Amount"),
            refCode: ref,
            icon: "airplane.departure",
            airline: airline,
            flightNumber: flight,
            originCode: originCode,
            destinationCode: destinationCode,
            seat: seat,
            gate: gate,
            barcodePayload: barcode
        )
    }

    private func runVisionAnalysisOnCurrentItem() {
        guard let capturedImage, !isAnalyzingItem else { return }
        isAnalyzingItem = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        Task {
            let result = await DocumentIntelligenceService.shared.analyze(image: capturedImage)
            let metadataJson = result.metadataJson
            let coordsJson = result.coordinatesJson
            let rawOcr = result.rawText
            let inferredTitle = result.inferredTitle
            let inferredSummary = result.inferredSummary
            let detectedExpiry = result.detectedExpiryDate

            await MainActor.run {
                bridge.updateExtractedIntelligence(
                    id: itemId,
                    parsedMetadataJson: metadataJson,
                    rawOcrText: rawOcr,
                    evidenceCoordinatesJson: coordsJson,
                    primaryLensId: result.inferredLens,
                    summary: inferredSummary,
                    title: (detail?.title.hasPrefix("Capture") == true || detail?.title.hasPrefix("Vault item") == true) ? inferredTitle : nil
                ) {
                    if let detectedExpiry {
                        let expiryMs = Int64(detectedExpiry.timeIntervalSince1970 * 1000)
                        let existingAlertMs = detail?.secondaryAlertDateMillis ?? 0
                        bridge.setItemDates(id: itemId, expiryMillis: expiryMs, alertMillis: existingAlertMs) {
                            VaultNotificationScheduler.syncAlerts(
                                itemId: itemId,
                                expiryDate: detectedExpiry,
                                alertDate: existingAlertMs > 0
                                    ? Date(timeIntervalSince1970: TimeInterval(existingAlertMs) / 1000.0)
                                    : nil
                            )
                            isAnalyzingItem = false
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            reload()
                        }
                    } else {
                        isAnalyzingItem = false
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        reload()
                    }
                }
            }
        }
    }

    private var shareSummaryText: String {
        guard let detail else { return "" }
        var lines: [String] = []
        lines.append("📄 \(detail.title)")
        if let total = metadataValue(for: "Total Amount") {
            lines.append("💰 Total: \(total)")
        }
        if let date = metadataValue(for: "Date") {
            lines.append("📅 Date: \(date)")
        }
        if let expiry = metadataValue(for: "Expiry Date") {
            lines.append("⏰ Expiry: \(expiry)")
        }
        if let ref = parsedMetadata.first(where: { $0.key.contains("Number") || $0.key.contains("ID") || $0.key.contains("Ref") }) {
            lines.append("🔢 \(ref.key): \(ref.value)")
        }
        if let summary = detail.summary, !summary.isEmpty {
            lines.append("\nSummary: \(summary)")
        }
        if let notes = detail.userNotes, !notes.isEmpty {
            lines.append("\nNotes: \(notes)")
        }
        return lines.joined(separator: "\n")
    }

    private func openInCalendar(date: Date, title: String) {
        let interval = date.timeIntervalSinceReferenceDate
        if let url = URL(string: "calshow:\(interval)") {
            UIApplication.shared.open(url)
        }
    }

    private func expiryStatusText(for dateStr: String) -> String {
        let formats = ["dd-MM-yyyy", "yyyy-MM-dd", "MM-dd-yyyy", "MMM d, yyyy", "MMMM d, yyyy", "d MMM yyyy"]
        let df = DateFormatter()
        var date: Date?
        for f in formats {
            df.dateFormat = f
            if let d = df.date(from: dateStr) {
                date = d
                break
            }
        }
        guard let date else { return String(localized: "Set (\(dateStr))") }
        let days = Calendar.current.dateComponents([.day], from: Date(), to: date).day ?? 0
        if days < 0 {
            return String(localized: "Expired")
        } else if days == 0 {
            return String(localized: "Expires today")
        } else if days <= 7 {
            return String(localized: "Expires in \(days) days (urgent)")
        } else {
            return String(localized: "Expires in \(days) days")
        }
    }

    private func expiryBadgeColor(for dateStr: String) -> Color {
        let formats = ["dd-MM-yyyy", "yyyy-MM-dd", "MM-dd-yyyy", "MMM d, yyyy", "MMMM d, yyyy", "d MMM yyyy"]
        let df = DateFormatter()
        var date: Date?
        for f in formats {
            df.dateFormat = f
            if let d = df.date(from: dateStr) {
                date = d
                break
            }
        }
        guard let date else { return .secondary }
        let days = Calendar.current.dateComponents([.day], from: Date(), to: date).day ?? 0
        if days < 0 { return .red }
        if days <= 7 { return .red }
        if days <= 30 { return .orange }
        return .green
    }

    private func countMatches(of query: String, in text: String) -> Int {
        guard !query.isEmpty else { return 0 }
        let lowerText = text.lowercased()
        let lowerQuery = query.lowercased()
        var count = 0
        var searchRange = lowerText.startIndex..<lowerText.endIndex
        while let range = lowerText.range(of: lowerQuery, range: searchRange) {
            count += 1
            searchRange = range.upperBound..<lowerText.endIndex
        }
        return count
    }
}

// MARK: - Full Screen Image Viewer

struct FullScreenImageViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width * max(scale, 1.0))
                        .gesture(
                            MagnificationGesture()
                                .onChanged { val in
                                    scale = max(1.0, min(lastScale * val, 5.0))
                                }
                                .onEnded { _ in
                                    lastScale = scale
                                }
                        )
                        .onTapGesture(count: 2) {
                            let toggleZoom = {
                                if scale > 1.0 {
                                    scale = 1.0
                                    lastScale = 1.0
                                } else {
                                    scale = 2.5
                                    lastScale = 2.5
                                }
                            }
                            if reduceMotion {
                                toggleZoom()
                            } else {
                                withAnimation(.spring()) { toggleZoom() }
                            }
                        }
                        // Pinch and double-tap are unavailable to VoiceOver users; expose the
                        // same zoom through VoiceOver's zoom gesture.
                        .accessibilityZoomAction { action in
                            let applyZoom = {
                                switch action.direction {
                                case .zoomIn: scale = min(scale + 1.0, 5.0)
                                case .zoomOut: scale = max(scale - 1.0, 1.0)
                                @unknown default: break
                                }
                                lastScale = scale
                            }
                            if reduceMotion {
                                applyZoom()
                            } else {
                                withAnimation(.spring()) { applyZoom() }
                            }
                        }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.ignoresSafeArea())
            }
            .navigationTitle("Document Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }
}

// MARK: - Collections

struct CollectionsListView: View {
    private let bridge = IosVaultBridge.shared
    @State private var collections: [CollectionSummary] = []
    @State private var didStartObserving = false
    @State private var showingCreateSheet = false
    @State private var renamingCollection: CollectionSummary?
    @State private var renameDraft = ""
    @State private var deletingCollection: CollectionSummary?

    var body: some View {
        Group {
            if collections.isEmpty {
                ContentUnavailableView {
                    Label("No collections yet", systemImage: "folder.badge.plus")
                } description: {
                    Text("Group vault items into your own collections, stored on this device.")
                } actions: {
                    Button("Create collection") { showingCreateSheet = true }
                        .accessibilityIdentifier("collectionCreateFirst")
                }
            } else {
                List {
                    ForEach(collections, id: \.id) { collection in
                        NavigationLink {
                            CollectionDetailView(
                                collectionId: collection.id,
                                collectionName: collection.name
                            )
                        } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    Circle()
                                        .fill(LinearGradient(
                                            colors: [Color.indigo.opacity(0.2), Color.purple.opacity(0.15)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ))
                                        .frame(width: 44, height: 44)
                                    Image(systemName: "folder.fill")
                                        .font(.title3)
                                        .foregroundStyle(LinearGradient(
                                            colors: [Color.indigo, Color.purple],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ))
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        if collection.isPinned {
                                            Image(systemName: "pin.fill")
                                                .scaledFont(size: 11)
                                                .foregroundStyle(Color.orange)
                                        }
                                        Text(collection.name)
                                            .font(.headline.weight(.semibold))
                                    }

                                    Text("\(Int(collection.itemCount)) items")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                            .accessibilityIdentifier("collection_\(collection.id)")
                        }
                        .swipeActions {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                renamingCollection = collection
                                renameDraft = collection.name
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                            .tint(.blue)

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                bridge.setCollectionPinned(id: collection.id, pinned: !collection.isPinned) { }
                            } label: {
                                Label(collection.isPinned ? LocalizedStringKey("Unpin") : LocalizedStringKey("Pin"), systemImage: collection.isPinned ? "pin.slash" : "pin")
                            }
                            .tint(.orange)

                            Button(role: .destructive) {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                deletingCollection = collection
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Collections")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New collection")
                .accessibilityIdentifier("collectionAdd")
            }
        }
        .sheet(isPresented: $showingCreateSheet) {
            CreateCollectionSheet { name in
                bridge.createCollection(name: name) { }
            }
        }
        .alert("Rename collection", isPresented: Binding(
            get: { renamingCollection != nil },
            set: { if !$0 { renamingCollection = nil } }
        )) {
            TextField("Name", text: $renameDraft)
            Button("Save") {
                if let target = renamingCollection {
                    let trimmed = renameDraft.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        bridge.renameCollection(id: target.id, name: trimmed) { }
                    }
                }
                renamingCollection = nil
            }
            Button("Cancel", role: .cancel) { renamingCollection = nil }
        }
        .confirmationDialog(
            "Delete \"\(deletingCollection?.name ?? "")\"? Items inside stay in the vault.",
            isPresented: Binding(
                get: { deletingCollection != nil },
                set: { if !$0 { deletingCollection = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let target = deletingCollection {
                    bridge.deleteCollection(id: target.id) { }
                }
                deletingCollection = nil
            }
            Button("Cancel", role: .cancel) { deletingCollection = nil }
        }
        .onAppear {
            guard !didStartObserving else { return }
            didStartObserving = true
            bridge.startObservingCollections { summaries in
                collections = summaries
            }
        }
    }
}

private struct CreateCollectionSheet: View {
    let onCreate: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Collection name", text: $name)
                    .accessibilityIdentifier("collectionNameField")
            }
            .navigationTitle("New Collection")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        guard !trimmed.isEmpty else { return }
                        onCreate(trimmed)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("collectionCreateConfirm")
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Collection detail

/// Items inside one collection, live from the shared Room database.
struct CollectionDetailView: View {
    let collectionId: String
    let collectionName: String
    private let bridge = IosVaultBridge.shared

    @State private var items: [VaultItemSummary] = []
    @State private var didStartObserving = false

    var body: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("No items yet", systemImage: "tray")
                } description: {
                    Text("Open any vault item and use the folder button to add it to this collection.")
                }
            } else {
                List {
                    ForEach(items, id: \.id) { item in
                        NavigationLink {
                            VaultItemDetailView(itemId: item.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.headline)
                                if let summary = item.summary {
                                    Text(summary)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("collectionItem_\(item.id)")
                        }
                    }
                }
            }
        }
        .navigationTitle(collectionName)
        .onAppear {
            guard !didStartObserving else { return }
            didStartObserving = true
            bridge.startObservingCollectionItems(collectionId: collectionId) { summaries in
                items = summaries
            }
        }
    }
}

// MARK: - Item membership sheet

/// Lists every collection with a checkmark for the ones containing this item.
/// Tapping a row adds or removes the membership in the shared database.
struct ItemCollectionsSheet: View {
    let itemId: String
    private let bridge = IosVaultBridge.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var allCollections: [CollectionSummary] = []
    @State private var memberIds: Set<String> = []
    @State private var didStartObserving = false

    var body: some View {
        NavigationStack {
            Group {
                if allCollections.isEmpty {
                    ContentUnavailableView {
                        Label("No collections yet", systemImage: "folder.badge.plus")
                    } description: {
                        Text("Create a collection first, then come back to file this item.")
                    }
                } else {
                    List {
                        ForEach(allCollections, id: \.id) { collection in
                            Button {
                                let isMember = memberIds.contains(collection.id)
                                bridge.setItemInCollection(
                                    itemId: itemId,
                                    collectionId: collection.id,
                                    member: !isMember
                                ) { }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(collection.name)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text("\(Int(collection.itemCount)) items")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if memberIds.contains(collection.id) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.tint)
                                    } else {
                                        Image(systemName: "circle")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityIdentifier("membership_\(collection.id)")
                        }
                    }
                }
            }
            .navigationTitle("Collections")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            guard !didStartObserving else { return }
            didStartObserving = true
            bridge.startObservingCollections { summaries in
                allCollections = summaries
            }
            bridge.startObservingCollectionsForItem(itemId: itemId) { summaries in
                memberIds = Set(summaries.map { $0.id })
            }
        }
    }
}

// MARK: - Edit title & summary

private struct EditItemSheet: View {
    let onSave: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State var title: String
    @State var summary: String

    init(title: String, summary: String, onSave: @escaping (String, String) -> Void) {
        self.onSave = onSave
        _title = State(initialValue: title)
        _summary = State(initialValue: summary)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                    .accessibilityIdentifier("editItemTitle")
                TextField("Summary", text: $summary, axis: .vertical)
                    .lineLimit(2...5)
                    .accessibilityIdentifier("editItemSummary")
            }
            .navigationTitle("Edit Item")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(title, summary)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("editItemSave")
                }
            }
        }
        .presentationDetents([.medium])
    }
}
