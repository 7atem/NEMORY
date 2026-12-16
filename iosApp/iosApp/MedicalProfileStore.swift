import Foundation
import Security
import shared

/// The emergency medical profile (blood type, allergies, insurer, member ID).
/// Stored in the Keychain, on this device only and readable only while it is unlocked,
/// instead of UserDefaults, so it never lands in a plain preferences file or a device backup.
/// Values saved by earlier versions in UserDefaults are moved over once and then removed.
@MainActor
final class MedicalProfileStore: ObservableObject {
    static let shared = MedicalProfileStore()

    @Published var bloodType: String { didSet { Self.write(bloodType, for: .bloodType) } }
    @Published var allergies: String { didSet { Self.write(allergies, for: .allergies) } }
    @Published var insuranceProvider: String { didSet { Self.write(insuranceProvider, for: .insuranceProvider) } }
    @Published var memberId: String { didSet { Self.write(memberId, for: .memberId) } }

    /// The old UserDefaults keys double as Keychain account names.
    private enum Field: String, CaseIterable {
        case bloodType = "nemory_med_blood_type"
        case allergies = "nemory_med_allergies"
        case insuranceProvider = "nemory_med_insurance_provider"
        case memberId = "nemory_med_member_id"
    }

    private static let service = "com.nemory.medical-profile"

    private init() {
        Field.allCases.forEach(Self.migrateFromUserDefaults)
        bloodType = Self.read(.bloodType) ?? ""
        allergies = Self.read(.allergies) ?? ""
        insuranceProvider = Self.read(.insuranceProvider) ?? ""
        memberId = Self.read(.memberId) ?? ""
    }

    private static func migrateFromUserDefaults(_ field: Field) {
        let defaults = UserDefaults.standard
        guard let legacy = defaults.string(forKey: field.rawValue) else { return }
        let trimmed = legacy.trimmingCharacters(in: .whitespacesAndNewlines)
        if read(field) == nil && !trimmed.isEmpty {
            write(trimmed, for: field)
        }
        // Remove the plain copy once the Keychain holds the trimmed value (or it was empty).
        if trimmed.isEmpty || read(field) == trimmed {
            defaults.removeObject(forKey: field.rawValue)
        }
    }

    private static func baseQuery(_ field: Field) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: field.rawValue
        ]
    }

    private static func read(_ field: Field) -> String? {
        var query = baseQuery(field)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func write(_ value: String, for field: Field) {
        guard !DecoySessionState.shared.isDecoy else { return }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            SecItemDelete(baseQuery(field) as CFDictionary)
            return
        }
        let data = Data(trimmed.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(baseQuery(field) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery(field)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
