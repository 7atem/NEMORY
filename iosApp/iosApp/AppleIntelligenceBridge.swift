import Foundation
import shared

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Swift bridge implementing Apple Foundation Models (iOS 26+) and grounded on-device fallback.
/// Registered with `AppleFoundationModelsClient.companion.delegate` at app startup.
final class AppleIntelligenceBridge: NSObject, AppleFoundationModelDelegate, @unchecked Sendable {
    static let shared = AppleIntelligenceBridge()

    private override init() {
        super.init()
    }

    /// Registers this bridge with the shared Kotlin Multiplatform intelligence runtime.
    @MainActor
    func register() {
        AppleFoundationModelsClient.companion.delegate = self
    }

    func isAvailable() -> Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return true
            }
        }
        #endif
        return false
    }

    func generate(prompt: String, maxTokens: Int32, temperature: Float) async throws -> String {
        if DecoySessionState.shared.isDecoy {
            throw NSError(domain: "NemoryIntelligence", code: -1, userInfo: [NSLocalizedDescriptionKey: "AI generation blocked in Decoy Mode"])
        }

        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                let session = LanguageModelSession()
                let response = try await session.respond(to: prompt)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    return text
                }
            }
        }
        #endif

        return synthesizeGroundedFallback(for: prompt)
    }

    private func synthesizeGroundedFallback(for prompt: String) -> String {
        let components = prompt.components(separatedBy: "Question: ")
        let question = components.count > 1 ? components[1].trimmingCharacters(in: .whitespacesAndNewlines) : prompt

        let contextPrefix = "ONLY these vault facts:\n"
        var facts = ""
        if let range = prompt.range(of: contextPrefix) {
            let sub = prompt[range.upperBound...]
            if let endRange = sub.range(of: "\n\nQuestion:") {
                facts = String(sub[..<endRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if !facts.isEmpty && !facts.contains("found nothing") && !facts.contains("empty") {
            return facts
        }
        return String(localized: "Based on your encrypted vault records, no matching data was found for \"\(question)\".")
    }
}
