//
//  Transcription.swift
//  Eppur
//
//  Austauschbare Transkriptions-Engines:
//  - Eppur-Dienst (lokal: Parakeet + Qwen-Korrektur, Standard)
//  - OpenAI-kompatible API (/audio/transcriptions) – eigene Server
//

import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct TranscriptionResult {
    var text: String
    /// Unkorrigierter Text, falls eine Korrektur lief.
    var rawText: String?
    var note: String?
}

protocol TranscriptionEngine {
    var displayName: String { get }
    func transcribe(fileURL: URL, language: String) async throws -> TranscriptionResult
}

enum TranscriptionError: LocalizedError {
    case badURL(String)
    case http(Int, String)
    case emptyResponse
    case serviceUnavailable

    var errorDescription: String? {
        switch self {
        case .badURL(let url): "Ungültige API-URL: \(url)"
        case .http(let code, let body): "API-Fehler \(code): \(body.prefix(200))"
        case .emptyResponse: "Leere Antwort der API"
        case .serviceUnavailable: "Eppur-Dienst nicht erreichbar"
        }
    }
}

// MARK: - Multipart-Upload (gemeinsam für beide Engines)

private func postAudio(
    to endpoint: URL,
    fileURL: URL,
    fields: [String: String],
    apiKey: String?,
    timeout: TimeInterval
) async throws -> [String: Any] {
    let boundary = "Eppur-\(UUID().uuidString)"
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.timeoutInterval = timeout
    request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    if let apiKey, !apiKey.isEmpty {
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    }

    var body = Data()
    for (name, value) in fields {
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
    }
    let mime = UTType(filenameExtension: fileURL.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    let filename = fileURL.lastPathComponent.replacingOccurrences(of: "\"", with: "_")
    body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n")
    body.append(try Data(contentsOf: fileURL))
    body.append("\r\n--\(boundary)--\r\n")

    let (data, response) = try await URLSession.shared.upload(for: request, from: body)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
        throw TranscriptionError.http(status, String(decoding: data, as: UTF8.self))
    }
    guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw TranscriptionError.emptyResponse
    }
    return json
}

// MARK: - Eppur-Dienst (lokal)

struct EppurServiceEngine: TranscriptionEngine {
    let correct: Bool
    var remote: CorrectionRemote?
    var displayName: String {
        guard correct else { return "Parakeet" }
        return "Parakeet + " + (remote.map { $0.model } ?? "Qwen")
    }

    func transcribe(fileURL: URL, language: String) async throws -> TranscriptionResult {
        let json: [String: Any]
        do {
            json = try await send(fileURL: fileURL, language: language)
        } catch let error as URLError {
            // Dienst war kurz weg (z. B. neu gestartet) → einmal neu starten und wiederholen.
            Diagnostics.log("Dienst-Verbindung fehlgeschlagen (\(error.code.rawValue)), neuer Versuch")
            json = try await send(fileURL: fileURL, language: language)
        }
        let text = (json["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = json["raw_text"] as? String
        return TranscriptionResult(
            text: text,
            rawText: (json["corrected"] as? Bool == true) ? raw : nil,
            note: json["correction_note"] as? String
        )
    }

    private func send(fileURL: URL, language: String) async throws -> [String: Any] {
        guard await EppurService.shared.ensureRunning() else { throw TranscriptionError.serviceUnavailable }
        return try await postAudio(
            to: EppurService.baseURL.appendingPathComponent("v1/audio/transcriptions"),
            fileURL: fileURL,
            fields: correctionFields(remote, correct: correct).merging(["language": language]) { $1 },
            apiKey: nil,
            timeout: 120
        )
    }
}

// MARK: - OpenAI-kompatible API

struct OpenAICompatibleEngine: TranscriptionEngine {
    let baseURL: String
    let model: String
    let apiKey: String?
    var correct = false
    var remote: CorrectionRemote?

    var displayName: String { "API (\(model))" + (correct ? " + Korrektur" : "") }

    func transcribe(fileURL: URL, language: String) async throws -> TranscriptionResult {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = URL(string: trimmedBase), base.scheme != nil else {
            throw TranscriptionError.badURL(baseURL)
        }
        // Kein response_format: JSON ist Standard (OpenAI, OpenRouter), Mistral kennt das Feld nicht.
        var fields = ["model": model]
        // „auto“: keine Sprache vorgeben, die API erkennt sie selbst.
        if language != "auto" {
            fields["language"] = String(language.prefix(while: { $0 != "-" && $0 != "_" }))
        }
        let parts = UploadAudio.compact(fileURL)
        defer { for part in parts where part != fileURL { try? FileManager.default.removeItem(at: part) } }
        let endpoint = base.appendingPathComponent("audio/transcriptions")
        let apiKey = apiKey
        // Teile parallel senden, Text in der ursprünglichen Reihenfolge zusammensetzen.
        let texts = try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for (index, part) in parts.enumerated() {
                group.addTask {
                    let json = try await postAudio(to: endpoint, fileURL: part, fields: fields, apiKey: apiKey, timeout: 300)
                    guard let text = json["text"] as? String else { throw TranscriptionError.emptyResponse }
                    return (index, text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            var result = [String](repeating: "", count: parts.count)
            for try await (index, text) in group { result[index] = text }
            return result
        }
        let text = texts.filter { !$0.isEmpty }.joined(separator: " ")
        guard correct, !text.isEmpty else { return TranscriptionResult(text: text) }
        // Korrektur (Wörterbuch + LLM) über den Eppur-Dienst; scheitert sie, bleibt der Rohtext.
        return await correctViaService(text)
    }

    private func correctViaService(_ text: String) async -> TranscriptionResult {
        guard await EppurService.shared.ensureRunning() else {
            return TranscriptionResult(text: text, note: "Korrektur übersprungen: Dienst nicht erreichbar")
        }
        var payload: [String: Any] = ["text": text, "timeout": 10]
        correctionFields(remote, correct: true).forEach { key, value in if key != "correct" { payload[key] = value } }
        var request = URLRequest(url: EppurService.baseURL.appendingPathComponent("v1/correct"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let corrected = json["text"] as? String else {
            return TranscriptionResult(text: text, note: "Korrektur fehlgeschlagen")
        }
        let applied = json["corrected"] as? Bool == true
        return TranscriptionResult(text: corrected, rawText: applied ? text : nil, note: json["correction_note"] as? String)
    }
}

/// Whisper und Co. rechnen intern mit 16 kHz mono: Eine solche Datei ist bis zu 9-mal kleiner
/// als die Rohaufnahme (z. B. 3 Kanäle, 48 kHz) und lädt entsprechend schneller hoch.
/// Lange Dateien werden in Teile zerlegt: Die APIs nehmen nur 25–32 MB je Anfrage.
enum UploadAudio {
    static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    /// 10 Minuten bei 16 kHz mono sind ca. 19 MB – unter der 25-MB-Grenze von OpenAI.
    static let maxChunkSeconds: Double = 600

    /// Temporäre 16-kHz-Mono-WAVs in Reihenfolge; bei einem Fehler nur die Originaldatei.
    static func compact(_ url: URL) -> [URL] {
        var parts: [URL] = []
        do {
            try convert(url) { index in
                let part = FileManager.default.temporaryDirectory
                    .appendingPathComponent("eppur-upload-\(UUID().uuidString)-\(index).wav")
                parts.append(part)
                return part
            }
            return parts
        } catch {
            parts.forEach { try? FileManager.default.removeItem(at: $0) }
            Diagnostics.log("Upload-Umwandlung fehlgeschlagen, sende Original: \(error)")
            return [url]
        }
    }

    private static func convert(_ source: URL, nextPart: (Int) -> URL) throws {
        let input = try AVAudioFile(forReading: source)
        let inFormat = input.processingFormat
        // Mehrere Kanäle: zuerst auf einen Kanal mitteln, dann umrechnen.
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inFormat.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: format),
              let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: 16_384),
              let monoBuffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 16_384)
        else { throw TranscriptionError.emptyResponse }
        let maxFrames = AVAudioFramePosition(maxChunkSeconds * format.sampleRate)
        var partIndex = 0
        func newOutput() throws -> AVAudioFile {
            defer { partIndex += 1 }
            return try AVAudioFile(forWriting: nextPart(partIndex), settings: format.settings,
                                   commonFormat: .pcmFormatInt16, interleaved: true)
        }
        var output = try newOutput()
        let outCapacity = AVAudioFrameCount(Double(16_384) * format.sampleRate / inFormat.sampleRate) + 1024
        var finished = false
        while !finished {
            // Am Dateiende wirft read() eofErr, statt 0 Frames zu liefern.
            finished = input.framePosition >= input.length
            if !finished {
                try input.read(into: inBuffer)
                downmix(inBuffer, into: monoBuffer)
            }
            var fed = false
            repeat {
                guard let outBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outCapacity) else { return }
                var error: NSError?
                let status = converter.convert(to: outBuffer, error: &error) { _, inputStatus in
                    if finished { inputStatus.pointee = .endOfStream; return nil }
                    if fed { inputStatus.pointee = .noDataNow; return nil }
                    fed = true
                    inputStatus.pointee = .haveData
                    return monoBuffer
                }
                if let error { throw error }
                if outBuffer.frameLength > 0 {
                    if output.length >= maxFrames { output = try newOutput() }
                    try output.write(from: outBuffer)
                }
                if status == .endOfStream || status == .error || (status == .inputRanDry && !finished) { break }
            } while true
        }
    }

    private static func downmix(_ source: AVAudioPCMBuffer, into mono: AVAudioPCMBuffer) {
        let frames = Int(source.frameLength)
        let channels = Int(source.format.channelCount)
        mono.frameLength = source.frameLength
        guard let inData = source.floatChannelData, let out = mono.floatChannelData?[0] else { return }
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in 0..<channels { sum += inData[channel][frame] }
            out[frame] = sum / Float(channels)
        }
    }
}

/// Felder für den Dienst: lokale oder externe Korrektur.
private func correctionFields(_ remote: CorrectionRemote?, correct: Bool) -> [String: String] {
    var fields = ["correct": correct ? "true" : "false"]
    if correct, let remote {
        fields["correction_base_url"] = remote.baseURL
        fields["correction_model"] = remote.model
        if !remote.apiKey.isEmpty { fields["correction_api_key"] = remote.apiKey }
    }
    return fields
}

private extension Data {
    mutating func append(_ string: String) {
        append(Data(string.utf8))
    }
}
