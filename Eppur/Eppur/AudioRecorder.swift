//
//  AudioRecorder.swift
//  Eppur
//
//  Nimmt das Mikrofon als WAV auf und liefert Pegel für die Waveform.
//

import AVFoundation

nonisolated final class AudioRecorder: @unchecked Sendable {
    enum RecorderError: LocalizedError {
        case noInput
        case device(OSStatus)
        var errorDescription: String? {
            switch self {
            case .noInput: "Kein Audioeingang verfügbar"
            case .device(let status): "Mikrofon nicht wählbar (Fehler \(status))"
            }
        }
    }

    /// Wird vom Audio-Thread aufgerufen (0…1).
    var onLevel: (@Sendable (Float) -> Void)?

    /// Nur vom Main-Thread benutzt.
    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private var file: AVAudioFile?

    /// Je Start eine frische Engine: Eine alte Engine hält das vorige Gerät fest
    /// (z. B. AirPods, die inzwischen am iPhone hängen), und der Start scheitert still.
    func start(writingTo url: URL) throws {
        stop()
        let preferred = AudioDevices.dictationInput
        do {
            try startEngine(device: preferred, writingTo: url)
        } catch {
            guard let fallback = AudioDevices.builtInInput, fallback.id != preferred?.id else { throw error }
            let note = "Mikrofon \(preferred.map(String.init(describing:)) ?? "Standard") scheitert (\(error.localizedDescription)), nehme \(fallback)"
            DispatchQueue.main.async { Diagnostics.log(note) }
            try startEngine(device: fallback, writingTo: url)
        }
    }

    private func startEngine(device: AudioDevices.Device?, writingTo url: URL) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if var id = device?.id, let unit = input.audioUnit {
            let status = AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if status != noErr { throw RecorderError.device(status) }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noInput }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let newFile = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        lock.withLock { file = newFile }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable [weak self] buffer, _ in
            guard let self else { return }
            self.lock.withLock {
                do { try self.file?.write(from: buffer) } catch { NSLog("Eppur audio write: \(error)") }
            }
            self.onLevel?(Self.level(of: buffer))
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            lock.withLock { file = nil }
            throw error
        }
        self.engine = engine
    }

    func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        lock.withLock { file = nil } // schließt die Datei
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        let rms = (sum / Float(count)).squareRoot()
        let db = 20 * log10(max(rms, 0.000_01))
        return max(0, min(1, (db + 55) / 45))
    }
}
