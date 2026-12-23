import SwiftUI
import shared
import UIKit

// MARK: - Premium Vault Browser

/// Vault list backed by the shared Room database (shared VaultRepository).
/// Items update live via the Kotlin Flow collector in IosVaultBridge.
struct VaultListView: View {
    private let bridge = IosVaultBridge.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var items: [VaultItemSummary] = []
    @State private var allItems: [VaultItemSummary] = []
    @State private var didStartObserving = false
    @State private var didLoad = false
    @State private var showingCaptureSheet = false
    /// The item just archived by a swipe, while Undo is offered.
    @State private var undoItemId: String?
    @State private var searchText = ""
    @State private var appliedQuery = ""
    @State private var selectedLens: String? = nil
    @State private var pinnedOnly = false

    private let lenses = ["MONEY", "HEALTH", "TRAVEL", "BUREAUCRACY", "MEDIA", "GENERAL"]

    private var filteredItems: [VaultItemSummary] {
        var result = items
        if pinnedOnly {
            result = result.filter { $0.isPinned }
        }
        if let lens = selectedLens {
            result = result.filter { $0.lensTags.contains(lens) }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            // Lens Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if reduceMotion {
                            selectedLens = nil
                            pinnedOnly = false
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                selectedLens = nil
                                pinnedOnly = false
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if selectedLens == nil && !pinnedOnly {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                            }
                            Text("All")
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            selectedLens == nil && !pinnedOnly
                                ? AnyShapeStyle(Color.accentColor)
                                : AnyShapeStyle(.ultraThinMaterial),
                            in: Capsule()
                        )
                        .foregroundStyle(selectedLens == nil && !pinnedOnly ? .white : .primary)
                        .minTouchTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedLens == nil && !pinnedOnly ? .isSelected : [])

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if reduceMotion {
                            pinnedOnly.toggle()
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                pinnedOnly.toggle()
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: pinnedOnly ? "pin.fill" : "pin")
                                .font(.caption.weight(.bold))
                            Text("Pinned")
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            pinnedOnly
                                ? AnyShapeStyle(Color.orange.opacity(0.2))
                                : AnyShapeStyle(.ultraThinMaterial),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().stroke(
                                pinnedOnly ? Color.orange : Color.primary.opacity(0.06),
                                lineWidth: 1
                            )
                        )
                        .foregroundStyle(pinnedOnly ? Color.orange : .primary)
                        .minTouchTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(pinnedOnly ? .isSelected : [])

                    ForEach(lenses, id: \.self) { lens in
                        let isSelected = selectedLens == lens
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            if reduceMotion {
                                selectedLens = isSelected ? nil : lens
                            } else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                    selectedLens = isSelected ? nil : lens
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                } else {
                                    Circle()
                                        .fill(lensColor(for: lens))
                                        .frame(width: 7, height: 7)
                                }
                                Text(nemoryLensDisplayName(lens))
                                    .font(.subheadline.weight(.medium))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected
                                    ? AnyShapeStyle(lensColor(for: lens).opacity(0.2))
                                    : AnyShapeStyle(.ultraThinMaterial),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(
                                    isSelected ? lensColor(for: lens) : Color.primary.opacity(0.06),
                                    lineWidth: 1
                                )
                            )
                            .foregroundStyle(isSelected ? lensColor(for: lens) : .primary)
                            .minTouchTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if !didLoad {
                // Without this the "Vault is empty" message flashed before the first result.
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredItems.isEmpty {
                ContentUnavailableView {
                    // Separate literals: a ternary of literals resolves to the String
                    // initializers, which skip localization.
                    if !searchText.isEmpty {
                        Label("No matches", systemImage: "magnifyingglass")
                    } else if pinnedOnly && selectedLens == nil {
                        Label("No pinned items", systemImage: "pin.slash")
                    } else if selectedLens != nil {
                        Label("No items in this lens", systemImage: "line.3.horizontal.decrease.circle")
                    } else {
                        Label("Vault is empty", systemImage: "archivebox")
                    }
                } description: {
                    if !searchText.isEmpty {
                        Text("Nothing in the vault matches \"\(searchText)\".")
                    } else if pinnedOnly && selectedLens == nil {
                        Text("Swipe right on any document in your vault to pin it for quick access.")
                    } else if selectedLens != nil {
                        Text("Scan a document or import a receipt to secure it in your encrypted vault.")
                    } else {
                        Text("Scan a document or import a receipt to secure it in your encrypted vault.")
                    }
                } actions: {
                    if selectedLens != nil || pinnedOnly {
                        Button("Clear filter") {
                            selectedLens = nil
                            pinnedOnly = false
                        }
                        .buttonStyle(.bordered)
                    } else if searchText.isEmpty {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            showingCaptureSheet = true
                        } label: {
                            Label("Scan First Document", systemImage: "doc.viewfinder")
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("vaultAddFirst")
                    }
                }
            } else {
                List {
                    ForEach(filteredItems, id: \.id) { item in
                        NavigationLink {
                            VaultItemDetailView(itemId: item.id)
                        } label: {
                            VaultCardRow(item: item)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .padding(.vertical, 4)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                archive(item.id)
                            } label: {
                                Label("Archive", systemImage: "archivebox")
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                bridge.setItemPinned(id: item.id, pinned: !item.isPinned) { }
                            } label: {
                                if item.isPinned {
                                    Label("Unpin", systemImage: "pin.slash")
                                } else {
                                    Label("Pin", systemImage: "pin.fill")
                                }
                            }
                            .tint(.orange)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle("Vault")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let undoItemId {
                UndoBanner(
                    message: "Item archived",
                    announcement: String(localized: "Item archived. Undo is available."),
                    onUndo: { undoArchive(undoItemId) },
                    onExpire: { self.undoItemId = nil }
                )
                // A new identity restarts the timer when another item is archived.
                .id(undoItemId)
            }
        }
        .searchable(text: $searchText, prompt: "Search your vault")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    ArchivedItemsView()
                } label: {
                    Image(systemName: "archivebox")
                }
                .accessibilityLabel("Archived")
                .accessibilityIdentifier("vaultArchivedButton")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    showingCaptureSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.headline)
                }
                .accessibilityLabel("Add to vault")
                .accessibilityIdentifier("vaultAdd")
            }
        }
        .sheet(isPresented: $showingCaptureSheet) {
            CaptureSheet()
        }
        .onAppear {
            guard !DecoySessionState.shared.isDecoy else {
                items = []
                allItems = []
                undoItemId = nil
                didLoad = true
                return
            }
            guard !didStartObserving else { return }
            didStartObserving = true
            bridge.startObservingItems { summaries in
                allItems = summaries
                didLoad = true
                applyResults(summaries, for: "")
            }
        }
        .onChange(of: searchText) { _, newValue in
            let query = newValue.trimmingCharacters(in: .whitespaces)
            appliedQuery = query
            if query.isEmpty {
                items = allItems
            } else {
                bridge.startObservingSearch(query: query) { summaries in
                    applyResults(summaries, for: query)
                }
            }
        }
    }

    private func archive(_ id: String) {
        VaultNotificationScheduler.cancelAlerts(itemId: id)
        bridge.archiveItem(id: id) { undoItemId = id }
    }

    /// Restores the item and the expiry and reminder alerts that archiving cancelled.
    private func undoArchive(_ id: String) {
        undoItemId = nil
        bridge.unarchiveItem(id: id) {
            bridge.loadItemDetail(id: id) { detail in
                guard let detail else { return }
                func date(_ millis: Int64) -> Date? {
                    millis > 0 ? Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0) : nil
                }
                VaultNotificationScheduler.syncAlerts(
                    itemId: id,
                    expiryDate: date(detail.expiryDateMillis),
                    alertDate: date(detail.secondaryAlertDateMillis)
                )
            }
        }
    }

    private func applyResults(_ summaries: [VaultItemSummary], for query: String) {
        guard query == appliedQuery || (query.isEmpty && appliedQuery.isEmpty) else { return }
        items = summaries
    }

    private func lensColor(for lens: String) -> Color {
        switch lens {
        case "MONEY": return Color(red: 0.06, green: 0.73, blue: 0.51)
        case "HEALTH": return Color(red: 0.96, green: 0.25, blue: 0.37)
        case "TRAVEL": return Color(red: 0.06, green: 0.65, blue: 0.91)
        case "BUREAUCRACY": return Color(red: 0.96, green: 0.62, blue: 0.04)
        case "MEDIA": return Color(red: 0.55, green: 0.36, blue: 0.96)
        default: return Color.accentColor
        }
    }
}

// MARK: - Vault Card Row

struct VaultCardRow: View {
    let item: VaultItemSummary
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Thumbnail above the text at accessibility sizes; side by side it left one
        // word per line and split the lens label mid-word.
        AdaptiveStack(spacing: 12) {
            CaptureThumbnail(path: item.capturedImageUri)
                .frame(width: 58, height: 58)
                .clipped()
                .cornerRadius(12)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .scaledFont(size: 11)
                            .foregroundStyle(Color.orange)
                    }
                    Text(item.title)
                        .font(.headline.weight(.semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                }

                if let summary = item.summary {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                }

                AdaptiveStack(spacing: 6) {
                    Text(formattedDate(item.createdAtMillis))
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if let firstLens = item.lensTags.first {
                        if !dynamicTypeSize.isAccessibilitySize {
                            Text("•")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(nemoryLensDisplayName(firstLens))
                            .scaledFont(size: 10, weight: .semibold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.02), radius: 4, y: 2)
        .accessibilityIdentifier("vaultItem_\(item.id)")
    }

    private func formattedDate(_ millis: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

// MARK: - Archived Items

struct ArchivedItemsView: View {
    private let bridge = IosVaultBridge.shared
    @State private var items: [VaultItemSummary] = []
    @State private var allItems: [VaultItemSummary] = []
    @State private var didStartObserving = false
    @State private var itemPendingDelete: VaultItemSummary?

    var body: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("Nothing archived", systemImage: "archivebox")
                } description: {
                    Text("Swipe an item in the vault list to archive it instead of deleting.")
                }
            } else {
                List {
                    ForEach(items, id: \.id) { item in
                        NavigationLink {
                            VaultItemDetailView(itemId: item.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline)
                                if let summary = item.summary {
                                    Text(summary)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Unarchive", systemImage: "tray.and.arrow.up") {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                bridge.unarchiveItem(id: item.id) { }
                            }
                            .tint(.blue)

                            Button("Delete", systemImage: "trash", role: .destructive) {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                itemPendingDelete = item
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Archived")
        .confirmationDialog(
            "Delete this item permanently?",
            isPresented: Binding(
                get: { itemPendingDelete != nil },
                set: { if !$0 { itemPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let target = itemPendingDelete {
                    bridge.deleteItem(id: target.id) { }
                }
                itemPendingDelete = nil
            }
            Button("Cancel", role: .cancel) {
                itemPendingDelete = nil
            }
        }
        .onAppear {
            guard !didStartObserving else { return }
            didStartObserving = true
            bridge.startObservingArchived { summaries in
                items = summaries
            }
        }
    }
}

#Preview {
    NavigationStack { VaultListView() }
}
