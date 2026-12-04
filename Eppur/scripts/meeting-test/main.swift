//
//  Ende-zu-Ende-Test der Meeting-Mitschrift ohne echten Anruf.
//  Baut aus zwei synthetischen Stimmen eine Mikrofon- und eine Systemton-Spur,
//  schickt sie durch SpeechChunker, transkribiert die Abschnitte über den Eppur-Dienst
//  und prüft Sprecherzuordnung, Reihenfolge und Echo-Filter.
//
//  Aufruf: scripts/test-meeting.sh (baut und startet diese Datei)
//

import AVFoundation
import Foundation

let args = CommandLine.arguments
let lineDir = URL(fileURLWithPath: args[1])  // ich-1.aiff, gegenueber-2.aiff, …
let port = args.count > 2 ? args[2] : "47823"
let echo = args.contains("--echo")           // Lautsprecher: Mikrofon hört das Gegenüber leise mit

func fail(_ message: String) -> Never {
    print("FAIL: \(message)")
    exit(1)
}

// 1. Zeitachse: Zeilen nacheinander, je 0,6 s Pause.
let rate = 16_000.0
let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
var mic: [Float] = [], system: [Float] = []
let lines = try FileManager.default.contentsOfDirectory(at: lineDir, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "aiff" }
    .sorted { Int($0.deletingPathExtension().lastPathComponent.split(separator: "-")[1])! < Int($1.deletingPathExtension().lastPathComponent.split(separator: "-")[1])! }
for url in lines {
    let file = try AVAudioFile(forReading: url)
    let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: input)
    let converter = AVAudioConverter(from: file.processingFormat, to: format)!
    let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(file.length) * rate / file.processingFormat.sampleRate) + 64)!
    var given = false
    converter.convert(to: output, error: nil) { _, status in
        if given { status.pointee = .endOfStream; return nil }
        given = true; status.pointee = .haveData; return input
    }
    let voice = Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    let silence = [Float](repeating: 0, count: voice.count)
    let pause = [Float](repeating: 0, count: Int(rate * 0.6))
    if url.lastPathComponent.hasPrefix("ich") {
        mic += voice + pause; system += silence + pause
    } else {
        system += voice + pause
        mic += (echo ? voice.map { $0 * 0.25 } : silence) + pause
    }
}
// Leises Rauschen wie bei einem echten Mikrofon.
mic = mic.map { $0 + Float.random(in: -0.0005...0.0005) }

// 2. Durch die Abschnittsbildung schicken – in den Formaten echter Geräte:
//    Mikrofon 24 kHz mono (AirPods), Systemton 48 kHz stereo (Process-Tap).
func deviceBuffers(_ samples: [Float], rate deviceRate: Double, channels: AVAudioChannelCount) -> [AVAudioPCMBuffer] {
    let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
    source.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { source.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    let device = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: deviceRate, channels: channels, interleaved: false)!
    let converter = AVAudioConverter(from: format, to: device)!
    let whole = AVAudioPCMBuffer(pcmFormat: device, frameCapacity: AVAudioFrameCount(Double(samples.count) * deviceRate / rate) + 64)!
    var given = false
    converter.convert(to: whole, error: nil) { _, status in
        if given { status.pointee = .endOfStream; return nil }
        given = true; status.pointee = .haveData; return source
    }
    var result: [AVAudioPCMBuffer] = []
    var position = 0
    while position < Int(whole.frameLength) {
        let count = min(4096, Int(whole.frameLength) - position)
        let piece = AVAudioPCMBuffer(pcmFormat: device, frameCapacity: AVAudioFrameCount(count))!
        piece.frameLength = AVAudioFrameCount(count)
        for channel in 0..<Int(channels) {
            piece.floatChannelData![channel].update(from: whole.floatChannelData![channel] + position, count: count)
        }
        result.append(piece)
        position += count
    }
    return result
}

let work = FileManager.default.temporaryDirectory.appendingPathComponent("eppur-meeting-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
let origin = Date()
nonisolated(unsafe) let collected = NSMutableArray()
for (speaker, buffers) in [(Speaker.me, deviceBuffers(mic, rate: 24_000, channels: 1)),
                           (Speaker.others, deviceBuffers(system, rate: 48_000, channels: 2))] {
    print("\(speaker.rawValue): \(buffers.count) Puffer à \(buffers[0].format.sampleRate) Hz, \(buffers[0].format.channelCount) Kanal/Kanäle")
    let chunker = SpeechChunker(speaker: speaker, directory: work, origin: origin)
    chunker.onChunk = { chunk in collected.add(chunk) }
    for buffer in buffers { chunker.append(buffer) }
    chunker.flush()
}
let chunks = collected.compactMap { $0 as? MeetingChunk }
print("Abschnitte: \(chunks.filter { $0.speaker == .me }.count) Ich, \(chunks.filter { $0.speaker == .others }.count) Gegenüber")

// 3. Abschnitte über den Dienst transkribieren.
func transcribe(_ url: URL) async throws -> String {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/transcribe")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: ["path": url.path, "correct": false])
    let (data, _) = try await URLSession.shared.data(for: request)
    return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["text"] as? String ?? ""
}
var segments: [MeetingSegment] = []
for chunk in chunks {
    segments.append(MeetingSegment(speaker: chunk.speaker, start: chunk.start, end: chunk.end, text: try await transcribe(chunk.url)))
}
try? FileManager.default.removeItem(at: work)

let cleaned = MeetingTranscript.removeEcho(segments)
let text = MeetingTranscript.compose(cleaned)
print("--- Mitschrift ---\n\(text)\n------------------")

// 4. Prüfen: Sprecherfolge wie im Drehbuch, kein Gegenüber-Text unter „Ich“.
let expected = lines.map { $0.lastPathComponent.hasPrefix("ich") ? "Ich" : "Gegenüber" }
var collapsed: [String] = []
for speaker in expected where collapsed.last != speaker { collapsed.append(speaker) }
let actual = text.components(separatedBy: "\n").compactMap { line -> String? in
    guard let range = line.range(of: "] ") else { return nil }
    return line[range.upperBound...].components(separatedBy: ":").first
}
guard actual == collapsed else { fail("Sprecherfolge \(actual) ≠ erwartet \(collapsed)") }
if echo {
    // Lange Wörter des Gegenübers: im Mikrofon vorher vorhanden (Echo), danach nicht mehr.
    func longWords(_ segments: [MeetingSegment], _ speaker: Speaker) -> Set<String> {
        Set(segments.filter { $0.speaker == speaker }.flatMap {
            $0.text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 8 }
        })
    }
    let theirs = longWords(segments, .others)
    let before = longWords(segments, .me).intersection(theirs)
    let after = longWords(cleaned, .me).intersection(theirs)
    guard !before.isEmpty else { fail("Test ungültig: kein Echo in der Mikrofonspur") }
    guard after.isEmpty else { fail("Echo nicht entfernt: \(after.sorted())") }
    print("Echo entfernt: \(before.sorted())")
}
print("PASS")
