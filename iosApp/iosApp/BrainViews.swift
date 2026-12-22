import SwiftUI
import shared
import UIKit

// MARK: - Brain (local vault assistant)

/// Offline chat over your own vault data. Turns persist in the shared Room
/// database; the responder runs entirely on-device utilizing Apple Foundation Models
/// and grounded vault retrieval with strict zero-cloud guarantees.
struct BrainView: View {
    private let bridge = IosVaultBridge.shared

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var messages: [BrainMessage] = []
    @State private var vaultItems: [VaultItemSummary] = []
    @State private var draft = ""
    @State private var didStartObserving = false
    @State private var isThinking = false
    @State private var showingClearConfirm = false
    @State private var askFailed = false
    @FocusState private var inputFocused: Bool
    @Environment(\.layoutDirection) private var layoutDirection

    // Dynamically tailored to what's actually in the user's vault (lowest effort 1-tap questions)
    private var suggestions: [String] {
        guard !DecoySessionState.shared.isDecoy, !vaultItems.isEmpty else {
            return [
                String(localized: "What are my upcoming flights & documents?"),
                String(localized: "Expiring documents & renewals"),
                String(localized: "Life admin reminders & calendar"),
                String(localized: "Recent receipts & spend"),
                String(localized: "Collections overview")
            ]
        }
        var dynamic: [String] = []
        if vaultItems.contains(where: { $0.lensTags.contains("MONEY") }) {
            dynamic.append(String(localized: "Recent receipts & spend"))
        }
        if vaultItems.contains(where: { $0.lensTags.contains("TRAVEL") }) {
            dynamic.append(String(localized: "What are my upcoming flights & documents?"))
        }
        if vaultItems.contains(where: { $0.lensTags.contains("HEALTH") }) {
            dynamic.append(String(localized: "List my prescriptions & medical records"))
        }
        dynamic.append(String(localized: "Expiring documents & renewals"))
        if let newest = vaultItems.first, !newest.title.isEmpty {
            let shortTitle = String(newest.title.prefix(28))
            dynamic.append(String(localized: "Summarize \"\(shortTitle)\""))
        }
        return Array(dynamic.prefix(5))
    }

    var body: some View {
        VStack(spacing: 0) {
            if messages.isEmpty {
                ScrollView {
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(LinearGradient(
                                    colors: [Color.accentColor.opacity(0.2), Color.purple.opacity(0.15)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                                .frame(width: 88, height: 88)
                            Image(systemName: "brain.head.profile")
                                .font(.system(size: 44))
                                .foregroundStyle(LinearGradient(
                                    colors: [Color.accentColor, Color.purple],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                        }
                        .padding(.top, 24)

                        Text("Ask your vault anything")
                            .font(.title2.weight(.bold))
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)

                        Text("Answers come only from documents you saved, and your questions stay on this iPhone.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("SUGGESTED QUESTIONS")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                                .accessibilityAddTraits(.isHeader)

                            FlowLayout(spacing: 8, isRTL: layoutDirection == .rightToLeft) {
                                ForEach(suggestions, id: \.self) { suggestion in
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        ask(suggestion)
                                    } label: {
                                        Text(suggestion)
                                            .font(.subheadline)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(.ultraThinMaterial, in: Capsule())
                                            .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                                            .minTouchTarget()
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.top, 12)
                    }
                    .padding()
                    .readableWidth()
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(messages, id: \.id) { message in
                                MessageBubble(message: message)
                                    .id(message.id)
                            }
                            if isThinking {
                                HStack(spacing: 10) {
                                    ProgressView()
                                        .tint(Color.accentColor)
                                    Text("Looking through your vault…")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16)
                                        .stroke(Color.accentColor.opacity(0.2), lineWidth: 1)
                                )
                                .padding(.horizontal, 4)
                                .id("thinking")
                            }
                        }
                        .padding()
                        .readableWidth()
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last {
                            if reduceMotion {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            } else {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                                    proxy.scrollTo(last.id, anchor: .bottom)
                                }
                            }
                        }
                    }
                    .onChange(of: isThinking) { _, thinking in
                        if thinking {
                            if reduceMotion {
                                proxy.scrollTo("thinking", anchor: .bottom)
                            } else {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                                    proxy.scrollTo("thinking", anchor: .bottom)
                                }
                            }
                        }
                    }
                }
            }

            // Glassmorphic Input Bar
            VStack(spacing: 0) {
                Divider()
                if askFailed {
                    Label("Couldn't answer that. Your question is still here, so you can try again.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .readableWidth()
                }
                HStack(spacing: 10) {
                    TextField("Ask about your vault…", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .submitLabel(.send)
                        .onSubmit {
                            ask(draft)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        .focused($inputFocused)
                        .accessibilityIdentifier("brainInput")

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        ask(draft)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 32))
                            .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                            .foregroundStyle(
                                draft.trimmingCharacters(in: .whitespaces).isEmpty || isThinking
                                    ? Color.secondary.opacity(0.4)
                                    : Color.accentColor
                            )
                    }
                    .accessibilityLabel("Ask Nemory")
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || isThinking)
                    .accessibilityIdentifier("brainSend")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .readableWidth()
                .background(.ultraThinMaterial)
            }
        }
        .navigationTitle("Brain")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear") {
                    showingClearConfirm = true
                }
                .disabled(messages.isEmpty)
                .accessibilityIdentifier("brainClear")
            }
        }
        .confirmationDialog("Clear conversation?", isPresented: $showingClearConfirm, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                bridge.clearBrain { }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes all messages in this chat from your device.")
        }
        .onAppear {
            guard !didStartObserving else { return }
            didStartObserving = true
            bridge.startObservingBrainMessages { loaded in
                messages = loaded
            }
            if !DecoySessionState.shared.isDecoy {
                bridge.startObservingItems { loaded in
                    vaultItems = loaded
                }
            }
        }
    }

    private func ask(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !isThinking else { return }
        inputFocused = false
        draft = ""
        isThinking = true
        askFailed = false
        bridge.askBrain(query: trimmed) { reply in
            isThinking = false
            if reply == nil {
                draft = trimmed
                askFailed = true
            }
        }
    }
}

private struct MessageBubble: View {
    let message: BrainMessage

    var body: some View {
        HStack {
            if message.role == "user" { Spacer(minLength: 44) }

            VStack(alignment: message.role == "user" ? .trailing : .leading, spacing: 4) {
                Text(message.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        message.role == "user"
                            ? AnyShapeStyle(LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                              ))
                            : AnyShapeStyle(.ultraThinMaterial),
                        in: RoundedRectangle(cornerRadius: 18)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(
                                message.role == "user"
                                    ? Color.white.opacity(0.2)
                                    : Color.primary.opacity(0.08),
                                lineWidth: 0.5
                            )
                    )
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = message.text
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        } label: {
                            Label("Copy Answer", systemImage: "doc.on.doc")
                        }
                    }
                    .foregroundStyle(message.role == "user" ? .white : .primary)
                    .shadow(color: Color.black.opacity(message.role == "user" ? 0.08 : 0.03), radius: 4, y: 2)

                if message.role != "user" && message.text.contains("Apple Foundation Models") {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .scaledFont(size: 9)
                        Text("Apple Intelligence Grounded")
                            .scaledFont(size: 10, weight: .medium)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
                }
            }

            if message.role != "user" { Spacer(minLength: 44) }
        }
    }
}

/// Simple wrapping layout for suggestion chips with RTL support.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var isRTL: Bool = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = layout(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = layout(proposal: proposal, subviews: subviews)
        let subviewProposal = ProposedViewSize(width: bounds.width, height: nil)
        for (index, position) in result.positions.enumerated() {
            let size = subviews[index].sizeThatFits(subviewProposal)
            let x = isRTL ? (bounds.maxX - position.x - size.width) : (bounds.minX + position.x)
            subviews[index].place(at: CGPoint(x: x, y: bounds.minY + position.y), proposal: subviewProposal)
        }
    }

    private func layout(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        let subviewProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(subviewProposal)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            lineHeight = max(lineHeight, size.height)
            x += size.width + spacing
            totalWidth = max(totalWidth, x)
        }
        return (CGSize(width: totalWidth, height: y + lineHeight), positions)
    }
}
