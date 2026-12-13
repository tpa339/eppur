//
//  AudioDevices.swift
//  Eppur
//
//  Core-Audio-Geräte abfragen: Standardgerät, eingebautes Gerät, Bluetooth, erreichbar.
//  Grund: macOS lässt AirPods als Standardgerät stehen, auch wenn das iPhone sie hält.
//

import CoreAudio

nonisolated enum AudioDevices {
    struct Device: CustomStringConvertible {
        let id: AudioDeviceID
        var name: String { AudioDevices.string(id, kAudioObjectPropertyName) ?? "?" }
        var uid: String? { AudioDevices.string(id, kAudioDevicePropertyDeviceUID) }
        var isAlive: Bool { (AudioDevices.uint32(id, kAudioDevicePropertyDeviceIsAlive) ?? 0) != 0 }
        var transport: UInt32 { AudioDevices.uint32(id, kAudioDevicePropertyTransportType) ?? 0 }
        var isBluetooth: Bool {
            transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        }
        var description: String { "\(name)\(isBluetooth ? " (BT)" : "")\(isAlive ? "" : " (nicht erreichbar)")" }
    }

    static var defaultInput: Device? { defaultDevice(kAudioHardwarePropertyDefaultInputDevice) }
    static var defaultOutput: Device? { defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) }
    static var builtInInput: Device? { builtIn(scope: kAudioObjectPropertyScopeInput) }
    static var builtInOutput: Device? { builtIn(scope: kAudioObjectPropertyScopeOutput) }

    /// Mikrofon fürs Diktat: das Standardgerät, außer es ist Bluetooth oder nicht erreichbar.
    /// Dann das eingebaute Mikrofon, falls vorhanden.
    static var dictationInput: Device? {
        guard let current = defaultInput else { return builtInInput }
        if current.isAlive && !current.isBluetooth { return current }
        return builtInInput ?? current
    }

    /// Ausgabe für die Töne: `nil` heißt Standardausgabe. Nur bei nicht erreichbarer Ausgabe der Lautsprecher.
    static var feedbackOutputUID: String? {
        guard let current = defaultOutput, !current.isAlive else { return nil }
        return builtInOutput?.uid
    }

    // MARK: - Core Audio

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> Device? {
        guard let id = uint32(AudioObjectID(kAudioObjectSystemObject), selector), id != kAudioObjectUnknown else { return nil }
        return Device(id: id)
    }

    private static func builtIn(scope: AudioObjectPropertyScope) -> Device? {
        allDevices().first { device in
            device.transport == kAudioDeviceTransportTypeBuiltIn && device.isAlive && hasStreams(device.id, scope: scope)
        }
    }

    private static func allDevices() -> [Device] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.map(Device.init)
    }

    private static func hasStreams(_ id: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    fileprivate static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    fileprivate static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
