//
//  MeetingController.swift
//  Eppur
//
//  Meeting erkannt → nachfragen („Mitschreiben?“) → Meeting-Modus: Mikrofon („Ich“) und
//  Systemton („Gegenüber“) getrennt aufnehmen. Oder von Hand starten (Menü).
//  Kein Umstellen des Mikrofons: Eppur liest dasselbe Eingangsgerät parallel zur Meeting-App.
//  Sprechabschnitte werden laufend transkribiert und am Ende verzahnt im Verlauf gespeichert.
//  Zusammenfassung auf Anfrage über den Eppur-Dienst.
//

import Foundation
import Observation

@Observable
final class MeetingController {
    enum State: Equatable {
        case idle
        case recording(app: String, since: Date)
        case finishing(app: String)
    }

    private(set) var state: State = .idle
    private(set) var summarizing: Set<UUID> = []
    private(set) var summaryError: [UUID: String] = [:]

    let settings: AppSettings
    let history: HistoryStore

    @ObservationIgnored private let detector = MeetingDetector()
    @ObservationIgnored private var session: MeetingSession?
    @ObservationIgnored private let prompt = MeetingPromptController()
    /// Von Hand gestartet: endet nur von Hand, nicht mit dem erkannten Meeting.
    @ObservationIgnored private var manual = false

    init(settings: AppSettings, history: HistoryStore) {
        self.settings = settings
        self.history = history
    }

    func start() {
        detector.isEnabled = { [weak self] in self?.settings.meetingTranscription ?? false }
        detector.onStart = { [weak self] app in self?.offer(app: app) }
        detector.onEnd = { [weak self] in self?.meetingEnded() }
        detector.start()
    }

    /// Wie bei Notion: erst fragen, dann aufnehmen. Ohne Antwort wird nichts aufgenommen.
    private func offer(app: String) {
        guard state == .idle else { return }
        prompt.show(app: app) { [weak self] accepted in
            guard accepted else {
                Diagnostics.log("Meeting-Modus abgelehnt (\(app))")
                return
            }
            self?.manual = false
            self?.begin(app: app)
        }
    }

    private func meetingEnded() {
        prompt.hide()
        if !manual { finish() }
    }

    /// Meeting-Modus von Hand (Menü / Hauptfenster).
    func startManually() {
        guard state == .idle else { return }
        prompt.hide()
        manual = true
        begin(app: detector.activeApp ?? "Meeting")
    }

    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    // MARK: - Aufnahme

    private func begin(app: String) {
        guard state == .idle else { return }
        do {
            let dir = try Storage.newSessionDirectory()
            let session = MeetingSession(
                directory: dir,
                engine: settings.makeEngine(correct: false),
                language: settings.language
            )
            try session.start()
            self.session = session
            state = .recording(app: app, since: session.origin)
        } catch {
            Diagnostics.log("Meeting-Aufnahme nicht gestartet: \(error)")
        }
    }

    /// Beendet die Mitschrift (automatisch am Meeting-Ende oder per Menü).
    func finish() {
        guard case .recording(let app, let since) = state, let session else { return }
        state = .finishing(app: app)
        self.session = nil
        Task {
            let result = await session.stop()
            let duration = Date().timeIntervalSince(since)
            let text = MeetingTranscript.compose(MeetingTranscript.removeEcho(result.segments))
            var note = result.errors.isEmpty ? nil : "\(result.errors.count) Abschnitte nicht erkannt: \(result.errors.last!)"
            if result.systemChunks == 0 {
                note = "Kein Ton vom Gegenüber – Freigabe „Bildschirm- und Systemaudioaufnahme“ prüfen"
            }
            history.add(TranscriptEntry(
                date: since,
                text: text,
                rawText: nil,
                imagePaths: [],
                audioPath: nil,
                engine: session.engineName,
                duration: duration,
                error: text.isEmpty ? (note ?? "Nichts erkannt") : note,
                meetingApp: app
            ))
            // Abschnitte sind transkribiert; leere Sitzungsordner nicht liegen lassen.
            try? FileManager.default.removeItem(at: session.directory)
            Diagnostics.log("Meeting-Mitschrift gespeichert (\(app), \(Int(duration)) s, \(result.segments.count) Abschnitte)")
            state = .idle
        }
    }

    // MARK: - Zusammenfassung

    func summarize(_ entry: TranscriptEntry) {
        guard !summarizing.contains(entry.id), !entry.text.isEmpty else { return }
        summarizing.insert(entry.id)
        summaryError[entry.id] = nil
        Task {
            defer { summarizing.remove(entry.id) }
            do {
                let summary = try await Self.requestSummary(entry.text, remote: settings.correctionRemote)
                history.update(entry.id) { $0.summary = summary }
            } catch {
                summaryError[entry.id] = error.localizedDescription
            }
        }
    }

    private static func requestSummary(_ text: String, remote: CorrectionRemote?) async throws -> String {
        guard Platform.hasLocalService, await EppurService.shared.ensureRunning() else {
            throw TranscriptionError.serviceUnavailable
        }
        var payload: [String: Any] = ["text": text]
        if let remote {
            payload["correction_base_url"] = remote.baseURL
            payload["correction_model"] = remote.model
            if !remote.apiKey.isEmpty { payload["correction_api_key"] = remote.apiKey }
        }
        var request = URLRequest(url: EppurService.baseURL.appendingPathComponent("v1/summarize"))
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let summary = json?["summary"] as? String else {
            throw TranscriptionError.http((response as? HTTPURLResponse)?.statusCode ?? 0, json?["error"] as? String ?? "")
        }
        return summary
    }
}

// MARK: - Eine laufende Mitschrift

final class MeetingSession {
    struct Result {
        var segments: [MeetingSegment]
        var errors: [String]
        var systemChunks: Int
    }

    let directory: URL
    let origin = Date()
    let engineName: String

    private let engine: any TranscriptionEngine
    private let language: String
    private let microphone = MicrophoneStream()
    private let system = SystemAudioTap()
    private let micChunker: SpeechChunker
    private let systemChunker: SpeechChunker
    private var queue: [MeetingChunk] = []
    private var worker: Task<Void, Never>?
    private var segments: [MeetingSegment] = []
    private var errors: [String] = []

    init(directory: URL, engine: any TranscriptionEngine, language: String) {
        self.directory = directory
        self.engine = engine
        self.language = language
        engineName = engine.displayName
        micChunker = SpeechChunker(speaker: .me, directory: directory, origin: origin)
        systemChunker = SpeechChunker(speaker: .others, directory: directory, origin: origin)
    }

    func start() throws {
        for chunker in [micChunker, systemChunker] {
            chunker.onChunk = { [weak self] chunk in
                DispatchQueue.main.async { self?.enqueue(chunk) }
            }
        }
        let mic = micChunker, sys = systemChunker
        microphone.onBuffer = { mic.append($0) }
        microphone.onRestart = { mic.resync() }
        system.onBuffer = { sys.append($0) }
        try microphone.start()
        do {
            try system.start()
        } catch {
            // Ohne Systemton bleibt wenigstens die eigene Spur.
            Diagnostics.log("Meeting: Systemton nicht verfügbar: \(error)")
            errors.append(error.localizedDescription)
        }
    }

    func stop() async -> Result {
        microphone.stop()
        system.stop()
        micChunker.flush()
        systemChunker.flush()
        // Abschnitte aus flush() kommen per main.async an.
        try? await Task.sleep(for: .milliseconds(200))
        while let current = worker { await current.value }
        return Result(segments: segments, errors: errors, systemChunks: systemChunker.chunkCount)
    }

    private func enqueue(_ chunk: MeetingChunk) {
        queue.append(chunk)
        guard worker == nil else { return }
        worker = Task {
            while !queue.isEmpty {
                let chunk = queue.removeFirst()
                do {
                    let result = try await engine.transcribe(fileURL: chunk.url, language: language)
                    let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        segments.append(MeetingSegment(speaker: chunk.speaker, start: chunk.start, end: chunk.end, text: text))
                    }
                } catch {
                    errors.append(error.localizedDescription)
                }
                try? FileManager.default.removeItem(at: chunk.url)
            }
            worker = nil
        }
    }
}
