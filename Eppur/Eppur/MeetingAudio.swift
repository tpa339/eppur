//
//  MeetingAudio.swift
//  Eppur
//
//  Tonquellen für Meeting-Mitschriften:
//  - MicrophoneStream: Mikrofon („Ich“), eigene AVAudioEngine, übersteht Gerätewechsel
//  - SystemAudioTap: Systemton („Gegenüber“) über einen Core-Audio-Process-Tap (macOS 14.2+)
//  - SpeechChunker: teilt einen Strom in Sprechabschnitte (16 kHz mono WAV) für die Transkription
//

import AVFoundation
import CoreAudio

// MARK: - Mikrofon

nonisolated final class MicrophoneStream: @unchecked Sendable {
    var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?
    /// Nach einem Neustart (anderes Mikrofon): Zeitbezug neu setzen.
    var onRestart: (@Sendable () -> Void)?

    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    func start() throws {
        try lock.withLock { try startLocked() }
    }

    func stop() {
        lock.withLock { stopLocked() }
    }

    /// Je Start eine frische Engine: Eine alte Engine hält das Format des vorigen Geräts
    /// fest (z. B. 48 kHz statt 24 kHz bei AirPods) und installTap scheitert.
    private func startLocked() throws {
        stopLocked()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioRecorder.RecorderError.noInput }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.onBuffer?(buffer)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // Die Engine darf nicht im eigenen Benachrichtigungs-Handler freigegeben werden.
            DispatchQueue.global(qos: .userInitiated).async {
                guard let self else { return }
                DispatchQueue.main.async { Diagnostics.log("Meeting: Mikrofon gewechselt, starte neu") }
                do {
                    try self.lock.withLock {
                        // stop() lief schon: nicht neu starten.
                        guard self.engine === engine else { return }
                        try self.startLocked()
                    }
                    self.onRestart?()
                } catch {
                    DispatchQueue.main.async { Diagnostics.log("Meeting: Mikrofon-Neustart fehlgeschlagen: \(error)") }
                }
            }
        }
    }

    private func stopLocked() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}

// MARK: - Systemton

nonisolated final class SystemAudioTap: @unchecked Sendable {
    enum TapError: LocalizedError {
        case status(String, OSStatus)
        case format
        var errorDescription: String? {
            switch self {
            case .status(let step, let code): "Systemton (\(step)): Fehler \(code)"
            case .format: "Systemton: unbekanntes Format"
            }
        }
    }

    var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?

    private let queue = DispatchQueue(label: "app.eppur.meeting.tap", qos: .userInitiated)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    /// Nimmt den gesamten Systemton ab (ohne Eppur selbst). Beim ersten Mal fragt macOS
    /// nach der Freigabe „Audioaufnahme“; ohne Freigabe kommt nur Stille.
    func start() throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcessObject().map { [$0] } ?? [])
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        description.name = "Eppur Meeting"
        try check("Tap", AudioHardwareCreateProcessTap(description, &tapID))

        var formatAddress = Self.address(kAudioTapPropertyFormat)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check("Format", AudioObjectGetPropertyData(tapID, &formatAddress, 0, nil, &size, &asbd))
        guard let format = AVAudioFormat(streamDescription: &asbd) else { stop(); throw TapError.format }

        let outputUID = try Self.defaultOutputUID()
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Eppur Meeting",
            kAudioAggregateDeviceUIDKey: "app.eppur.meeting.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        try check("Gerät", AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID))
        try check("IOProc", AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, _, _, _ in
            guard let self,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil) else { return }
            self.onBuffer?(buffer)
        })
        try check("Start", AudioDeviceStart(aggregateID, procID))
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private func check(_ step: String, _ status: OSStatus) throws {
        guard status == noErr else {
            stop()
            throw TapError.status(step, status)
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func ownProcessObject() -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = ProcessInfo.processInfo.processIdentifier
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private static func defaultOutputUID() throws -> String {
        var addr = address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        guard status == noErr else { throw TapError.status("Ausgabegerät", status) }
        var uidAddress = address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        status = AudioObjectGetPropertyData(device, &uidAddress, 0, nil, &size, &uid)
        guard status == noErr, let value = uid?.takeRetainedValue() as String? else { throw TapError.status("Geräte-UID", status) }
        return value
    }
}

// MARK: - Sprechabschnitte

nonisolated struct MeetingChunk: Sendable {
    var speaker: Speaker
    var url: URL
    var start: TimeInterval
    var end: TimeInterval
}

/// Teilt einen Tonstrom an Sprechpausen in kurze WAV-Dateien. So entsteht die Mitschrift
/// schon während des Meetings, und jeder Abschnitt trägt seine Zeit für die Verzahnung.
nonisolated final class SpeechChunker: @unchecked Sendable {
    static let rate = 16_000.0
    private static let frame = 480                // 30 ms
    private static let preroll = 10               // Rahmen vor dem Sprechbeginn
    private static let pauseFrames = 27           // 0,8 s Stille beendet einen Abschnitt
    private static let softLimit = Int(rate * 20) // ab 20 s reicht eine kurze Pause
    private static let hardLimit = Int(rate * 30)

    let speaker: Speaker
    var onChunk: (@Sendable (MeetingChunk) -> Void)?

    private let directory: URL
    private let origin: Date
    private let queue: DispatchQueue
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?

    // Nur auf `queue`:
    private var offset: TimeInterval?   // Zeit des ersten Samples ab Meeting-Beginn
    private var processed = 0           // verarbeitete Samples (16 kHz)
    private var pending: [Float] = []
    private var history: [[Float]] = []
    private var current: [Float] = []
    private var currentStart = 0
    private var speechFrames = 0
    private var silentFrames = 0
    private var noiseFloor: Float = -60
    private var index = 0
    private(set) var chunkCount = 0

    init(speaker: Speaker, directory: URL, origin: Date) {
        self.speaker = speaker
        self.directory = directory
        self.origin = origin
        queue = DispatchQueue(label: "app.eppur.meeting.\(speaker == .me ? "mic" : "system")")
    }

    /// Synchron aufrufen: Der Puffer ist nur während des Aufrufs gültig.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converter?.downmix = true
        }
        guard let converter else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.rate / buffer.format.sampleRate) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var delivered = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if delivered {
                status.pointee = .noDataNow
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = output.floatChannelData?[0], output.frameLength > 0 else { return }
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
        let now = Date().timeIntervalSince(origin)
        queue.async { self.consume(samples, arrivedAt: now) }
    }

    /// Nach Gerätewechsel: offenen Abschnitt abschließen, Zeitbezug neu setzen.
    func resync() {
        queue.async {
            self.finishChunk()
            self.offset = nil
            self.processed = 0
            self.pending = []
            self.history = []
        }
    }

    /// Letzten Abschnitt abschließen (blockiert, bis alles geschrieben ist).
    func flush() {
        queue.sync { finishChunk() }
    }

    // MARK: Verarbeitung (auf `queue`)

    private func consume(_ samples: [Float], arrivedAt now: TimeInterval) {
        if offset == nil { offset = max(0, now - Double(samples.count) / Self.rate) }
        pending += samples
        while pending.count >= Self.frame {
            let frame = Array(pending.prefix(Self.frame))
            pending.removeFirst(Self.frame)
            process(frame)
            processed += Self.frame
        }
    }

    private func process(_ frame: [Float]) {
        let speech = isSpeech(frame)
        if current.isEmpty {
            if speech {
                current = history.flatMap { $0 } + frame
                currentStart = processed - history.count * Self.frame
                speechFrames = 1
                silentFrames = 0
                history = []
            } else {
                history.append(frame)
                if history.count > Self.preroll { history.removeFirst() }
            }
            return
        }
        current += frame
        if speech {
            speechFrames += 1
            silentFrames = 0
        } else {
            silentFrames += 1
        }
        let pauseNeeded = current.count >= Self.softLimit ? 7 : Self.pauseFrames
        if silentFrames >= pauseNeeded || current.count >= Self.hardLimit { finishChunk() }
    }

    /// Pegel über einem gleitenden Grundrauschen (+10 dB, mindestens −50 dBFS).
    private func isSpeech(_ frame: [Float]) -> Bool {
        var sum: Float = 0
        for sample in frame { sum += sample * sample }
        let db = 20 * log10(max((sum / Float(frame.count)).squareRoot(), 0.000_001))
        noiseFloor = db < noiseFloor ? db : min(noiseFloor + 0.02, -20)
        return db > max(-50, noiseFloor + 10)
    }

    private func finishChunk() {
        defer {
            current = []
            speechFrames = 0
            silentFrames = 0
        }
        // Kürzer als 0,3 s Sprache: Klicken, Husten, Rauschen.
        guard speechFrames >= 10, let offset else { return }
        // Stille am Ende bis auf 0,3 s abschneiden.
        let trailing = max(0, silentFrames - Self.preroll) * Self.frame
        let samples = Array(current.dropLast(trailing))
        index += 1
        let url = directory.appendingPathComponent("\(speaker == .me ? "ich" : "gegenueber")-\(index).wav")
        do {
            try Self.write(samples, to: url, format: target)
        } catch {
            DispatchQueue.main.async { Diagnostics.log("Meeting: Abschnitt nicht geschrieben: \(error)") }
            return
        }
        chunkCount += 1
        let start = offset + Double(currentStart) / Self.rate
        onChunk?(MeetingChunk(speaker: speaker, url: url, start: start, end: start + Double(samples.count) / Self.rate))
    }

    private static func write(_ samples: [Float], to url: URL, format: AVAudioFormat) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
        }
        try file.write(from: buffer)
    }
}
