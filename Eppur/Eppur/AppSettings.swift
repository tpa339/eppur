//
//  AppSettings.swift
//  Eppur
//
//  Einstellungen (UserDefaults) + API-Schlüssel im Schlüsselbund.
//

import Foundation
import Observation
import Security

/// Der lokale Dienst (Parakeet + Qwen über MLX) läuft nur auf Apple Silicon.
/// Auf Intel-Macs transkribiert Eppur über eine API.
enum Platform {
    #if arch(arm64)
    static let hasLocalService = true
    #else
    static let hasLocalService = false
    #endif
}

/// Vorschläge für die Spracherkennungs-API (OpenAI-kompatibel: POST {Basis-URL}/audio/transcriptions).
enum APIPreset: String, CaseIterable, Identifiable {
    case mistral
    case openRouter
    case requesty
    case custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mistral: "Mistral"
        case .openRouter: "OpenRouter"
        case .requesty: "Requesty"
        case .custom: "Eigene"
        }
    }
    var baseURL: String {
        switch self {
        case .mistral: "https://api.mistral.ai/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .requesty: "https://router.requesty.ai/v1"
        case .custom: ""
        }
    }
    /// Wählbare Modelle; das erste ist der Standard beim Wechsel des Anbieters.
    var models: [String] {
        switch self {
        case .mistral: ["voxtral-small-transcribe-3-0"]
        case .openRouter: ["openai/whisper-large-v3", "openai/whisper-large-v3-turbo"]
        case .requesty: ["deepinfra/openai/whisper-large-v3-turbo", "deepinfra/openai/whisper-large-v3"]
        case .custom: []
        }
    }
    var model: String { models.first ?? "" }
    static func matching(baseURL: String) -> APIPreset {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return [.mistral, .openRouter, .requesty].first { trimmed.hasPrefix($0.baseURL) } ?? .custom
    }
}

enum EngineKind: String, CaseIterable, Identifiable {
    case local
    case api
    var id: String { rawValue }
    var title: String {
        switch self {
        case .local: "Eppur lokal (Parakeet)"
        case .api: "Eigene API (OpenAI-kompatibel)"
        }
    }
}

/// Wer die Nachkorrektur übernimmt.
enum CorrectionProvider: String, CaseIterable, Identifiable {
    case local   // Qwen 3.5 2B im Eppur-Dienst
    case api     // OpenAI-kompatible Chat-API (OpenAI, OpenRouter, Requesty, Ollama, …)
    var id: String { rawValue }
    var title: String {
        switch self {
        case .local: "Lokal – Qwen 3.5 2B"
        case .api: "API – OpenAI-kompatibel"
        }
    }
}

/// Zugangsdaten für eine externe Korrektur – wird an den Dienst durchgereicht.
struct CorrectionRemote {
    var baseURL: String
    var model: String
    var apiKey: String
}

enum ClipboardMode: String, CaseIterable, Identifiable {
    /// Ein Eintrag mit Text **und** Bild (PNG) parallel.
    case textAndImage
    /// Nur Text (Bildpfade im Text).
    case textOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .textAndImage: "Text + Bild parallel"
        case .textOnly: "Nur Text (mit Bildpfaden)"
        }
    }
}

@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard

    var engine: EngineKind {
        didSet { defaults.set(engine.rawValue, forKey: "engine") }
    }
    var language: String {
        didSet { defaults.set(language, forKey: "language") }
    }
    var apiBaseURL: String {
        didSet { defaults.set(apiBaseURL, forKey: "apiBaseURL") }
    }
    var apiModel: String {
        didSet { defaults.set(apiModel, forKey: "apiModel") }
    }
    var appendImagePaths: Bool {
        didSet { defaults.set(appendImagePaths, forKey: "appendImagePaths") }
    }
    var clipboardMode: ClipboardMode {
        didSet { defaults.set(clipboardMode.rawValue, forKey: "clipboardMode") }
    }
    var apiKey: String {
        didSet { Keychain.set(apiKey, account: "apiKey") }
    }
    /// Nachkorrektur (Wörterbuch + LLM) an/aus.
    var correction: Bool {
        didSet { defaults.set(correction, forKey: "correction") }
    }
    var correctionProvider: CorrectionProvider {
        didSet { defaults.set(correctionProvider.rawValue, forKey: "correctionProvider") }
    }
    var correctionBaseURL: String {
        didSet { defaults.set(correctionBaseURL, forKey: "correctionBaseURL") }
    }
    var correctionModel: String {
        didSet { defaults.set(correctionModel, forKey: "correctionModel") }
    }
    var correctionAPIKey: String {
        didSet { Keychain.set(correctionAPIKey, account: "correctionApiKey") }
    }

    /// Anbieter wechseln: Jeder Anbieter behält seinen eigenen Schlüssel, damit z. B. der
    /// Mistral-Schlüssel nie an OpenRouter geht.
    func switchAPIPreset(to preset: APIPreset) {
        let current = APIPreset.matching(baseURL: apiBaseURL)
        guard preset != current else { return }
        Keychain.set(apiKey, account: "apiKey.\(current.rawValue)")
        apiBaseURL = preset.baseURL
        apiModel = preset.model
        apiKey = Keychain.get(account: "apiKey.\(preset.rawValue)") ?? ""
    }

    /// nil = lokale Korrektur mit Qwen.
    var correctionRemote: CorrectionRemote? {
        guard correctionProvider == .api, !correctionBaseURL.isEmpty, !correctionModel.isEmpty else { return nil }
        return CorrectionRemote(baseURL: correctionBaseURL, model: correctionModel, apiKey: correctionAPIKey)
    }
    /// Meetings (Zoom, Teams, …) erkennen und fragen, ob Eppur mitschreiben soll.
    var meetingTranscription: Bool {
        didSet { defaults.set(meetingTranscription, forKey: "meetingTranscription") }
    }
    /// Text automatisch ins aktive Textfeld einfügen.
    var autoPaste: Bool {
        didSet { defaults.set(autoPaste, forKey: "autoPaste") }
    }
    /// Töne bei Start und Ende der Aufnahme.
    var sounds: Bool {
        didSet { defaults.set(sounds, forKey: "sounds") }
    }
    var soundStyle: SoundStyle {
        didSet { defaults.set(soundStyle.rawValue, forKey: "soundStyle") }
    }
    /// Während der Aufnahme: Maustaste lang auf einem Fenster halten nimmt es auf (normale Klicks gehen an die App).
    var captureWindowOnClick: Bool {
        didSet { defaults.set(captureWindowOnClick, forKey: "captureWindowOnClick") }
    }
    /// Während der Aufnahme: Ziehen markiert einen Bereich und nimmt ihn auf.
    var captureRegionOnDrag: Bool {
        didSet { defaults.set(captureRegionOnDrag, forKey: "captureRegionOnDrag") }
    }

    init() {
        // Ohne lokalen Dienst (Intel, oder fertige App ohne install.sh) ist die API der Standard.
        let serviceAvailable = Platform.hasLocalService
            && FileManager.default.isExecutableFile(atPath: EppurService.executableURL.path)
        engine = Platform.hasLocalService
            ? EngineKind(rawValue: defaults.string(forKey: "engine") ?? "") ?? (serviceAvailable ? .local : .api)
            : .api
        correction = defaults.object(forKey: "correction") as? Bool ?? serviceAvailable
        correctionProvider = CorrectionProvider(rawValue: defaults.string(forKey: "correctionProvider") ?? "") ?? .local
        correctionBaseURL = defaults.string(forKey: "correctionBaseURL") ?? "https://openrouter.ai/api/v1"
        correctionModel = defaults.string(forKey: "correctionModel") ?? ""
        correctionAPIKey = Keychain.get(account: "correctionApiKey") ?? ""
        autoPaste = defaults.object(forKey: "autoPaste") as? Bool ?? true
        // An: Eppur fragt nur nach; aufgenommen wird erst nach „Ja“.
        meetingTranscription = defaults.object(forKey: "meetingTranscription") as? Bool ?? true
        sounds = defaults.object(forKey: "sounds") as? Bool ?? true
        soundStyle = SoundStyle(rawValue: defaults.string(forKey: "soundStyle") ?? "") ?? .soft
        captureWindowOnClick = defaults.object(forKey: "captureWindowOnClick") as? Bool ?? true
        captureRegionOnDrag = defaults.object(forKey: "captureRegionOnDrag") as? Bool ?? true
        // „auto“: Parakeet erkennt Deutsch/Englisch selbst. Einmalig vom alten Standard umstellen.
        if !defaults.bool(forKey: "languageAutoMigrated") {
            defaults.set(true, forKey: "languageAutoMigrated")
            if defaults.string(forKey: "language") == "de-DE" { defaults.removeObject(forKey: "language") }
        }
        language = defaults.string(forKey: "language") ?? "auto"
        apiBaseURL = defaults.string(forKey: "apiBaseURL") ?? APIPreset.mistral.baseURL
        apiModel = defaults.string(forKey: "apiModel") ?? APIPreset.mistral.model
        appendImagePaths = defaults.object(forKey: "appendImagePaths") as? Bool ?? true
        clipboardMode = ClipboardMode(rawValue: defaults.string(forKey: "clipboardMode") ?? "") ?? .textAndImage
        Keychain.migrateLegacy(account: "apiKey")
        apiKey = Keychain.get(account: "apiKey") ?? ""
    }

    /// Einmalig: Einstellungen der alten Bundle-ID übernehmen.
    static func migrateLegacyDefaults() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migratedLegacyDefaults") else { return }
        defaults.set(true, forKey: "migratedLegacyDefaults")
        guard let legacy = UserDefaults(suiteName: "local.moveai.MoveAI") else { return }
        let keys = ["engine", "language", "apiBaseURL", "apiModel", "appendImagePaths", "clipboardMode",
                    "correction", "autoPaste", "sounds", "soundStyle", "captureWindowOnClick", "captureRegionOnDrag"]
        for key in keys where defaults.object(forKey: key) == nil {
            if let value = legacy.object(forKey: key) { defaults.set(value, forKey: key) }
        }
    }

    /// - Parameter correct: nil = Einstellung; Meetings verzichten auf die Korrektur (Last während des Anrufs).
    func makeEngine(correct: Bool? = nil) -> any TranscriptionEngine {
        let correction = correct ?? self.correction
        return switch engine {
        case .local:
            EppurServiceEngine(correct: correction, remote: correctionRemote)
        case .api:
            // Die Korrektur läuft im lokalen Dienst – ohne ihn (Intel) nur Spracherkennung.
            OpenAICompatibleEngine(baseURL: apiBaseURL, model: apiModel, apiKey: apiKey,
                                   correct: correction && Platform.hasLocalService, remote: correctionRemote)
        }
    }
}

/// Wortliste für Namen und Fachbegriffe – eine Zeile pro Eintrag.
/// Der Eppur-Dienst liest dieselbe Datei bei jeder Korrektur.
enum Vocabulary {
    static var fileURL: URL { Storage.baseDirectory.appendingPathComponent("vocabulary.txt") }

    static func load() -> String {
        (try? String(contentsOf: fileURL, encoding: .utf8))
            ?? "# Eine Zeile pro Name oder Fachbegriff, z. B.\n# Claude Code\n# Parakeet\n# Feste Ersetzung mit Pfeil, z. B.\n# SARS -> SaaS\n"
    }

    static func save(_ text: String) {
        try? text.write(to: fileURL, atomically: true, encoding: .utf8)
    }
}

enum Keychain {
    private static let service = "app.eppur.Eppur"
    private static let legacyService = "local.moveai.MoveAI"

    /// Einmalig: API-Schlüssel aus dem alten Schlüsselbund-Eintrag übernehmen.
    static func migrateLegacy(account: String) {
        guard get(account: account) == nil, let old = get(account: account, service: legacyService) else { return }
        set(old, account: account)
    }

    static func set(_ value: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(item as CFDictionary, nil)
    }

    static func get(account: String, service: String = Keychain.service) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
