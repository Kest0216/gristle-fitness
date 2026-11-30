// MARK: - Apple Keychain Credential Store
//
// Stores user-supplied AI API keys and ChatGPT OAuth tokens encrypted strictly in the device-local
// Apple Keychain (`kSecAttrSynchronizable = false`, `kSecAttrAccessibleAfterFirstUnlock`) so
// credentials persist across app updates and work offline with zero dependency on iCloud Keychain.
// Transparently migrates any earlier synchronizable (`kCFBooleanTrue`) or legacy service items.

import Foundation
import Security
import os

final class KeychainStore: @unchecked Sendable {
    static let shared = KeychainStore()

    private let logger = Logger(subsystem: "com.veldallc.gristle", category: "KeychainStore")
    private let service = "com.veldallc.gristle.credentials"
    private let legacyService = "com.veldaapp.veldafitness.credentials"
    private let defaults = UserDefaults.standard
    private let activeProviderDefaultsKey = "gristle.ai.active_provider"

    private(set) var lastErrorStatus: OSStatus? = nil

    private init() {}

    // MARK: - Strictly On-Device Keychain Read/Write

    @discardableResult
    func set(_ value: String, forKey key: String) -> Bool {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            delete(forKey: key)
            lastErrorStatus = nil
            return true
        }
        guard let data = clean.data(using: .utf8) else { return false }

        let localMatch: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]

        var status = SecItemUpdate(localMatch as CFDictionary, attributesToUpdate as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = localMatch
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(addQuery as CFDictionary, nil)
        } else if status != errSecSuccess {
            // Recover cleanly if existing item attributes conflicted with in-place update
            SecItemDelete(localMatch as CFDictionary)
            var addQuery = localMatch
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }

        guard status == errSecSuccess else {
            lastErrorStatus = status
            logger.error("Keychain save failed for account \(key, privacy: .public) with OSStatus \(status)")
            return false
        }

        // Only remove stale synchronizable / legacy copies AFTER local save succeeded
        deleteItem(serviceName: service, key: key, synchronizable: kCFBooleanTrue as Any)
        for syncFlag in [kCFBooleanFalse as Any, kCFBooleanTrue as Any, kSecAttrSynchronizableAny] {
            deleteItem(serviceName: legacyService, key: key, synchronizable: syncFlag)
        }
        lastErrorStatus = nil
        return true
    }

    func get(forKey key: String) -> String? {
        if let local = readItem(forKey: key, serviceName: service, synchronizable: kCFBooleanFalse as Any) {
            return local
        }
        // Migrate any earlier synchronizable (iCloud Keychain) item into strictly device-local storage
        if let synced = readItem(forKey: key, serviceName: service, synchronizable: kCFBooleanTrue as Any) {
            _ = set(synced, forKey: key)
            return synced
        }
        // Fallback migration from legacy Velda Fitness keychain service
        if let legacy = readItem(forKey: key, serviceName: legacyService, synchronizable: kCFBooleanFalse as Any)
            ?? readItem(forKey: key, serviceName: legacyService, synchronizable: kCFBooleanTrue as Any) {
            _ = set(legacy, forKey: key)
            return legacy
        }
        return nil
    }

    func delete(forKey key: String) {
        for svc in [service, legacyService] {
            for syncFlag in [kCFBooleanFalse as Any, kCFBooleanTrue as Any, kSecAttrSynchronizableAny] {
                deleteItem(serviceName: svc, key: key, synchronizable: syncFlag)
            }
        }
    }

    private func deleteItem(serviceName: String, key: String, synchronizable: Any) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: synchronizable,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func readItem(forKey key: String, serviceName: String, synchronizable: Any) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: synchronizable,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Provider Credential Helpers

    static func apiKeyIdentifier(for provider: AIProvider) -> String {
        "ai.\(provider.rawValue).api_key"
    }

    static func maskCredential(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        if clean.count > 8 {
            return "\(clean.prefix(4))••••\(clean.suffix(4))"
        }
        return "••••"
    }

    func setPreferredProvider(_ provider: AIProvider) {
        defaults.set(provider.rawValue, forKey: activeProviderDefaultsKey)
    }

    /// Resolves the active AI provider across SQLite, UserDefaults, and actual Keychain presence so
    /// a saved credential never appears missing if settings reset to a different default tab.
    func resolveActiveProvider(sqlValue: String?) -> AIProvider {
        let trimmedSQL = (sqlValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateRaw = !trimmedSQL.isEmpty
            ? trimmedSQL
            : (defaults.string(forKey: activeProviderDefaultsKey) ?? "")

        if let preferred = AIProvider(rawValue: candidateRaw) {
            if hasAnyCredential(for: preferred) {
                return preferred
            }
            if let fallbackWithCred = AIProvider.allCases.first(where: { hasAnyCredential(for: $0) }) {
                return fallbackWithCred
            }
            return preferred
        }

        if let fallbackWithCred = AIProvider.allCases.first(where: { hasAnyCredential(for: $0) }) {
            return fallbackWithCred
        }
        return .gemini
    }

    private func hasAnyCredential(for provider: AIProvider) -> Bool {
        if let apiKey = get(forKey: Self.apiKeyIdentifier(for: provider)), !apiKey.isEmpty {
            return true
        }
        if provider == .openai,
           let token = get(forKey: "ai.openai.oauth.access_token"),
           !token.isEmpty {
            return true
        }
        return false
    }

    func migrateLegacySQLiteKeyIfNeeded(db: DatabaseManager) {
        if let legacy = db.consumeLegacySQLiteGeminiKey(), !legacy.isEmpty {
            let keyId = Self.apiKeyIdentifier(for: .gemini)
            if (get(forKey: keyId) ?? "").isEmpty {
                _ = set(legacy, forKey: keyId)
            }
        }
    }

    func activeDisplayKey(for providerRaw: String) -> String {
        let provider = resolveActiveProvider(sqlValue: providerRaw)
        let mode = authMode(for: provider)
        if provider == .openai && mode == .signIn {
            return get(forKey: "ai.openai.oauth.access_token") ?? ""
        }
        return get(forKey: Self.apiKeyIdentifier(for: provider)) ?? ""
    }

    func authMode(for provider: AIProvider) -> AIAuthMode {
        let key = "gristle.ai.\(provider.rawValue).auth_mode"
        let legacyKey = "velda.ai.\(provider.rawValue).auth_mode"
        if let explicitRaw = defaults.string(forKey: key) ?? defaults.string(forKey: legacyKey),
           let parsed = AIAuthMode(rawValue: explicitRaw) {
            if !provider.supportsSignInNow && parsed == .signIn {
                return .apiKey
            }
            return parsed
        }
        // Recover ChatGPT OAuth mode if UserDefaults was cleared while Keychain retained tokens
        if provider == .openai {
            let hasOAuth = !(get(forKey: "ai.openai.oauth.access_token") ?? "").isEmpty
            let hasKey = !(get(forKey: Self.apiKeyIdentifier(for: .openai)) ?? "").isEmpty
            if hasOAuth && !hasKey {
                return .signIn
            }
        }
        return .apiKey
    }

    func setAuthMode(_ mode: AIAuthMode, for provider: AIProvider) {
        defaults.set(mode.rawValue, forKey: "gristle.ai.\(provider.rawValue).auth_mode")
    }

    func saveVerifiedPing(_ result: AIPingResult) {
        let prefix = "gristle.ai.\(result.provider.rawValue).\(result.authMode.rawValue)"
        defaults.set(result.success, forKey: "\(prefix).verified")
        defaults.set(result.latencyMs, forKey: "\(prefix).latency_ms")
        defaults.set(result.timestampISO, forKey: "\(prefix).verified_at")
    }

    func clearVerification(for provider: AIProvider, mode: AIAuthMode) {
        for base in ["gristle.ai", "velda.ai"] {
            let prefix = "\(base).\(provider.rawValue).\(mode.rawValue)"
            defaults.removeObject(forKey: "\(prefix).verified")
            defaults.removeObject(forKey: "\(prefix).latency_ms")
            defaults.removeObject(forKey: "\(prefix).verified_at")
        }
    }

    func configState(for provider: AIProvider) -> AIProviderConfigState {
        let mode = authMode(for: provider)
        let prefix = "gristle.ai.\(provider.rawValue).\(mode.rawValue)"
        let legacyPrefix = "velda.ai.\(provider.rawValue).\(mode.rawValue)"
        let verified = defaults.object(forKey: "\(prefix).verified") != nil
            ? defaults.bool(forKey: "\(prefix).verified")
            : defaults.bool(forKey: "\(legacyPrefix).verified")
        let latencyObj = (defaults.object(forKey: "\(prefix).latency_ms") as? Int)
            ?? (defaults.object(forKey: "\(legacyPrefix).latency_ms") as? Int)
        let verifiedAt = defaults.string(forKey: "\(prefix).verified_at")
            ?? defaults.string(forKey: "\(legacyPrefix).verified_at")

        if provider == .openai && mode == .signIn {
            let token = get(forKey: "ai.openai.oauth.access_token") ?? ""
            let email = get(forKey: "ai.openai.oauth.email") ?? ""
            return AIProviderConfigState(
                provider: provider,
                authMode: mode,
                hasCredential: !token.isEmpty,
                maskedCredential: token.isEmpty ? "" : (email.isEmpty ? "ChatGPT Session" : email),
                accountLabel: email,
                isVerified: !token.isEmpty && verified,
                lastPingLatencyMs: latencyObj,
                lastVerifiedAt: verifiedAt
            )
        }

        let rawKey = get(forKey: Self.apiKeyIdentifier(for: provider)) ?? ""
        return AIProviderConfigState(
            provider: provider,
            authMode: mode,
            hasCredential: !rawKey.isEmpty,
            maskedCredential: Self.maskCredential(rawKey),
            accountLabel: "",
            isVerified: !rawKey.isEmpty && verified,
            lastPingLatencyMs: latencyObj,
            lastVerifiedAt: verifiedAt
        )
    }

    func wipeAllAICredentials() {
        defaults.removeObject(forKey: activeProviderDefaultsKey)
        for p in AIProvider.allCases {
            delete(forKey: Self.apiKeyIdentifier(for: p))
            defaults.removeObject(forKey: "gristle.ai.\(p.rawValue).auth_mode")
            defaults.removeObject(forKey: "velda.ai.\(p.rawValue).auth_mode")
            clearVerification(for: p, mode: .apiKey)
            clearVerification(for: p, mode: .signIn)
        }
        for k in [
            "ai.openai.oauth.access_token",
            "ai.openai.oauth.refresh_token",
            "ai.openai.oauth.expires_at",
            "ai.openai.oauth.email",
            "ai.openai.oauth.client_id",
            "ai.openai.oauth.host_id",
        ] {
            delete(forKey: k)
        }
    }
}
