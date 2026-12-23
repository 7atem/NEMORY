import SwiftUI
import shared

/// A luxurious, interactive document capture review sheet.
/// Surfaces OCR-extracted metadata, intelligent title suggestions, lens selection,
/// and verified evidence bounding boxes before committing to the encrypted vault.
struct CaptureReviewView: View {
    let image: UIImage
    let sourceName: String
    var attachLocation = false
    let onSaveCompleted: () -> Void
    let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAnalyzing = true
    @State private var analysis: DocumentAnalysisResult?
    @State private var title: String = ""
    @State private var selectedLens: String = "MONEY"
    @State private var summary: String = ""
    @State private var notes: String = ""
    @State private var isExpiryEnabled: Bool = false
    @State private var expiryDate: Date = Date()
    @State private var isSaving = false
    @State private var saveErrorMessage: String? = nil
    @State private var showingDiscardConfirm = false
    @State private var selectedCollectionId: String? = nil
    @State private var collections: [CollectionSummary] = []

    private let availableLenses = [
        ("MONEY", "creditcard.fill", Color.green),
        ("HEALTH", "cross.case.fill", Color.red),
        ("TRAVEL", "airplane", Color.blue),
        ("BUREAUCRACY", "building.columns.fill", Color.purple),
        ("MEDIA", "photo.on.rectangle.angled", Color.orange),
        ("GENERAL", "tray.fill", Color.gray)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                Color(uiColor: .systemGroupedBackground)
                    .ignoresSafeArea()

                if isAnalyzing {
                    VStack(spacing: 16) {
                        ProgressView()
                            .scaleEffect(1.3)
                        Text("Reading your document…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 18) {
                            // 1. Hero Image Card with Evidence Overlay Preview
                            imagePreviewCard

                            // 2. Extracted Intelligence Highlights
                            if let analysis, !analysis.metadata.isEmpty {
                                evidenceHighlightsCard(analysis: analysis)
                            }

                            // 3. Document Title & Lens
                            documentClassificationCard

                            // 4. Expiry & Reminder Section
                            datesCard

                            // 5. User Notes Section
                            notesCard

                            // 6. Action Button
                            saveButton
                                .padding(.top, 8)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .readableWidth(NemoryLayout.maxFormWidth)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle("Review Document")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Unable to Save Document", isPresented: Binding(
                get: { saveErrorMessage != nil },
                set: { if !$0 { saveErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { saveErrorMessage = nil }
            } message: {
                Text(saveErrorMessage ?? "")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Discard", role: .destructive) {
                        if title.trimmingCharacters(in: .whitespaces).isEmpty && notes.trimmingCharacters(in: .whitespaces).isEmpty {
                            onCancel()
                        } else {
                            showingDiscardConfirm = true
                        }
                    }
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveDocument()
                    }
                    .fontWeight(.semibold)
                    .disabled(isAnalyzing || isSaving || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("Discard document?", isPresented: $showingDiscardConfirm, titleVisibility: .visible) {
                Button("Discard", role: .destructive) {
                    onCancel()
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Your extracted details and notes will not be saved.")
            }
            .task {
                await runAnalysis()
            }
        }
    }

    // MARK: - Subviews

    private var imagePreviewCard: some View {
        // The badge sits below the photo: over it, large text hid the document.
        VStack(spacing: 8) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 220)
                .cornerRadius(14)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.06), radius: 8, y: 4)

            // OCR badge
            HStack(spacing: 5) {
                let hasText = analysis?.rawText.isEmpty == false
                Image(systemName: hasText ? "text.viewfinder" : "info.circle")
                    .font(.caption2)
                    .foregroundStyle(hasText ? Color.green : Color.secondary)
                Group {
                    if analysis?.rawText.isEmpty == false {
                        Text("Text read on this iPhone")
                    } else {
                        Text("No text found")
                    }
                }
                .scaledFont(size: 11, weight: .semibold)
                .foregroundStyle(.primary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .frame(maxWidth: .infinity)
    }

    private func evidenceHighlightsCard(analysis: DocumentAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                    .font(.caption)
                Text("DETAILS FOUND")
                    .scaledFont(size: 11, weight: .bold)
                    .foregroundStyle(.secondary)
            }

            FlowLayout(spacing: 8) {
                ForEach(Array(analysis.metadata.sorted(by: { $0.key < $1.key })), id: \.key) { key, val in
                    HStack(spacing: 6) {
                        iconForMetadataKey(key)
                            .scaledFont(size: 11)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(LocalizedStringKey(key))
                                .scaledFont(size: 9, weight: .medium)
                                .foregroundStyle(.secondary)
                            Text(VaultDisplayText.metadataValue(val))
                                .scaledFont(size: 12, weight: .semibold)
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var documentClassificationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Title Field
            VStack(alignment: .leading, spacing: 6) {
                Text("DOCUMENT TITLE")
                    .scaledFont(size: 11, weight: .bold)
                    .foregroundStyle(.secondary)
                TextField("e.g. Starbucks Coffee Receipt", text: $title)
                    .font(.headline)
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            }

            // Lens Selector
            VStack(alignment: .leading, spacing: 8) {
                Text("ASSIGN LENS")
                    .scaledFont(size: 11, weight: .bold)
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(availableLenses, id: \.0) { lensId, icon, color in
                            let isSelected = selectedLens == lensId
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                selectedLens = lensId
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isSelected ? "checkmark" : icon)
                                        .font(.caption.weight(.semibold))
                                    Text(nemoryLensDisplayName(lensId))
                                        .font(.subheadline.weight(.medium))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    isSelected ? color.opacity(0.18) : Color(uiColor: .secondarySystemGroupedBackground),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(
                                        isSelected ? color : Color.primary.opacity(0.08),
                                        lineWidth: isSelected ? 1.8 : 1
                                    )
                                )
                                .foregroundStyle(isSelected ? color : .primary)
                                .minTouchTarget()
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var datesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $isExpiryEnabled) {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .foregroundStyle(.orange)
                    Text("Has Expiry Date")
                        .font(.subheadline.weight(.medium))
                }
            }

            if isExpiryEnabled {
                DatePicker("Expires", selection: $expiryDate, displayedComponents: [.date])
                    .datePickerStyle(.compact)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NOTES (OPTIONAL)")
                .scaledFont(size: 11, weight: .bold)
                .foregroundStyle(.secondary)
            TextField("Add any personal notes, tags, or context…", text: $notes, axis: .vertical)
                .lineLimit(3...5)
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(14)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var saveButton: some View {
        Button {
            saveDocument()
        } label: {
            HStack(spacing: 8) {
                if isSaving {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: "lock.shield.fill")
                    Text("Save to Encrypted Vault")
                        .fontWeight(.semibold)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.85)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .foregroundStyle(.white)
            .shadow(color: Color.accentColor.opacity(0.3), radius: 8, y: 4)
        }
        .disabled(isSaving || title.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    // MARK: - Logic

    private func runAnalysis() async {
        let result = await DocumentIntelligenceService.shared.analyze(image: image)
        await MainActor.run {
            self.analysis = result
            self.title = result.inferredTitle
            self.selectedLens = result.inferredLens
            self.summary = result.inferredSummary
            if let exp = result.detectedExpiryDate {
                self.expiryDate = exp
                self.isExpiryEnabled = true
            }
            self.isAnalyzing = false
        }
    }

    private func saveDocument() {
        guard !isSaving else { return }
        isSaving = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        let img = image
        let src = sourceName
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSummary = summary.isEmpty ? nil : summary
        let cleanNotes = notes.trimmingCharacters(in: .whitespaces)
        let lens = selectedLens
        let expiryMillis = isExpiryEnabled ? Int64(expiryDate.timeIntervalSince1970 * 1000) : 0
        let metadataJson = analysis?.metadataJson ?? "{}"
        let coordsJson = analysis?.coordinatesJson ?? "{}"
        let rawOcr = analysis?.rawText ?? ""

        Task {
            let tempPath: String? = await Task.detached(priority: .userInitiated) {
                guard let jpeg = img.jpegData(compressionQuality: 0.88) else { return nil }
                let path = NSTemporaryDirectory() + "nemory-doc-\(UUID().uuidString).jpg"
                guard FileManager.default.createFile(
                    atPath: path,
                    contents: jpeg,
                    attributes: [.protectionKey: FileProtectionType.complete]
                ) else { return nil }
                return path
            }.value

            guard let tempPath else {
                isSaving = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                saveErrorMessage = String(localized: "Could not prepare the image file. Please try saving again.")
                return
            }

            let bridge = IosVaultBridge.shared
            bridge.importCapturedDocument(
                tempPath: tempPath,
                sourceName: src,
                title: cleanTitle,
                summary: cleanSummary,
                rawOcrText: rawOcr.isEmpty ? nil : rawOcr,
                parsedMetadataJson: metadataJson,
                lensTags: [lens],
                primaryLensId: lens,
                expiryDateMillis: expiryMillis,
                evidenceCoordinatesJson: coordsJson
            ) { itemId in
                try? FileManager.default.removeItem(atPath: tempPath)
                DispatchQueue.main.async {
                    isSaving = false
                    if let itemId {
                        if !cleanNotes.isEmpty {
                            bridge.updateItemNotes(id: itemId, notes: cleanNotes) {}
                        }
                        if isExpiryEnabled {
                            VaultNotificationScheduler.syncAlerts(
                                itemId: itemId,
                                expiryDate: expiryDate,
                                alertDate: nil
                            )
                        }
                        if attachLocation {
                            // Runs after the sheet closes, so saving never waits for GPS.
                            LocationFetcher().requestOnce { location in
                                guard let coordinate = location?.coordinate else { return }
                                bridge.setItemLocation(
                                    id: itemId,
                                    latitude: coordinate.latitude,
                                    longitude: coordinate.longitude,
                                    locationName: String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude)
                                ) { }
                            }
                        }
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        onSaveCompleted()
                    } else {
                        UINotificationFeedbackGenerator().notificationOccurred(.error)
                        saveErrorMessage = String(localized: "Could not save this document to your vault. Please try again.")
                    }
                }
            }
        }
    }

    private func iconForMetadataKey(_ key: String) -> Image {
        let lower = key.lowercased()
        if lower.contains("amount") || lower.contains("total") || lower.contains("tax") {
            return Image(systemName: "creditcard")
        } else if lower.contains("date") {
            return Image(systemName: "calendar")
        } else if lower.contains("merchant") || lower.contains("issuer") {
            return Image(systemName: "building.2")
        } else {
            return Image(systemName: "tag")
        }
    }
}

/// Simple flow layout helper for flexible evidence chips. SwiftUI mirrors a custom layout in
/// right-to-left languages by itself; mirroring here as well would undo that.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = fittedSize(view, maxWidth: maxWidth)
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth, height: currentY + lineHeight)
    }

    /// A chip's natural size, wrapped to the row when it would be wider than the row.
    private func fittedSize(_ view: LayoutSubview, maxWidth: CGFloat) -> CGSize {
        let natural = view.sizeThatFits(.unspecified)
        guard natural.width > maxWidth else { return natural }
        return view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX: CGFloat = 0
        var currentY: CGFloat = bounds.minY
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = fittedSize(view, maxWidth: bounds.width)
            if currentX + size.width > bounds.width && currentX > 0 {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            view.place(at: CGPoint(x: bounds.minX + currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
